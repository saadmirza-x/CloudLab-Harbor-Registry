#!/usr/bin/env python3
"""Capture screenshots of the Harbor web UI (and terminal logs) for the report.

Run on Windows from the project folder, while Harbor and the demo app run:

    .venv\\Scripts\\python tools\\capture_screenshots.py
    .venv\\Scripts\\python tools\\capture_screenshots.py --diagrams-only
    .venv\\Scripts\\python tools\\capture_screenshots.py --k8s-only   (after scripts 09-11)

Requirements: Microsoft Edge + `pip install playwright` (uses the installed
Edge, so no extra browser download). The admin password is read from the
git-ignored CREDENTIALS.local.txt written by scripts/03-install-harbor.sh.
"""
import base64
import html
import json
import os
import re
import ssl
import sys
import time
import urllib.request
from pathlib import Path

from playwright.sync_api import sync_playwright

ROOT = Path(__file__).resolve().parents[1]
SHOTS = ROOT / "docs" / "screenshots"
EVIDENCE = ROOT / "docs" / "evidence"
HARBOR = "https://localhost:9443"
APP = "http://localhost:9090"
K8S_APP = "http://localhost:9091"
VIEWPORT = {"width": 1440, "height": 900}


def admin_password():
    for line in (ROOT / "CREDENTIALS.local.txt").read_text(encoding="utf-8").splitlines():
        if line.startswith("Admin pass"):
            return line.split(":", 1)[1].strip()
    raise SystemExit("admin password not found in CREDENTIALS.local.txt")


def api(path, pw):
    token = base64.b64encode(f"admin:{pw}".encode()).decode()
    req = urllib.request.Request(f"{HARBOR}/api/v2.0{path}", headers={"Authorization": f"Basic {token}"})
    with urllib.request.urlopen(req, context=ssl._create_unverified_context()) as resp:
        return json.load(resp)


def harbor_pages(pw):
    pid = {p["name"]: p["project_id"] for p in api("/projects?page_size=50", pw)}
    app = f"/harbor/projects/{pid['cloudlab-apps']}"
    art = "/projects/cloudlab-apps/repositories/{}/artifacts/{}"
    d100 = api(art.format("cloudlab-webapp", "v1.0.0"), pw)["digest"]
    d110 = api(art.format("cloudlab-webapp", "v1.1.0"), pw)["digest"]
    dleg = api(art.format("legacy-nginx", "1.16.1"), pw)["digest"]
    return [
        ("02-projects", "/harbor/projects"),
        ("03-project-summary", f"{app}/summary"),
        ("04-repositories", f"{app}/repositories"),
        ("05-artifacts-scan-results", f"{app}/repositories/cloudlab-webapp/artifacts-tab"),
        ("06-v1.0.0-vulnerabilities", f"{app}/repositories/cloudlab-webapp/artifacts-tab/artifacts/{d100}?tag=v1.0.0"),
        ("07-v1.1.0-no-vulnerabilities", f"{app}/repositories/cloudlab-webapp/artifacts-tab/artifacts/{d110}?tag=v1.1.0"),
        ("08-legacy-nginx-critical", f"{app}/repositories/legacy-nginx/artifacts-tab/artifacts/{dleg}?tag=1.16.1"),
        ("09-members-rbac", f"{app}/members"),
        ("10-robot-account", f"{app}/robot-account"),
        ("11-tag-immutability", f"{app}/tag-strategy/immutable-tag"),
        ("12-tag-retention", f"{app}/tag-strategy/tag-retention"),
        ("13-project-configuration", f"{app}/configs"),
        ("14-project-logs", f"{app}/logs"),
        ("15-registry-endpoints", "/harbor/registries"),
        ("16-replication-rules", "/harbor/replications"),
        ("17-proxy-cache-project", f"/harbor/projects/{pid['dockerhub-cache']}/repositories"),
        ("18-mirror-project", f"/harbor/projects/{pid['cloudlab-mirror']}/repositories"),
        ("19-scanner", "/harbor/interrogation-services/scanners"),
        ("20-users", "/harbor/users"),
        ("21-garbage-collection", "/harbor/clearing-job/gc"),
        ("22-system-audit-log", "/harbor/logs"),
    ]


# ---------------------------------------------------------------- terminal
ANSI = {"1;36": "#38bdf8", "1;32": "#4ade80", "1;33": "#facc15", "1;31": "#f87171", "1;35": "#e879f9"}


def ansi_to_html(text):
    out, colour = [], None
    for part in re.split(r"\x1b\[([0-9;]*)m", text):
        if re.fullmatch(r"[0-9;]*", part or "x") and part in ANSI | {"0": None, "": None}:
            colour = ANSI.get(part)
            continue
        esc = html.escape(part)
        out.append(f'<span style="color:{colour};font-weight:600">{esc}</span>' if colour else esc)
    return "".join(out)


def terminal_page(title, text):
    return f"""<html><body style="margin:0;background:#e5e7eb;padding:18px;font-family:Segoe UI">
<div class="term" style="background:#0b1220;border-radius:10px;width:1180px;box-shadow:0 6px 18px rgba(0,0,0,.25)">
<div style="background:#1f2937;border-radius:10px 10px 0 0;padding:8px 14px;color:#cbd5e1;font-size:13px">
<span style="color:#f87171">&#9679;</span> <span style="color:#facc15">&#9679;</span>
<span style="color:#4ade80">&#9679;</span>&nbsp;&nbsp;{html.escape(title)}</div>
<pre style="margin:0;padding:14px 18px;color:#e2e8f0;font:13px/1.45 Consolas,monospace;white-space:pre-wrap">{ansi_to_html(text)}</pre>
</div></body></html>"""


def demo_chunks(text):
    """Split the demo log into one chunk per STEP banner."""
    lines = text.splitlines()
    starts = [i - 1 for i, l in enumerate(lines) if "#  STEP" in l]
    for n, s in enumerate(starts):
        e = starts[n + 1] if n + 1 < len(starts) else len(lines)
        yield n + 1, "\n".join(lines[s:e]).strip("\n")


def k8s_demo_chunks(text):
    """Split the Kubernetes demo log into one chunk per '==> [n/6]' banner."""
    lines = text.splitlines()
    starts = [i for i, l in enumerate(lines) if re.search(r"==> \[\d/6\]", l)]
    for n, s in enumerate(starts):
        e = starts[n + 1] if n + 1 < len(starts) else len(lines)
        yield n + 1, "\n".join(lines[s:e]).strip("\n")


# evidence log -> (image name, command shown in the title bar)
EXTRA_LOGS = [
    ("09-kubernetes-setup", "term-09-kubernetes-setup", "root@wsl: bash scripts/09-kubernetes-setup.sh"),
    ("11-cicd-pipeline-blocked", "term-11-pipeline-blocked", "root@wsl: bash scripts/11-cicd-pipeline.sh 1.2.0 --unsafe"),
    ("11-cicd-pipeline-deployed", "term-11-pipeline-deployed", "root@wsl: bash scripts/11-cicd-pipeline.sh 1.2.0"),
]


def shoot_terminals(browser):
    page = browser.new_page(viewport={"width": 1230, "height": 400})
    jobs = []
    for name in ("00-prereqs", "06-health-check", "04-configure-rerun"):
        f = EVIDENCE / f"{name}.log"
        if f.exists():
            jobs.append((f"term-{name}", f"root@wsl: bash scripts/{name.split('-rerun')[0]}.sh", f.read_text(encoding="utf-8")))
    demo = EVIDENCE / "05-demo-run.log"
    if demo.exists():
        for n, chunk in demo_chunks(demo.read_text(encoding="utf-8")):
            jobs.append((f"term-05-demo-step{n:02d}", "root@wsl: bash scripts/05-demo.sh", chunk))
    for log_name, fname, title in EXTRA_LOGS:
        f = EVIDENCE / f"{log_name}.log"
        if f.exists():
            jobs.append((fname, title, f.read_text(encoding="utf-8")))
    k8s = EVIDENCE / "10-kubernetes-demo.log"
    if k8s.exists():
        for n, chunk in k8s_demo_chunks(k8s.read_text(encoding="utf-8")):
            jobs.append((f"term-10-k8s-demo-step{n:02d}", "root@wsl: bash scripts/10-kubernetes-demo.sh", chunk))
    for fname, title, text in jobs:
        page.set_content(terminal_page(title, text))
        page.locator(".term").screenshot(path=str(SHOTS / f"{fname}.png"))
        print("  saved", fname)
    page.close()


def render_diagrams(browser):
    """Render the HTML diagrams in docs/diagrams to PNG images."""
    page = browser.new_page(viewport={"width": 1400, "height": 600}, device_scale_factor=1.5)
    for src in sorted((ROOT / "docs" / "diagrams").glob("*.html")):
        page.goto(src.as_uri(), wait_until="load")
        page.locator(".canvas").screenshot(path=str(src.with_suffix(".png")))
        print("  rendered", src.with_suffix(".png").name)
    page.close()


def k8s_pages(pw):
    """Harbor pages that show the CI/CD builds and the Kubernetes pulls:
    (file name, page, text typed into the page's log filter or None)."""
    pid = {p["name"]: p["project_id"] for p in api("/projects?page_size=50", pw)}
    app = f"/harbor/projects/{pid['cloudlab-apps']}"
    return [
        ("24-ci-builds-in-harbor", f"{app}/repositories/cloudlab-webapp/artifacts-tab", None),
        ("25-robot-accounts-ci-k8s", f"{app}/robot-account", None),
        # the log is busy with the scanner's own entries: show only the Kubernetes robot
        ("26-project-logs-k8s-pulls", f"{app}/logs", "k8s-puller"),
    ]


def latest_github_run():
    """URL of a GitHub Actions run: GITHUB_RUN_URL if set, else the newest run
    (public API), else the repository's Actions page."""
    if os.environ.get("GITHUB_RUN_URL"):
        return os.environ["GITHUB_RUN_URL"]
    repo = "saadmirza-x/CloudLab-Harbor-Registry"
    try:
        req = urllib.request.Request(f"https://api.github.com/repos/{repo}/actions/runs?per_page=1",
                                     headers={"User-Agent": "cloudlab-screenshots"})
        with urllib.request.urlopen(req, timeout=20) as resp:
            runs = json.load(resp)["workflow_runs"]
        if runs:
            return runs[0]["html_url"]
    except OSError:
        pass   # e.g. API rate limit
    return f"https://github.com/{repo}/actions"


def login(ctx, pw, shot_login=True):
    page = ctx.new_page()
    page.goto(f"{HARBOR}/account/sign-in", wait_until="networkidle")
    time.sleep(1.5)
    if shot_login:
        page.screenshot(path=str(SHOTS / "01-login.png"))
    page.fill("#login_username", "admin")
    page.fill("#login_password", pw)
    page.click("#log_in")
    page.wait_for_url("**/harbor/**", timeout=30000)
    print("  logged in to Harbor")
    page.goto(HARBOR + "/harbor/projects", wait_until="networkidle")
    time.sleep(2)
    banner_close = page.locator(".alert-app-level button.close, .alert-app-level .alert-close").first
    if banner_close.count():
        banner_close.click()       # dismiss the "default scanner installed" notice
        time.sleep(0.5)
    return page


def shoot_k8s(browser, pw):
    """Part 2 - run after 09/10/11: Kubernetes, CI/CD and GitHub Actions figures."""
    ctx = browser.new_context(viewport=VIEWPORT, ignore_https_errors=True, color_scheme="light")
    ctx.add_init_script("try { localStorage.setItem('styleModeLocal', 'LIGHT'); } catch (e) {}")
    page = login(ctx, pw, shot_login=False)
    for name, path, log_filter in k8s_pages(pw):
        page.goto(HARBOR + path, wait_until="networkidle")
        time.sleep(2.5)
        if log_filter:
            page.click("hbr-filter .search-btn")          # opens the hidden filter box
            box = page.get_by_placeholder("Filter Logs")
            box.fill(log_filter)
            box.press("Enter")
            page.wait_for_load_state("networkidle")
            time.sleep(2)
        page.screenshot(path=str(SHOTS / f"{name}.png"))
        print("  saved", name)
    page.goto(K8S_APP, wait_until="networkidle")
    time.sleep(1)
    page.screenshot(path=str(SHOTS / "27-k8s-app-running.png"))
    print("  saved 27-k8s-app-running")
    run_url = latest_github_run()
    if run_url:
        gh = browser.new_page(viewport={"width": 1440, "height": 1000})
        gh.goto(run_url, wait_until="networkidle")
        time.sleep(2)
        gh.screenshot(path=str(SHOTS / "28-github-actions-run.png"))
        print("  saved 28-github-actions-run", run_url)
        gh.close()
    ctx.close()


# ---------------------------------------------------------------- main
def main():
    SHOTS.mkdir(parents=True, exist_ok=True)
    if "--diagrams-only" in sys.argv:
        with sync_playwright() as p:
            browser = p.chromium.launch(channel="msedge", headless=True)
            render_diagrams(browser)
            browser.close()
        return
    pw = admin_password()
    if "--k8s-only" in sys.argv:
        with sync_playwright() as p:
            browser = p.chromium.launch(channel="msedge", headless=True)
            shoot_k8s(browser, pw)
            shoot_terminals(browser)
            render_diagrams(browser)
            browser.close()
        return
    pages = harbor_pages(pw)
    with sync_playwright() as p:
        browser = p.chromium.launch(channel="msedge", headless=True)
        ctx = browser.new_context(viewport=VIEWPORT, ignore_https_errors=True, color_scheme="light")
        # Harbor remembers its theme in localStorage; light reads better in print
        ctx.add_init_script("try { localStorage.setItem('styleModeLocal', 'LIGHT'); } catch (e) {}")
        page = login(ctx, pw)

        for name, path in pages:
            page.goto(HARBOR + path, wait_until="networkidle")
            time.sleep(2.5)
            if "/artifacts/" in path:   # artifact page: scroll to the vulnerability table
                additions = page.get_by_text("Additions", exact=True).first
                if additions.count():
                    additions.evaluate("e => e.scrollIntoView({block: 'start'})")
                    time.sleep(2)
            page.screenshot(path=str(SHOTS / f"{name}.png"))
            print("  saved", name)

        page.goto(APP, wait_until="networkidle")
        time.sleep(1)
        page.screenshot(path=str(SHOTS / "23-demo-app-running.png"))
        print("  saved 23-demo-app-running")

        shoot_terminals(browser)
        render_diagrams(browser)
        browser.close()


if __name__ == "__main__":
    main()

# CloudLab Harbor — a secure private container registry

**Course:** CE408L Cloud Computing Lab — semester project
**Software:** [Harbor](https://github.com/goharbor/harbor) v2.15.5 (CNCF graduated project, Apache 2.0)
**Repository:** https://github.com/saadmirza-x/CloudLab-Harbor-Registry

### Project documents

| Document | File |
|----------|------|
| Detailed project report | [`docs/Harbor_Project_Report.pdf`](docs/Harbor_Project_Report.pdf) (Word: [`.docx`](docs/Harbor_Project_Report.docx)) |
| The project explained in plain words (5 pages) | [`docs/Harbor_Project_Explained_Simply.pdf`](docs/Harbor_Project_Explained_Simply.pdf) (Word: [`.docx`](docs/Harbor_Project_Explained_Simply.docx)) |
| Video recording plan (5–8 min) | [`docs/VIDEO_SCRIPT.md`](docs/VIDEO_SCRIPT.md) |
| Evidence (full terminal logs) | [`docs/evidence/`](docs/evidence/) |

This project installs and configures **Harbor**, an open-source, cloud-native
registry that stores container images, and uses it to run a complete **secure
software-delivery workflow**: build an app image → push it → scan it for
vulnerabilities automatically → enforce access rules and security policies →
pull it back and run it.

Everything is automated with shell scripts that call Harbor's REST API, so the
whole setup can be rebuilt from scratch with a handful of commands.

![Architecture](docs/diagrams/architecture.png)

---

## What the project demonstrates

| # | Feature | How it is shown |
|---|---------|-----------------|
| 1 | **HTTPS everywhere** | Private certificate authority signs Harbor's TLS certificate; HTTP redirects to HTTPS |
| 2 | **Role-based access control** (least privilege) | `cloud-developer` (Developer) can push; `cloud-viewer` (Guest) can only pull — a push attempt is denied |
| 3 | **Robot account for CI/CD** | `robot$cloudlab-apps+ci-pipeline` pushes v1.1.0; scoped to one project, expires in 30 days |
| 4 | **Automatic vulnerability scanning** (Trivy) | Every push is scanned; v1.0.0 → 8 issues, hardened v1.1.0 → 0 |
| 5 | **SBOM generation** | A software bill of materials is generated automatically for every pushed image |
| 6 | **Deployment security gate** | Pulling `nginx:1.16.1-alpine` (2 Critical CVEs) is blocked with HTTP 412 |
| 7 | **Tag immutability** | Release tags `v*` cannot be overwritten |
| 8 | **Quota & retention** | 5 GB project quota; keep the 5 most recent artifacts; weekly garbage collection |
| 9 | **Proxy cache** | `dockerhub-cache` project pulls Docker Hub images through Harbor and caches them |
| 10 | **Replication** | Rule copies `traefik/whoami:v1.12.0` from Docker Hub into `cloudlab-mirror` |
| 11 | **Audit logging** | Every push, pull and delete is recorded with user and time |
| 12 | **Infrastructure/configuration as code** | All configuration is done through the REST API by `scripts/04-configure-harbor.sh` (safe to re-run) |

![Workflow](docs/diagrams/workflow.png)

---

## Repository layout

```
CloudLab_Harbor_Project/
├── scripts/
│   ├── lib/common.sh             shared settings: version, names, ports, folders, helpers
│   ├── 00-check-prereqs.sh       tools, hardware, and port/name conflict checks
│   ├── 01-download-installer.ps1 (Windows) download the official installer + checksum file
│   ├── 01-download-installer.sh  verify MD5 checksum and unpack the installer
│   ├── 02-generate-certs.sh      private CA + HTTPS certificate for Harbor
│   ├── 03-install-harbor.sh      harbor.yml → prepare → unique names/ports → docker compose up
│   ├── 04-configure-harbor.sh    users, projects, roles, robot, policies, replication (REST API)
│   ├── 05-demo.sh                11-step end-to-end demonstration
│   ├── 06-health-check.sh        component health, TLS, API checks
│   ├── 07-reset-demo.sh          remove demo images so the demo can be re-run (cache kept)
│   └── 08-manage.sh              status | stop | start | logs | uninstall
├── sample-app/                   tiny Python web app + Dockerfile (pushed through Harbor)
├── tools/capture_screenshots.py  Playwright script that captures the report screenshots
└── docs/
    ├── diagrams/                 architecture + workflow diagrams (HTML source + PNG)
    ├── screenshots/              Harbor UI and terminal screenshots
    ├── evidence/                 full logs of the final demo and health-check runs
    ├── Harbor_Project_Report.docx / .pdf        detailed project report
    ├── Harbor_Project_Explained_Simply.docx / .pdf  plain-language explanation
    └── VIDEO_SCRIPT.md           5–8 minute recording plan
```

---

## Requirements

* Linux shell with root access — tested on **WSL 2 Ubuntu 24.04** with **Docker Desktop**
  (Docker Engine 29.x, Compose plugin). A normal Linux VM or cloud server works the same way.
* `curl`, `jq`, `openssl`, `tar` (checked by `00-check-prereqs.sh`)
* Harbor's minimum hardware: 2 CPU, 4 GB RAM, 40 GB disk
* Free host ports **9443**, **9080**, **1524**, **9090**

## Quick start

From a root shell in the repository folder (on Windows: `wsl -d Ubuntu -u root`, then
`cd` to the project folder under `/mnt/c/...`):

```bash
bash scripts/00-check-prereqs.sh
bash scripts/01-download-installer.sh   # if the shell has no internet, first run
                                        # scripts/01-download-installer.ps1 in Windows PowerShell
bash scripts/02-generate-certs.sh
bash scripts/03-install-harbor.sh       # ~2-5 minutes on first run (image download)
bash scripts/04-configure-harbor.sh
bash scripts/05-demo.sh                 # DEMO_PAUSE=1 bash scripts/05-demo.sh to pause between steps
bash scripts/06-health-check.sh
```

Then open **https://localhost:9443** (the browser warns about the private certificate —
continue to localhost) and log in as `admin`. The generated passwords are written to
`CREDENTIALS.local.txt` in the project folder (git-ignored, never committed). The demo app
runs at **http://localhost:9090**.

Day-to-day: `bash scripts/08-manage.sh status|stop|start|logs|uninstall`.

---

## Designed to coexist with other installations

Harbor's stock installer uses fixed container names (`nginx`, `redis`, `harbor-core`, …),
the folder `/data`, log port `1514` and ports 80/443. To make sure this project can run
next to any other Harbor or Docker setup **without touching it**, it uses:

| Item | This project | Harbor default |
|------|--------------|----------------|
| Compose project / network | `cloudlab-harbor` / `cloudlab-harbor_harbor` | `harbor` / `harbor_harbor` |
| Container names | `cloudlab-*` | `nginx`, `harbor-core`, … |
| Ports | 9443 (HTTPS), 9080 (HTTP), 1524 (log) | 443, 80, 1514 |
| Data / logs / certs | `/opt/cloudlab-harbor/{data,logs,certs}` | `/data`, `/var/log/harbor` |
| Docker client logins | `/opt/cloudlab-harbor/docker-client` | `~/.docker` |

`03-install-harbor.sh` calls Harbor's official `prepare` container directly instead of
the stock `prepare` script, because that script moves `/data/secretkey` if it exists — a
shared path that could belong to another installation.

---

## Results of the final run

| Image | Vulnerabilities | Worst | Policy result |
|-------|-----------------|-------|---------------|
| `cloudlab-apps/cloudlab-webapp:v1.0.0` | 8 (5 High, 2 Medium, 1 Low) — all in pip's bundled packages | High | pull allowed |
| `cloudlab-apps/cloudlab-webapp:v1.1.0` (hardened) | **0** | None | pull allowed, app runs |
| `cloudlab-apps/legacy-nginx:1.16.1` | 31 (2 Critical, 14 High, 13 Medium, 2 Low) | Critical | **pull blocked (HTTP 412)** |

Full logs: [`docs/evidence/05-demo-run.log`](docs/evidence/05-demo-run.log).

## Troubleshooting notes (found while building this project)

* **WSL shell has no internet but Docker does** — download the installer from Windows
  (`01-download-installer.ps1`); image pulls go through Docker Desktop and work normally.
* **BuildKit cannot reach Docker Hub on this network** — `05-demo.sh` pre-pulls the base
  image with `docker pull`, then builds from the local copy.
* **Replication from Docker Hub's `library` namespace fails** — Docker Hub only shows the
  first page of a namespace listing to anonymous clients, so the rule uses the small
  `traefik` namespace instead.
* **Harbor rejects user comments longer than 30 characters** (HTTP 400).
* **SBOM missing for images built with BuildKit attestations** — build with
  `--provenance=false` so the pushed artifact is a plain image.
* **Proxy-cache image showed as `<untagged>` after a reset** — for a multi-platform image
  (e.g. `alpine:3.20`) Harbor stores the tagged image list in the background, waiting up to
  20 × 20 s for its parts, and remembers that list in Redis for 7 days; while it is
  remembered, pulls are served from it and the tag is not stored again (Harbor source:
  `src/controller/proxy/controller.go`, `manifestcache.go`). `07-reset-demo.sh` therefore
  keeps the cache; `RESET_CACHE=1` empties it **and** clears those Redis entries.
* **Run `07-reset-demo.sh` before re-running the demo** — for example, Harbor already blocks
  the stored legacy image, so even the push's existence check for it gets HTTP 412.

## Credits

Harbor is developed by the Harbor community under the Cloud Native Computing Foundation and
licensed under Apache 2.0. This repository contains only deployment scripts, configuration,
a sample application and documentation; Harbor itself is downloaded from its official
GitHub release and Docker Hub images.

# CloudLab Harbor — a secure private container registry

[![CI](https://github.com/saadmirza-x/CloudLab-Harbor-Registry/actions/workflows/ci.yml/badge.svg)](https://github.com/saadmirza-x/CloudLab-Harbor-Registry/actions/workflows/ci.yml)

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

On top of the registry, the app runs on **Kubernetes** (Docker Desktop's cluster),
which pulls it from Harbor, and a **CI/CD pipeline** tests, builds, pushes, scans
and deploys every new version — stopping any build with Critical or High
vulnerabilities. The same pipeline also runs on **GitHub Actions** on every push.

Everything is automated with shell scripts that call Harbor's REST API, so the
whole setup can be rebuilt from scratch with a handful of commands.

![Architecture](docs/diagrams/architecture.png)

---

## What the project demonstrates

| # | Feature | How it is shown |
|---|---------|-----------------|
| 1 | **HTTPS everywhere** | Private certificate authority signs Harbor's TLS certificate; HTTP redirects to HTTPS |
| 2 | **Role-based access control** (least privilege) | `cloud-developer` (Developer) can push; `cloud-viewer` (Guest) can only pull — a push attempt is denied |
| 3 | **Robot accounts** | `robot$cloudlab-apps+ci-pipeline` pushes images; `robot$cloudlab-apps+k8s-puller` can only pull (used by Kubernetes); both scoped to one project, expire in 30 days |
| 4 | **Automatic vulnerability scanning** (Trivy) | Every push is scanned; v1.0.0 → 8 issues, hardened v1.1.0 → 0 |
| 5 | **SBOM generation** | A software bill of materials is generated automatically for every pushed image |
| 6 | **Deployment security gate** | Pulling `nginx:1.16.1-alpine` (2 Critical CVEs) is blocked with HTTP 412 |
| 7 | **Tag immutability** | Release tags `v*` cannot be overwritten |
| 8 | **Quota & retention** | 5 GB project quota; keep the 5 most recent artifacts; weekly garbage collection |
| 9 | **Proxy cache** | `dockerhub-cache` project pulls Docker Hub images through Harbor and caches them |
| 10 | **Replication** | Rule copies `traefik/whoami:v1.12.0` from Docker Hub into `cloudlab-mirror` |
| 11 | **Audit logging** | Every push, pull and delete is recorded with user and time |
| 12 | **Infrastructure/configuration as code** | All configuration is done through the REST API by `scripts/04-configure-harbor.sh` (safe to re-run) |
| 13 | **Kubernetes deployment from Harbor** | 3 replicas pulled over verified HTTPS with a pull-only robot; LoadBalancer Service on http://localhost:9091 |
| 14 | **Self-healing, scaling, rollback** | A deleted pod is replaced; 3 → 5 → 3 replicas; rolling update to v1.0.0 and rollback, without downtime |
| 15 | **Harbor's policy inside Kubernetes** | A pod with `legacy-nginx:1.16.1` (Critical) cannot start: `ErrImagePull`, HTTP 412 |
| 16 | **CI/CD pipeline with a security gate** | test → build → push → scan gate → deploy by digest → verify; the unhardened build is stopped, the hardened one goes live |
| 17 | **GitHub Actions** | Unit tests, ShellCheck, build, Trivy gate and a deploy to a temporary kind cluster on every push |

![Workflow](docs/diagrams/workflow.png)

![CI/CD and Kubernetes](docs/diagrams/cicd-kubernetes.png)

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
│   ├── 07-reset-demo.sh          remove demo images + the app's Kubernetes deployment (cache kept)
│   ├── 08-manage.sh              status | stop | start | logs | uninstall
│   ├── 09-kubernetes-setup.sh    cluster trusts Harbor's CA, pull-only robot, deploy k8s/
│   ├── 10-kubernetes-demo.sh     load balancing, self-healing, scaling, rollback, 412 in Kubernetes
│   └── 11-cicd-pipeline.sh       test, build, push, security gate, deploy, verify
├── k8s/                          namespace, deployment, service, PodDisruptionBudget, CI RBAC
├── .github/workflows/ci.yml      the pipeline on GitHub Actions
├── sample-app/                   tiny Python web app, its unit tests and Dockerfile
├── tools/capture_screenshots.py  Playwright script that captures the report screenshots
└── docs/
    ├── diagrams/                 architecture, workflow and CI/CD diagrams (HTML source + PNG)
    ├── screenshots/              Harbor UI, Kubernetes, GitHub Actions and terminal screenshots
    ├── evidence/                 full logs of the final demo, Kubernetes and pipeline runs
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
* Free host ports **9443**, **9080**, **1524**, **9090**, **9091**
* For scripts 09–11: Kubernetes enabled in Docker Desktop (*Settings → Kubernetes*) and `kubectl`.
  The scripts use only the `docker-desktop` context, through their own kubeconfig file.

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

Kubernetes and CI/CD (after the steps above):

```bash
bash scripts/09-kubernetes-setup.sh                 # app on Kubernetes: http://localhost:9091
bash scripts/10-kubernetes-demo.sh                  # load balancing, self-healing, scaling, rollback, 412
bash scripts/11-cicd-pipeline.sh 1.2.0 --unsafe     # unhardened build: stopped by the security gate
bash scripts/11-cicd-pipeline.sh 1.2.0              # hardened build: deployed to all 3 pods
```

Day-to-day: `bash scripts/08-manage.sh status|stop|start|logs|uninstall`.
After restarting the PC or Docker Desktop, run `bash scripts/08-manage.sh start` first
(see the first troubleshooting note).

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
| Kubernetes | context `docker-desktop` only, own kubeconfig in `/opt/cloudlab-harbor/kube`, namespace `cloudlab` | — |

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

| Kubernetes / CI/CD run | Result |
|------------------------|--------|
| `10-kubernetes-demo.sh` | 12 requests answered by all 3 pods; deleted pod replaced; 3 → 5 → 3 replicas; v1.1.0 → v1.0.0 → v1.1.0; `legacy-nginx` pod: `ErrImagePull`, HTTP 412 |
| `11-cicd-pipeline.sh 1.2.0 --unsafe` | **Stopped** at the security gate: 8 vulnerabilities (5 High); Kubernetes kept running 1.1.0 (7 s) |
| `11-cicd-pipeline.sh 1.2.0` | **Deployed**: 0 vulnerabilities; 3 pods replaced one at a time; live app reports 1.2.0 (27 s) |
| GitHub Actions | Both jobs pass: tests + ShellCheck, then build, Trivy gate, deploy to a kind cluster, verify |

Logs: [`docs/evidence/`](docs/evidence/) (`09-…`, `10-…`, `11-…`).

## Troubleshooting notes (found while building this project)

* **After a restart only `cloudlab-harbor-log` is running; the rest show `Exited (128)`** —
  Docker starts all containers at once, and the nine that send their logs to
  `cloudlab-harbor-log` (syslog, port 1524) fail with *failed to initialize logging driver*
  if it is not listening yet. Docker does not retry them. `08-manage.sh start` starts them
  again, then recreates any app pods on Kubernetes that could not download their image while
  Harbor was down (Kubernetes would otherwise wait up to 5 minutes before trying again).
* **The first scan after Harbor has been idle for about a day takes minutes** — Trivy first
  downloads its updated vulnerability database (4.5 minutes once on this network). The demo and
  pipeline scripts wait up to 10 minutes and say so; a practice run before a presentation avoids it.
* **CI stopped a build that had passed before** — new High vulnerabilities (busybox, sqlite-libs)
  were published after the `python:3.13-alpine` base image was built. The Dockerfile now runs
  `apk upgrade` first, which installs the fixes; scans are back to 0 (hardened) and 8 (unhardened).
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
  The reset also removes the app from Kubernetes; run `09-kubernetes-setup.sh` to deploy it again.
* **Kubernetes cannot pull from `localhost:9443`** — inside the cluster `localhost` is the
  node itself. The cluster uses `host.docker.internal:9443`; `02-generate-certs.sh` puts that
  name in Harbor's certificate, and `09-kubernetes-setup.sh` installs the CA in containerd
  (`/etc/containerd/certs.d/host.docker.internal:9443/`), so TLS stays fully verified.
* **Pipeline cannot read scan details (HTTP 403)** — the CI robot needs the
  `artifact-addition: read` permission; `04-configure-harbor.sh` sets it (re-run it on older setups).

## Credits

Harbor is developed by the Harbor community under the Cloud Native Computing Foundation and
licensed under Apache 2.0. This repository contains only deployment scripts, configuration,
a sample application and documentation; Harbor itself is downloaded from its official
GitHub release and Docker Hub images.

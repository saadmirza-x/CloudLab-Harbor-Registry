# Video Recording Script — Harbor Project (target length: about 7.5 minutes)

This is a shot-by-shot plan for the 5–8 minute video of the running project.
Each section lists **what to show**, the **exact command or click**, and **what to say**
(the narration is a suggestion — say it in your own words).

---

## 1. Before you press record (not part of the video)

1. Start **Docker Desktop** and wait until it says *Engine running*. In *Settings → Kubernetes*,
   Kubernetes must be enabled and shown as running.
2. Open **Windows Terminal / PowerShell** and enter the Linux shell as root:

   ```powershell
   wsl -d Ubuntu -u root
   ```

3. Go to the project folder (adjust the path to where the folder is on your PC):

   ```bash
   cd /mnt/c/Users/<your-windows-user>/Documents/.../CloudLab_Harbor_Project
   ```

4. Make sure Harbor is running and healthy, do one practice run of the demo, then clear the demo
   data so the recorded demo starts clean (the reset also removes the app from Kubernetes; it comes
   back in shot 4):

   ```bash
   bash scripts/08-manage.sh start
   bash scripts/06-health-check.sh
   bash scripts/05-demo.sh
   bash scripts/07-reset-demo.sh
   ```

   The practice run matters: if Harbor has not scanned anything for about a day, its first scan
   downloads Trivy's updated vulnerability database, which can take a few minutes. After the practice
   run, scans in the video take seconds.

5. Open the browser at **https://localhost:9443**. The certificate warning is expected (we made our own
   certificate authority): click **Advanced → Continue to localhost**. Sign in once as `admin`
   (password in `CREDENTIALS.local.txt`) so the login is remembered, then sign out again.
6. In other browser tabs, open the repository's **Actions** page
   (https://github.com/saadmirza-x/CloudLab-Harbor-Registry/actions) and
   `docs/diagrams/cicd-kubernetes.png`. Open `docs/diagrams/architecture.png` in an image viewer.
7. Make the terminal font large (Ctrl + mouse wheel) and close notifications / other windows.
8. Recorder: **Snipping Tool → Record** (Win + Shift + R, choose the whole screen, turn the microphone on)
   or **OBS Studio** (Display Capture + Mic). Do a 10-second test recording and check the sound.

> Measured run times: Harbor demo about 60–90 s without pauses (with `DEMO_PAUSE=1` it waits for
> **Enter** before every step), reset about 2 s, Kubernetes setup 10–25 s, Kubernetes demo about 60 s,
> pipeline about 7 s (stopped run) and 27 s (deployed run).

---

## 2. Shot list

| # | Time | Show | Do |
|---|------|------|----|
| 1 | 0:00 – 0:30 | Report title page or the GitHub repository page | Introduce the project |
| 2 | 0:30 – 1:05 | `architecture.png` | Explain the 10 containers |
| 3 | 1:05 – 3:35 | Terminal | `DEMO_PAUSE=1 bash scripts/05-demo.sh` (11 steps) |
| 4 | 3:35 – 5:05 | Terminal | `bash scripts/09-kubernetes-setup.sh`, then `bash scripts/10-kubernetes-demo.sh` |
| 5 | 5:05 – 6:10 | Terminal, browser | `bash scripts/11-cicd-pipeline.sh` twice, http://localhost:9091, GitHub Actions |
| 6 | 6:10 – 7:15 | Browser — Harbor UI | Tour of the results |
| 7 | 7:15 – 7:40 | Report / repository | Conclusion |

---

## 3. Narration, shot by shot

### Shot 1 — Introduction (0:00 – 0:30)
**Show:** the report's title page (or the GitHub repository).

> "Assalam-o-Alaikum / Hello. This is my CE408L Cloud Computing Lab project: the Harbor Project.
> Harbor is an open-source container registry from the Cloud Native Computing Foundation — the place
> where container images are stored and downloaded from. I installed Harbor 2.15.5, configured it as
> code, built a secure image-delivery workflow, and then ran the app on Kubernetes with a CI/CD
> pipeline. Everything you will see is running live on my laptop."

### Shot 2 — Architecture (0:30 – 1:05)
**Show:** `docs/diagrams/architecture.png`.

> "Harbor is ten containers on a private Docker network. Only the Nginx proxy is reachable, on HTTPS
> port 9443 with a certificate from our own certificate authority. Harbor-core checks logins, roles and
> policies, the registry stores the images, PostgreSQL and Redis hold the data and the job queue, and
> Trivy scans every image. All names, ports and folders are our own, so nothing else is touched."

### Shot 3 — The Harbor demo (1:05 – 3:35)
**Do:**

```bash
DEMO_PAUSE=1 bash scripts/05-demo.sh
```

Press **Enter** at each step after saying the line:

| Step | Say (about 13 seconds each) |
|------|------------------------------|
| 1 Build | "First I build two versions of a small Python web app: v1.0.0, and a hardened v1.1.0." |
| 2 Developer push | "The developer pushes v1.0.0. Harbor scans it automatically — 8 vulnerabilities, 5 High — and generates an SBOM, the list of every package inside." |
| 3 Robot push | "The CI robot account pushes v1.1.0, which removes pip, a tool the app never uses: zero vulnerabilities. The robot can only touch this project and expires in 30 days." |
| 4 RBAC | "The viewer is a Guest: it can pull, but its push is denied. This is least privilege, like IAM in Lab 3." |
| 5 Immutability | "Overwriting the released tag v1.0.0 is rejected, because `v*` tags are immutable." |
| 6 Security gate | "An old nginx image from 2020 has 31 vulnerabilities, 2 of them Critical. Our policy blocks it: the pull fails with error 412." |
| 7 Run the app | "The clean v1.1.0 is pulled back from Harbor and runs on port 9090." |
| 8 Proxy cache | "This pull goes through Harbor's proxy cache: Harbor fetches alpine from Docker Hub once and keeps a copy." |
| 9 Replication | "A replication rule copies traefik/whoami from Docker Hub into our mirror project." |
| 10 Audit log | "Every push, pull and delete is in the audit log with the user and the time." |
| 11 Summary | "And this is everything stored in Harbor, each image with its scan result." |

### Shot 4 — Kubernetes (3:35 – 5:05)
**Do:**

```bash
bash scripts/09-kubernetes-setup.sh
```

> "Now the cloud-native part. Docker Desktop has a Kubernetes cluster. This script makes the cluster
> trust our certificate authority, gives it a robot account that can only pull, and deploys the app:
> three pods download the image from Harbor and start."

**Do:**

```bash
bash scripts/10-kubernetes-demo.sh
```

Say one line as each step appears:

| Step | Say |
|------|-----|
| 1 What is running | "Three pods, all running the same image digest from Harbor." |
| 2 Load balancing | "Twelve requests, answered by all three pods." |
| 3 Self-healing | "I delete a pod — Kubernetes starts a replacement at once, and the app keeps answering." |
| 4 Scaling | "One command scales to five pods, another back to three." |
| 5 Rolling update | "An update to v1.0.0 replaces pods one at a time, and one command rolls it back — no downtime." |
| 6 Policy in Kubernetes | "And Kubernetes cannot run the Critical nginx image either: Harbor answers 412, so the pod never starts." |

### Shot 5 — CI/CD pipeline (5:05 – 6:10)
**Show:** `cicd-kubernetes.png` for a few seconds, then the terminal.

> "Releasing by hand is slow and risky, so the pipeline does it: test, build, push to Harbor, wait for the
> scan, deploy to Kubernetes, and check the live app."

**Do:**

```bash
bash scripts/11-cicd-pipeline.sh 1.2.0 --unsafe
```

> "This build skips the hardening. The security gate finds 5 High vulnerabilities and stops the pipeline
> — Kubernetes keeps running the old version."

**Do:**

```bash
bash scripts/11-cicd-pipeline.sh 1.2.0
```

> "The hardened build has zero vulnerabilities, so it is deployed by digest: three pods replaced one at a
> time, and the live app now reports 1.2.0."

**Show:** http://localhost:9091 (version 1.2.0), then the GitHub **Actions** tab.

> "The same pipeline also runs on GitHub's cloud servers on every push — tests, build, scan and a deploy
> to a temporary Kubernetes cluster — and it passes."

### Shot 6 — Harbor web interface (6:10 – 7:15)
**Do:** in the browser at https://localhost:9443, sign in as `admin` and click through:

1. **Projects** — "Three projects: cloudlab-apps, the dockerhub-cache proxy cache, and cloudlab-mirror."
2. **cloudlab-apps → cloudlab-webapp** — "v1.0.0 has 8 fixable vulnerabilities, v1.1.0 none, and here are the two pipeline builds: the blocked one with 8, the deployed one with none."
3. Click **v1.0.0** → *Vulnerabilities* — "Each CVE with the package and the version that fixes it."
4. Back → **legacy-nginx** — "The Critical findings that triggered the block."
5. **Robot Accounts** tab — "The CI robot with five permissions and the Kubernetes robot that can only pull, both expiring."
6. **Policy** tab — "Retention keeps the last five artifacts; immutability protects `v*` tags."
7. **Logs** tab — click the magnifier, type `k8s-puller`, press Enter — "Every pull by the Kubernetes robot is recorded."

### Shot 7 — Conclusion (7:15 – 7:40)
**Show:** the report or the GitHub repository.

> "To conclude: Harbor gave us a private registry with HTTPS, role-based access, robot accounts, automatic
> scanning, a security gate, immutable releases, a proxy cache, replication and an audit trail. On top of
> it, the app runs on Kubernetes — self-healing and scalable — and a CI/CD pipeline delivers only images
> that pass the gate. Everything is code in the Git repository, and the report shows how it moves to
> AWS. Thank you."

---

## 4. If something goes wrong while recording

| Problem | Fix |
|---------|-----|
| Step 2 says the tag is immutable / already exists | You skipped the reset — stop (Ctrl+C), run `bash scripts/07-reset-demo.sh`, start the demo again |
| `connection refused` on port 9443 | Docker Desktop is not running or Harbor is stopped — `bash scripts/08-manage.sh start` |
| Only `cloudlab-harbor-log` runs after restarting the PC | Normal after a restart — `bash scripts/08-manage.sh start` starts the rest and the Kubernetes app |
| "still scanning" for minutes | Trivy is downloading its updated database — wait (the script waits up to 10 minutes); the practice run avoids this |
| Browser shows "Your connection isn't private" | Expected with our own CA — *Advanced → Continue to localhost* |
| Proxy-cache or replication step is slow | It downloads from Docker Hub; wait — the script polls until it finishes |
| Port 9090 already in use | `docker rm -f cloudlab-demo-webapp` and run step 7 again (or re-run the demo) |
| `09-kubernetes-setup.sh` cannot reach Kubernetes | Enable Kubernetes in Docker Desktop (*Settings → Kubernetes*) and wait until it shows running |
| http://localhost:9091 does not answer | The reset removed the app from Kubernetes — run `bash scripts/09-kubernetes-setup.sh` |

After recording, trim the start and end in **Clipchamp** (built into Windows) and export as **1080p MP4**.

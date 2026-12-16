# Video Recording Script — CloudLab Harbor (target length: about 7 minutes)

This is a shot-by-shot plan for the 5–8 minute video of the running project.
Each section lists **what to show**, the **exact command or click**, and **what to say**
(the narration is a suggestion — say it in your own words).

---

## 1. Before you press record (not part of the video)

1. Start **Docker Desktop** and wait until it says *Engine running*.
2. Open **Windows Terminal / PowerShell** and enter the Linux shell as root:

   ```powershell
   wsl -d Ubuntu -u root
   ```

3. Go to the project folder (adjust the path to where the folder is on your PC):

   ```bash
   cd /mnt/c/Users/<your-windows-user>/Documents/.../CloudLab_Harbor_Project
   ```

4. Make sure Harbor is running and healthy, then clear the old demo data so the demo starts clean:

   ```bash
   bash scripts/08-manage.sh start
   bash scripts/07-reset-demo.sh
   ```

5. Open the browser at **https://localhost:9443**. The certificate warning is expected (we made our own
   certificate authority): click **Advanced → Continue to localhost**. Sign in once as `admin`
   (password in `CREDENTIALS.local.txt`) so the login is remembered, then sign out again.
6. Open `docs/diagrams/architecture.png` in an image viewer so it is ready to show.
7. Make the terminal font large (Ctrl + mouse wheel) and close notifications / other windows.
8. Recorder: **Snipping Tool → Record** (Win + Shift + R, choose the whole screen, turn the microphone on)
   or **OBS Studio** (Display Capture + Mic). Do a 10-second test recording and check the sound.

> Tip: with `DEMO_PAUSE=1` the demo waits for **Enter** before every step, so you can talk as long as you
> need. Without pauses a full run takes about **1.5 minutes** (measured: 85 s), and the reset about 2 s.

---

## 2. Shot list

| # | Time | Show | Do |
|---|------|------|----|
| 1 | 0:00 – 0:35 | Report title page or the GitHub repository page | Introduce the project |
| 2 | 0:35 – 1:20 | `architecture.png` | Explain the 10 containers |
| 3 | 1:20 – 2:00 | Terminal | `bash scripts/06-health-check.sh` |
| 4 | 2:00 – 5:00 | Terminal | `DEMO_PAUSE=1 bash scripts/05-demo.sh` (11 steps) |
| 5 | 5:00 – 6:40 | Browser — Harbor UI | Tour of the results |
| 6 | 6:40 – 7:05 | Browser — http://localhost:9090 | The running app |
| 7 | 7:05 – 7:30 | Report / repository | Conclusion |

---

## 3. Narration, shot by shot

### Shot 1 — Introduction (0:00 – 0:35)
**Show:** the report's title page (or the GitHub repository).

> "Assalam-o-Alaikum / Hello. This is my CE408L Cloud Computing Lab project: CloudLab Harbor.
> Harbor is an open-source container registry from the Cloud Native Computing Foundation. A registry is
> where container images are stored and downloaded from. In this project I installed Harbor version
> 2.15.5, configured it completely as code, and built a secure image-delivery pipeline with vulnerability
> scanning, access control and policies. Everything you will see is running live on my laptop."

### Shot 2 — Architecture (0:35 – 1:20)
**Show:** `docs/diagrams/architecture.png`.

> "Harbor is made of ten containers on a private Docker network. Only the Nginx proxy is reachable from
> outside, on HTTPS port 9443 with a certificate from our own certificate authority. Harbor-core is the
> brain: it checks logins, roles and policies. The registry stores the image layers, PostgreSQL stores
> users, projects and scan results, Redis holds the job queue, jobservice runs background jobs, and
> Trivy scans images for vulnerabilities. Every container has a `cloudlab-` name and its own ports and
> folders, so it does not interfere with anything else on the machine."

### Shot 3 — Health check (1:20 – 2:00)
**Do:**

```bash
bash scripts/06-health-check.sh
```

> "This script checks the installation. All ten containers are healthy, all nine Harbor components
> report healthy, plain HTTP is redirected to HTTPS, the certificate verifies against our CA, and the
> registry API refuses anonymous access with 401 — so login is required."

### Shot 4 — The end-to-end demo (2:00 – 5:00)
**Do:**

```bash
DEMO_PAUSE=1 bash scripts/05-demo.sh
```

Press **Enter** at each step after saying the line:

| Step | Say (about 15 seconds each) |
|------|------------------------------|
| 1 Build | "First I build two versions of a small Python web app: v1.0.0, and v1.1.0 which is hardened." |
| 2 Developer push | "The developer account pushes v1.0.0. Harbor scans it automatically — 8 vulnerabilities, 5 High — and also generates an SBOM, the list of every package inside." |
| 3 Robot push | "Now the CI robot account pushes v1.1.0. In this version I removed pip, which the app never uses. Result: zero vulnerabilities. The robot can only touch this one project and expires in 30 days." |
| 4 RBAC | "The viewer account has the Guest role. It can pull, but when it tries to push Harbor denies it. This is least privilege, the same idea as IAM in Lab 3." |
| 5 Immutability | "Someone tries to overwrite the released tag v1.0.0 with a different image — Harbor rejects it because `v*` tags are immutable." |
| 6 Security gate | "Here is an old nginx image from 2020. Harbor finds 31 vulnerabilities, 2 of them Critical. Our policy blocks Critical images, so the pull fails with error 412 and Harbor explains why." |
| 7 Run the app | "The viewer pulls the clean v1.1.0 back from Harbor and runs it on port 9090. The API answers with version 1.1.0." |
| 8 Proxy cache | "This pull goes through Harbor's proxy-cache project: Harbor fetches alpine from Docker Hub once and keeps a copy, so later pulls are local." |
| 9 Replication | "A replication rule copies traefik/whoami from Docker Hub into our mirror project. The execution succeeded." |
| 10 Audit log | "Every push, pull and delete is recorded in the audit log with the user and the time." |
| 11 Summary | "And this is everything now stored in Harbor, each image with its scan result." |

### Shot 5 — Harbor web interface (5:00 – 6:40)
**Do:** in the browser at https://localhost:9443, sign in as `admin` and click through:

1. **Projects** — "Three projects: cloudlab-apps, the dockerhub-cache proxy cache, and cloudlab-mirror."
2. **cloudlab-apps → cloudlab-webapp** — "v1.0.0 shows 8 fixable vulnerabilities, v1.1.0 shows none; both have an SBOM."
3. Click **v1.0.0** → *Vulnerabilities* — "Each CVE with the package, the installed version and the fixed version."
4. Back → **legacy-nginx** → its tag — "The Critical findings that triggered the block."
5. **Members** tab — "The developer has the Developer role, the viewer is a Guest."
6. **Robot Accounts** tab — "The CI robot with four permissions and an expiry date."
7. **Policy** tab — "Tag retention keeps the last five artifacts; Tag Immutability protects `v*` tags."
8. **Configuration** tab — "Private project, prevent vulnerable images from running — Critical, automatic scan and SBOM on push."
9. **Logs** tab — "The project audit log."
10. *Administration →* **Replications** — "The pull-based replication rule from Docker Hub."
11. *Administration →* **Interrogation Services** — "Trivy is the default scanner."

### Shot 6 — The running application (6:40 – 7:05)
**Do:** open **http://localhost:9090**.

> "This is the sample app running in a container, from the image that was scanned and approved by
> Harbor. It runs as a normal user, not as root."

### Shot 7 — Conclusion (7:05 – 7:30)
**Show:** the report or the GitHub repository.

> "To conclude: Harbor gave us a private registry with HTTPS, role-based access, a scoped robot account,
> automatic scanning, a security gate that blocked a dangerous image, immutable releases, a proxy cache,
> replication and an audit trail — all configured as code and stored in the Git repository. The report
> also shows how the same design moves to AWS with EC2, S3, RDS and a load balancer. Thank you."

---

## 4. If something goes wrong while recording

| Problem | Fix |
|---------|-----|
| Step 2 says the tag is immutable / already exists | You skipped the reset — stop (Ctrl+C), run `bash scripts/07-reset-demo.sh`, start the demo again |
| `connection refused` on port 9443 | Docker Desktop is not running or Harbor is stopped — `bash scripts/08-manage.sh start` |
| Browser shows "Your connection isn't private" | Expected with our own CA — *Advanced → Continue to localhost* |
| Proxy-cache or replication step is slow | It downloads from Docker Hub; wait — the script polls until it finishes |
| Port 9090 already in use | `docker rm -f cloudlab-demo-webapp` and run step 7 again (or re-run the demo) |

After recording, trim the start and end in **Clipchamp** (built into Windows) and export as **1080p MP4**.

# DevOps project: goals, requirements and verification

I built this project to learn DevOps hands-on, end to end, on a real
application rather than a toy example. It takes the upstream RealWorld app
(React / Express.js / Sequelize / PostgreSQL), a full-stack frontend +
backend + database application, and builds the complete delivery and
operations workflow around it. The goal is to practise each layer the way it
would be done for a production service, and to verify that it actually works.

## Project goals

1. Design and implement a complete DevOps workflow for the full-stack application:
   containerization → Kubernetes (K3s) → multi-environment CI/CD → Terraform → monitoring → auto-scaling.
2. Local development setup with Docker Compose (3 services, persistent storage for PostgreSQL).
3. Containerize the frontend and backend with multi-stage builds, non-root users for security, and NGINX serving the frontend.
4. Deploy on Kubernetes with zero-downtime rollouts and automated scaling via the Horizontal Pod Autoscaler (HPA).
5. Automated CI/CD pipelines for dev, pre-release and production environments, triggered by branch naming.
6. Automate infrastructure setup with Terraform, for reproducibility and environment consistency.

Each goal is broken down below into concrete requirements, each with its
expected behaviour, where it is implemented, and how it was verified.

Status legend: ✅ implemented and verified · 🟡 implemented, partly verified (see note) · ⬜ not done (see [follow-ups](follow-ups.md))

Last full verification: **2026-12-19**, on a single-node K3s v1.31.4 cluster
(provisioned by `terraform/k3s-local`) and Docker Engine 29 with Compose v2.

---

## R1. Containerization (goal 3)

| ID | Requirement / expected behaviour | Implementation | Status |
|----|----------------------------------|----------------|--------|
| R1.1 | Backend and frontend each have a **multi-stage** Dockerfile. The build tooling never ships in the runtime image. | `backend/Dockerfile` (deps → runtime, native-module build deps removed), `frontend/Dockerfile` (node builder → nginx runtime) | ✅ |
| R1.2 | Builds are **reproducible**: dependencies are installed with `npm ci` from the committed workspace `package-lock.json`, and the build context is the repo root. | Both Dockerfiles copy the root `package.json`/`package-lock.json` and all workspace manifests | ✅ |
| R1.3 | Both containers run as a **non-root user**. | Backend runs as `node` (uid 1000). Frontend uses `nginxinc/nginx-unprivileged` (uid 101, port 8080). | ✅ |
| R1.4 | **NGINX serves the frontend**. It serves the SPA with client-side-route fallback, caches hashed assets, and reverse-proxies `/api/` to the backend. | `frontend/nginx.conf.template` | ✅ |
| R1.5 | The backend upstream is configurable at runtime (`BACKEND_URL`). NGINX starts even if the backend's DNS record doesn't exist yet, and it follows Service IP changes. | `resolver` + variable `proxy_pass`, with nameservers from `NGINX_ENTRYPOINT_LOCAL_RESOLVERS` | ✅ |
| R1.6 | Images expose health endpoints (`/healthz`) and a Docker `HEALTHCHECK`. The backend handles `SIGTERM` gracefully (exec-form `CMD`, so node is PID 1). | Dockerfiles, `backend/index.js` | ✅ |
| R1.7 | Secrets are never baked into images. Configuration comes only from environment variables. | `.dockerignore` excludes `.env`. Config is read in `backend/config/config.js`. | ✅ |

**Verification**
- `docker compose build` succeeds. Runtime images: backend 60 MB compressed, frontend 21 MB.
- `docker compose exec backend id` → `uid=1000(node)`; `docker compose exec frontend id` → `uid=101(nginx)`. The CI job `compose-e2e` asserts both are non-root.
- In Kubernetes both pods run with `runAsNonRoot`, `readOnlyRootFilesystem`, all capabilities dropped and a `RuntimeDefault` seccomp profile. Postgres also runs as non-root (uid 70).
- The startup race was found and fixed during verification. On a fresh cluster, NGINX exited with `host not found in upstream "backend"` (2 restarts). After the resolver fix, new frontend pods show 0 restarts.

## R2. Local development with Docker Compose (goal 2)

| ID | Requirement / expected behaviour | Implementation | Status |
|----|----------------------------------|----------------|--------|
| R2.1 | `docker compose up` starts exactly **3 services**: `db` (PostgreSQL 16), `backend` (Express API), `frontend` (NGINX + SPA). | `docker-compose.yml` | ✅ |
| R2.2 | PostgreSQL data is on a **named volume** (`postgres-data`). It survives `docker compose down` and is removed only by `down -v`. | `docker-compose.yml` | ✅ |
| R2.3 | Start order is health-gated: backend waits for a healthy db, frontend waits for a healthy backend. The backend also retries the DB connection itself. | `depends_on.condition: service_healthy`, `initDatabase()` retry loop | ✅ |
| R2.4 | One `.env` file configures everything. A documented `.env.example` is committed. Host ports can be overridden when they clash. | `.env.example` (`*_HOST_PORT` variables) | ✅ |
| R2.5 | Optional `monitoring` profile adds Prometheus and Grafana without changing the default 3-service stack. | `--profile monitoring` | ✅ |

**Verification**
- `scripts/smoke-test.sh http://localhost:<frontend-port>` passed. It checks that the SPA is served, the SPA fallback works, `/api` is proxied, signup and login work, and an article can be created and read back.
- The article created before `docker compose down` / `up` could still be read afterwards, so data persists.
- The same checks run in GitHub Actions (`ci.yml` → `compose-e2e`).

## R3. Kubernetes (K3s) deployment with zero-downtime rollouts (goals 1, 4)

| ID | Requirement / expected behaviour | Implementation | Status |
|----|----------------------------------|----------------|--------|
| R3.1 | Manifests are a Kustomize **base** plus one **overlay per environment** (`dev`, `pre-release`, `production`). Each overlay sets the namespace, image, ingress host and scaling limits. | `kubernetes/base`, `kubernetes/overlays/*` | ✅ |
| R3.2 | Target platform is **K3s**. The default IngressClass (Traefik), `local-path` storage and the built-in metrics-server are used without extra installs. | No `ingressClassName`. Default StorageClass. | ✅ |
| R3.3 | **Zero-downtime rollouts.** `RollingUpdate` uses `maxUnavailable: 0` / `maxSurge: 1`. Readiness gates traffic. On `SIGTERM` the backend fails readiness and keeps serving for `SHUTDOWN_DELAY_MS`. The frontend uses a `preStop` sleep. | `kubernetes/base/{backend,frontend}.yaml`, `backend/index.js` | ✅ |
| R3.4 | Probes match the app's real state. Liveness `/healthz` = process alive. Readiness `/readyz` = startup finished and DB reachable. A startup probe covers slow starts. | `backend/app.js`, manifests | ✅ |
| R3.5 | **Availability during voluntary disruption:** a `PodDisruptionBudget` (`minAvailable: 1`) for backend and frontend, and topology spread across nodes. | manifests | ✅ |
| R3.6 | PostgreSQL runs as a `StatefulSet` with a `volumeClaimTemplate`. Data survives pod deletion. | `kubernetes/base/postgres.yaml` | ✅ |
| R3.7 | Ingress: `/api` goes to the backend Service and `/` to the frontend Service. Each environment has its own host. | `kubernetes/base/ingress.yaml` + overlay patches | ✅ |
| R3.8 | Every container has CPU/memory requests and limits. They're needed for HPA and scheduling. | manifests | ✅ |

**Verification (K3s v1.31.4 via `terraform/k3s-local`)**
- `scripts/deploy.sh` deployed all three overlays into `dev`, `pre-release` and `production`. `scripts/smoke-test.sh` passed through Traefik on each host (`dev.realworld.localtest.me`, `pre-release.realworld.localtest.me`, `realworld.localtest.me`).
- **Zero downtime**, using `scripts/zero-downtime-check.sh`, which sends continuous requests to `/`, `/api/tags` and `/api/articles` through the ingress:
  - image rollout (frontend `v1` → `v2`) via `deploy.sh`: **2401 requests, 0 failed**
  - `kubectl rollout restart` of backend + frontend: **3353 requests, 0 failed**
- Persistence: `kubectl delete pod postgres-0` → the StatefulSet recreated the pod on the same PVC. A previously created article was still readable, and the backend reconnected without restarting.
- kubeconform `-strict` against Kubernetes 1.31 schemas: all rendered overlays and the monitoring stack are valid (also run in CI).

## R4. Auto-scaling with HPA (goals 1, 4)

| ID | Requirement / expected behaviour | Implementation | Status |
|----|----------------------------------|----------------|--------|
| R4.1 | Backend and frontend each have an `autoscaling/v2` HPA, targeting **70% CPU of the app container**. The `ContainerResource` metric means sidecars don't skew it. | `kubernetes/base/{backend,frontend}.yaml` | ✅ |
| R4.2 | Deployments don't set `spec.replicas`, so `kubectl apply` never resets what the HPA decided. | manifests | ✅ |
| R4.3 | Scaling behaviour: fast scale-up (+2 pods / 30 s), conservative scale-down (120 s stabilization, −1 pod / 60 s). | `behavior` | ✅ |
| R4.4 | Per-environment limits. Backend min/max: dev 2/3, pre-release 2/4, production 3/10. Frontend max: 2 / 3 / 6. | overlays | ✅ |

**Verification**
- A load generator (40 concurrent loops against `/api/articles`) in `production` scaled the backend HPA **3 → 5 → 7 → 9 → 10** (max) within about 2.5 minutes. Measured CPU utilization was 300–465% of requests.
- After the load stopped, `production` scaled back down one pod per minute (10 → 9 …). `dev`, which the rollout probe traffic had pushed to 3, returned to its minimum of 2.

## R5. Multi-environment CI/CD triggered by branch naming (goal 5)

| ID | Requirement / expected behaviour | Implementation | Status |
|----|----------------------------------|----------------|--------|
| R5.1 | **Branch → environment mapping:** `main` → `dev`, `pre-release/**` → `pre-release`, `release/**` → `production`. Any other branch only runs CI. | `.github/workflows/deploy.yml` (`resolve` job) | ✅ |
| R5.2 | CI on every PR and feature branch: unit tests (backend + frontend), manifest render + kubeconform, `terraform fmt` + `validate`, ShellCheck, and a Docker Compose end-to-end test. | `.github/workflows/ci.yml` | ✅ |
| R5.3 | CD reuses CI as a gate (`workflow_call`). Nothing is built or deployed if CI fails. | `deploy.yml` → `jobs.ci.uses` | ✅ |
| R5.4 | Images are pushed to GHCR with an immutable tag `<branch>-<sha7>` and a moving tag per environment. | `build-and-push` job | ✅ |
| R5.5 | Deployment uses the same `scripts/deploy.sh` as local deploys. It pins the images, applies the overlay, waits for rollout, then runs the smoke test (if `APP_URL` is set). It rolls back automatically on failure. | `deploy` job | 🟡 |
| R5.6 | Each deploy job runs in a GitHub **Environment** (`dev`, `pre-release`, `production`). Production can require manual approval. Cluster credentials (`KUBECONFIG_B64`) are scoped per environment. | `environment:` on the deploy job | 🟡 |
| R5.7 | Deploys are serialized per branch and never cancelled midway. | `concurrency` | ✅ |

**Verification**
- `actionlint` passes on both workflows. Every step they run was also verified locally: the tests, `scripts/deploy.sh`, `scripts/smoke-test.sh` and the kubeconform/terraform/shellcheck commands.
- The first push to `main` (commit `0bc06b6`) ran [CI/CD run 50468666501](https://github.com/Neaj-Morshad-101/realworld-example-app/actions/runs/50468666501), and every job succeeded:
  - `Resolve environment` mapped `main` to `dev`.
  - `ci / Unit tests`, `ci / Validate manifests, Terraform and scripts` and `ci / Docker Compose end-to-end` all passed.
  - `Build & push images` pushed `ghcr.io/neaj-morshad-101/realworld-{backend,frontend}:main-0bc06b6` and `:dev`.
  - `Deploy to dev` ran in the `dev` GitHub Environment. It logged "KUBECONFIG_B64 is not set … skipping deployment", as designed.

> **Note on 🟡:** this repository has no reachable cluster. Without the `KUBECONFIG_B64` secret, the `deploy` job logs a warning and skips the deploy steps; images are still built and pushed. The deploy path itself (`scripts/deploy.sh` + smoke test) was verified against the local K3s cluster, but not from a GitHub runner. See [follow-ups](follow-ups.md#f1-real-cluster-for-cd).

## R6. Infrastructure as code with Terraform (goals 1, 6)

| ID | Requirement / expected behaviour | Implementation | Status |
|----|----------------------------------|----------------|--------|
| R6.1 | **`terraform/k3s-local`**: provisions a K3s cluster in Docker (API on `127.0.0.1:6445`, Traefik on `:8081`, persistent data volume) and writes a kubeconfig. This makes the cluster reproducible for local work and demos. | docker provider | ✅ |
| R6.2 | **`terraform/cluster-bootstrap`**: works on any cluster. It creates one namespace per environment, with generated `postgres-secret` / `backend-secret` values (random passwords, JWT key), the `monitoring` namespace and the `grafana-admin` secret. It can optionally Helm-install metrics-server and ingress-nginx for non-K3s clusters. | kubernetes, helm and random providers | ✅ |
| R6.3 | **`terraform/local-postgres`**: a standalone PostgreSQL container for `npm run dev` without Compose. Fixed invalid HCL and the missing `required_providers` in the modules, and removed the hard-coded password default. | docker provider | ✅ |
| R6.4 | Provider versions are pinned and `.terraform.lock.hcl` is committed. Secrets stay out of git (`*.tfvars` ignored, `sensitive` outputs). | | ✅ |
| R6.5 | Ownership split: Terraform owns cluster-level infrastructure (namespaces, secrets, add-ons). CI/CD owns application workloads. `deploy.sh` refuses to deploy into a namespace that Terraform hasn't bootstrapped. | | ✅ |

**Verification**
- `terraform fmt -check`, `init` and `validate` pass for all three stacks (also in CI).
- `local-postgres`: apply → `pg_isready` accepting connections → destroy.
- `k3s-local`: apply → node `Ready` (K3s v1.31.4).
- `cluster-bootstrap`: apply → 4 namespaces + 7 secrets. A second `plan` reports **no changes** (idempotent).

## R7. Monitoring (goal 1)

| ID | Requirement / expected behaviour | Implementation | Status |
|----|----------------------------------|----------------|--------|
| R7.1 | The backend exposes Prometheus metrics at `/metrics`. These cover default Node.js/process metrics plus `http_requests_total`, `http_request_duration_seconds` (histogram) and `http_requests_in_flight`. Requests are labelled by the **route pattern**, not the raw URL, to bound cardinality. | `backend/middleware/metrics.js` | ✅ |
| R7.2 | Exporters: postgres-exporter as a sidecar of PostgreSQL, nginx-prometheus-exporter as a sidecar of the frontend (`stub_status`, localhost only). | manifests | ✅ |
| R7.3 | In-cluster Prometheus discovers pods by `prometheus.io/*` annotations in the three environment namespaces. It adds `namespace`, `pod` and `component` labels. | `monitoring/kubernetes/prometheus*.y*ml` | ✅ |
| R7.4 | Grafana is provisioned as code: a datasource plus the "RealWorld App — Overview" dashboard (13 panels: rate, errors, p50/p95/p99 latency, in-flight, CPU, memory, event-loop lag, Postgres, NGINX). It has a namespace selector. The same dashboard JSON is used by Compose and Kubernetes. | `monitoring/grafana/**` | ✅ |
| R7.5 | Alert rules: backend down, 5xx ratio > 5 %, p95 > 1 s, Postgres down. | `monitoring/prometheus/alerts.yml` | ✅ (rules loaded; no Alertmanager, see follow-ups) |

**Verification**
- Compose profile: Prometheus targets `prometheus` and `realworld-backend` both `up`. All 4 alert rules loaded. The dashboard was provisioned, and a dashboard query through the Grafana datasource proxy returned data.
- K3s: **24/24 scrape targets up** (2+2+1 dev, 2+2+1 pre-release, 10+2+1 production, plus Prometheus itself). `pg_up` = 1 and `nginx_connections_active` were reported for all three namespaces. The dashboard was provisioned with 13 panels.

## R8. Application changes needed by the platform

These support R1–R7 and are small, isolated changes to the upstream app.

| ID | Change | Why |
|----|--------|-----|
| R8.1 | Split `backend/app.js` (Express app) from `backend/index.js` (server lifecycle) | Makes the app testable with supertest |
| R8.2 | `/healthz`, `/readyz`, `/metrics` | Probes and monitoring |
| R8.3 | DB connect + schema sync retries (`DB_CONNECT_RETRIES`) | Previously a single failed `sync()` at startup left the API running without tables |
| R8.4 | Graceful shutdown on `SIGTERM` | Zero-downtime rollouts |
| R8.5 | Fail fast if `JWT_KEY` is missing | The old Kubernetes manifest set `SECRET`, which the app never read, so JWTs were signed with `undefined` |
| R8.6 | Removed `console.log` of the DB config (it leaked the DB password to logs) | Security |
| R8.7 | `test` DB config switched from MySQL to Postgres | Requiring models in tests crashed because `mysql2` wasn't installed |
| R8.8 | New tests: `backend/app.test.js` (health, readiness and metrics) | 11 backend + 6 frontend tests pass |

## Lessons learned: issues found and fixed along the way

My first iteration (the initial containerization, Kubernetes, CI/CD and
Terraform commits) worked for a happy-path demo. Verifying it properly against
the goals above turned up the following problems. Each was fixed in the later
commits.

- **Autoscaling and observability were missing.** There was no HPA, and no resource requests, which an HPA needs. There was no monitoring at all.
- **Kubernetes:**
  - The JWT secret was injected as `SECRET`, a name the app never reads.
  - `imagePullPolicy: Never` only worked with locally loaded images, not on a real cluster.
  - The Ingress `rewrite-target` stripped `/api`, so every API route returned 404.
  - Postgres had no probes and ran as a Deployment on an RWO PVC.
  - The frontend had no probes or rollout strategy.
  - The CD workflow deployed into namespaces that nothing created.
- **CI:**
  - Images were built with context `.`, but the Dockerfiles expected `./backend` and `./frontend` as context, so the builds failed.
  - Root `npm test` ran the frontend in watch mode, so it never exited.
- **Docker:**
  - The frontend's NGINX ran as root; only the backend ran as non-root.
  - `nginx.conf` contained escaped `\$host` variables.
- **NGINX startup race (found during the K3s verification):** NGINX resolved the backend's hostname only at startup, so on a fresh cluster it exited with `host not found in upstream`. Fixed by resolving the name at request time.
- **Terraform:**
  - `variable { type = string; sensitive = true }` is invalid HCL.
  - The modules lacked `required_providers`, so they resolved to the non-existent `hashicorp/docker`.
  - The stack only provisioned a local Postgres container.

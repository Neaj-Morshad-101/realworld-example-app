# DevOps runbook

How to run, deploy and operate the RealWorld app. What each piece must do, and
how it was verified, is in [requirements.md](requirements.md). Open items are
in [follow-ups.md](follow-ups.md).

```mermaid
flowchart LR
  dev[Developer] -- push --> gh[GitHub]
  subgraph CI/CD [GitHub Actions]
    ci[ci.yml<br/>tests · kubeconform · terraform validate<br/>shellcheck · compose e2e]
    cd[deploy.yml<br/>main→dev · pre-release/**→pre-release<br/>release/**→production]
  end
  gh --> ci
  gh --> cd
  cd -- build & push --> ghcr[(GHCR images)]
  cd -- scripts/deploy.sh --> k3s
  tf[Terraform<br/>k3s-local · cluster-bootstrap] -- namespaces, secrets --> k3s
  subgraph k3s [K3s cluster]
    ing[Traefik Ingress] --> fe[frontend<br/>NGINX, HPA] & be[backend<br/>Express, HPA]
    fe -- /api --> be
    be --> pg[(PostgreSQL<br/>StatefulSet + PVC)]
    prom[Prometheus] -. scrape .-> be & fe & pg
    graf[Grafana] --> prom
  end
```

| Path | What |
|------|------|
| `backend/Dockerfile`, `frontend/Dockerfile`, `frontend/nginx.conf.template` | Multi-stage, non-root images (build context = repo root) |
| `docker-compose.yml`, `.env.example` | Local stack: db + backend + frontend (+ `monitoring` profile) |
| `kubernetes/base`, `kubernetes/overlays/{dev,pre-release,production}` | Kustomize manifests |
| `monitoring/` | Prometheus config + alerts, Grafana provisioning + dashboard, in-cluster stack (`kubectl apply -k monitoring/`) |
| `terraform/k3s-local`, `terraform/cluster-bootstrap`, `terraform/local-postgres` | Infrastructure as code |
| `.github/workflows/ci.yml`, `.github/workflows/deploy.yml` | CI and branch-driven CD |
| `scripts/deploy.sh`, `scripts/smoke-test.sh`, `scripts/zero-downtime-check.sh`, `scripts/terraform.sh` | Shared by CI and local use |

---

## Local development (Docker Compose)

```bash
cp .env.example .env              # set passwords / JWT key; change *_HOST_PORT on clashes
docker compose up --build -d --wait
scripts/smoke-test.sh http://localhost:3000
```

- Frontend: http://localhost:3000. Backend API: http://localhost:3001/api. Postgres: `localhost:5432`.
- Data lives in the `postgres-data` volume. `docker compose down` keeps it and `docker compose down -v` deletes it.
- With monitoring: `docker compose --profile monitoring up --build -d`. This adds Prometheus (http://localhost:9090) and Grafana (http://localhost:3002, admin/admin by default), with the "RealWorld App — Overview" dashboard.
- To run without Docker for the app itself (hot reload), start only a database: `docker compose up -d db`, or apply `terraform/local-postgres`. Then follow the root README (`npm run dev`) with `backend/.env`.

## Kubernetes (K3s)

### 1. Cluster (local K3s via Terraform)

```bash
# Uses a local terraform binary if installed, else the hashicorp/terraform image.
scripts/terraform.sh terraform/k3s-local init
scripts/terraform.sh terraform/k3s-local apply
export KUBECONFIG=$PWD/terraform/k3s-local/.kube/kubeconfig.yaml
kubectl get nodes
```

This gives you the API on `127.0.0.1:6445` and Traefik ingress on `127.0.0.1:8081`. K3s already ships metrics-server, Traefik and `local-path` storage. For any other cluster, skip this step and point `cluster-bootstrap` at its kubeconfig. Set `install_metrics_server` / `install_ingress_nginx` if the cluster lacks them.

### 2. Bootstrap namespaces and secrets

```bash
export TF_VAR_kubeconfig_path=$KUBECONFIG
scripts/terraform.sh terraform/cluster-bootstrap init
scripts/terraform.sh terraform/cluster-bootstrap apply
```

This creates the `dev`, `pre-release`, `production` and `monitoring` namespaces. It also creates `postgres-secret` and `backend-secret` in each environment, with random values, plus `monitoring/grafana-admin`.

### 3. Deploy an environment

CI/CD normally does this. To do it by hand with locally built images on the local K3s cluster:

```bash
docker compose build   # builds realworld-backend:local / realworld-frontend:local
R=ghcr.io/neaj-morshad-101
docker tag realworld-backend:local  $R/realworld-backend:dev-local
docker tag realworld-frontend:local $R/realworld-frontend:dev-local
docker save $R/realworld-backend:dev-local $R/realworld-frontend:dev-local \
  | docker exec -i realworld-k3s ctr -n k8s.io images import -

scripts/deploy.sh dev $R/realworld-backend:dev-local $R/realworld-frontend:dev-local
scripts/smoke-test.sh http://dev.realworld.localtest.me:8081
```

`*.localtest.me` resolves to 127.0.0.1. The hosts are `dev.realworld.localtest.me`, `pre-release.realworld.localtest.me` and `realworld.localtest.me` (production). Change them in the overlays for a real domain.

### 4. Monitoring

```bash
kubectl apply -k monitoring/
kubectl -n monitoring port-forward svc/grafana 3000:3000
kubectl -n monitoring get secret grafana-admin -o jsonpath='{.data.admin-password}' | base64 -d
```

### Verifying rollouts and autoscaling

```bash
# Zero downtime: continuous traffic during a rollout must see no errors
scripts/zero-downtime-check.sh http://dev.realworld.localtest.me:8081 -- \
  kubectl -n dev rollout restart deployment/backend deployment/frontend

# HPA: generate load and watch replicas grow
kubectl -n production run loadgen --image=busybox:1.36 --restart=Never -- sh -c \
  'for i in $(seq 1 40); do (while true; do wget -q -O /dev/null http://backend:3001/api/articles; done) & done; sleep 240'
kubectl -n production get hpa backend -w
```

### Tear down

```bash
scripts/terraform.sh terraform/k3s-local destroy   # removes the cluster and its data volume
```

## CI/CD

| Trigger | Workflow | What happens |
|---------|----------|--------------|
| Pull request, push to any other branch | `ci.yml` | unit tests · kubeconform on all overlays · terraform fmt/validate · shellcheck · Compose end-to-end (smoke test, persistence, non-root) |
| push `main` | `deploy.yml` | CI → build & push `ghcr.io/<owner>/realworld-{backend,frontend}:main-<sha7>` (+ `:dev`) → deploy **dev** |
| push `pre-release/**` (e.g. `pre-release/v1.2.0`) | `deploy.yml` | … → deploy **pre-release** |
| push `release/**` (e.g. `release/v1.2.0`) | `deploy.yml` | … → deploy **production** |

Deploy job: `scripts/deploy.sh` (pin images → `kubectl apply -k` → wait for rollouts) → `scripts/smoke-test.sh $APP_URL` → automatic `rollout undo` on failure.

Repository setup, done once in Settings → Environments:
1. Create the environments `dev`, `pre-release` and `production`. Add required reviewers on `production`.
2. In each environment, add the secret `KUBECONFIG_B64` (`base64 -w0 kubeconfig`) and optionally the variable `APP_URL`.
3. If the GHCR packages are private, make them public or add an image pull secret (see follow-ups F1).

Without `KUBECONFIG_B64`, the deploy job only logs a warning. Tests, image build and push still run.

## Terraform stacks

| Stack | Provider(s) | Purpose |
|-------|-------------|---------|
| `terraform/k3s-local` | docker, random | K3s cluster in Docker + kubeconfig |
| `terraform/cluster-bootstrap` | kubernetes, helm, random | Namespaces, secrets, optional metrics-server / ingress-nginx |
| `terraform/local-postgres` | docker | Standalone Postgres for `npm run dev` (`TF_VAR_db_password` required) |

State is local (`terraform.tfstate`, git-ignored) and contains generated secrets. See follow-ups F5 for remote state.

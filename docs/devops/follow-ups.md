# Follow-ups / next steps

These are the next things to build and learn, now that the requirements in
[requirements.md](requirements.md) are implemented and verified (see F1 for the one partly verified item). They're
ordered roughly by value and go beyond the project's current goals.

## F1. Real cluster for CD
The `deploy` job is skipped when `KUBECONFIG_B64` is not set. To close the loop:
- Provision a public K3s node (e.g. a small VM; K3s install via cloud-init),
  ideally with Terraform (`terraform/k3s-cloud` using a cloud provider) so
  R6 covers "cloud" too, not only local.
- Run `terraform/cluster-bootstrap` against it, create GitHub Environments
  `dev` / `pre-release` / `production` with `KUBECONFIG_B64` (+ `APP_URL`),
  and add required reviewers on `production`.
- Prefer a dedicated, namespace-scoped ServiceAccount kubeconfig per
  environment over a cluster-admin kubeconfig.
- Make the GHCR packages public (or add an `imagePullSecret`) so the cluster
  can pull images.

## F2. TLS on the ingress
Add cert-manager + Let's Encrypt (`ClusterIssuer`) and `tls:` blocks per
overlay; redirect HTTP→HTTPS (Traefik middleware).

## F3. Database: migrations instead of `sync({ alter: true })`
Every backend replica runs `sequelize.sync({ alter: true })` at startup. With
several replicas this can race, and `alter` can drop/alter columns implicitly.
Better: run versioned `sequelize-cli db:migrate` in a Kubernetes `Job` (or
init container / Argo CD pre-sync hook) and set `DB_SYNC_ALTER=false`.

## F4. Database: HA and backups
PostgreSQL is a single replica StatefulSet. For production:
- Use an operator (CloudNativePG or KubeDB) for streaming replication,
  automated failover and connection pooling.
- Scheduled backups + restore drill (e.g. KubeStash / pgBackRest to object
  storage).

## F5. Secrets management
Terraform generates secrets and stores them in state (local state today).
- Use a remote, encrypted backend for Terraform state (S3 + DynamoDB lock /
  GCS / Terraform Cloud).
- Optionally move to External Secrets Operator or Sealed Secrets so secret
  values are not in Terraform state at all.

## F6. Alerting
Prometheus loads the alert rules but there is no Alertmanager. Add
Alertmanager (Slack/email receiver), or switch the in-cluster stack to
`kube-prometheus-stack` (Prometheus Operator, ServiceMonitors, node/kube-state
metrics) once the cluster is bigger than a demo.

## F7. GitOps
Replace `kubectl apply` from CI with Argo CD (or Flux): CI only bumps the image
tag in the overlay (commit/PR), Argo CD syncs. Gives drift detection and a UI
for rollbacks.

## F8. Progressive delivery
Canary / blue-green for production with Argo Rollouts, using the Prometheus
5xx-ratio and latency queries already on the dashboard as analysis metrics.

## F9. Security hardening
- `NetworkPolicy`: default-deny per namespace; allow ingress→frontend/backend,
  backend→postgres, monitoring→metrics ports.
- Image scanning (Trivy) and SBOM in CI; sign images (cosign) and pin base
  images by digest; Dependabot/Renovate for npm, Docker, Actions, Terraform.
- `npm audit` currently reports upstream vulnerabilities (react-scripts 5,
  jsonwebtoken 8). Upgrade `jsonwebtoken` to v9 and consider moving the
  frontend from CRA to Vite.

## F10. Autoscaling refinements
- Scale the backend on request rate / latency (Prometheus Adapter or KEDA)
  in addition to CPU.
- Cluster autoscaling only matters on a multi-node cloud cluster (F1).
- On a fresh namespace the Deployment starts with 1 replica until the HPA's
  first sync (~15 s) raises it to `minReplicas`; harmless, but a one-time
  `replicas` on create (or a kustomize component for first install) would avoid it.

## F11. Tests
- API integration tests against a real Postgres in CI (the RealWorld Postman
  collection via Newman is the canonical API spec test).
- Browser E2E (Playwright) against the Compose stack.

## F12. GitHub Actions versions
The first run warns that `actions/checkout@v4`, `actions/setup-node@v4`,
`hashicorp/setup-terraform@v3` and the `docker/*` actions target the
deprecated Node.js 20 runtime (they are currently forced onto Node 24). Bump
them to their Node 24 majors (or let Dependabot do it, see F9).

## F13. Upstream leftovers
- Root `Dockerfile` (single-image build used by the original fly.io / ergomake
  setup) and `.ergomake/` are kept untouched; remove them if no longer needed.
- `backend/.env.example` still lists unused `PG_*` production variables from
  upstream.

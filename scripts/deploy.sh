#!/usr/bin/env bash
# Deploy one environment overlay with pinned images and wait for the rollout.
# Used by .github/workflows/deploy.yml and for manual/local deploys.
#
#   scripts/deploy.sh <dev|pre-release|production> <backend-image> <frontend-image>
#
# e.g. scripts/deploy.sh dev ghcr.io/me/realworld-backend:main-abc1234 \
#                            ghcr.io/me/realworld-frontend:main-abc1234
set -euo pipefail

ENVIRONMENT="${1:?environment (dev|pre-release|production) required}"
BACKEND_IMAGE="${2:?backend image required}"
FRONTEND_IMAGE="${3:?frontend image required}"
ROLLOUT_TIMEOUT="${ROLLOUT_TIMEOUT:-300s}"

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OVERLAY="${REPO_ROOT}/kubernetes/overlays/${ENVIRONMENT}"
[ -d "${OVERLAY}" ] || { echo "unknown environment: ${ENVIRONMENT}" >&2; exit 1; }
NAMESPACE="${ENVIRONMENT}"

# Namespace + Secrets are infrastructure, owned by terraform/cluster-bootstrap.
if ! kubectl get namespace "${NAMESPACE}" >/dev/null 2>&1; then
  echo "namespace ${NAMESPACE} not found: run terraform/cluster-bootstrap first" >&2
  exit 1
fi
for secret in postgres-secret backend-secret; do
  kubectl -n "${NAMESPACE}" get secret "${secret}" >/dev/null 2>&1 || {
    echo "secret ${NAMESPACE}/${secret} not found: run terraform/cluster-bootstrap first" >&2
    exit 1
  }
done

# Pin images in a throw-away kustomization layered on the overlay, so the
# repository's manifests are never modified.
WORKDIR="$(mktemp -d)"
trap 'rm -rf "${WORKDIR}"' EXIT
split_image() { # <image> -> "<name> <tag>"
  local image="$1" name tag
  name="${image%:*}"; tag="${image##*:}"
  if [ "${name}" = "${image}" ] || [[ "${tag}" == */* ]]; then name="${image}"; tag="latest"; fi
  echo "${name} ${tag}"
}
read -r BACKEND_NAME BACKEND_TAG <<<"$(split_image "${BACKEND_IMAGE}")"
read -r FRONTEND_NAME FRONTEND_TAG <<<"$(split_image "${FRONTEND_IMAGE}")"
cp -R "${REPO_ROOT}/kubernetes" "${WORKDIR}/kubernetes"
cat > "${WORKDIR}/kustomization.yaml" <<YAML
apiVersion: kustomize.config.k8s.io/v1beta1
kind: Kustomization
resources:
  - kubernetes/overlays/${ENVIRONMENT}
images:
  - name: ghcr.io/neaj-morshad-101/realworld-backend
    newName: ${BACKEND_NAME}
    newTag: "${BACKEND_TAG}"
  - name: ghcr.io/neaj-morshad-101/realworld-frontend
    newName: ${FRONTEND_NAME}
    newTag: "${FRONTEND_TAG}"
YAML

echo "Deploying ${ENVIRONMENT}: backend=${BACKEND_NAME}:${BACKEND_TAG} frontend=${FRONTEND_NAME}:${FRONTEND_TAG}"
kubectl apply -k "${WORKDIR}"

kubectl -n "${NAMESPACE}" rollout status statefulset/postgres --timeout="${ROLLOUT_TIMEOUT}"
kubectl -n "${NAMESPACE}" rollout status deployment/backend --timeout="${ROLLOUT_TIMEOUT}"
kubectl -n "${NAMESPACE}" rollout status deployment/frontend --timeout="${ROLLOUT_TIMEOUT}"
kubectl -n "${NAMESPACE}" get deploy,sts,hpa,pdb,ingress

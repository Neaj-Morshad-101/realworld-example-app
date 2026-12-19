#!/usr/bin/env bash
# Run Terraform from the official image when it is not installed locally.
#   scripts/terraform.sh <stack-dir> <terraform args...>
#   scripts/terraform.sh terraform/k3s-local apply
# Runs as the current user with the docker socket (for the docker provider)
# and host networking (to reach a local cluster's API on 127.0.0.1).
set -euo pipefail
STACK="$(cd "${1:?stack directory required}" && pwd)"; shift
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
if command -v terraform >/dev/null 2>&1; then
  exec terraform -chdir="${STACK}" "$@"
fi
DOCKER_GID="$(stat -c %g /var/run/docker.sock)"
TF_VAR_ARGS=()
while IFS= read -r name; do TF_VAR_ARGS+=(-e "${name}"); done < <(env | grep -o '^TF_VAR_[A-Za-z0-9_]*' || true)
exec docker run --rm -i \
  --user "$(id -u):${DOCKER_GID}" \
  --network host \
  -e HOME=/tmp -e TF_IN_AUTOMATION=1 \
  "${TF_VAR_ARGS[@]}" \
  -v /var/run/docker.sock:/var/run/docker.sock \
  -v "${REPO_ROOT}:${REPO_ROOT}" \
  -v "${HOME}/.kube:${HOME}/.kube:ro" \
  -w "${STACK}" \
  hashicorp/terraform:1.9 "$@"

#!/usr/bin/env bash
# Verifies zero-downtime rollouts: sends requests continuously to the SPA and
# the API through the ingress while a rollout command runs, then reports any
# non-2xx responses or connection errors.
#
#   scripts/zero-downtime-check.sh <base-url> -- <rollout command...>
#   scripts/zero-downtime-check.sh http://dev.realworld.localtest.me:8081 -- \
#     kubectl -n dev rollout restart deployment/backend deployment/frontend
set -uo pipefail

BASE_URL="${1:?base url required}"; shift
[ "${1:-}" = "--" ] && shift
[ "$#" -gt 0 ] || { echo "rollout command required after --" >&2; exit 2; }
NAMESPACE="${NAMESPACE:-dev}"
LOG="$(mktemp)"
trap 'rm -f "${LOG}"' EXIT

probe() {
  while :; do
    for path in /api/tags /api/articles /; do
      code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 "${BASE_URL}${path}")"
      echo "${code} ${path}" >> "${LOG}"
    done
  done
}
probe & PROBE_PID=$!
sleep 3

"$@"
kubectl -n "${NAMESPACE}" rollout status deployment/backend --timeout=300s
kubectl -n "${NAMESPACE}" rollout status deployment/frontend --timeout=300s
sleep 10 # let terminating pods finish draining
kill "${PROBE_PID}" 2>/dev/null; wait "${PROBE_PID}" 2>/dev/null

TOTAL="$(wc -l < "${LOG}")"
FAILED="$(grep -cv '^2' "${LOG}")"
echo "requests: ${TOTAL}, failed: ${FAILED}"
if [ "${FAILED}" -gt 0 ]; then
  grep -v '^2' "${LOG}" | sort | uniq -c
  exit 1
fi
echo "ZERO-DOWNTIME CHECK PASSED"

#!/usr/bin/env bash
# End-to-end smoke test against a running stack, through the frontend (NGINX)
# entrypoint: SPA served, /api proxied, user signup/login, article write/read.
#
#   scripts/smoke-test.sh http://localhost:3000
set -euo pipefail

BASE_URL="${1:-http://localhost:3000}"
BASE_URL="${BASE_URL%/}"
SUFFIX="$(date +%s)$RANDOM"
USERNAME="smoke${SUFFIX}"
EMAIL="${USERNAME}@example.com"
PASSWORD="smoke-pass-${SUFFIX}"

fail() { echo "FAIL: $*" >&2; exit 1; }
pass() { echo "ok   - $*"; }

json_field() { # json_field <python-expression-on-d>
  python3 -c "import json,sys; d=json.load(sys.stdin); print($1)"
}

# Capture responses before matching: piping curl into `grep -q` under
# pipefail can fail spuriously when grep exits early (SIGPIPE).
get() { curl -fsS "$@"; }

# 1. Frontend serves the SPA
BODY="$(get "${BASE_URL}/")" || fail "frontend not reachable"
grep -q '<div id="root">' <<<"${BODY}" || fail "frontend did not serve index.html"
pass "frontend serves SPA"

# 2. SPA deep links fall back to index.html
BODY="$(get "${BASE_URL}/article/some-slug")" || fail "SPA fallback request failed"
grep -q '<div id="root">' <<<"${BODY}" || fail "SPA fallback broken"
pass "SPA client-side routes fall back to index.html"

# 3. API reachable through the proxy
BODY="$(get "${BASE_URL}/api/tags")" || fail "/api/tags not reachable via proxy"
grep -q '"tags"' <<<"${BODY}" || fail "/api/tags returned unexpected body"
pass "/api proxied to backend"

# 4. Register
TOKEN="$(curl -fsS -X POST "${BASE_URL}/api/users" -H 'Content-Type: application/json' \
  -d "{\"user\":{\"username\":\"${USERNAME}\",\"email\":\"${EMAIL}\",\"password\":\"${PASSWORD}\"}}" \
  | json_field 'd["user"]["token"]')" || fail "signup failed"
[ -n "${TOKEN}" ] || fail "signup returned no token"
pass "user signup"

# 5. Login
LOGGED_IN="$(get -X POST "${BASE_URL}/api/users/login" -H 'Content-Type: application/json' \
  -d "{\"user\":{\"email\":\"${EMAIL}\",\"password\":\"${PASSWORD}\"}}" \
  | json_field 'd["user"]["username"]')" || fail "login request failed"
[ "${LOGGED_IN}" = "${USERNAME}" ] || fail "login returned wrong user"
pass "user login"

# 6. Create article (write to PostgreSQL)
SLUG="$(curl -fsS -X POST "${BASE_URL}/api/articles" -H 'Content-Type: application/json' \
  -H "Authorization: Token ${TOKEN}" \
  -d "{\"article\":{\"title\":\"Smoke ${SUFFIX}\",\"description\":\"smoke\",\"body\":\"smoke body\",\"tagList\":[\"smoke\"]}}" \
  | json_field 'd["article"]["slug"]')" || fail "create article failed"
pass "create article (${SLUG})"

# 7. Read it back
AUTHOR="$(get "${BASE_URL}/api/articles/${SLUG}" | json_field 'd["article"]["author"]["username"]')" \
  || fail "article read-back request failed"
[ "${AUTHOR}" = "${USERNAME}" ] || fail "article read-back returned wrong author"
pass "read article back"

echo "SMOKE TEST PASSED (${BASE_URL}) user=${USERNAME} slug=${SLUG}"

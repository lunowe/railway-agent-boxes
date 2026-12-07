#!/usr/bin/env bash
# Start a box image and check its public routes. Usage: smoke-test.sh <image> <box>
set -euo pipefail
image="$1" box="$2" pw="smoke-test-password-$RANDOM$RANDOM" base=http://localhost:18080
docker rm -f smoke-box >/dev/null 2>&1 || true
docker run -d --name smoke-box -p 18080:8080 -e PORT=8080 \
  -e WORKSTATION_PASSWORD="$pw" -e OPENCODE_SERVER_PASSWORD="$pw" -e T3_PAIRING_PASSWORD="$pw" "$image" >/dev/null
trap 'docker logs smoke-box 2>&1 | tail -30; docker rm -f smoke-box >/dev/null' EXIT
code() { curl -s -o /dev/null -w '%{http_code}' "$@" || true; }
expect() { local want="$1" what="$2"; shift 2; local got; got="$(code "$@")"; echo "$what: $got"; [ "$got" = "$want" ]; }
for _ in $(seq 1 90); do [ "$(code "$base/healthz")" = 200 ] && break; docker inspect -f "{{.State.Running}}" smoke-box | grep -q true || break; sleep 2; done
expect 200 "healthz" "$base/healthz"
expect 403 "cross-site POST" -X POST -H 'Sec-Fetch-Site: cross-site' -H 'Sec-Fetch-Mode: cors' -u "x:$pw" "$base/agent-box/pair"
case "$box" in
  workstation)
    expect 401 "terminal without auth" "$base/"
    expect 200 "terminal with auth" -u "dev:$pw" "$base/"
    expect 302 "code-server with auth" -u "dev:$pw" "$base/code/" ;;
  opencode)
    expect 401 "api without auth" "$base/api/session"
    expect 401 "api with wrong password" -u "opencode:wrong-password-123" "$base/api/session"
    expect 401 "api with wrong user" -u "admin:$pw" "$base/api/session"
    expect 200 "api with auth" -u "opencode:$pw" "$base/api/session" ;;
  t3code)
    expect 200 "t3 app (own auth)" "$base/"
    expect 401 "pairing page without auth" "$base/agent-box/pair"
    expect 200 "pairing page with auth" -u "admin:$pw" "$base/agent-box/pair"
    expect 403 "pairing POST from another origin" -X POST -H 'Origin: https://evil.example' -u "admin:$pw" "$base/agent-box/pair"
    expect 303 "pairing POST same origin" -X POST -H "Origin: $base" -H 'Sec-Fetch-Site: same-origin' -u "admin:$pw" "$base/agent-box/pair"
    ! docker logs smoke-box 2>&1 | grep -qE 'Token:|pair#token|Pairing URL' || { echo "pairing token in logs"; exit 1; } ;;
esac
echo "smoke test passed: $box"

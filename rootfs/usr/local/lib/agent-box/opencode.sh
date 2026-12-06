# OpenCode Server: `opencode serve` (web UI + API) on loopback, behind Caddy basic auth.
# Caddy checks the public password, drops the browser's Authorization header and sends
# its own internal credential upstream, so the public password never reaches OpenCode
# or anything running as dev.

box_main() {
  export OPENCODE_SERVER_USERNAME="${OPENCODE_SERVER_USERNAME:-opencode}"
  require_login OPENCODE_SERVER_USERNAME OPENCODE_SERVER_PASSWORD
  unset OPENCODE_SERVER_USERNAME

  install -d -m 0755 /run/agent-box
  local secret=/run/agent-box/opencode-internal internal upstream
  internal="$(head -c 32 /dev/urandom | base64 | tr -dc 'A-Za-z0-9' | head -c 40)"
  ( umask 077; printf '%s' "$internal" > "$secret" )
  chown dev:dev "$secret"
  upstream="$(printf 'opencode:%s' "$internal" | base64 | tr -d '\n')"

  local routes=/run/agent-box/routes
  cat > "$routes" <<R
			reverse_proxy 127.0.0.1:4096 {
				header_up Authorization "Basic ${upstream}"
			}
R
  chmod 0600 "$routes"
  # The internal password is read from a dev-owned file, never passed in argv.
  # shellcheck disable=SC2016  # expanded by the inner bash
  run_as dev opencode bash -c '
    cd "$HOME/workspace"
    OPENCODE_SERVER_PASSWORD="$(cat /run/agent-box/opencode-internal)"
    export OPENCODE_SERVER_PASSWORD
    exec opencode serve --hostname 127.0.0.1 --port 4096 --print-logs
  '
  wait_for_port 4096 opencode
  start_caddy "" "$routes"
  rm -f "$routes"
  log "ready on port $PORT (user: $LOGIN_USER)"
  supervise
}

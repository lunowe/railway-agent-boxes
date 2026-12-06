# OpenCode Server: `opencode serve` (web UI + API) on loopback, behind Caddy basic auth.
# OpenCode checks the same credentials itself, so the API is protected twice.

box_main() {
  export OPENCODE_SERVER_USERNAME="${OPENCODE_SERVER_USERNAME:-opencode}"
  require_login OPENCODE_SERVER_USERNAME OPENCODE_SERVER_PASSWORD
  local routes=/run/agent-box/routes
  install -d -m 0755 /run/agent-box
  cat > "$routes" <<'R'
			reverse_proxy 127.0.0.1:4096
R
  # Only the OpenCode server process gets the password back (it enforces it on /api).
  cd "$DEV_HOME/workspace" || die "no workspace"
  run_as dev opencode env "OPENCODE_SERVER_PASSWORD=$LOGIN_PASSWORD" \
    opencode serve --hostname 127.0.0.1 --port 4096 --print-logs
  cd / || true
  start_caddy "$routes"
  log "ready on port $PORT (user: $LOGIN_USER)"
  supervise
}

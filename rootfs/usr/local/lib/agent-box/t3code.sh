# T3 Code Server (Community): `t3 serve` behind Caddy. T3 Code has its own pairing auth
# (one-time token -> session), so its routes pass through untouched. Caddy adds:
#   /healthz            readiness (only after T3 is listening)
#   /agent-box/pair     behind basic auth (T3_PAIRING_PASSWORD): mints a one-time
#                       pairing token and sends the browser into T3's pairing page.
# Pairing tokens never go to the deploy logs.

T3_PORT=3773

box_main() {
  export T3CODE_HOME="$DEV_HOME/.t3"
  export T3_PAIRING_USER="${T3_PAIRING_USER:-admin}"
  require_login T3_PAIRING_USER T3_PAIRING_PASSWORD
  install -d -m 0755 /run/agent-box

  # Bound to all interfaces so T3 keeps its "remote-reachable" policy (pairing required
  # for every client, loopback included); Railway only routes the public domain to $PORT.
  # Startup pairing details are dropped from the output.
  # shellcheck disable=SC2016  # expanded by the inner bash
  run_as dev t3 bash -c '
    set -o pipefail
    cd "$HOME/workspace"
    t3 serve --mode web --host 0.0.0.0 --port "$1" --no-browser "$HOME/workspace" 2>&1 |
      box-redact-pairing
  ' t3 "$T3_PORT"
  run_as dev pair-server env T3_PORT="$T3_PORT" node /usr/local/lib/agent-box/pair-server.mjs

  local routes=/run/agent-box/routes public=/run/agent-box/public
  cat > "$routes" <<'R'
			# Same-origin referrer so the confirmation form's POST carries a real Origin header.
			header {
				X-Frame-Options "DENY"
				Referrer-Policy "same-origin"
			}
			reverse_proxy 127.0.0.1:3774
R
  cat > "$public" <<R
		reverse_proxy 127.0.0.1:${T3_PORT}
R
  wait_for_port "$T3_PORT" "T3 Code" 180
  wait_for_port 3774 pair-server
  start_caddy "/agent-box/*" "$routes" "$public"
  log "ready on port $PORT. Pair a browser: open /agent-box/pair (user: $LOGIN_USER, password: the T3_PAIRING_PASSWORD variable)"
  log "note: T3's plain-HTTP warning above is about the hop inside the container network; the public domain is HTTPS"
  supervise
}

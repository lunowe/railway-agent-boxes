# AI Coding Workstation: browser terminal (ttyd + tmux) on /, code-server on /code/,
# both behind Caddy basic auth. Optional key-only SSH.

box_main() {
  export WORKSTATION_USER="${WORKSTATION_USER:-dev}"
  require_login WORKSTATION_USER WORKSTATION_PASSWORD

  local routes=/run/agent-box/routes
  install -d -m 0755 /run/agent-box
  # -W writable, -O reject WebSocket upgrades whose Origin differs from Host.
  run_as dev ttyd env -u PORT ttyd -W -O -i lo -p 7681 \
    -t titleFixed=Workstation -t fontSize=15 -t disableLeaveAlert=true \
    tmux new-session -A -s main -c "$DEV_HOME/workspace"
  if [ "${ENABLE_CODE_SERVER:-true}" != "false" ]; then
    # code-server prefers $PORT over --bind-addr, and $PORT belongs to Caddy.
    run_as dev code-server env -u PORT code-server \
      --bind-addr 127.0.0.1:8443 --auth none \
      --disable-telemetry --disable-update-check --disable-workspace-trust \
      --app-name "Workstation" \
      "$DEV_HOME/workspace"
    cat > "$routes" <<'R'
			redir /code /code/ 308
			handle_path /code/* {
				reverse_proxy 127.0.0.1:8443
			}
R
  else
    cat > "$routes" <<'R'
			handle /code* {
				respond "code-server is disabled (ENABLE_CODE_SERVER=false)" 404
			}
R
  fi
  cat >> "$routes" <<'R'
			reverse_proxy 127.0.0.1:7681
R
  wait_for_port 7681 ttyd
  if [ "${ENABLE_CODE_SERVER:-true}" != "false" ]; then wait_for_port 8443 code-server; fi
  start_caddy "" "$routes"
  start_sshd
  log "ready on port $PORT (user: $LOGIN_USER)"
  supervise
}

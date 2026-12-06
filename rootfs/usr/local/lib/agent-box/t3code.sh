# T3 Code Server (Community): `t3 serve` directly on $PORT. T3 Code has its own
# pairing auth (one-time token -> session), so there is no extra proxy in front.

box_main() {
  export T3CODE_HOME="$DEV_HOME/.t3"
  local public="${RAILWAY_PUBLIC_DOMAIN:+https://$RAILWAY_PUBLIC_DOMAIN}"
  log "starting T3 Code $(t3 --version 2>/dev/null | head -1)"
  # t3 prints its pairing URL with the container address; rewrite it to the public domain.
  # shellcheck disable=SC2016  # expanded by the inner bash
  run_as dev t3 bash -c '
    set -o pipefail
    cd "$HOME/workspace"
    t3 serve --mode web --host 0.0.0.0 --port "$PORT" --no-browser "$HOME/workspace" 2>&1 |
      if [ -n "$1" ]; then box-rewrite-url "$1"; else cat; fi
  ' t3 "$public"
  supervise
}

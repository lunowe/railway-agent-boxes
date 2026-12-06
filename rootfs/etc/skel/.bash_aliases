# Shown once per tmux session.
if [ -n "$TMUX" ] && [ -z "${AGENT_BOX_GREETED:-}" ] && command -v box-help >/dev/null; then
  if ! tmux show-environment -g AGENT_BOX_GREETED >/dev/null 2>&1; then
    tmux set-environment -g AGENT_BOX_GREETED 1
    box-help
  fi
fi

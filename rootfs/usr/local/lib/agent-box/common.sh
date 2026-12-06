# Shared helpers, sourced by box-entrypoint (bash, running as root).

# require_login <user-var> <password-var>: validate the front-door credentials.
# Sets LOGIN_USER and LOGIN_PASSWORD and removes the password from the environment
# so no child process (shells, agents, backends) inherits it.
require_login() {
  local uvar="$1" pvar="$2"
  LOGIN_USER="${!uvar:-}"
  LOGIN_PASSWORD="${!pvar:-}"
  unset "$pvar"
  [[ "$LOGIN_USER" =~ ^[A-Za-z0-9._-]{1,64}$ ]] \
    || die "$uvar must be 1-64 characters of letters, digits, '.', '_' or '-'"
  # bcrypt uses at most 72 bytes; Caddy reads one line. Reject anything else up front.
  local bytes
  bytes="$(printf '%s' "$LOGIN_PASSWORD" | wc -c)"
  [[ "$LOGIN_PASSWORD" != *$'\n'* && "$LOGIN_PASSWORD" != *$'\r'* ]] \
    || die "$pvar must be a single line"
  if [ "$bytes" -lt 12 ] || [ "$bytes" -gt 72 ]; then
    die "$pvar must be 12-72 bytes long (the template generates one)"
  fi
}

# start_caddy <protected-path> <protected-routes> [<public-routes>]
# Public front door on $PORT. GET/HEAD /healthz answers without auth. Requests under
# <protected-path> ("" = everything else) need basic auth and have their Authorization
# header removed before they reach a backend. <public-routes>, if given, serve the rest.
start_caddy() {
  local scope="$1" routes="$2" public="${3:-}" hash
  # A 24-character generated password doesn't need a slow hash; cost 10 keeps each
  # wrong guess cheap for the box (bcrypt work is per request for unknown passwords).
  hash="$(printf '%s' "$LOGIN_PASSWORD" | caddy hash-password --algorithm bcrypt --bcrypt-cost 10 2>/dev/null)" \
    || die "could not hash the login password"
  [[ "$hash" == \$2* ]] || die "unexpected password hash format"
  install -d -m 0755 /run/agent-box
  {
    cat <<EOF
{
	admin off
	auto_https off
	persist_config off
	servers {
		trusted_proxies static private_ranges
		protocols h1
	}
	log {
		output stdout
		format console
		level WARN
	}
}

:${PORT} {
	@health {
		path /healthz
		method GET HEAD
	}
	handle @health {
		header Cache-Control "no-store"
		respond "ok" 200
	}

	handle ${scope} {
		# Browsers resend cached basic-auth credentials on cross-site and same-site
		# requests (CSRF, WebSocket hijacking; *.up.railway.app hosts other people's
		# apps). Only top-level document navigations from elsewhere are let through,
		# and they still need the password.
		@foreign {
			header Sec-Fetch-Site cross-site
			header Sec-Fetch-Site same-site
			not {
				method GET HEAD
				header Sec-Fetch-Mode navigate
				header Sec-Fetch-Dest document
			}
		}
		route {
			respond @foreign "Cross-site request blocked" 403
			basic_auth bcrypt {
				{\$BOX_LOGIN_USER} {\$BOX_LOGIN_HASH}
			}
			request_header -Authorization
			header {
				Cache-Control "no-store"
				X-Content-Type-Options "nosniff"
				Referrer-Policy "no-referrer"
				X-Frame-Options "SAMEORIGIN"
				-Server
			}
EOF
    cat "$routes"
    printf '\t\t}\n\t}\n'
    if [ -n "$public" ]; then
      printf '\n\thandle {\n'
      cat "$public"
      printf '\t}\n'
    fi
    printf '}\n'
  } > /run/agent-box/Caddyfile
  chmod 0644 /run/agent-box/Caddyfile
  local caddy_env=(PATH=/usr/local/bin:/usr/bin:/bin HOME=/nonexistent
    XDG_DATA_HOME=/tmp/caddy XDG_CONFIG_HOME=/tmp/caddy
    BOX_LOGIN_USER="$LOGIN_USER" BOX_LOGIN_HASH="$hash")
  gosu caddy env -i "${caddy_env[@]}" caddy validate --config /run/agent-box/Caddyfile --adapter caddyfile \
    >/tmp/caddy-validate.log 2>&1 \
    || { grep -v -i hash /tmp/caddy-validate.log | tail -5; die "invalid Caddy config"; }
  rm -f /tmp/caddy-validate.log
  # Caddy runs as its own system user with only what it needs in its environment.
  run_as caddy caddy env -i "${caddy_env[@]}" caddy run --config /run/agent-box/Caddyfile --adapter caddyfile
}

# start_sshd: optional key-only SSH on port 2222 when SSH_PUBLIC_KEY is set.
# Reach it by adding a TCP proxy to port 2222 on the service; `railway ssh` needs none of this.
start_sshd() {
  local keys="${SSH_PUBLIC_KEY:-}"
  [ -n "$keys" ] || return 0
  # The host key persists on the volume (so clients don't see a new key after every
  # deploy), but root never reads or writes there directly: dev keeps the copy, root
  # works on a root-owned file outside the volume.
  local saved="$DEV_HOME/.agent-box/ssh_host_ed25519_key"
  local hostdir=/etc/ssh/agent-box-host key=/etc/ssh/agent-box-host/ssh_host_ed25519_key
  install -d -m 0700 -o root -g root "$hostdir"
  rm -f "$key" "$key.pub"
  ( umask 077; gosu dev cat "$saved" 2>/dev/null > "$key" ) || true
  if ! ssh-keygen -y -f "$key" > "$key.pub" 2>/dev/null; then
    rm -f "$key" "$key.pub"
    ssh-keygen -q -t ed25519 -N '' -C agent-box -f "$key"
    gosu dev mkdir -p "$DEV_HOME/.agent-box"
    # shellcheck disable=SC2016
    gosu dev sh -c 'umask 077; cat > "$1"' sh "$saved" < "$key"
  fi
  chmod 0600 "$key"
  install -d -m 0755 /etc/ssh/agent-box-keys /run/sshd
  # Several keys may be separated by newlines or ";".
  printf '%s\n' "${keys//;/$'\n'}" | grep -E '^(ssh-|ecdsa-|sk-)' > /etc/ssh/agent-box-keys/dev || true
  chmod 0644 /etc/ssh/agent-box-keys/dev
  [ -s /etc/ssh/agent-box-keys/dev ] || { log "SSH_PUBLIC_KEY has no valid public key line; SSH stays off"; return 0; }
  cat > /etc/ssh/sshd_config.d/agent-box.conf <<EOF
Port 2222
HostKey $key
AuthorizedKeysFile /etc/ssh/agent-box-keys/%u
AllowUsers dev
PermitRootLogin no
PasswordAuthentication no
KbdInteractiveAuthentication no
PubkeyAuthentication yes
UsePAM no
X11Forwarding no
PermitUserEnvironment no
PrintMotd no
EOF
  /usr/sbin/sshd -t || die "invalid sshd config"
  run_as root sshd /usr/sbin/sshd -D -e
}

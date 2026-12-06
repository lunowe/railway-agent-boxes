# Shared helpers, sourced by box-entrypoint (bash, running as root).

# require_login <user-var> <password-var>: validate the front-door credentials.
# Sets LOGIN_USER and LOGIN_PASSWORD and removes the password from the
# environment so no child process (shells, agents) inherits it.
require_login() {
  local uvar="$1" pvar="$2"
  LOGIN_USER="${!uvar:-}"
  LOGIN_PASSWORD="${!pvar:-}"
  unset "$pvar"
  [[ "$LOGIN_USER" =~ ^[A-Za-z0-9._-]{1,64}$ ]] \
    || die "$uvar must be 1-64 characters of letters, digits, '.', '_' or '-'"
  [ "${#LOGIN_PASSWORD}" -ge 12 ] \
    || die "$pvar must be set and at least 12 characters long (the template generates one)"
}

# start_caddy <site-body-file>: public front door on $PORT.
# /healthz is the only unauthenticated route; everything else needs basic auth.
start_caddy() {
  local routes="$1" hash
  hash="$(printf '%s' "$LOGIN_PASSWORD" | caddy hash-password 2>/dev/null)" \
    || die "could not hash the login password"
  [[ "$hash" == \$2* ]] || die "unexpected password hash format"
  install -d -m 0755 /run/agent-box
  cat > /run/agent-box/Caddyfile <<EOF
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
	handle /healthz {
		header Cache-Control "no-store"
		respond "ok" 200
	}

	handle {
		# Cross-site requests may carry the browser's cached basic-auth credentials
		# (CSRF, cross-site WebSocket hijacking). Only plain top-level navigations
		# from other sites are let through; they still need the password.
		@crosssite {
			header Sec-Fetch-Site cross-site
			not {
				method GET HEAD
				header Sec-Fetch-Mode navigate
			}
		}
		route {
			respond @crosssite "Cross-site request blocked" 403
			basic_auth {
				{\$BOX_LOGIN_USER} {\$BOX_LOGIN_HASH}
			}
			header {
				Cache-Control "no-store"
				X-Content-Type-Options "nosniff"
				Referrer-Policy "no-referrer"
				X-Frame-Options "SAMEORIGIN"
				-Server
			}
$(cat "$routes")
		}
	}
}
EOF
  chmod 0644 /run/agent-box/Caddyfile
  env -i PATH=/usr/local/bin:/usr/bin:/bin HOME=/tmp XDG_DATA_HOME=/tmp/caddy-validate XDG_CONFIG_HOME=/tmp/caddy-validate \
    BOX_LOGIN_USER="$LOGIN_USER" BOX_LOGIN_HASH="$hash" \
    caddy validate --config /run/agent-box/Caddyfile --adapter caddyfile >/tmp/caddy-validate.log 2>&1 \
    || { grep -v -i hash /tmp/caddy-validate.log | tail -5; die "invalid Caddy config"; }
  rm -rf /tmp/caddy-validate /tmp/caddy-validate.log
  # Caddy runs as its own system user with only what it needs in its environment.
  run_as caddy caddy env -i PATH=/usr/local/bin:/usr/bin:/bin HOME=/nonexistent \
    XDG_DATA_HOME=/tmp/caddy XDG_CONFIG_HOME=/tmp/caddy \
    BOX_LOGIN_USER="$LOGIN_USER" BOX_LOGIN_HASH="$hash" \
    caddy run --config /run/agent-box/Caddyfile --adapter caddyfile
}

# start_sshd: optional key-only SSH on port 2222 when SSH_PUBLIC_KEY is set.
# Reach it by adding a TCP proxy to port 2222 on the service; `railway ssh` needs none of this.
start_sshd() {
  local keys="${SSH_PUBLIC_KEY:-}"
  [ -n "$keys" ] || return 0
  local hostdir="$DEV_HOME/.agent-box/ssh-host"
  install -d -m 0700 -o root -g root "$hostdir"
  [ -s "$hostdir/ssh_host_ed25519_key" ] || ssh-keygen -q -t ed25519 -N '' -f "$hostdir/ssh_host_ed25519_key"
  chown root:root "$hostdir/ssh_host_ed25519_key" "$hostdir/ssh_host_ed25519_key.pub"
  chmod 0600 "$hostdir/ssh_host_ed25519_key"
  install -d -m 0755 /etc/ssh/agent-box-keys /run/sshd
  # Several keys may be separated by newlines or ";".
  printf '%s\n' "${keys//;/$'\n'}" | grep -E '^(ssh-|ecdsa-|sk-)' > /etc/ssh/agent-box-keys/dev || true
  chmod 0644 /etc/ssh/agent-box-keys/dev
  [ -s /etc/ssh/agent-box-keys/dev ] || { log "SSH_PUBLIC_KEY has no valid public key line; SSH stays off"; return 0; }
  cat > /etc/ssh/sshd_config.d/agent-box.conf <<EOF
Port 2222
HostKey $hostdir/ssh_host_ed25519_key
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

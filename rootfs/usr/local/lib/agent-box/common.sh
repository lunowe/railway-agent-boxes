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
  # A single printable line of sane length (it ends up in an HTTP header).
  local bytes
  bytes="$(printf '%s' "$LOGIN_PASSWORD" | wc -c)"
  if [[ "$LOGIN_PASSWORD" =~ [[:cntrl:]] ]]; then die "$pvar must be a single line without control characters"; fi
  if [ "$bytes" -lt 12 ] || [ "$bytes" -gt 72 ]; then
    die "$pvar must be 12-72 bytes long (the template generates one)"
  fi
}

# start_caddy <protected-path> <protected-routes> [<public-routes>]
# Public front door on $PORT. GET/HEAD /healthz answers without auth. Requests under
# <protected-path> ("" = everything else) need HTTP basic auth and have their
# Authorization header removed before they reach a backend. <public-routes>, if given,
# serve everything else.
#
# The credential check is an exact match on the expected Authorization header instead
# of Caddy's basic_auth: a wrong guess costs a string compare, never a bcrypt run, so a
# flood of bad logins can't starve the box. The expected value lives only in an env file
# readable by root and the caddy user (never in argv, the Caddyfile or dev's reach).
start_caddy() {
  local scope="$1" routes="$2" public="${3:-}" dir=/run/agent-box
  install -d -m 0755 -o root -g root "$dir"
  install -d -m 0700 -o caddy -g caddy "$dir/caddy-data"
  ( umask 027
    printf 'BOX_LOGIN_HEADER=Basic %s\n' "$(printf '%s:%s' "$LOGIN_USER" "$LOGIN_PASSWORD" | base64 -w0)" > "$dir/caddy.env" )
  chown root:caddy "$dir/caddy.env"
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
		level ERROR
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
		# apps). Only top-level document navigations (GET/HEAD) from elsewhere are let
		# through, and they still need the password.
		@foreign {
			header Sec-Fetch-Site cross-site
			header Sec-Fetch-Site same-site
			not {
				method GET HEAD
				header Sec-Fetch-Mode navigate
				header Sec-Fetch-Dest document
			}
		}
		@unauthorized not header Authorization "{\$BOX_LOGIN_HEADER}"
		route {
			respond @foreign "Cross-site request blocked" 403
			header @unauthorized WWW-Authenticate "Basic realm=\"agent-box\", charset=\"UTF-8\""
			respond @unauthorized "Unauthorized" 401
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
  } > "$dir/Caddyfile"
  chown root:caddy "$dir/Caddyfile"
  chmod 0640 "$dir/Caddyfile"
  local caddy_env=(PATH=/usr/local/bin:/usr/bin:/bin HOME=/nonexistent
    XDG_DATA_HOME="$dir/caddy-data" XDG_CONFIG_HOME="$dir/caddy-data")
  local args=(--config "$dir/Caddyfile" --adapter caddyfile --envfile "$dir/caddy.env")
  gosu caddy env -i "${caddy_env[@]}" caddy validate "${args[@]}" > "$dir/caddy-validate.log" 2>&1 \
    || { grep -v -i -e authorization -e BOX_LOGIN "$dir/caddy-validate.log" | tail -5; die "invalid Caddy config"; }
  rm -f "$dir/caddy-validate.log"
  # Caddy runs as its own system user with only what it needs in its environment.
  run_as caddy caddy env -i "${caddy_env[@]}" caddy run "${args[@]}"
}

# start_sshd: optional key-only SSH on port 2222 when SSH_PUBLIC_KEY is set.
# Reach it by adding a TCP proxy to port 2222 on the service; `railway ssh` needs none of this.
start_sshd() {
  local keys="${SSH_PUBLIC_KEY:-}"
  [ -n "$keys" ] || return 0
  # Fresh host key per container start, root-only and never on the volume (where dev, and
  # any agent running as dev, could read or replace it). Its fingerprint goes to the logs.
  local hostdir=/etc/ssh/agent-box-host key=/etc/ssh/agent-box-host/ssh_host_ed25519_key
  install -d -m 0700 -o root -g root "$hostdir"
  rm -f "$key" "$key.pub"
  ssh-keygen -q -t ed25519 -N '' -C agent-box -f "$key"
  log "SSH host key fingerprint: $(ssh-keygen -l -f "$key.pub" | awk '{print $2}')"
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

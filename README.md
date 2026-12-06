# railway-agent-boxes

Cloud boxes for coding agents, built for [Railway](https://railway.com). One Ubuntu 24.04 base,
three images:

| Box | Dockerfile | What you get | Front door |
|---|---|---|---|
| **AI Coding Workstation** | `boxes/workstation/Dockerfile` | Browser terminal (ttyd + tmux) and VS Code in the browser (code-server) with Claude Code, Codex and OpenCode installed | Caddy basic auth |
| **T3 Code Server (Community)** | `boxes/t3code/Dockerfile` | The official [T3 Code](https://github.com/pingdotgg/t3code) `t3` server, plus Claude Code, Codex and OpenCode | T3 Code's own pairing auth |
| **OpenCode Server** | `boxes/opencode/Dockerfile` | `opencode serve` (web UI + API) | Caddy basic auth + OpenCode's own password |

The T3 Code box is an unofficial community build. It is not affiliated with or endorsed by T3 Tools, Inc.,
and it runs the official MIT-licensed `t3` release unmodified.

Everything a user creates lives in `/home/dev`, which is meant to be a persistent volume. Tools live outside it
(`/usr/local`, `/opt`), so a volume never hides them and a redeploy never loses your work.

## Security model

- **One public port.** Only `$PORT` is reachable from the internet. On the workstation and OpenCode boxes that port is
  Caddy. Every path except `GET /healthz` needs HTTP basic auth, with a bcrypt hash computed at boot from the password
  variable. On the T3 box the port is `t3 serve`, which only accepts browsers paired with a one-time token.
- **Cross-site requests are refused.** Browsers resend cached basic-auth credentials, so Caddy rejects every
  cross-site request (`Sec-Fetch-Site: cross-site`) except plain top-level navigations, and ttyd checks the WebSocket
  `Origin` (`-O`).
- **No root at runtime.** The entrypoint starts as root only to fix volume ownership. It then starts ttyd,
  code-server, OpenCode and T3 Code as the unprivileged user `dev` (uid 1000), and Caddy as its own system user. The
  login password is removed from the environment before any of them start. `dev` has no sudo. For root, use
  `railway ssh`, which goes through your Railway account.
- **Optional SSH (workstation only):** if `SSH_PUBLIC_KEY` is set, sshd listens on 2222 with key auth for `dev` only.
  Password and root login are off. It is not public until you add a TCP proxy for port 2222 yourself.
- **Pinned supply chain.** The base image is pinned by digest. Node, Caddy, uv, gh, ttyd, code-server, OpenCode and
  T3 Code are fixed versions checked against SHA-256 sums. Claude Code and Codex install with `npm ci` from a committed
  lockfile.

Agents can still do anything `dev` can do, including read your code, use your agent logins and reach the internet.
Treat the box like your laptop.

## Use it on Railway

Deploy one of the templates. Each one sets the service's Dockerfile path, a volume at `/home/dev`, the healthcheck and
a generated password. Each template README explains first login.

To run it from this repo by hand:

1. Create a service from this repo.
2. Set the Dockerfile path (Settings → Build) to `boxes/<box>/Dockerfile`.
3. Attach a volume at `/home/dev`.
4. Set the box's password variable (`WORKSTATION_PASSWORD` or `OPENCODE_SERVER_PASSWORD`), at least 12 characters.
5. Generate a domain on port 8080.
6. Set the healthcheck path to `/healthz`. For the T3 box, use `/.well-known/t3/environment` instead.

### Variables

| Variable | Box | Default | Meaning |
|---|---|---|---|
| `WORKSTATION_PASSWORD` | workstation | — (required) | Basic-auth password |
| `WORKSTATION_USER` | workstation | `dev` | Basic-auth user name |
| `ENABLE_CODE_SERVER` | workstation | `true` | Serve VS Code at `/code/` |
| `SSH_PUBLIC_KEY` | workstation | — | Enables sshd on 2222 for these keys (newline or `;` separated) |
| `OPENCODE_SERVER_PASSWORD` | opencode | — (required) | Password for the web UI and API |
| `OPENCODE_SERVER_USERNAME` | opencode | `opencode` | User name for the web UI and API |
| `ANTHROPIC_API_KEY`, `OPENAI_API_KEY`, `OPENROUTER_API_KEY` | all | — | Passed through to the agents |
| `TZ` | all | `UTC` | Time zone |
| `GIT_AUTHOR_NAME`, `GIT_AUTHOR_EMAIL` | all | — | Git identity (also used as committer) |

## Local build

```bash
docker build -f boxes/workstation/Dockerfile -t workstation .
docker run --rm -p 8080:8080 -e WORKSTATION_PASSWORD=change-me-please -v ws-home:/home/dev workstation
# open http://localhost:8080 (user: dev)
```

## Updating pins

All versions and checksums are `ARG`s at the top of `Dockerfile`. To change one:

1. Edit the version and both checksums (amd64 and arm64) from the project's release page or `SHA256SUMS`.
2. For Claude Code and Codex, edit `agents/package.json`, then run `npm install --package-lock-only` in `agents/`.
3. Run `scripts/sync-dockerfiles.sh` to regenerate `boxes/*/Dockerfile`. CI fails when they are out of sync.

## License

MIT. The bundled tools keep their own licenses.

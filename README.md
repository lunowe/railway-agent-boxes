# railway-agent-boxes

Cloud boxes for coding agents, built for [Railway](https://railway.com). One Ubuntu 24.04 base,
three images:

| Box | Dockerfile | What you get | Front door |
|---|---|---|---|
| **AI Coding Workstation** | `boxes/workstation/Dockerfile` | Browser terminal (ttyd + tmux) and VS Code in the browser (code-server) with Claude Code, Codex and OpenCode installed | Caddy basic auth |
| **T3 Code Server (Community)** | `boxes/t3code/Dockerfile` | The official [T3 Code](https://github.com/pingdotgg/t3code) `t3` server, plus Claude Code, Codex and OpenCode | T3 Code's own pairing auth; a password-protected pairing page |
| **OpenCode Server** | `boxes/opencode/Dockerfile` | `opencode serve` (web UI + API) | Caddy basic auth (OpenCode's own auth gets an internal credential) |

The T3 Code box is an unofficial community build. It is not affiliated with or endorsed by T3 Tools, Inc.,
and it runs the official MIT-licensed `t3` release unmodified.

Everything a user creates lives in `/home/dev`, which is meant to be a persistent volume. Tools live outside it
(`/usr/local`, `/opt`), so a volume never hides them and a redeploy never loses your work.

## Security model

- **One public port.** Only `$PORT` is reachable from the internet, and Caddy owns it. `GET /healthz` answers
  without auth and reports ready only after the backends listen. On the workstation and OpenCode boxes, every other
  path needs HTTP basic auth. Caddy compares the whole `Authorization` header with the expected value, so a wrong
  guess costs no password hashing and a flood of guesses can't starve the box. The expected value is readable only
  by root and Caddy. Caddy strips the browser's
  `Authorization` header before proxying, so the public password never reaches a backend, a preview app or anything
  running as `dev`. OpenCode's own API auth gets a random internal credential generated at boot.
- **T3 Code pairs through a page, not the logs.** T3 Code's routes pass through untouched and only accept browsers
  paired with a one-time token. `t3 serve` prints a pairing token at startup, and the box drops it (with the pairing
  link and QR code) from the deploy logs. To pair, open `/agent-box/pair`, log in as `admin` with the
  `T3_PAIRING_PASSWORD` variable and click **Pair this browser**. Only that same-origin POST mints a token, so a link
  from another site can't. The token is one-time, lasts 5 minutes, and the page redirects into T3's pairing
  screen.
  T3's public discovery route `/.well-known/t3/environment` reveals its environment ID, host label, version,
  platform and feature flags, but no credentials.
- **Cross-site requests are refused.** Browsers resend cached basic-auth credentials, so Caddy rejects every
  cross-site and same-site request (`Sec-Fetch-Site`) to authenticated paths except top-level document navigations,
  and ttyd checks the WebSocket `Origin` (`-O`).
- **No root at runtime.** The entrypoint starts as root and only chowns the volume's mount point. Everything inside
  `/home/dev` is created as `dev`, so root never follows a path `dev` controls. Root keeps a PATH without
  `dev`-writable directories. ttyd, code-server, OpenCode and T3 Code run as the unprivileged user `dev` (uid 1000),
  and Caddy runs as its own system user. The login password is removed from the environment before any of them start.
  `dev` has no sudo. For root, use `railway ssh`, which goes through your Railway account.
- **Optional SSH (workstation only):** if `SSH_PUBLIC_KEY` is set, sshd listens on 2222 with key auth for `dev` only.
  Password and root login are off. It is not public until you add a TCP proxy for port 2222 yourself. The host key
  is created fresh, root-only, on every start, so `dev` (and agents) can never read it. Check the fingerprint in the
  deploy logs, and expect a new key after each redeploy.
- **Pinned supply chain.** The base image is pinned by digest. Node, Caddy, uv, gh, ttyd, code-server, OpenCode and
  T3 Code are fixed versions checked against SHA-256 sums. Claude Code and Codex install with `npm ci` from a committed
  lockfile, and CI actions are pinned by commit SHA. Ubuntu packages come from the archive at build time.

Agents can still do anything `dev` can do, including read your code, use your agent logins and reach the internet.
Treat the box like your laptop.

## Use it on Railway

Deploy one of the templates. Each one sets the service's Dockerfile path, a volume at `/home/dev`, the healthcheck and
a generated password. Each template README explains first login.

To run it from this repo by hand:

1. Create a service from this repo.
2. Set the Dockerfile path (Settings → Build) to `boxes/<box>/Dockerfile`.
3. Attach a volume at `/home/dev`.
4. Set the box's password variable (`WORKSTATION_PASSWORD`, `OPENCODE_SERVER_PASSWORD` or `T3_PAIRING_PASSWORD`).
   Use a single line of 12–72 bytes.
5. Generate a domain on port 8080.
6. Set the healthcheck path to `/healthz`.

### Variables

| Variable | Box | Default | Meaning |
|---|---|---|---|
| `WORKSTATION_PASSWORD` | workstation | — (required) | Basic-auth password |
| `WORKSTATION_USER` | workstation | `dev` | Basic-auth user name |
| `ENABLE_CODE_SERVER` | workstation | `true` | Serve VS Code at `/code/` |
| `SSH_PUBLIC_KEY` | workstation | — | Enables sshd on 2222 for these keys (newline or `;` separated) |
| `OPENCODE_SERVER_PASSWORD` | opencode | — (required) | Password for the web UI and API |
| `OPENCODE_SERVER_USERNAME` | opencode | `opencode` | User name for the web UI and API |
| `T3_PAIRING_PASSWORD` | t3code | — (required) | Password for the `/agent-box/pair` page |
| `T3_PAIRING_USER` | t3code | `admin` | User name for the pairing page |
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
4. Run `scripts/smoke-test.sh <image> <box>` against a local build. CI runs it for all three boxes.

## License

MIT. The bundled tools keep their own licenses.

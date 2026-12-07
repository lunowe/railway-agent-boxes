// Loopback-only helper for the T3 Code box. Caddy forwards /agent-box/pair here only
// after basic auth. GET shows a confirmation page; only a same-origin POST from that page
// mints a short-lived one-time T3 pairing token (`t3 pair`, running as dev) and redirects
// the browser to T3's own pairing page. A link from another site can't mint anything.
import http from "node:http";
import { execFile } from "node:child_process";

const LISTEN_PORT = 3774;
const PATH = "/agent-box/pair";
let inFlight = false;

const html = (title, body) =>
  `<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width">` +
  `<title>${title}</title><body style="font:16px/1.5 system-ui;max-width:34rem;margin:4rem auto;padding:0 1rem">` +
  `<h1 style="font-size:1.3rem">${title}</h1>${body}</body></html>`;

const confirmPage = html(
  "Pair this browser with T3 Code",
  `<p>This creates a one-time pairing token for <strong>this browser</strong> and opens T3 Code.
   Only continue if you opened this page yourself.</p>
   <form method="post" action="${PATH}"><button type="submit" style="font:inherit;padding:.5rem 1rem">Pair this browser</button></form>`,
);

function send(res, status, body, extra = {}) {
  res.writeHead(status, {
    "content-type": "text/html; charset=utf-8",
    "cache-control": "no-store",
    "x-frame-options": "DENY",
    "referrer-policy": "same-origin",
    "content-security-policy": "default-src 'none'; style-src 'unsafe-inline'; form-action 'self'; frame-ancestors 'none'",
    ...extra,
  });
  res.end(body);
}

// The browser must say the POST came from this same origin: Sec-Fetch-Site when it
// sends one, otherwise an Origin header naming this host.
function sameOrigin(req) {
  const site = req.headers["sec-fetch-site"];
  if (site !== undefined) return site === "same-origin";
  const origin = req.headers.origin;
  if (!origin) return false;
  try {
    return new URL(origin).host === req.headers.host;
  } catch {
    return false;
  }
}

http
  .createServer((req, res) => {
    const path = (req.url || "").split("?")[0];
    if (path !== PATH) return send(res, 404, html("Not found", ""));
    if (req.method === "GET" || req.method === "HEAD") return send(res, 200, req.method === "GET" ? confirmPage : "");
    if (req.method !== "POST") return send(res, 405, html("Method not allowed", ""), { allow: "GET, HEAD, POST" });
    if (!sameOrigin(req)) return send(res, 403, html("Cross-site request blocked", ""));
    req.resume();
    if (inFlight) return send(res, 429, html("Busy", "<p>Another pairing is in progress. Go back and try again.</p>"));
    inFlight = true;
    execFile(
      "t3",
      ["pair", "--ttl", "5m", "--label", "Browser (agent-box pairing page)"],
      { timeout: 30_000, maxBuffer: 1 << 20 },
      (err, stdout) => {
        inFlight = false;
        const match = /Token:\s*([A-Za-z0-9_-]{6,})/.exec(stdout || "");
        if (err || !match) {
          // Never log t3's output: it may contain the token.
          const why = err ? `exit ${err.code ?? "?"}${err.signal ? ` signal ${err.signal}` : ""}` : "no token in output";
          console.error(`[agent-box] pairing failed (${why})`);
          return send(res, 502, html("Could not create a pairing token", "<p>Check the deploy logs, then try again.</p>"));
        }
        send(res, 303, "", { location: `/pair#token=${match[1]}` });
      },
    );
  })
  .listen(LISTEN_PORT, "127.0.0.1", () => console.log("[agent-box] pairing page ready"));

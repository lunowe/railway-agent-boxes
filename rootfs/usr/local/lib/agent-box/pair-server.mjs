// Loopback-only helper for the T3 Code box. Caddy sends GET /agent-box/pair here only
// after basic auth. It mints a short-lived one-time T3 pairing token with `t3 pair`
// (running as dev) and redirects the browser to T3's own pairing page.
import http from "node:http";
import { execFile } from "node:child_process";

const LISTEN_PORT = 3774;
let inFlight = false;

const page = (status, title, body) => [
  status,
  { "content-type": "text/html; charset=utf-8", "cache-control": "no-store" },
  `<!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width">` +
    `<title>${title}</title><body style="font:16px system-ui;max-width:36rem;margin:4rem auto;padding:0 1rem">` +
    `<h1 style="font-size:1.3rem">${title}</h1>${body}</body>`,
];

http
  .createServer((req, res) => {
    const send = ([status, headers, body]) => res.writeHead(status, headers).end(body);
    const path = (req.url || "").split("?")[0];
    if (path !== "/agent-box/pair" || (req.method !== "GET" && req.method !== "HEAD")) {
      return send(page(404, "Not found", ""));
    }
    if (inFlight) return send(page(429, "Busy", "<p>Another pairing is in progress. Reload in a moment.</p>"));
    inFlight = true;
    execFile(
      "t3",
      ["pair", "--ttl", "5m", "--label", "Browser (agent-box pairing page)"],
      { timeout: 30_000, maxBuffer: 1 << 20 },
      (err, stdout, stderr) => {
        inFlight = false;
        const match = /Token:\s*([A-Za-z0-9_-]{6,})/.exec(`${stdout}\n${stderr}`);
        if (err || !match) {
          console.error(`[agent-box] pairing failed: ${err ? err.message : "no token in t3 output"}`);
          return send(page(502, "Could not create a pairing token", "<p>Check the deploy logs, then reload.</p>"));
        }
        res.writeHead(303, { location: `/pair#token=${match[1]}`, "cache-control": "no-store" }).end();
      },
    );
  })
  .listen(LISTEN_PORT, "127.0.0.1", () => console.log(`[agent-box] pairing page ready`));

// Development only. Keep the Flutter shell and local API on one loopback origin.
import { createServer, request } from "node:http";
import { stat, realpath } from "node:fs/promises";
import { createReadStream } from "node:fs";
import { extname, join, sep } from "node:path";
import { fileURLToPath } from "node:url";

const root = await realpath(
  process.argv[2] ??
    fileURLToPath(new URL("../apps/mobile/build/web/", import.meta.url)),
);
await stat(join(root, "flutter_bootstrap.js"));
const host = "127.0.0.1:3110";
const types = {
  ".html": "text/html; charset=utf-8",
  ".css": "text/css",
  ".js": "text/javascript",
  ".mjs": "text/javascript",
  ".json": "application/json",
  ".wasm": "application/wasm",
  ".png": "image/png",
  ".ttf": "font/ttf",
  ".woff2": "font/woff2",
  ".svg": "image/svg+xml",
};
createServer(async (req, res) => {
  const reject = (code) => res.writeHead(code).end();
  res.setHeader("Cache-Control", "no-store");
  res.setHeader("X-Content-Type-Options", "nosniff");
  res.setHeader("X-Frame-Options", "DENY");
  if (
    req.headers.host !== host ||
    (req.headers.origin && req.headers.origin !== "http://" + host) ||
    (!(
      req.method === "GET" &&
      req.url === "/" &&
      req.headers["sec-fetch-mode"] === "navigate" &&
      req.headers["sec-fetch-dest"] === "document"
    ) &&
      req.headers["sec-fetch-site"] &&
      !["none", "same-origin"].includes(req.headers["sec-fetch-site"]))
  )
    return reject(403);
  if (req.url.startsWith("/api/v1/")) {
    const headers = {};
    for (const field of [
      "authorization",
      "content-type",
      "content-length",
      "idempotency-key",
      "accept",
    ]) {
      if (req.headers[field]) headers[field] = req.headers[field];
    }
    const upstream = request(
      {
        hostname: "127.0.0.1",
        port: 3100,
        path: req.url,
        method: req.method,
        headers,
      },
      (reply) => {
        res.writeHead(reply.statusCode, reply.headers);
        reply.pipe(res);
      },
    );
    upstream.setTimeout(30000, () => upstream.destroy());
    upstream.on("error", () => (res.headersSent ? res.destroy() : reject(502)));
    req.pipe(upstream);
    return;
  }
  if (!["GET", "HEAD"].includes(req.method)) return reject(405);
  try {
    const path = decodeURIComponent(req.url.split("?")[0]);
    if (
      path.includes(":") ||
      path.includes("\\") ||
      path.split("/").includes("..")
    )
      return reject(400);
    const file = await realpath(join(root, path === "/" ? "index.html" : path));
    if (!file.startsWith(root + sep) || !(await stat(file)).isFile())
      return reject(404);
    res.setHeader(
      "Content-Type",
      types[extname(file)] ?? "application/octet-stream",
    );
    createReadStream(file)
      .on("error", () => res.destroy())
      .pipe(res);
  } catch {
    return reject(404);
  }
}).listen(3110, "127.0.0.1", () =>
  console.log("Lefyi demo at http://" + host + "/"),
);

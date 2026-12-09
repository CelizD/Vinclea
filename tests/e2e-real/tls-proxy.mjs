// CI-only HTTPS front for the real end-to-end tests: the API only trusts an https origin, so the
// browser reaches the web app through this proxy with a throwaway self-signed certificate.
import { execFileSync } from "node:child_process";
import { mkdtempSync, readFileSync, rmSync } from "node:fs";
import { createServer } from "node:https";
import { request } from "node:http";
import { tmpdir } from "node:os";
import { join } from "node:path";
import process from "node:process";

const directory = mkdtempSync(join(tmpdir(), "vinclea-real-e2e-"));
execFileSync("openssl", ["req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "1", "-subj", "/CN=localhost",
  "-addext", "subjectAltName = DNS:localhost,IP:127.0.0.1", "-keyout", join(directory, "key.pem"), "-out", join(directory, "cert.pem")], { stdio: "ignore" });
const server = createServer({ key: readFileSync(join(directory, "key.pem")), cert: readFileSync(join(directory, "cert.pem")) }, (incoming, response) => {
  const outgoing = request({ host: "127.0.0.1", port: 3000, path: incoming.url, method: incoming.method, headers: incoming.headers }, (upstream) => {
    response.writeHead(upstream.statusCode ?? 502, upstream.headers);
    upstream.pipe(response);
  });
  outgoing.on("error", () => { response.statusCode = 502; response.end(); });
  incoming.pipe(outgoing);
});
const stop = () => { server.close(); rmSync(directory, { recursive: true, force: true }); process.exit(0); };
process.on("SIGTERM", stop);
process.on("SIGINT", stop);
server.listen(3443, "127.0.0.1");

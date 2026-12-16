// Test only: stands in for the update address, pointing at a release that isn't live yet.
import http from "node:http";
const base = `https://github.com/${process.env.GITHUB_REPOSITORY}/releases/download`, version = process.argv[2];
http.createServer((q, r) => r.writeHead(302, { location: base + q.url.replace("/latest/download/", `/v${version}/`).replace(/^\/download\//, "/") }).end()).listen(8099, "127.0.0.1");

#!/usr/bin/env node
// Serves marketing/ on localhost for testing Daily Debate (/debate) against a LOCAL API.
//
//   node scripts/serve-debate-local.mjs [port]     # default 8160, binds 127.0.0.1 only
//   open http://localhost:8160/debate.html?api=http://localhost:4100
//
// The shipped page's CSP allows only the production API. This server adds
// http://localhost:* and http://127.0.0.1:* to debate.html's connect-src as it
// serves it, so ?api= (honoured by debate.js only on a local host) can reach a
// mock server. Nothing on disk changes; trymercurius.com never gets these entries.
import { createServer } from 'node:http';
import { readFile } from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const SITE_DIR = path.join(path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..'), 'marketing');
const PORT = Number(process.argv[2]) || 8160;
const LOOPBACK = 'http://localhost:* http://127.0.0.1:*';
const TYPES = {
  '.html': 'text/html; charset=utf-8', '.js': 'text/javascript; charset=utf-8', '.css': 'text/css; charset=utf-8',
  '.svg': 'image/svg+xml', '.png': 'image/png', '.jpg': 'image/jpeg', '.webp': 'image/webp', '.ico': 'image/x-icon',
  '.json': 'application/json', '.woff2': 'font/woff2', '.xml': 'application/xml', '.txt': 'text/plain; charset=utf-8',
};

/** Adds the loopback origins to a page's CSP connect-src (exported for the test). */
export function withLoopbackCsp(html) {
  return html.replace(/(<meta http-equiv="Content-Security-Policy" content="[^"]*connect-src [^;"]*)/, `$1 ${LOOPBACK}`);
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  createServer(async (req, res) => {
    let rel;
    try { rel = decodeURIComponent(new URL(req.url, 'http://localhost').pathname); } catch { res.writeHead(400).end(); return; }
    if (rel.endsWith('/')) rel += 'index.html';
    const file = path.join(SITE_DIR, path.normalize(rel));
    if (!file.startsWith(SITE_DIR + path.sep)) { res.writeHead(403).end(); return; }
    try {
      let body = await readFile(file);
      if (path.basename(file) === 'debate.html') body = withLoopbackCsp(body.toString('utf8'));
      res.writeHead(200, { 'Content-Type': TYPES[path.extname(file)] || 'application/octet-stream', 'Cache-Control': 'no-store' });
      res.end(body);
    } catch {
      res.writeHead(404, { 'Content-Type': 'text/plain; charset=utf-8' }).end('Not found');
    }
  }).listen(PORT, '127.0.0.1', () => console.log(`marketing/ on http://localhost:${PORT} (debate.html with a loopback connect-src)`));
}

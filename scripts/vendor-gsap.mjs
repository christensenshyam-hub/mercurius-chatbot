#!/usr/bin/env node
// Vendors GSAP (core + ScrollTrigger) into the marketing site as first-party files, so the homepage
// loads no third-party script and no CDN: marketing/gsap.js and marketing/scrolltrigger.js are the
// pinned release's minified dist files, byte for byte (licence banners included). GSAP is NOT an npm
// dependency of this repo; this script is the only way it gets in.
//
//   node scripts/vendor-gsap.mjs            # fetch the pinned tarball, verify it, write the two files
//   node scripts/vendor-gsap.mjs --check    # exit 1 if the committed files aren't the pinned dist files
//
// --check always compares the committed files with the sha256 pinned below. It then re-derives those
// hashes from the pinned release's tarball (its npm integrity checked first): from the cache in
// $GSAP_TARBALL or <tmpdir>/mercurius-gsap/, else downloaded from the npm registry. Offline with no
// cached tarball, that second half prints a skip notice and the check still exits 0.
//
// To move to a new release: set VERSION and INTEGRITY (`npm view gsap@<v> dist.integrity`), run the
// script without --check, copy the two sha256 it prints into SHA256, then bump GSAP_V and
// SCROLLTRIGGER_V in build-site-chrome.mjs and re-run it.
import { createHash } from 'node:crypto';
import { existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { gunzipSync } from 'node:zlib';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const CHECK = process.argv.includes('--check');

const VERSION = '3.15.1';
const INTEGRITY = 'sha512-63yjWRFWj3QRP1UOuD8kcidCcy3nxb1mMRpwHr/xJRvPfm9GtWOXFAYUiL0ro1fgPq2nY53LR+98pAgy9BumBg==';
const TARBALL_URL = `https://registry.npmjs.org/gsap/-/gsap-${VERSION}.tgz`;
// Package path inside the tarball → file in marketing/ (lowercase single words: build-site-chrome's
// script regex and the marketing file allow-list both expect that).
const FILES = {
  'package/dist/gsap.min.js': 'marketing/gsap.js',
  'package/dist/ScrollTrigger.min.js': 'marketing/scrolltrigger.js',
};
const SHA256 = {
  'marketing/gsap.js': '3d1bea374ab1b703cc5c4105358eec63c4465efdc573931dc116e34a0a190c1b',
  'marketing/scrolltrigger.js': 'b5bb360661f478f0ff6ffa11500d8ce5e2b6aaf6f7288237cdca3aac9548035a',
};

const sha256 = (buf) => createHash('sha256').update(buf).digest('hex');
const cacheDir = path.join(os.tmpdir(), 'mercurius-gsap');
const cachePath = process.env.GSAP_TARBALL || path.join(cacheDir, `gsap-${VERSION}.tgz`);

/** The files in a .tgz, as { name: Buffer } (ustar: 512-byte headers, data padded to 512). */
function untar(tgz) {
  const tar = gunzipSync(tgz);
  const out = {};
  for (let off = 0; off + 512 <= tar.length;) {
    const header = tar.subarray(off, off + 512);
    if (header.every((b) => b === 0)) break;
    const str = (a, b) => header.subarray(a, b).toString('utf8').replace(/\0.*$/s, '');
    const prefix = str(345, 500);
    const name = prefix ? `${prefix}/${str(0, 100)}` : str(0, 100);
    const size = parseInt(str(124, 136).trim() || '0', 8);
    const type = String.fromCharCode(header[156] || 48);
    if (type === '0' || type === '\0') out[name] = tar.subarray(off + 512, off + 512 + size);
    off += 512 + Math.ceil(size / 512) * 512;
  }
  return out;
}

function verifyIntegrity(tgz) {
  const [algo, want] = INTEGRITY.split(/-(.*)/s);
  const got = createHash(algo).update(tgz).digest('base64');
  if (got !== want) throw new Error(`gsap-${VERSION}.tgz: ${algo} integrity mismatch (got ${got})`);
}

/** The pinned tarball: cached copy if present, else the registry. Null when offline. */
async function tarball({ allowOffline }) {
  if (existsSync(cachePath)) return readFileSync(cachePath);
  try {
    const res = await fetch(TARBALL_URL);
    if (!res.ok) throw new Error(`HTTP ${res.status}`);
    const buf = Buffer.from(await res.arrayBuffer());
    verifyIntegrity(buf);
    mkdirSync(path.dirname(cachePath), { recursive: true });
    writeFileSync(cachePath, buf);
    return buf;
  } catch (err) {
    if (allowOffline) return null;
    throw new Error(`couldn't fetch ${TARBALL_URL} (${err.message}); set GSAP_TARBALL to a downloaded copy`);
  }
}

let failed = false;
if (CHECK) {
  for (const [file, want] of Object.entries(SHA256)) {
    const abs = path.join(ROOT, file);
    if (!existsSync(abs)) { console.error(`${file}: missing (run node scripts/vendor-gsap.mjs)`); failed = true; continue; }
    const got = sha256(readFileSync(abs));
    if (got !== want) { console.error(`${file}: sha256 ${got} is not GSAP ${VERSION}'s ${want}`); failed = true; }
    else console.log(`${file}: GSAP ${VERSION} (sha256 matches the pin)`);
  }
  const tgz = await tarball({ allowOffline: true });
  if (!tgz) {
    console.log(`skip: offline and no cached gsap-${VERSION}.tgz, so the pinned hashes weren't re-derived from the release`);
  } else {
    verifyIntegrity(tgz);
    const files = untar(tgz);
    for (const [inPkg, file] of Object.entries(FILES)) {
      if (!files[inPkg]) { console.error(`gsap-${VERSION}.tgz has no ${inPkg}`); failed = true; continue; }
      const got = sha256(files[inPkg]);
      if (got !== SHA256[file]) { console.error(`${file}: the pin ${SHA256[file]} isn't ${inPkg} in the release (${got})`); failed = true; }
      else console.log(`${file}: the pin is ${inPkg} from gsap-${VERSION}.tgz (npm integrity verified)`);
    }
  }
} else {
  const tgz = await tarball({ allowOffline: false });
  verifyIntegrity(tgz);
  const files = untar(tgz);
  for (const [inPkg, file] of Object.entries(FILES)) {
    if (!files[inPkg]) throw new Error(`gsap-${VERSION}.tgz has no ${inPkg}`);
    if (!/^\/\*!\n \* (GSAP|ScrollTrigger) /.test(files[inPkg].toString('utf8', 0, 40))) throw new Error(`${inPkg}: licence banner missing`);
    writeFileSync(path.join(ROOT, file), files[inPkg]);
    const got = sha256(files[inPkg]);
    console.log(`${file}: wrote ${inPkg} from gsap-${VERSION} (${files[inPkg].length} bytes, sha256 ${got})`);
    if (got !== SHA256[file]) { console.error(`  update SHA256['${file}'] in this script to ${got}`); failed = true; }
  }
}
if (failed) process.exit(1);

#!/usr/bin/env node
// Vendors the homepage's motion libraries into the marketing site as first-party files, so the
// homepage loads no third-party script and no CDN:
//   - GSAP core + ScrollTrigger: marketing/gsap.js and marketing/scrolltrigger.js are the pinned
//     release's minified dist files, byte for byte (licence banners included).
//   - Lenis (smooth wheel scrolling on desktop): marketing/lenis.js is the pinned release's
//     dist/lenis.min.js with its MIT licence prepended as a banner (the dist file carries none) and
//     its trailing sourceMappingURL line dropped (no .map ships; marketing/ may not hold one).
// Neither is an npm dependency of this repo; this script is the only way they get in.
//
//   node scripts/vendor-gsap.mjs            # fetch the pinned tarballs, verify them, write the files
//   node scripts/vendor-gsap.mjs --check    # exit 1 if the committed files aren't the pinned files
//
// --check always compares the committed files with the sha256 pinned below. It then re-derives those
// hashes from each pinned release's tarball (its npm integrity checked first): from the cache in
// $GSAP_TARBALL / $LENIS_TARBALL or <tmpdir>/mercurius-gsap/, else downloaded from the npm registry.
// Offline with no cached tarball, that second half prints a skip notice and the check still exits 0.
//
// To move to a new release: set its version and integrity (`npm view <pkg>@<v> dist.integrity`), run
// the script without --check, copy the sha256 it prints into SHA256, then bump GSAP_V /
// SCROLLTRIGGER_V / LENIS_V in build-site-chrome.mjs and re-run it.
import { createHash } from 'node:crypto';
import { existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { gunzipSync } from 'node:zlib';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const CHECK = process.argv.includes('--check');

// GSAP's dist files start with their own licence banner; keep them as they are.
const asIs = (buf) => {
  if (!/^\/\*!\n \* (GSAP|ScrollTrigger) /.test(buf.toString('utf8', 0, 40))) throw new Error('GSAP licence banner missing');
  return buf;
};
// Lenis's minified dist has no banner: prepend the package's LICENSE (MIT asks for the notice in every
// copy) and drop the trailing source-map comment.
const withLicence = (version) => (buf, files) => {
  const licence = files['package/LICENSE'];
  if (!licence) throw new Error('lenis tarball has no package/LICENSE');
  const text = buf.toString('utf8').replace(/\n\/\/# sourceMappingURL=\S+\s*$/, '\n');
  if (text.includes('sourceMappingURL')) throw new Error('lenis.min.js: unexpected sourceMappingURL');
  const banner = `/*!\n * Lenis ${version} (https://github.com/darkroomengineering/lenis), dist/lenis.min.js\n *\n${
    licence.toString('utf8').trim().split('\n').map((l) => ` *${l ? ` ${l}` : ''}`).join('\n')}\n */\n`;
  return Buffer.from(banner + text, 'utf8');
};

// Package path inside each tarball → file in marketing/ (lowercase single words: build-site-chrome's
// script regex and the marketing file allow-list both expect that).
const PACKAGES = [
  {
    name: 'gsap',
    version: '3.15.1',
    integrity: 'sha512-63yjWRFWj3QRP1UOuD8kcidCcy3nxb1mMRpwHr/xJRvPfm9GtWOXFAYUiL0ro1fgPq2nY53LR+98pAgy9BumBg==',
    env: 'GSAP_TARBALL',
    files: {
      'package/dist/gsap.min.js': ['marketing/gsap.js', asIs],
      'package/dist/ScrollTrigger.min.js': ['marketing/scrolltrigger.js', asIs],
    },
  },
  {
    name: 'lenis',
    version: '1.3.31',
    integrity: 'sha512-tQ16oRM2xO2WfOVmXy/eWgPX/f44ew3qUg6TQsgegBz0KCxvTZzAQSVUFP2/M1J550JzsQ6zdHwSBJiQ8M66VQ==',
    env: 'LENIS_TARBALL',
    files: {
      'package/dist/lenis.min.js': ['marketing/lenis.js', withLicence('1.3.31')],
    },
  },
];
const SHA256 = {
  'marketing/gsap.js': '3d1bea374ab1b703cc5c4105358eec63c4465efdc573931dc116e34a0a190c1b',
  'marketing/scrolltrigger.js': 'b5bb360661f478f0ff6ffa11500d8ce5e2b6aaf6f7288237cdca3aac9548035a',
  'marketing/lenis.js': '4b41dee996e9eebca771659b86bfe2aec4267a677c67538c1dd103d0c3407cf5',
};

const sha256 = (buf) => createHash('sha256').update(buf).digest('hex');
const cacheDir = path.join(os.tmpdir(), 'mercurius-gsap');
const label = (pkg) => `${pkg.name}-${pkg.version}`;
const cachePath = (pkg) => process.env[pkg.env] || path.join(cacheDir, `${label(pkg)}.tgz`);
const tarballUrl = (pkg) => `https://registry.npmjs.org/${pkg.name}/-/${label(pkg)}.tgz`;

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

function verifyIntegrity(pkg, tgz) {
  const [algo, want] = pkg.integrity.split(/-(.*)/s);
  const got = createHash(algo).update(tgz).digest('base64');
  if (got !== want) throw new Error(`${label(pkg)}.tgz: ${algo} integrity mismatch (got ${got})`);
}

/** The pinned tarball: cached copy if present, else the registry. Null when offline. */
async function tarball(pkg, { allowOffline }) {
  const cached = cachePath(pkg);
  if (existsSync(cached)) return readFileSync(cached);
  try {
    const res = await fetch(tarballUrl(pkg));
    if (!res.ok) throw new Error(`HTTP ${res.status}`);
    const buf = Buffer.from(await res.arrayBuffer());
    verifyIntegrity(pkg, buf);
    mkdirSync(path.dirname(cached), { recursive: true });
    writeFileSync(cached, buf);
    return buf;
  } catch (err) {
    if (allowOffline) return null;
    throw new Error(`couldn't fetch ${tarballUrl(pkg)} (${err.message}); set ${pkg.env} to a downloaded copy`);
  }
}

let failed = false;
for (const pkg of PACKAGES) {
  if (CHECK) {
    for (const [file] of Object.values(pkg.files)) {
      const abs = path.join(ROOT, file);
      const want = SHA256[file];
      if (!existsSync(abs)) { console.error(`${file}: missing (run node scripts/vendor-gsap.mjs)`); failed = true; continue; }
      const got = sha256(readFileSync(abs));
      if (got !== want) { console.error(`${file}: sha256 ${got} is not the pinned ${label(pkg)} file ${want}`); failed = true; }
      else console.log(`${file}: ${label(pkg)} (sha256 matches the pin)`);
    }
  }
  const tgz = await tarball(pkg, { allowOffline: CHECK });
  if (!tgz) {
    console.log(`skip: offline and no cached ${label(pkg)}.tgz, so its pinned hashes weren't re-derived from the release`);
    continue;
  }
  verifyIntegrity(pkg, tgz);
  const files = untar(tgz);
  for (const [inPkg, [file, make]] of Object.entries(pkg.files)) {
    if (!files[inPkg]) { console.error(`${label(pkg)}.tgz has no ${inPkg}`); failed = true; continue; }
    const out = make(files[inPkg], files);
    const got = sha256(out);
    if (CHECK) {
      if (got !== SHA256[file]) { console.error(`${file}: the pin ${SHA256[file]} isn't ${inPkg} from the release (${got})`); failed = true; }
      else console.log(`${file}: the pin is ${inPkg} from ${label(pkg)}.tgz (npm integrity verified)`);
    } else {
      writeFileSync(path.join(ROOT, file), out);
      console.log(`${file}: wrote ${inPkg} from ${label(pkg)} (${out.length} bytes, sha256 ${got})`);
      if (got !== SHA256[file]) { console.error(`  update SHA256['${file}'] in this script to ${got}`); failed = true; }
    }
  }
}
if (failed) process.exit(1);

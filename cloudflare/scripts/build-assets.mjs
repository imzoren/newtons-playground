/**
 * Inline the teacher dashboard's static bundle into the Worker.
 *
 * ## WHY THIS IS A BUILD STEP
 *
 * The dashboard is a small static bundle with NO build step and NO dependency -
 * index.html, app.js, app.css and the brand images, served as-is. That is a
 * property worth keeping, because it is what makes `default-src 'self'` cost
 * nothing: the page has no inline script, no inline style and no on* handler
 * to allow.
 *
 * So rather than introduce a bundler, this script copies those files into a
 * generated ES module. The dashboard files themselves are never modified, never
 * minified, and never re-authored - they are the same bytes the local backend
 * serves, behind the same security headers.
 *
 * ## TEXT AND BINARY
 *
 * The text files are inlined as strings. The brand images are PNG and ICO
 * files, which are NOT text, so they are inlined as base64 in a second table
 * and the router decodes them on the way out. The alternative - a `data:` URL
 * in the HTML - would need `img-src 'data:`, which weakens the Content-
 * Security-Policy for every image on the page to save a few kilobytes.
 *
 * ## WHY NOT AN ASSETS BINDING
 *
 * Wrangler can serve a static directory from the Worker. That is the more modern
 * route and it would remove this step entirely. It was not chosen here because it
 * couples the dashboard's serving to the Worker runtime's asset manifest, and the
 * local backend's dashboard has served correctly for the whole project through an
 * ordinary response path. Keeping the same path means a divergence between the
 * local dashboard and the cloud dashboard is a difference in this module and
 * nowhere else.
 *
 * Run: `npm run build:assets`. Wrangler does not run it automatically, because a
 * build step that rewrites a tracked file on every deploy makes `git status`
 * useless. Run it explicitly and commit the result.
 */

import { readFileSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const HERE = dirname(fileURLToPath(import.meta.url));
const SOURCE = join(HERE, '..', '..', 'backend', 'app', 'static', 'dashboard');
const TARGET = join(HERE, '..', 'src', 'assets.js');

// The allow-list is the same one `backend/app/server.py:_ASSET_TYPES` enforces,
// and the same one the LAN proxy's edge allow-list uses. Notably absent:
// `logo.svg.import`, a Godot resource sidecar that has no business being
// fetchable, and any extension not listed here.
const FILES = [
  { name: 'index.html', type: 'text/html; charset=utf-8' },
  { name: 'app.js', type: 'application/javascript; charset=utf-8' },
  { name: 'app.css', type: 'text/css; charset=utf-8' },
  { name: 'favicon.svg', type: 'image/svg+xml' },
];

// The brand images. These are the project's own artwork - the app icon and
// the wordmark lockup - and they are binary, so they travel as base64.
const BINARY_FILES = [
  { name: 'logo.png', type: 'image/png' },
  { name: 'brandmark.png', type: 'image/png' },
  { name: 'mascot_cutout.png', type: 'image/png' },
  { name: 'favicon.ico', type: 'image/x-icon' },
  { name: 'favicon-32x32.png', type: 'image/png' },
  { name: 'favicon-16x16.png', type: 'image/png' },
  { name: 'apple-touch-icon.png', type: 'image/png' },
];

const GENERATED_HEADER = `/**
 * GENERATED FILE - DO NOT EDIT.
 *
 * Produced by cloudflare/scripts/build-assets.mjs from
 * backend/app/static/dashboard/. Run \`npm run build:assets\` in the cloudflare
 * directory after changing a dashboard file.
 *
 * These are the same bytes the local backend serves from the same source files,
 * behind the same security headers, with no bundler and no minifier in between.
 */

export const ASSETS = {
`;

function main() {
  const parts = [GENERATED_HEADER];
  const types = [];

  for (const file of FILES) {
    const raw = readFileSync(join(SOURCE, file.name));
    const text = raw.toString('utf8');
    // A round-trip guard: a dashboard file that is not valid UTF-8 would be
    // silently mangled by `toString`, and the mangling would show up as a broken
    // page in production rather than as a build failure here.
    if (!Buffer.from(text, 'utf8').equals(raw)) {
      throw new Error(`${file.name} is not valid UTF-8; refusing to inline it`);
    }
    parts.push(`  ${JSON.stringify(file.name)}: ${JSON.stringify(text)},\n`);
    types.push(`  ${JSON.stringify(file.name)}: ${JSON.stringify(file.type)},`);
  }

  parts.push('};\n\nexport const CONTENT_TYPES = {\n');
  parts.push(types.join('\n'));
  parts.push('\n};\n');

  // The binary table. Base64 is the only safe way to put a PNG inside a
  // JavaScript module without an encoding that has to be undone exactly.
  parts.push('\nexport const ASSET_BINARIES = {\n');
  const binaryTypes = [];
  for (const file of BINARY_FILES) {
    const encoded = readFileSync(join(SOURCE, file.name)).toString('base64');
    parts.push(`  ${JSON.stringify(file.name)}: ${JSON.stringify(encoded)},\n`);
    binaryTypes.push(`  ${JSON.stringify(file.name)}: ${JSON.stringify(file.type)},`);
  }
  parts.push('};\n\nexport const BINARY_CONTENT_TYPES = {\n');
  parts.push(binaryTypes.join('\n'));
  parts.push('\n};\n');

  const out = parts.join('');
  let previous = null;
  try {
    previous = readFileSync(TARGET, 'utf8');
  } catch {
    previous = null;
  }
  if (previous === out) {
    console.log('build:assets - up to date');
    return;
  }
  writeFileSync(TARGET, out, 'utf8');
  const total = FILES.reduce((sum, f) => sum + readFileSync(join(SOURCE, f.name)).length, 0);
  console.log(`build:assets - wrote src/assets.js (${FILES.length} text + `
    + `${BINARY_FILES.length} binary files, ${total} bytes of text)`);
}

main();

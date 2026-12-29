// Exercise the actual GitHub release lookup before merge, or the deployed site by default.
import assert from 'node:assert/strict';
import { createWorker } from './src/worker.mjs';

const candidate = process.argv.includes('--candidate');
const origin = 'https://getschnaps.com';
const signal = AbortSignal.timeout(45_000);
const worker = createWorker((url, options) => fetch(url, { ...options, signal }));

async function request(path, method) {
  const req = new Request(origin + path, { method, redirect: 'manual', signal });
  if (!candidate) return fetch(req);
  return worker.fetch(req, {}, {});
}

const link = '/download?source=hero';
const redirect = await request(link, 'GET');
assert.equal(redirect.status, 302, `${link} returned HTTP ${redirect.status} instead of the installer redirect`);
const path = redirect.headers.get('location') ?? '';
const match = /^\/updates\/artifacts\/v?(\d+\.\d+\.\d+)\/(Schnaps-\1\.dmg)\?source=hero$/.exec(path);
assert.ok(match, `Unexpected stable download location: ${path}`);
if (process.env.EXPECTED_RELEASE) {
  assert.equal(match[1], process.env.EXPECTED_RELEASE.replace(/^v/, ''), 'Download still points to a different release');
}

// A HEAD request checks the final asset without starting a transfer or recording a download.
const installer = await request(path, 'HEAD');
assert.equal(installer.status, 200, `${path} returned HTTP ${installer.status}`);
assert.equal(installer.headers.get('content-disposition'), `attachment; filename="${match[2]}"`);
const size = Number(installer.headers.get('content-length'));
assert.ok(Number.isSafeInteger(size) && size > 0, `Missing or empty installer at ${path}`);
console.log(`${candidate ? 'Candidate Worker' : origin} → ${path} → HTTP 200 (${size} bytes)`);

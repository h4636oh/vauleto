// QR round trip: encode with src/qr.js, render PNG, decode with zbarimg.
// Usage: node extension/test/qr_test.mjs
import { execFileSync } from 'node:child_process';
import { mkdtempSync, writeFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { encodeQr } from '../src/qr.js';
import { qrToPng } from './png.mjs';

const dir = mkdtempSync(join(tmpdir(), 'vauleto-qr-'));
let failures = 0;
let count = 0;

function check(text, opts = {}) {
  const qr = encodeQr(text, opts);
  const file = join(dir, `qr-${count++}.png`);
  writeFileSync(file, qrToPng(qr));
  let out = '';
  try {
    out = execFileSync('zbarimg', ['--raw', '-q', '-Sbinary', file]).toString('utf8');
  } catch (e) {
    out = `<zbarimg failed: ${e.status}>`;
  }
  // zbarimg appends a newline after each symbol.
  const got = out.endsWith('\n') ? out.slice(0, -1) : out;
  const ok = got === text;
  if (!ok) failures++;
  console.log(`${ok ? 'ok  ' : 'FAIL'} v${qr.version} mask${qr.mask} len=${new TextEncoder().encode(text).length}` +
    (ok ? '' : `\n  want ${JSON.stringify(text)}\n  got  ${JSON.stringify(got)}`));
}

const b64 = (n) => Buffer.from(Array.from({ length: n }, (_, i) => (i * 37 + 11) & 255)).toString('base64url');
const pairing = `vauleto-pair:2:${b64(32)}:${b64(32)}:${encodeURIComponent('Firefox on Linux')}`;

check('hello');
check(pairing);
// Every mask on the real payload size.
for (let m = 0; m < 8; m++) check(pairing, { mask: m });
// Sizes spanning versions 1..20 (byte capacities at level M).
for (const len of [1, 14, 15, 26, 42, 62, 84, 106, 122, 152, 180, 213, 251, 287, 331, 362, 412, 450, 504, 560, 624, 666]) {
  let s = '';
  for (let i = 0; s.length < len; i++) s += 'abcdefghijklmnopqrstuvwxyz0123456789-_:%'[(i * 7) % 40];
  check(s);
}
check('Ünïcødé ✓ name: Café');

rmSync(dir, { recursive: true, force: true });
console.log(failures === 0 ? `PASS (${count} codes decoded by zbarimg)` : `${failures} FAILED`);
process.exit(failures === 0 ? 0 : 1);

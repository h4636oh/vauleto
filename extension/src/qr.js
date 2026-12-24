// Minimal QR Code encoder (ISO/IEC 18004), written for Vauleto Link.
// Byte mode only, error correction level M, versions 1-20 (up to 666 bytes),
// automatic mask selection by the standard penalty rules.
// No dependencies; works in browsers and Node.

// --- GF(256) arithmetic, primitive polynomial x^8+x^4+x^3+x^2+1 (0x11D) ---
const EXP = new Uint8Array(512);
const LOG = new Uint8Array(256);
{
  let x = 1;
  for (let i = 0; i < 255; i++) {
    EXP[i] = x;
    LOG[x] = i;
    x <<= 1;
    if (x & 0x100) x ^= 0x11d;
  }
  for (let i = 255; i < 512; i++) EXP[i] = EXP[i - 255];
}
const gfMul = (a, b) => (a === 0 || b === 0 ? 0 : EXP[LOG[a] + LOG[b]]);

function rsGenerator(degree) {
  let poly = [1];
  for (let i = 0; i < degree; i++) {
    const next = new Array(poly.length + 1).fill(0);
    for (let j = 0; j < poly.length; j++) {
      next[j] ^= poly[j];
      next[j + 1] ^= gfMul(poly[j], EXP[i]);
    }
    poly = next;
  }
  return poly;
}

function rsRemainder(data, degree) {
  const gen = rsGenerator(degree);
  const res = new Uint8Array(data.length + degree);
  res.set(data);
  for (let i = 0; i < data.length; i++) {
    const c = res[i];
    if (c === 0) continue;
    for (let j = 0; j < gen.length; j++) res[i + j] ^= gfMul(gen[j], c);
  }
  return res.slice(data.length);
}

// --- Version tables, level M: [ecPerBlock, g1Blocks, g1Data, g2Blocks, g2Data] ---
const BLOCKS_M = [
  null,
  [10, 1, 16, 0, 0], [16, 1, 28, 0, 0], [26, 1, 44, 0, 0], [18, 2, 32, 0, 0],
  [24, 2, 43, 0, 0], [16, 4, 27, 0, 0], [18, 4, 31, 0, 0], [22, 2, 38, 2, 39],
  [22, 3, 36, 2, 37], [26, 4, 43, 1, 44], [30, 1, 50, 4, 51], [22, 6, 36, 2, 37],
  [22, 8, 37, 1, 38], [24, 4, 40, 5, 41], [24, 5, 41, 5, 42], [28, 7, 45, 3, 46],
  [28, 10, 46, 1, 47], [26, 9, 43, 4, 44], [26, 3, 44, 11, 45], [26, 3, 41, 13, 42],
];

const ALIGN = [
  null, [], [6, 18], [6, 22], [6, 26], [6, 30], [6, 34], [6, 22, 38], [6, 24, 42],
  [6, 26, 46], [6, 28, 50], [6, 30, 54], [6, 32, 58], [6, 34, 62], [6, 26, 46, 66],
  [6, 26, 48, 70], [6, 26, 50, 74], [6, 30, 54, 78], [6, 30, 56, 82], [6, 30, 58, 86],
  [6, 34, 62, 90],
];

export const MAX_VERSION = 20;

function dataCapacity(v) {
  const [, b1, d1, b2, d2] = BLOCKS_M[v];
  return b1 * d1 + b2 * d2;
}

class BitBuffer {
  constructor() { this.bits = []; }
  put(value, length) {
    for (let i = length - 1; i >= 0; i--) this.bits.push((value >>> i) & 1);
  }
}

function chooseVersion(byteLength) {
  for (let v = 1; v <= MAX_VERSION; v++) {
    const countBits = v < 10 ? 8 : 16;
    if (4 + countBits + byteLength * 8 <= dataCapacity(v) * 8) return v;
  }
  throw new RangeError('QR payload too long');
}

function encodeCodewords(bytes, v) {
  const cap = dataCapacity(v);
  const bb = new BitBuffer();
  bb.put(0b0100, 4);
  bb.put(bytes.length, v < 10 ? 8 : 16);
  for (const b of bytes) bb.put(b, 8);
  bb.put(0, Math.min(4, cap * 8 - bb.bits.length));
  while (bb.bits.length % 8 !== 0) bb.bits.push(0);
  const data = [];
  for (let i = 0; i < bb.bits.length; i += 8) {
    let byte = 0;
    for (let j = 0; j < 8; j++) byte = (byte << 1) | bb.bits[i + j];
    data.push(byte);
  }
  for (let pad = 0xec; data.length < cap; pad ^= 0xec ^ 0x11) data.push(pad);

  const [ec, b1, d1, b2, d2] = BLOCKS_M[v];
  const blocks = [];
  let k = 0;
  for (let i = 0; i < b1 + b2; i++) {
    const len = i < b1 ? d1 : d2;
    const d = Uint8Array.from(data.slice(k, k + len));
    k += len;
    blocks.push({ d, e: rsRemainder(d, ec) });
  }
  const out = [];
  const maxD = Math.max(d1, d2);
  for (let i = 0; i < maxD; i++) for (const b of blocks) if (i < b.d.length) out.push(b.d[i]);
  for (let i = 0; i < ec; i++) for (const b of blocks) out.push(b.e[i]);
  return out;
}

const MASKS = [
  (x, y) => (x + y) % 2 === 0,
  (x, y) => y % 2 === 0,
  (x) => x % 3 === 0,
  (x, y) => (x + y) % 3 === 0,
  (x, y) => (Math.floor(x / 3) + Math.floor(y / 2)) % 2 === 0,
  (x, y) => ((x * y) % 2) + ((x * y) % 3) === 0,
  (x, y) => (((x * y) % 2) + ((x * y) % 3)) % 2 === 0,
  (x, y) => (((x + y) % 2) + ((x * y) % 3)) % 2 === 0,
];

class Matrix {
  constructor(v) {
    this.v = v;
    this.size = 17 + 4 * v;
    this.mod = Array.from({ length: this.size }, () => new Array(this.size).fill(false));
    this.fn = Array.from({ length: this.size }, () => new Array(this.size).fill(false));
  }
  setFn(x, y, dark) {
    this.mod[y][x] = dark;
    this.fn[y][x] = true;
  }
  clone() {
    const m = new Matrix(this.v);
    m.mod = this.mod.map((r) => r.slice());
    m.fn = this.fn.map((r) => r.slice());
    return m;
  }
}

function drawFunctionPatterns(m) {
  const n = m.size;
  for (let i = 0; i < n; i++) {
    m.setFn(6, i, i % 2 === 0);
    m.setFn(i, 6, i % 2 === 0);
  }
  const finder = (cx, cy) => {
    for (let dy = -4; dy <= 4; dy++) {
      for (let dx = -4; dx <= 4; dx++) {
        const x = cx + dx, y = cy + dy;
        if (x < 0 || y < 0 || x >= n || y >= n) continue;
        const d = Math.max(Math.abs(dx), Math.abs(dy));
        m.setFn(x, y, d !== 2 && d !== 4);
      }
    }
  };
  finder(3, 3);
  finder(n - 4, 3);
  finder(3, n - 4);
  const pos = ALIGN[m.v];
  const last = pos.length - 1;
  for (let i = 0; i < pos.length; i++) {
    for (let j = 0; j < pos.length; j++) {
      if ((i === 0 && j === 0) || (i === 0 && j === last) || (i === last && j === 0)) continue;
      for (let dy = -2; dy <= 2; dy++) {
        for (let dx = -2; dx <= 2; dx++) {
          m.setFn(pos[i] + dx, pos[j] + dy, Math.max(Math.abs(dx), Math.abs(dy)) !== 1);
        }
      }
    }
  }
  drawFormatBits(m, 0); // reserve; real bits drawn after masking
  if (m.v >= 7) {
    let rem = m.v;
    for (let i = 0; i < 12; i++) rem = (rem << 1) ^ ((rem >>> 11) * 0x1f25);
    const bits = (m.v << 12) | rem;
    for (let i = 0; i < 18; i++) {
      const bit = ((bits >>> i) & 1) === 1;
      const a = n - 11 + (i % 3);
      const b = Math.floor(i / 3);
      m.setFn(a, b, bit);
      m.setFn(b, a, bit);
    }
  }
}

function drawFormatBits(m, mask) {
  const data = (0b00 << 3) | mask; // level M = 00
  let rem = data;
  for (let i = 0; i < 10; i++) rem = (rem << 1) ^ ((rem >>> 9) * 0x537);
  const bits = ((data << 10) | rem) ^ 0x5412;
  const bit = (i) => ((bits >>> i) & 1) === 1;
  const n = m.size;
  for (let i = 0; i <= 5; i++) m.setFn(8, i, bit(i));
  m.setFn(8, 7, bit(6));
  m.setFn(8, 8, bit(7));
  m.setFn(7, 8, bit(8));
  for (let i = 9; i < 15; i++) m.setFn(14 - i, 8, bit(i));
  for (let i = 0; i < 8; i++) m.setFn(n - 1 - i, 8, bit(i));
  for (let i = 8; i < 15; i++) m.setFn(8, n - 15 + i, bit(i));
  m.setFn(8, n - 8, true); // dark module
}

function drawCodewords(m, codewords) {
  const n = m.size;
  let i = 0;
  const total = codewords.length * 8;
  for (let right = n - 1; right >= 1; right -= 2) {
    if (right === 6) right = 5;
    for (let vert = 0; vert < n; vert++) {
      for (let j = 0; j < 2; j++) {
        const x = right - j;
        const upward = ((right + 1) & 2) === 0;
        const y = upward ? n - 1 - vert : vert;
        if (m.fn[y][x]) continue;
        if (i < total) {
          m.mod[y][x] = ((codewords[i >>> 3] >>> (7 - (i & 7))) & 1) === 1;
          i++;
        } // remainder bits stay light
      }
    }
  }
}

function applyMask(m, mask) {
  const f = MASKS[mask];
  for (let y = 0; y < m.size; y++) {
    for (let x = 0; x < m.size; x++) {
      if (!m.fn[y][x] && f(x, y)) m.mod[y][x] = !m.mod[y][x];
    }
  }
}

function penalty(m) {
  const n = m.size;
  const g = m.mod;
  let score = 0;
  const line = (get) => {
    let s = 0;
    let runColor = get(0), run = 1;
    for (let i = 1; i < n; i++) {
      const c = get(i);
      if (c === runColor) {
        run++;
      } else {
        if (run >= 5) s += 3 + run - 5;
        runColor = c;
        run = 1;
      }
    }
    if (run >= 5) s += 3 + run - 5;
    // Finder-like 1:1:3:1:1 with 4 light modules on one side.
    const p = [true, false, true, true, true, false, true];
    for (let i = 0; i + 7 <= n; i++) {
      let ok = true;
      for (let k = 0; k < 7 && ok; k++) if (get(i + k) !== p[k]) ok = false;
      if (!ok) continue;
      const lightBefore = (() => { for (let k = 1; k <= 4; k++) if (i - k >= 0 && get(i - k)) return false; return true; })();
      const lightAfter = (() => { for (let k = 0; k < 4; k++) if (i + 7 + k < n && get(i + 7 + k)) return false; return true; })();
      if (lightBefore || lightAfter) s += 40;
    }
    return s;
  };
  for (let y = 0; y < n; y++) score += line((i) => g[y][i]);
  for (let x = 0; x < n; x++) score += line((i) => g[i][x]);
  for (let y = 0; y < n - 1; y++) {
    for (let x = 0; x < n - 1; x++) {
      const c = g[y][x];
      if (c === g[y][x + 1] && c === g[y + 1][x] && c === g[y + 1][x + 1]) score += 3;
    }
  }
  let dark = 0;
  for (const row of g) for (const c of row) if (c) dark++;
  const total = n * n;
  score += (Math.ceil(Math.abs(dark * 20 - total * 10) / total) - 1) * 10;
  return score;
}

/**
 * Encodes [text] (UTF-8) as a QR code.
 * @param {string} text
 * @param {{mask?: number}} [opts] force a mask 0-7 (tests); default picks the best.
 * @returns {{version:number, size:number, mask:number, modules:boolean[][]}}
 *   modules[y][x] === true means dark.
 */
export function encodeQr(text, opts = {}) {
  const bytes = new TextEncoder().encode(text);
  const v = chooseVersion(bytes.length);
  const codewords = encodeCodewords(bytes, v);
  const base = new Matrix(v);
  drawFunctionPatterns(base);
  drawCodewords(base, codewords);
  let best = null;
  const masks = opts.mask === undefined ? [0, 1, 2, 3, 4, 5, 6, 7] : [opts.mask];
  for (const mask of masks) {
    const m = base.clone();
    applyMask(m, mask);
    drawFormatBits(m, mask);
    const p = masks.length === 1 ? 0 : penalty(m);
    if (best === null || p < best.p) best = { m, p, mask };
  }
  return { version: v, size: best.m.size, mask: best.mask, modules: best.m.mod };
}

/** SVG path data ("M x y h1v1h-1z" per dark module) offset by [quiet] modules. */
export function qrPath(qr, quiet = 4) {
  let d = '';
  for (let y = 0; y < qr.size; y++) {
    for (let x = 0; x < qr.size; x++) {
      if (qr.modules[y][x]) d += `M${x + quiet} ${y + quiet}h1v1h-1z`;
    }
  }
  return d;
}

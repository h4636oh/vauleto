// Draws the toolbar icons (coral rounded square with a white keyhole) as PNGs.
// Usage: node extension/test/make_icons.mjs   (writes extension/icons/*.png)
import { mkdirSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { encodePng } from './png.mjs';

const out = join(dirname(fileURLToPath(import.meta.url)), '..', 'icons');
mkdirSync(out, { recursive: true });
const CORAL = [0xfa, 0x6e, 0x5a];
const SS = 4; // supersampling

function inside(u, v) {
  // u, v in [0,1]. Rounded square with radius 0.22.
  const r = 0.22;
  const cx = Math.min(Math.max(u, r), 1 - r), cy = Math.min(Math.max(v, r), 1 - r);
  if ((u - cx) ** 2 + (v - cy) ** 2 > r * r) return 0;
  // Keyhole: circle + trapezoid stem, white.
  const inCircle = (u - 0.5) ** 2 + (v - 0.4) ** 2 < 0.14 ** 2;
  const t = (v - 0.42) / (0.76 - 0.42);
  const half = 0.055 + 0.045 * t;
  const inStem = v >= 0.42 && v <= 0.76 && Math.abs(u - 0.5) <= half;
  return inCircle || inStem ? 2 : 1;
}

for (const size of [16, 32, 48, 128]) {
  const px = new Uint8Array(size * size * 4);
  for (let y = 0; y < size; y++) {
    for (let x = 0; x < size; x++) {
      let a = 0, white = 0;
      for (let sy = 0; sy < SS; sy++) {
        for (let sx = 0; sx < SS; sx++) {
          const k = inside((x + (sx + 0.5) / SS) / size, (y + (sy + 0.5) / SS) / size);
          if (k) a++;
          if (k === 2) white++;
        }
      }
      const i = (y * size + x) * 4;
      const w = a ? white / a : 0;
      for (let c = 0; c < 3; c++) px[i + c] = Math.round(CORAL[c] * (1 - w) + 255 * w);
      px[i + 3] = Math.round((255 * a) / (SS * SS));
    }
  }
  writeFileSync(join(out, `icon-${size}.png`), encodePng(size, size, px, 4));
}
console.log('icons written to', out);

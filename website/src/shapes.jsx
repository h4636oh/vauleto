/**
 * Material 3 Expressive style shapes (cookie, clover, sunny, burst...),
 * drawn from a polar function so every shape has the same number of points
 * and one can morph into another with a CSS `d` transition.
 */

const POINTS = 72

const DEFS = {
  circle: { n: 0, a: 0 },
  cookie4: { n: 4, a: 0.1 },
  cookie6: { n: 6, a: 0.07 },
  cookie9: { n: 9, a: 0.055 },
  cookie12: { n: 12, a: 0.04 },
  clover4: { n: 4, a: 0.2, soft: true },
  clover8: { n: 8, a: 0.13, soft: true },
  flower: { n: 8, a: 0.1 },
  sunny: { n: 8, a: 0.075, sharp: true },
  burst: { n: 12, a: 0.11, sharp: true },
  triangle: { n: 3, a: 0.13 },
  pentagon: { n: 5, a: 0.07 },
  squircle: { squircle: 4 },
}

function radius(def, t) {
  if (def.squircle) {
    const p = def.squircle
    return Math.pow(Math.pow(Math.abs(Math.cos(t)), p) + Math.pow(Math.abs(Math.sin(t)), p), -1 / p) * 0.9
  }
  let w = Math.cos(def.n * t)
  if (def.soft) w = Math.sign(w) * Math.pow(Math.abs(w), 0.7) // rounder lobes
  if (def.sharp) w = Math.pow((w + 1) / 2, 2.2) * 2 - 1 // pointier tips
  return (1 - def.a) + def.a * w
}

const cache = new Map()

/** SVG path data in a 0..100 box. */
export function shapePath(kind = 'cookie9') {
  if (cache.has(kind)) return cache.get(kind)
  const def = DEFS[kind] ?? DEFS.circle
  let d = ''
  for (let i = 0; i < POINTS; i++) {
    const t = (i / POINTS) * Math.PI * 2 - Math.PI / 2
    const r = radius(def, t) * 48
    const x = 50 + r * Math.cos(t)
    const y = 50 + r * Math.sin(t)
    d += `${i ? 'L' : 'M'}${x.toFixed(1)} ${y.toFixed(1)}`
  }
  d += 'Z'
  cache.set(kind, d)
  return d
}

export const SHAPES = Object.keys(DEFS)

/** Every shape once, as symbols; <Shape> points at them. */
export function ShapeDefs() {
  return (
    <svg width="0" height="0" className="absolute" aria-hidden="true" focusable="false">
      {SHAPES.map((k) => (
        <symbol key={k} id={`shape-${k}`} viewBox="0 0 100 100">
          <path d={shapePath(k)} />
        </symbol>
      ))}
    </svg>
  )
}

export function Shape({ kind = 'cookie9', className = '', style }) {
  return (
    <svg viewBox="0 0 100 100" className={className} style={style} aria-hidden="true">
      <use href={`#shape-${kind}`} />
    </svg>
  )
}

import { useEffect, useRef, useState } from 'react'
import { WORDMARK_PATH, WORDMARK_VIEWBOX } from './assets/wordmark-path.js'

export const BASE = import.meta.env.BASE_URL
export const asset = (p) => `${BASE}${p}`

export function reducedMotion() {
  return typeof matchMedia !== 'undefined' && matchMedia('(prefers-reduced-motion: reduce)').matches
}

/** True once the element has scrolled into view (and stays true). */
export function useInView(options = {}) {
  const ref = useRef(null)
  const [on, setOn] = useState(false)
  const { threshold = 0.25, rootMargin = '0px 0px -8% 0px', once = true } = options
  useEffect(() => {
    const el = ref.current
    if (!el) return
    if (!('IntersectionObserver' in window)) return setOn(true)
    const io = new IntersectionObserver(
      ([e]) => {
        if (e.isIntersecting) {
          setOn(true)
          if (once) io.disconnect()
        } else if (!once) setOn(false)
      },
      { threshold, rootMargin },
    )
    io.observe(el)
    return () => io.disconnect()
  }, [threshold, rootMargin, once])
  return [ref, on]
}

/** Fades and lifts its children in when scrolled to. */
export function Reveal({ as: Tag = 'div', delay = 0, className = '', children, ...rest }) {
  const [ref, on] = useInView()
  return (
    <Tag ref={ref} className={`reveal ${on ? 'is-on' : ''} ${className}`} style={{ '--d': `${delay}ms` }} {...rest}>
      {children}
    </Tag>
  )
}

/* ---------- Brand ---------- */

export function Mark({ className = '', title }) {
  return (
    <svg viewBox="25.5 29 57 57" className={className} role={title ? 'img' : undefined} aria-label={title} aria-hidden={title ? undefined : true}>
      <path
        fill="#fcedda"
        stroke="#fa6e5a"
        strokeWidth="3.2"
        strokeLinejoin="round"
        d="M28.93,35.76L62.42,35.76L56.40,46.18L34.95,46.18ZM37.26,50.18L49.29,50.18L60.02,68.76L54.00,79.18ZM67.04,35.76L73.05,46.18L62.33,64.76L56.31,54.34Z"
      />
      <path fill="#fcedda" stroke="#fa6e5a" strokeWidth="2.4" strokeLinejoin="round" d="M71.65,35.76L79.07,35.76L75.36,42.18Z" />
    </svg>
  )
}

/** Rendered once per page; every <Wordmark> points at it. */
export function WordmarkDefs() {
  return (
    <svg width="0" height="0" className="absolute" aria-hidden="true" focusable="false">
      <symbol id="vauleto-wordmark" viewBox={WORDMARK_VIEWBOX}>
        <path d={WORDMARK_PATH} />
      </symbol>
    </svg>
  )
}

export function Wordmark({ className = '', title = 'Vauleto' }) {
  return (
    <svg viewBox={WORDMARK_VIEWBOX} className={className} fill="currentColor" {...(title ? { role: 'img', 'aria-label': title } : { 'aria-hidden': true })}>
      <use href="#vauleto-wordmark" />
    </svg>
  )
}

/* ---------- Icons (24px, 1.8 stroke, drawn to match Lucide) ---------- */

const icon = (d) =>
  function Icon({ className = 'size-5', ...rest }) {
    return (
      <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" className={className} aria-hidden="true" {...rest}>
        {d}
      </svg>
    )
  }

export const IconDownload = icon(<><path d="M12 3v12" /><path d="m7 10 5 5 5-5" /><path d="M5 21h14" /></>)
export const IconArrow = icon(<><path d="M7 17 17 7" /><path d="M8 7h9v9" /></>)
export const IconGithub = ({ className = 'size-5' }) => (
  <svg viewBox="0 0 24 24" fill="currentColor" className={className} aria-hidden="true">
    <path d="M12 .5a11.5 11.5 0 0 0-3.64 22.41c.58.1.79-.25.79-.56v-2c-3.2.7-3.88-1.37-3.88-1.37-.53-1.33-1.28-1.69-1.28-1.69-1.04-.71.08-.7.08-.7 1.16.08 1.77 1.19 1.77 1.19 1.03 1.76 2.7 1.25 3.36.96.1-.75.4-1.25.73-1.54-2.56-.29-5.24-1.28-5.24-5.68 0-1.26.45-2.28 1.19-3.09-.12-.29-.52-1.46.11-3.05 0 0 .97-.31 3.17 1.18a11 11 0 0 1 5.77 0c2.2-1.49 3.17-1.18 3.17-1.18.63 1.59.23 2.76.11 3.05.74.81 1.19 1.83 1.19 3.09 0 4.41-2.69 5.38-5.25 5.67.41.36.78 1.06.78 2.14v3.17c0 .31.21.67.8.56A11.5 11.5 0 0 0 12 .5Z" />
  </svg>
)
export const IconFingerprint = icon(
  <>
    <path d="M12 10a2 2 0 0 0-2 2c0 1.02-.1 2.51-.26 4" />
    <path d="M14 13.12c0 2.38 0 6.38-1 8.88" />
    <path d="M17.29 21.02c.12-.6.43-2.3.5-3.02" />
    <path d="M2 12a10 10 0 0 1 18-6" />
    <path d="M2 16h.01" />
    <path d="M21.8 16c.2-2 .13-5.35 0-6" />
    <path d="M5 19.5C5.5 18 6 15 6 12a6 6 0 0 1 .34-2" />
    <path d="M8.65 22c.21-.66.45-1.32.57-2" />
    <path d="M9 6.8a6 6 0 0 1 9 5.2v2" />
  </>,
)
export const IconLock = icon(<><rect x="4" y="11" width="16" height="10" rx="2.5" /><path d="M8 11V7a4 4 0 0 1 8 0v4" /></>)
export const IconCopy = icon(<><rect x="8" y="8" width="13" height="13" rx="2.5" /><path d="M4 16V5a2 2 0 0 1 2-2h10" /></>)
export const IconCheck = icon(<path d="m5 12.5 4.5 4.5L19 7.5" />)
export const IconWifi = icon(<><path d="M5 12.55a11 11 0 0 1 14 0" /><path d="M1.5 9a16 16 0 0 1 21 0" /><path d="M8.5 16.1a6 6 0 0 1 7 0" /><path d="M12 20h.01" /></>)
export const IconPlus = icon(<><path d="M12 5v14" /><path d="M5 12h14" /></>)
export const IconCalendar = icon(<><rect x="3.5" y="5" width="17" height="15.5" rx="2.5" /><path d="M3.5 10h17" /><path d="M8 3v4M16 3v4" /></>)
export const IconShield = icon(<><path d="M12 22s8-4 8-10V5l-8-3-8 3v7c0 6 8 10 8 10Z" /><path d="m9 12 2 2 4-4" /></>)
export const IconTerminal = icon(<><path d="m4 17 6-5-6-5" /><path d="M12 19h8" /></>)

/* ---------- Cipher text: shows ciphertext until unlocked, then decrypts ---------- */

const GLYPHS = 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz0123456789+/'

function seeded(text, salt = 0) {
  // Deterministic so server and client render the same ciphertext.
  let h = 2166136261 ^ salt
  let out = ''
  for (let i = 0; i < text.length; i++) {
    h = Math.imul(h ^ text.charCodeAt(i), 16777619) >>> 0
    h = (h ^ (h >>> 13)) >>> 0
    out += text[i] === ' ' ? ' ' : GLYPHS[h % GLYPHS.length]
  }
  return out
}

export function Cipher({ text, open, delay = 0, className = '' }) {
  const [shown, setShown] = useState(() => (open ? text : seeded(text)))
  const [settled, setSettled] = useState(open ? text.length : 0)

  useEffect(() => {
    if (!open) {
      setShown(seeded(text))
      setSettled(0)
      return
    }
    if (reducedMotion()) {
      setShown(text)
      setSettled(text.length)
      return
    }
    let frame = 0
    let raf
    let t0
    const step = (t) => {
      t0 ??= t + delay
      const elapsed = t - t0
      if (elapsed < 0) {
        raf = requestAnimationFrame(step)
        return
      }
      frame++
      const done = Math.min(text.length, Math.floor(elapsed / 38))
      setShown(text.slice(0, done) + seeded(text, frame).slice(done))
      setSettled(done)
      if (done < text.length) raf = requestAnimationFrame(step)
    }
    raf = requestAnimationFrame(step)
    return () => cancelAnimationFrame(raf)
  }, [open, text, delay])

  return (
    <span className={`cipher ${className}`}>
      <span className="sr-only">{open ? text : 'Encrypted value'}</span>
      <span aria-hidden="true">
        {shown.slice(0, settled)}
        <span className="x">{shown.slice(settled)}</span>
      </span>
    </span>
  )
}

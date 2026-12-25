import { useEffect, useState } from 'react'
import { reducedMotion } from './lib.jsx'
import { shapePath } from './shapes.jsx'

/** Shapes the backdrop morphs through as you move down the page. */
const MORPHS = [
  ['cookie12', 'clover4'],
  ['sunny', 'cookie6'],
  ['clover8', 'pentagon'],
  ['burst', 'cookie9'],
  ['flower', 'squircle'],
  ['cookie9', 'clover4'],
]

/**
 * Page-wide effects driven by one scroll listener: the reading progress bar
 * (--progress), the backdrop's parallax (--scroll), its shape morphs, and
 * the dot-grid spotlight that follows the pointer (--mx, --my).
 */
export function Backdrop() {
  const [step, setStep] = useState(0)

  useEffect(() => {
    const root = document.documentElement
    let raf = 0
    const update = () => {
      raf = 0
      const max = root.scrollHeight - innerHeight
      const p = max > 0 ? Math.min(1, scrollY / max) : 0
      root.style.setProperty('--progress', p.toFixed(4))
      root.style.setProperty('--scroll', String(Math.round(scrollY)))
      setStep(Math.min(MORPHS.length - 1, Math.floor(p * MORPHS.length)))
    }
    const onScroll = () => (raf ||= requestAnimationFrame(update))
    update()
    addEventListener('scroll', onScroll, { passive: true })
    addEventListener('resize', onScroll)

    let mraf = 0
    const move = (e) => {
      if (mraf) return
      mraf = requestAnimationFrame(() => {
        mraf = 0
        root.style.setProperty('--mx', `${e.clientX}px`)
        root.style.setProperty('--my', `${e.clientY}px`)
      })
    }
    if (!reducedMotion() && matchMedia('(pointer: fine)').matches) addEventListener('pointermove', move, { passive: true })
    return () => {
      removeEventListener('scroll', onScroll)
      removeEventListener('resize', onScroll)
      removeEventListener('pointermove', move)
    }
  }, [])

  const [a, b] = MORPHS[step]
  return (
    <div className="backdrop" aria-hidden="true">
      <div className="dots" />
      <div className="dots dots-lit" />
      <svg className="blob blob-a" viewBox="0 0 100 100">
        <path d={shapePath(a)} style={{ d: `path("${shapePath(a)}")` }} />
      </svg>
      <svg className="blob blob-b" viewBox="0 0 100 100">
        <path d={shapePath(b)} style={{ d: `path("${shapePath(b)}")` }} />
      </svg>
      <svg className="blob blob-c" viewBox="0 0 100 100">
        <path d={shapePath(b)} style={{ d: `path("${shapePath(b)}")` }} />
      </svg>
    </div>
  )
}

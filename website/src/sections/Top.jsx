import { useEffect, useRef, useState } from 'react'
import { site, without } from '../site.js'
import { IconArrow, IconDownload, IconGithub, Mark, reducedMotion, useInView, Wordmark } from '../lib.jsx'
import { HomeScreen } from '../phone/AppUI.jsx'

const NAV = [
  ['How it works', '#how'],
  ['Privacy', '#privacy'],
  ['Browser link', '#link'],
  ['Install', '#install'],
  ['Looks', '#looks'],
  ['FAQ', '#faq'],
]

export function Header() {
  const [scrolled, setScrolled] = useState(false)
  useEffect(() => {
    const on = () => setScrolled(window.scrollY > 12)
    on()
    window.addEventListener('scroll', on, { passive: true })
    return () => window.removeEventListener('scroll', on)
  }, [])

  return (
    <>
      <div className="progress" aria-hidden="true" />
      <header className="header sticky top-0 z-40" data-scrolled={scrolled}>
        <a href="#main" className="sr-only focus:not-sr-only focus:absolute focus:left-4 focus:top-3 focus:rounded-full focus:bg-ink focus:px-4 focus:py-2 focus:text-paper">
          Skip to content
        </a>
        <div className="wrap flex h-16 items-center gap-6 md:h-[4.5rem]">
          <a href="#top" className="flex items-center gap-2 text-ink" aria-label="Vauleto, back to top">
            <Mark className="size-8 sm:size-9 transition-transform duration-500 ease-out-soft hover:-rotate-12" />
            <Wordmark className="h-5 w-auto sm:h-6 md:h-7" title="" />
          </a>
          <nav aria-label="Sections" className="ml-auto hidden items-center gap-6 whitespace-nowrap text-[0.92rem] xl:flex">
            {NAV.map(([label, href]) => (
              <a key={href} href={href} className="navlink">
                {label}
              </a>
            ))}
          </nav>
          <div className="ml-auto flex items-center gap-2 sm:gap-3 xl:ml-2">
            <a href={site.repo} className="btn btn-ghost btn-sm hidden sm:inline-flex" aria-label="Source code on GitHub">
              <IconGithub className="size-4" />
              <span>Source</span>
            </a>
            <a href={site.releases} className="btn btn-primary btn-sm">
              <IconDownload className="size-4" />
              <span>Get it</span>
            </a>
            <ThemeToggle />
          </div>
        </div>
      </header>
    </>
  )
}

/** Theme switch: the knob slides over and its sun turns into a moon. */
function ThemeToggle() {
  const [dark, setDark] = useState(false)
  useEffect(() => setDark(document.documentElement.dataset.theme === 'dark'), [])

  const flip = () => {
    const next = dark ? 'light' : 'dark'
    const apply = () => {
      document.documentElement.dataset.theme = next
      setDark(next === 'dark')
    }
    try {
      localStorage.setItem('theme', next)
    } catch {
      /* private mode */
    }
    if (document.startViewTransition && !reducedMotion()) document.startViewTransition(apply)
    else apply()
  }

  return (
    <button type="button" role="switch" aria-checked={dark} aria-label="Dark theme" title={dark ? 'Light theme' : 'Dark theme'} onClick={flip} className="theme-toggle">
      <span className="tt-knob" aria-hidden="true">
        <svg className="tt-sun" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.2" strokeLinecap="round">
          <circle cx="12" cy="12" r="4" fill="currentColor" />
          <path d="M12 2v2.5M12 19.5V22M2 12h2.5M19.5 12H22M4.9 4.9l1.8 1.8M17.3 17.3l1.8 1.8M4.9 19.1l1.8-1.8M17.3 6.7l1.8-1.8" />
        </svg>
        <svg className="tt-moon" viewBox="0 0 24 24" fill="currentColor">
          <path d="M9.5 2.5a9.5 9.5 0 1 0 12 12A8 8 0 0 1 9.5 2.5Z" />
        </svg>
      </span>
    </button>
  )
}

/* ---------- Hero ---------- */

function Chars({ text, start = 0 }) {
  // Words stay whole; each letter animates on its own.
  let i = start
  return text.split(/( )/).map((w, wi) =>
    w === ' ' ? (
      (i++, ' ')
    ) : (
      <span key={wi} className="inline-block whitespace-nowrap">
        {[...w].map((c) => (
          <span key={i} className="char" style={{ '--i': i++ }}>
            {c}
          </span>
        ))}
      </span>
    ),
  )
}

export function Hero() {
  const stage = useRef(null)
  const tilt = useRef(null)

  useEffect(() => {
    const el = stage.current
    const t = tilt.current
    if (!el || !t || reducedMotion() || !matchMedia('(pointer: fine)').matches) return
    let raf
    const move = (e) => {
      const r = el.getBoundingClientRect()
      const x = (e.clientX - r.left) / r.width - 0.5
      const y = (e.clientY - r.top) / r.height - 0.5
      cancelAnimationFrame(raf)
      raf = requestAnimationFrame(() => {
        t.style.setProperty('--px', `${x}`)
        t.style.setProperty('--py', `${y}`)
      })
    }
    const leave = () => {
      cancelAnimationFrame(raf)
      ;['--px', '--py'].forEach((p) => t.style.removeProperty(p))
    }
    el.addEventListener('pointermove', move)
    el.addEventListener('pointerleave', leave)
    return () => {
      el.removeEventListener('pointermove', move)
      el.removeEventListener('pointerleave', leave)
    }
  }, [])

  const l1 = 'Your IDs and papers,'
  const l2 = 'locked in '
  const l3 = 'your phone.'

  return (
    <section id="top" ref={stage} className="relative overflow-x-clip pb-20 pt-12 md:pb-28 md:pt-20">
      <div className="wrap grid items-center gap-16 lg:grid-cols-[1.1fr_0.9fr] lg:gap-10">
        <div>
          <h1 className="text-[clamp(2.35rem,4.3vw,4.4rem)] font-normal leading-[1.06] tracking-[-0.042em]">
            <span className="sr-only">
              {l1} {l2}
              {l3}
            </span>
            <span aria-hidden="true">
              <span className="block">
                <Chars text={l1} />
              </span>
              <span className="block">
                <Chars text={l2} start={l1.length} />
                <span className="hand-underline font-serif font-[430] italic tracking-[-0.025em] text-copper-ink">
                  <Chars text={l3} start={l1.length + l2.length} />
                  <svg viewBox="0 0 200 14" preserveAspectRatio="none" className="draw is-on" style={{ '--d': '900ms' }}>
                    <path d="M3 9C38 4 82 3 124 5.5S178 9 197 6" fill="none" stroke="var(--copper)" strokeWidth="3.2" strokeLinecap="round" pathLength="1" />
                  </svg>
                </span>
              </span>
            </span>
          </h1>

          <p className="fade-up relative z-10 mt-8 max-w-[33rem] text-[1.08rem] lg:max-w-[25rem] xl:max-w-[33rem] text-soft md:text-[1.18rem]" style={{ '--d': '650ms' }}>
            Vauleto keeps passports, licences, ID cards, bills and policies encrypted on your phone. Scan them in, copy a number with a tap, and share
            only what&rsquo;s asked for.
          </p>

          <div className="fade-up mt-10 flex flex-wrap gap-3" style={{ '--d': '800ms' }}>
            <a href={site.releases} className="btn btn-primary">
              <IconDownload />
              Download the APK
            </a>
            <a href="#how" className="btn btn-ghost">
              See how it works
              <IconArrow className="size-4" />
            </a>
          </div>
        </div>

        <HeroDesk tiltRef={tilt} />
      </div>
    </section>
  )
}

/** The phone, with the papers it replaces scattered behind it (specimen data). */
function HeroDesk({ tiltRef }) {
  const [ref, on] = useInView({ threshold: 0.05 })
  return (
    <div ref={ref} className={`desk relative mx-auto w-[min(17rem,64vw)] lg:w-[15rem] xl:w-[17rem] [perspective:1400px] ${on ? 'is-on' : ''}`}>
      <div ref={tiltRef} className="desk-tilt relative">
        <div aria-hidden="true">
          {/* Insurance policy, A4 */}
          <div className="paper doc left-[-58%] top-[30%] w-[78%]" style={{ '--to': 'translate(0,0) rotate(-9deg)', '--z': 0.6, transitionDelay: '200ms' }}>
            <p className="text-[0.55rem] font-semibold uppercase tracking-[0.18em] text-[#7a6f66]">Utopia Mutual</p>
            <p className="mt-1 font-serif text-[1.05rem] leading-tight text-[#262223]">Car insurance policy</p>
            <p className="mt-1 font-mono text-[0.5rem] text-[#7a6f66]">POL-000-111</p>
            <div className="mt-3 space-y-1.5">
              {[92, 80, 88, 64, 90, 72, 84, 50].map((w, i) => (
                <span key={i} className="block h-[3px] rounded-full bg-[#d9cfc2]" style={{ width: `${w}%` }} />
              ))}
            </div>
            <div className="mt-4 flex items-end justify-between">
              <svg viewBox="0 0 80 24" className="w-16 text-[#2e3a5a]">
                <path d="M2 18c8-12 12 6 18-3s8-8 12 0 10-10 16 0 12-6 20-3" fill="none" stroke="currentColor" strokeWidth="1.6" strokeLinecap="round" />
              </svg>
              <span className="stamp">Valid</span>
            </div>
          </div>

          {/* Passport */}
          <div className="paper left-[-40%] top-[2%] w-[74%] rounded-2xl bg-[#7a2e2a] p-4 text-[#f4d9b0]" style={{ '--to': 'translate(0,0) rotate(-16deg)', '--z': 1, transitionDelay: '320ms' }}>
            <div className="font-mono text-[0.56rem] tracking-[0.25em]">UTOPIA</div>
            <div className="mt-1 font-serif text-[1.3rem] italic leading-none">Passport</div>
            <div className="mx-auto mt-5 grid size-10 place-items-center rounded-full border border-[#f4d9b0]/60 text-[0.7rem]">✦</div>
            <div className="mt-5 font-mono text-[0.48rem] leading-tight tracking-[0.1em] opacity-80">
              P&lt;UTORIVERA&lt;&lt;ALEX&lt;&lt;&lt;&lt;
              <br />
              X1234567&lt;0UTO9001011M
            </div>
          </div>

          {/* Electricity bill */}
          <div className="paper bill right-[-46%] top-[-4%] w-[64%]" style={{ '--to': 'translate(0,0) rotate(9deg)', '--z': 0.8, transitionDelay: '440ms' }}>
            <p className="text-[0.55rem] font-semibold uppercase tracking-[0.16em] text-[#7a6f66]">Utopia Power</p>
            <p className="mt-0.5 text-[0.85rem] font-medium text-[#262223]">Electricity bill</p>
            <div className="mt-3 space-y-1 font-mono text-[0.5rem] text-[#5c534c]">
              <p className="flex justify-between">
                <span>Units</span>
                <span>412 kWh</span>
              </p>
              <p className="flex justify-between">
                <span>Due</span>
                <span>14 Jan</span>
              </p>
            </div>
            <p className="mt-2 border-t border-dashed border-[#cbbba8] pt-2 font-mono text-[0.85rem] text-[#262223]">1,240.00</p>
            <div className="mt-2 flex h-5 gap-[2px]">
              {[2, 1, 3, 1, 1, 2, 3, 1, 2, 1, 1, 3, 2, 1, 2, 1, 3, 1].map((w, i) => (
                <span key={i} className="bg-[#262223]" style={{ width: w }} />
              ))}
            </div>
          </div>

          {/* Health card */}
          <div className="paper right-[-44%] top-[56%] w-[78%] overflow-hidden rounded-xl bg-[#eef0e6] text-[#26323a]" style={{ '--to': 'translate(0,0) rotate(12deg)', '--z': 1.1, transitionDelay: '560ms' }}>
            <div className="bg-[#1f6f86] px-3 py-2 text-white">
              <div className="text-[0.7rem] font-bold tracking-wide">UTOPIA</div>
              <div className="text-[0.46rem] font-semibold tracking-wider">HEALTH CARD</div>
            </div>
            <div className="flex gap-2.5 p-3">
              <div className="h-11 w-9 rounded-md bg-[#c4d1d8]" />
              <div className="text-[0.52rem] font-semibold leading-relaxed">
                RIVERA, ALEX
                <br />
                HC 9876 5432
                <br />
                <span className="opacity-60">EXP 03.02.2027</span>
              </div>
            </div>
          </div>

          {/* Sticky note */}
          <div className="paper note left-[-30%] top-[76%] w-[44%]" style={{ '--to': 'translate(0,0) rotate(-5deg)', '--z': 1.3, transitionDelay: '680ms' }}>
            <p className="font-serif text-[0.8rem] italic leading-snug text-[#3d3420]">
              Wi-Fi:
              <br />
              Rivera-Home
            </p>
          </div>
        </div>

        <div className="desk-phone relative z-10" role="img" aria-label="Vauleto's document list: a driving licence, passport, health card, bank card, electricity bill and home Wi-Fi password">
          <div className="phone" aria-hidden="true">
            <div className="phone-screen">
              <HomeScreen intro />
            </div>
          </div>
        </div>
      </div>
    </div>
  )
}

/* ---------- What it doesn't have ---------- */

// One pen stroke each, slightly off level, like it was crossed out by hand.
const SCRIBBLES = ['M2 7C22 5.5 46 7.5 70 5.8S92 5 98 5.5', 'M2 5.5C24 7 50 5 72 6.5S93 7.2 98 6.2', 'M3 6.5C26 5 48 6.8 68 6S90 4.8 97 5.2']

export function Without() {
  const [ref, on] = useInView({ threshold: 0.4 })
  return (
    <section aria-labelledby="without-title" className="border-y border-line bg-sunk/70 py-12 md:py-16">
      <div ref={ref} className="wrap flex flex-col gap-6 md:flex-row md:items-baseline md:gap-10">
        <h2 id="without-title" className="shrink-0 font-serif text-[1.5rem] italic text-soft md:text-[1.7rem]">
          What it doesn&rsquo;t have:
        </h2>
        <ul className="flex flex-wrap gap-x-8 gap-y-4 text-[clamp(1.35rem,2.6vw,2rem)] tracking-[-0.03em]">
          {without.map((w, i) => (
            <li key={w} className="strike">
              {w}
              <svg viewBox="0 0 100 12" preserveAspectRatio="none" className={`draw ${on ? 'is-on' : ''}`} style={{ '--d': `${250 + i * 170}ms` }} aria-hidden="true">
                <path d={SCRIBBLES[i % SCRIBBLES.length]} fill="none" stroke="var(--copper)" strokeWidth="2.2" strokeLinecap="round" strokeLinejoin="round" pathLength="1" />
              </svg>
            </li>
          ))}
        </ul>
      </div>
    </section>
  )
}

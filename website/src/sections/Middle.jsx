import { useEffect, useRef, useState } from 'react'
import { features, site, specs, story } from '../site.js'
import { Cipher, IconCheck, IconCopy, IconFingerprint, IconLock, Reveal, reducedMotion, useInView } from '../lib.jsx'
import { Scene } from '../phone/AppUI.jsx'
import { Shape, shapePath } from '../shapes.jsx'

export function SectionHead({ id, title, children, className = '' }) {
  return (
    <Reveal className={className}>
      <h2 id={id} className="max-w-[18ch] text-[clamp(2rem,4.6vw,3.6rem)] font-normal leading-[1.02] tracking-[-0.04em]">
        {title}
      </h2>
      {children && <p className="mt-5 max-w-[36rem] text-[1.05rem] text-soft">{children}</p>}
    </Reveal>
  )
}

/* ---------- How it works: each step plays once, then hands over ---------- */

// Small shapes tucked behind the phone, peeking out at the edges; they change shape with each step.
const PEEK_SHAPES = ['cookie9', 'clover4', 'sunny', 'flower', 'cookie6', 'burst', 'pentagon']
const PEEKS = [
  { at: '-left-[16%] top-[8%]', size: '34%', mix: 45, spin: '50s' },
  { at: '-right-[18%] top-[34%]', size: '42%', mix: 30, spin: '70s' },
  { at: '-left-[12%] bottom-[22%]', size: '22%', mix: 70, spin: '36s' },
  { at: '-right-[8%] -bottom-[4%]', size: '28%', mix: 55, spin: '44s' },
]

export function Story() {
  const [active, setActive] = useState(0)
  const [run, setRun] = useState(0)
  const [ref, inView] = useInView({ threshold: 0.35, once: false })
  const step = story[active]

  const pick = (i) => {
    setActive(i)
    setRun((r) => r + 1)
  }
  // The progress bar's animation is the timer: when it ends, the next step starts.
  const next = () => {
    if (reducedMotion()) return
    pick((active + 1) % story.length)
  }

  return (
    <section id="how" aria-labelledby="how-title" className="overflow-x-clip py-24 md:py-32">
      <div className="wrap">
        <SectionHead id="how-title" title={<>From a photo to a number you can paste.</>} />

        <div ref={ref} className={`story mt-14 grid items-center gap-14 md:mt-20 lg:grid-cols-[minmax(0,1fr)_minmax(0,25rem)] lg:gap-24 ${inView ? '' : 'is-paused'}`}>
          <div role="tablist" aria-label="Steps" aria-orientation="vertical">
            {story.map((s, i) => {
              const on = active === i
              return (
                <button
                  key={s.id}
                  type="button"
                  role="tab"
                  id={`step-${s.id}`}
                  aria-selected={on}
                  aria-controls="story-screen"
                  className={`step ${on ? 'is-on' : ''}`}
                  style={{ '--T': `${s.seconds}s` }}
                  onClick={() => pick(i)}
                >
                  {on && <span key={run} className="step-bar" onAnimationEnd={next} aria-hidden="true" />}
                  <span className="flex items-center gap-5">
                    <span className="step-n" aria-hidden="true">
                      <Shape kind={s.shape} />
                      <span>{String(i + 1).padStart(2, '0')}</span>
                    </span>
                    <span className="step-title text-[clamp(1.35rem,2.4vw,1.9rem)] leading-[1.15] tracking-[-0.03em]">{s.title}</span>
                  </span>
                  <span className="step-body">
                    <div>
                      <p className="max-w-[34rem] pl-[4.25rem] pt-3 text-soft">{s.body}</p>
                    </div>
                  </span>
                </button>
              )
            })}
          </div>

          <div className="relative isolate mx-auto w-[min(17.5rem,72vw)] lg:w-[min(19rem,calc((100svh-10rem)/2.25))]">
            {PEEKS.map((pk, k) => (
              <svg key={k} viewBox="0 0 100 100" className={`peek ${pk.at}`} style={{ '--s': pk.size, '--spin': pk.spin }} aria-hidden="true">
                <path style={{ d: `path("${shapePath(PEEK_SHAPES[(active + k) % PEEK_SHAPES.length])}")`, fill: `color-mix(in srgb, ${step.tint} ${pk.mix}%, transparent)` }} />
              </svg>
            ))}
            <div className="phone">
              <div id="story-screen" role="tabpanel" aria-labelledby={`step-${step.id}`} className="phone-screen">
                <div role="img" aria-label={step.alt} key={`${active}-${run}`} className="scene-in absolute inset-0">
                  <div aria-hidden="true" className="absolute inset-0">
                    <Scene id={step.id} />
                  </div>
                </div>
              </div>
            </div>
          </div>
        </div>
      </div>
    </section>
  )
}

/* ---------- Feature index ---------- */

const FEATURE_SHAPES = ['cookie9', 'clover4', 'sunny', 'pentagon', 'flower', 'cookie6', 'burst', 'squircle']

export function Features() {
  return (
    <section aria-labelledby="features-title" className="border-t border-line py-24 md:py-32">
      <div className="wrap grid gap-12 lg:grid-cols-[0.8fr_1.2fr] lg:gap-20">
        <div>
          <div className="lg:sticky lg:top-28">
            <SectionHead id="features-title" title="Three more things it does." />
          </div>
        </div>
        <ol className="isolate">
          {features.map((f, i) => (
            <Reveal as="li" key={f.n} delay={i * 50} className="toc-row border-b border-line py-6 first:border-t">
              <div className="flex items-baseline gap-4">
                <span className="toc-n relative grid size-11 shrink-0 translate-y-[0.6rem] place-items-center self-start font-mono text-[0.78rem]">
                  <Shape kind={FEATURE_SHAPES[i % FEATURE_SHAPES.length]} className="toc-shape absolute inset-0 size-full" />
                  <span className="relative">{f.n}</span>
                </span>
                <h3 className="text-[1.35rem] font-normal tracking-[-0.025em] md:text-[1.6rem]">{f.title}</h3>
                <span className="leader hidden sm:block" aria-hidden="true" />
              </div>
              <p className="ml-[3.75rem] mt-1.5 max-w-[34rem] text-[0.98rem] text-soft">{f.body}</p>
            </Reveal>
          ))}
        </ol>
      </div>
    </section>
  )
}

/* ---------- Privacy, with a hold-to-unlock demo ---------- */

export function Privacy() {
  const [ref, on] = useInView({ threshold: 0.3 })
  return (
    <section id="privacy" aria-labelledby="privacy-title" className="ink-section relative overflow-hidden py-24 md:py-32">
      <div className="wrap grid gap-16 lg:grid-cols-[1.05fr_0.95fr] lg:gap-20">
        <div>
          <SectionHead id="privacy-title" title="Nothing leaves the phone unless you send it." />

          <dl ref={ref} className="mt-12 grid gap-x-10 sm:grid-cols-2">
            {specs.map((s, i) => (
              <div key={s.k} className="border-t border-line py-5">
                <dt className="eyebrow">{s.k}</dt>
                <dd className="mt-2 text-[1.12rem]">
                  <Cipher text={s.v} open={on} delay={i * 140} />
                </dd>
                <dd className="mt-1.5 text-[0.9rem] text-soft">{s.note}</dd>
              </div>
            ))}
          </dl>

          <p className="mt-8 max-w-[38rem] text-[0.9rem] text-soft">
            Honest note: 0.1.0 is a beta and hasn&rsquo;t had an independent audit yet. Scanning uses Google ML Kit on the phone; details are in the{' '}
            <a className="underline decoration-copper underline-offset-4 hover:text-copper" href={site.privacy}>
              privacy policy
            </a>
            .
          </p>
        </div>

        <Reveal className="lg:pt-24">
          <UnlockDemo />
        </Reveal>
      </div>
    </section>
  )
}

const DEMO = [
  { label: 'Surname', value: 'Rivera' },
  { label: 'Given names', value: 'Alex' },
  { label: 'Licence no.', value: 'DL-0000-1234' },
  { label: 'Expires', value: '03 Feb 2027' },
]
const HOLD_MS = 700
const CLEAR_S = 30

function UnlockDemo() {
  const [open, setOpen] = useState(false)
  const [holding, setHolding] = useState(false)
  const [copied, setCopied] = useState(null)
  const [left, setLeft] = useState(0)
  const [cleared, setCleared] = useState(false)
  const timer = useRef()

  const start = () => {
    if (open) return
    setHolding(true)
    timer.current = setTimeout(() => {
      setHolding(false)
      setOpen(true)
      navigator.vibrate?.(18)
    }, reducedMotion() ? 0 : HOLD_MS)
  }
  const stop = () => {
    clearTimeout(timer.current)
    setHolding(false)
  }

  useEffect(() => {
    if (copied == null) return
    setLeft(CLEAR_S)
    setCleared(false)
    const id = setInterval(() => {
      setLeft((s) => {
        if (s <= 1) {
          clearInterval(id)
          navigator.clipboard?.writeText('').catch(() => {})
          setCopied(null)
          setCleared(true)
          return 0
        }
        return s - 1
      })
    }, 1000)
    return () => clearInterval(id)
  }, [copied])

  const copy = (i) => {
    navigator.clipboard?.writeText(DEMO[i].value).catch(() => {})
    setCopied(i)
  }
  const lock = () => {
    setOpen(false)
    setCopied(null)
    setCleared(false)
  }

  const R = 9
  const C = 2 * Math.PI * R

  return (
    <div className="relative mx-auto max-w-[26rem] rounded-[2rem] border border-line bg-card p-6 text-[#fcedda] shadow-[0_40px_80px_-40px_rgb(0_0_0/0.8)] md:p-7">
      <div className="flex items-center justify-between">
        <div>
          <p className="eyebrow">Try it</p>
          <p className="mt-1 text-[1.3rem] tracking-[-0.02em]">Driving licence</p>
        </div>
        {open ? (
          <button type="button" onClick={lock} className="btn btn-sm border-line text-[0.85rem] hover:border-copper">
            <IconLock className="size-4" />
            Lock
          </button>
        ) : (
          <span className="inline-flex items-center gap-1.5 rounded-full border border-line px-3 py-1 font-mono text-[0.7rem] text-soft">
            <IconLock className="size-3.5" />
            Locked
          </span>
        )}
      </div>

      <ul className="mt-6 divide-y divide-line rounded-2xl bg-[#262223]/70">
        {DEMO.map((f, i) => (
          <li key={f.label}>
            <button
              type="button"
              disabled={!open}
              onClick={() => copy(i)}
              className="group flex w-full items-center gap-3 px-4 py-3.5 text-left disabled:cursor-not-allowed enabled:cursor-copy"
            >
              <span className="flex-1">
                <span className="block text-[0.78rem] text-soft">{f.label}</span>
                <span className="mt-0.5 block text-[1.08rem] tracking-wide">
                  <Cipher text={f.value} open={open} delay={i * 120} />
                </span>
              </span>
              {open && (
                <span className="grid size-8 place-items-center rounded-full text-soft transition-colors group-hover:bg-[#fcedda]/10 group-hover:text-[#fcedda]">
                  {copied === i ? <IconCheck className="size-4 text-copper" /> : <IconCopy className="size-4" />}
                </span>
              )}
            </button>
          </li>
        ))}
      </ul>

      <div className="mt-6 flex min-h-16 items-center gap-4">
        {!open ? (
          <>
            <button
              type="button"
              onPointerDown={start}
              onPointerUp={stop}
              onPointerLeave={stop}
              onPointerCancel={stop}
              onKeyDown={(e) => (e.key === 'Enter' || e.key === ' ') && !e.repeat && (e.preventDefault(), start())}
              onKeyUp={stop}
              onContextMenu={(e) => e.preventDefault()}
              className="relative grid size-16 shrink-0 cursor-pointer touch-none select-none place-items-center rounded-full border border-line bg-[#262223] text-copper transition-transform active:scale-95"
              aria-label="Hold to unlock the demo card"
            >
              <svg viewBox="0 0 64 64" className="ring absolute inset-0 size-full" aria-hidden="true">
                <circle cx="32" cy="32" r="30" fill="none" stroke="var(--line)" strokeWidth="2" />
                <circle
                  cx="32"
                  cy="32"
                  r="30"
                  fill="none"
                  stroke="var(--copper)"
                  strokeWidth="2.5"
                  strokeLinecap="round"
                  pathLength="1"
                  strokeDasharray="1"
                  style={{ strokeDashoffset: holding ? 0 : 1, transition: `stroke-dashoffset ${holding ? HOLD_MS : 200}ms ${holding ? 'linear' : 'ease'}` }}
                />
              </svg>
              <IconFingerprint className="size-7" />
            </button>
            <p className="text-[0.92rem] text-soft">Hold the sensor to unlock.</p>
          </>
        ) : copied != null ? (
          <>
            <svg viewBox="0 0 24 24" className="ring size-10 shrink-0" aria-hidden="true">
              <circle cx="12" cy="12" r={R} fill="none" stroke="var(--line)" strokeWidth="2.5" />
              <circle cx="12" cy="12" r={R} fill="none" stroke="var(--copper)" strokeWidth="2.5" strokeLinecap="round" strokeDasharray={C} strokeDashoffset={C * (1 - left / CLEAR_S)} />
            </svg>
            <p className="text-[0.92rem]" role="status">
              <span className="text-copper">{DEMO[copied].label}</span> copied. Clipboard clears in <span className="font-mono">{left}s</span>.
            </p>
          </>
        ) : (
          <p className="text-[0.92rem] text-soft" role="status">
            {cleared ? 'Clipboard cleared. Nothing left lying around.' : 'Unlocked. Tap a field to copy it.'}
          </p>
        )}
      </div>
    </div>
  )
}

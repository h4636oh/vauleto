import { useMemo, useState } from 'react'
import { docTypes, faqs, reads, site } from '../site.js'
import { IconArrow, IconCheck, IconCopy, IconDownload, IconPlus, Mark, Reveal, useInView, Wordmark } from '../lib.jsx'
import { FAMILIES, VAULETO } from '../palettes.js'
import { HomeScreen, LinkScreen } from '../phone/AppUI.jsx'
import { Shape } from '../shapes.jsx'
import { SectionHead } from './Middle.jsx'

/* ---------- Browser link ---------- */

const PAIR = [
  ['On the phone', 'Settings › Browser link, and turn it on.'],
  ['In the browser', 'Click the Vauleto icon, then Pair with phone.'],
  ['Scan the code', 'Tap Pair a new browser and point the camera at the screen.'],
]

export function BrowserLink() {
  const [ref, on] = useInView({ threshold: 0.35 })
  return (
    <section id="link" aria-labelledby="link-title" className="border-t border-line py-24 md:py-32">
      <div className="wrap">
        <div className="grid gap-12 lg:grid-cols-[0.8fr_1.2fr] lg:items-center lg:gap-16">
          <div>
            <SectionHead id="link-title" title="Fill a form on the laptop from the phone.">
              Optional. The Vauleto Link extension for Chrome and Firefox asks the phone for a field, and the phone sends it straight across your own Wi-Fi.
              End-to-end encrypted, no server in the middle.
            </SectionHead>
            <ol className="mt-10 space-y-5">
              {PAIR.map(([t, b], i) => (
                <Reveal as="li" key={t} delay={i * 90} className="flex gap-4">
                  <span className="relative grid size-9 shrink-0 place-items-center font-mono text-[0.78rem]">
                    <Shape kind={['cookie6', 'clover4', 'sunny'][i]} className="absolute inset-0 size-full fill-copper/25" />
                    <span className="relative">{i + 1}</span>
                  </span>
                  <p className="pt-0.5">
                    <span className="font-medium">{t}.</span> <span className="text-soft">{b}</span>
                  </p>
                </Reveal>
              ))}
            </ol>
            <p className="mt-8 font-mono text-[0.78rem] text-soft">
              X25519 key exchange · AES-256-GCM ·{' '}
              <a className="underline decoration-copper underline-offset-4 hover:text-ink" href={site.protocol}>
                read the protocol
              </a>
            </p>
          </div>

          {/* On small screens the scene keeps a readable size and is cropped from the left. */}
          <div className="link-frame flex justify-end">
          <div ref={ref} className={`link-scene relative aspect-[3/2] w-[max(100%,34rem)] shrink-0 [container-type:inline-size] ${on ? 'is-on' : ''}`} aria-hidden="true">
            {/* Laptop */}
            <div className="laptop absolute left-0 top-[10%] w-[66%]">
              <div className="laptop-lid">
                <div className="laptop-screen bg-card">
                  <div className="flex items-end gap-[0.8cqw] bg-sunk px-[1.6cqw] pt-[1cqw]">
                    <span className="flex items-center gap-[0.8cqw] rounded-t-[1cqw] bg-card px-[1.6cqw] py-[0.7cqw] text-[1.35cqw]">
                      <span className="size-[1.4cqw] rounded-full bg-copper/60" /> Rentals · Checkout
                    </span>
                  </div>
                  <div className="flex items-center gap-[1.4cqw] border-b border-line px-[1.8cqw] py-[1cqw] text-soft">
                    <svg viewBox="0 0 24 24" className="size-[1.9cqw]" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round"><path d="M15 6l-6 6 6 6" /></svg>
                    <svg viewBox="0 0 24 24" className="size-[1.9cqw]" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round"><path d="M19 12a7 7 0 1 1-2-5M19 4v4h-4" /></svg>
                    <span className="flex-1 truncate rounded-full bg-sunk px-[1.8cqw] py-[0.5cqw] font-mono text-[1.45cqw]">rentals.example/checkout</span>
                    <Mark className="size-[2.6cqw]" />
                  </div>
                  <div className="relative h-[36cqw] p-[2.8cqw]">
                <p className="text-[2.7cqw] font-medium tracking-tight">Driver details</p>
                <label className="mt-[2.6cqw] block text-[1.7cqw] text-soft">Full name</label>
                <div className="mt-[0.8cqw] rounded-[1.2cqw] border border-line bg-paper px-[1.8cqw] py-[1.3cqw] text-[2cqw]">Alex Rivera</div>
                <label className="mt-[2cqw] block text-[1.7cqw] text-soft">Licence number</label>
                <div className="mt-[0.8cqw] rounded-[1.2cqw] border-[0.25cqw] border-copper bg-paper px-[1.8cqw] py-[1.3cqw] font-mono text-[2cqw]">
                  <span className="typed">DL-0000-1234</span>
                </div>

                {/* Extension popup */}
                <div className="popup absolute right-[2.4cqw] top-[1.6cqw] w-[40%] rounded-[1.6cqw] border border-line bg-paper p-[1.8cqw] shadow-[0_20px_40px_-20px_rgb(38_34_35/0.55)]">
                  <div className="flex items-center gap-[1cqw]">
                    <Mark className="size-[3cqw]" />
                    <div className="leading-tight">
                      <p className="text-[1.8cqw] font-semibold">Vauleto</p>
                      <p className="flex items-center gap-[0.6cqw] text-[1.35cqw] text-soft">
                        <span className="size-[1cqw] animate-pulse rounded-full bg-[#28c840]" /> Pixel 8, on Wi-Fi
                      </p>
                    </div>
                  </div>
                  <ul className="mt-[1.6cqw] space-y-[0.9cqw] text-[1.5cqw]">
                    {[
                      ['Licence no.', 'DL-0000-1234', true],
                      ['Surname', 'Rivera'],
                      ['Expires', '03 Feb 2027'],
                    ].map(([k, v, hot]) => (
                      <li key={k} className={`flex items-center justify-between rounded-[1cqw] px-[1.2cqw] py-[0.9cqw] ${hot ? 'hot bg-copper/20' : 'bg-sunk'}`}>
                        <span>
                          <span className="block text-[1.2cqw] text-soft">{k}</span>
                          <span className="font-mono">{v}</span>
                        </span>
                        {hot ? <IconCheck className="size-[2cqw] text-copper-ink" /> : <IconCopy className="size-[1.8cqw] text-soft" />}
                      </li>
                    ))}
                  </ul>
                </div>
                  </div>
                </div>
              </div>
              <div className="laptop-base" />
            </div>

            {/* Phone */}
            <div className="phone absolute right-[1%] top-[14%] w-[21%]" style={{ '--r': '3.1cqw', '--bezel': '0.6cqw' }}>
              <div className="phone-screen">
                <LinkScreen />
              </div>
            </div>

            {/* Phone to laptop: the field travels across the Wi-Fi */}
            <svg viewBox="0 0 600 400" className="pointer-events-none absolute inset-0 size-full overflow-visible">
              <path id="link-path" d="M464 178 C 440 178, 428 128, 401 128" fill="none" stroke="var(--line)" strokeWidth="2.5" strokeLinecap="round" />
              <path d="M464 178 C 440 178, 428 128, 401 128" fill="none" stroke="var(--copper)" strokeWidth="2.5" strokeLinecap="round" strokeDasharray="3 9" className="link-flow" />
              <circle cx="464" cy="178" r="3.5" fill="var(--copper)" />
              <circle cx="401" cy="128" r="3.5" fill="var(--copper)" />
              {[0, 0.6, 1.2].map((d) => (
                <rect key={d} x="-5" y="-3.5" width="10" height="7" rx="2" fill="var(--copper)">
                  <animateMotion dur="1.8s" begin={`${d}s`} repeatCount="indefinite" rotate="auto" keyPoints="0;1" keyTimes="0;1" calcMode="spline" keySplines="0.45 0 0.25 1">
                    <mpath href="#link-path" />
                  </animateMotion>
                  <animate attributeName="opacity" values="0;1;1;0" keyTimes="0;0.15;0.8;1" dur="1.8s" begin={`${d}s`} repeatCount="indefinite" />
                </rect>
              ))}
            </svg>
          </div>
          </div>
        </div>
      </div>
    </section>
  )
}

/* ---------- Looks: repaint the phone with any palette ---------- */


/** A rough Material You scheme from a wallpaper hue. */
function dynamicScheme(h, dark) {
  return dark
    ? { bg: `hsl(${h} 18% 8%)`, card: `hsl(${h} 14% 15%)`, high: `hsl(${h} 12% 20%)`, text: `hsl(${h} 30% 90%)`, muted: `hsl(${h} 14% 76%)`, outline: `hsl(${h} 8% 56%)`, primary: `hsl(${h} 70% 80%)`, onPrimary: `hsl(${h} 50% 16%)` }
    : { bg: `hsl(${h} 60% 98%)`, card: `hsl(${h} 38% 92%)`, high: `hsl(${h} 30% 89%)`, text: `hsl(${h} 15% 11%)`, muted: `hsl(${h} 9% 30%)`, outline: `hsl(${h} 7% 48%)`, primary: `hsl(${h} 48% 36%)`, onPrimary: '#ffffff' }
}

function onColour(hex) {
  const n = parseInt(hex.slice(1), 16)
  const c = [n >> 16, (n >> 8) & 255, n & 255].map((v) => {
    v /= 255
    return v <= 0.03928 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4
  })
  const l = 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2]
  return l > 0.36 ? '#111111' : '#ffffff'
}

const CHOICES = [{ id: 'dynamic', name: 'Dynamic' }, { id: 'vauleto', name: 'Vauleto' }, ...FAMILIES.map((f) => ({ id: f.id, name: f.name }))]

function schemeFor(id, dark, hue) {
  if (id === 'dynamic') return dynamicScheme(hue, dark)
  const p = id === 'vauleto' ? VAULETO : FAMILIES.find((f) => f.id === id)
  const c = dark ? p.dark : p.light
  return { ...c, onPrimary: onColour(c.primary) }
}

const DYNAMIC_HUE = 212 // a blue wallpaper, so Dynamic looks unlike Vauleto's own coral

function varsFor(sc) {
  return {
    '--p-bg': sc.bg,
    '--p-card': sc.card,
    '--p-high': sc.high,
    '--p-text': sc.text,
    '--p-muted': sc.muted,
    '--p-outline': sc.outline,
    '--p-primary': sc.primary,
    '--p-on-primary': sc.onPrimary,
  }
}

export function Themes() {
  const [id, setId] = useState('dynamic')
  const [pos, setPos] = useState(50)
  const light = useMemo(() => schemeFor(id, false, DYNAMIC_HUE), [id])
  const dark = useMemo(() => schemeFor(id, true, DYNAMIC_HUE), [id])
  const name = id === 'dynamic' ? 'Dynamic, from a blue wallpaper' : CHOICES.find((c) => c.id === id).name

  return (
    <section id="looks" aria-labelledby="themes-title" className="relative overflow-hidden border-t border-line bg-sunk/60 py-24 md:py-32">
      <div className="wrap grid items-center gap-14 lg:grid-cols-[1.15fr_0.85fr] lg:gap-20">
        <div>
          <SectionHead id="themes-title" title="Your wallpaper's colours. Or your editor's.">
            Dynamic colour is the default: on Android 12 and newer, Vauleto takes its colours from your wallpaper. Or pick a palette from your
            editor. Light and dark follow your phone.
          </SectionHead>

          <div className="mt-10 flex flex-wrap gap-2.5" role="radiogroup" aria-label="Colour theme">
            {CHOICES.map((c) => {
              const l = schemeFor(c.id, false, DYNAMIC_HUE)
              const d = schemeFor(c.id, true, DYNAMIC_HUE)
              const on = c.id === id
              return (
                <button key={c.id} type="button" role="radio" aria-checked={on} onClick={() => setId(c.id)} className={`palette-chip ${on ? 'is-on' : ''}`}>
                  <span className="swatch" style={{ '--a': l.primary, '--b': l.bg, '--c': d.bg }}>
                    <Shape kind={on ? 'cookie9' : 'circle'} className="swatch-shape" />
                  </span>
                  {c.name}
                  {c.id === 'dynamic' && <span className="rounded-full bg-copper/25 px-1.5 text-[0.65rem] uppercase tracking-wider">default</span>}
                </button>
              )
            })}
          </div>
        </div>

        <Reveal>
          <div className="relative isolate mx-auto w-[min(18rem,74vw)]">
            <Shape kind="cookie9" className="peek -left-[18%] top-[10%]" style={{ '--s': '36%', '--spin': '48s', fill: light.primary, opacity: 0.55 }} />
            <Shape kind="sunny" className="peek -right-[16%] top-[42%]" style={{ '--s': '30%', '--spin': '64s', fill: dark.primary, opacity: 0.7 }} />
            <Shape kind="clover4" className="peek -left-[10%] bottom-[6%]" style={{ '--s': '22%', '--spin': '40s', fill: light.card }} />
            <div className="compare phone" style={{ '--pos': `${pos}%` }}>
              <div className="phone-screen" aria-hidden="true">
                <div className="absolute inset-0" style={varsFor(light)}>
                  <HomeScreen />
                </div>
                <div className="compare-top absolute inset-0" style={varsFor(dark)}>
                  <HomeScreen />
                </div>
                <span className="compare-handle" />
              </div>
              <input
                type="range"
                min="0"
                max="100"
                value={pos}
                onChange={(e) => setPos(Number(e.target.value))}
                className="compare-input"
                aria-label={`Compare ${name} light and dark: ${pos}% shows light`}
              />
            </div>
          </div>
        </Reveal>
      </div>
    </section>
  )
}

/* ---------- Install ---------- */

const SUMS = 'sha256sum -c SHA256SUMS.txt --ignore-missing'

function CopyLine({ text }) {
  const [done, setDone] = useState(false)
  return (
    <div className="mt-4 flex items-center gap-3 rounded-xl bg-[#262223] py-2.5 pl-4 pr-2 font-mono text-[0.8rem] text-[#fcedda]">
      <span className="select-none text-copper" aria-hidden="true">
        $
      </span>
      <code className="flex-1 overflow-x-auto whitespace-nowrap">{text}</code>
      <button
        type="button"
        onClick={() => {
          navigator.clipboard?.writeText(text).catch(() => {})
          setDone(true)
          setTimeout(() => setDone(false), 1600)
        }}
        className="grid size-8 shrink-0 cursor-pointer place-items-center rounded-lg text-[#b5aaa4] transition-colors hover:bg-white/10 hover:text-[#fcedda]"
        aria-label={done ? 'Copied' : 'Copy command'}
      >
        {done ? <IconCheck className="size-4 text-copper" /> : <IconCopy className="size-4" />}
      </button>
    </div>
  )
}

export function Install() {
  return (
    <section id="install" aria-labelledby="install-title" className="border-t border-line py-24 md:py-32">
      <div className="wrap">
        <SectionHead id="install-title" title="Install in two minutes.">
          No sign-up. Vauleto ships as signed APKs on GitHub, with checksums. Updates install over the old version and keep your documents.
        </SectionHead>

        <div className="mt-14 grid gap-5 lg:grid-cols-2 [&>*]:min-w-0 [&_code]:[overflow-wrap:anywhere]">
          <Reveal className="rounded-[1.75rem] border border-line bg-card p-7 md:p-9">
            <p className="eyebrow">Android {site.minAndroid}+</p>
            <h3 className="mt-3 text-[1.7rem] font-normal tracking-[-0.03em]">The app</h3>
            <ol className="mt-6 space-y-4 text-soft">
              <li>
                <span className="text-ink">1.</span> From the latest release, download <code className="font-mono text-[0.85rem] text-ink">vauleto-{site.version}-arm64-v8a.apk</code>. It suits almost
                every phone; if unsure, take <code className="font-mono text-[0.85rem] text-ink">universal</code>.
              </li>
              <li>
                <span className="text-ink">2.</span> Optionally, check it against <code className="font-mono text-[0.85rem] text-ink">SHA256SUMS.txt</code>:
                <CopyLine text={SUMS} />
              </li>
              <li>
                <span className="text-ink">3.</span> Open the APK on your phone and allow the install.
              </li>
            </ol>
            <div className="mt-8 flex flex-wrap gap-3">
              <a href={site.releases} className="btn btn-primary">
                <IconDownload />
                Latest release
              </a>
              <a href={site.obtainium} className="btn btn-ghost">
                Auto-update with Obtainium
                <IconArrow className="size-4" />
              </a>
            </div>
          </Reveal>

          <Reveal delay={120} className="rounded-[1.75rem] border border-line bg-card p-7 md:p-9">
            <p className="eyebrow">Optional</p>
            <h3 className="mt-3 text-[1.7rem] font-normal tracking-[-0.03em]">The browser extension</h3>
            <div className="mt-6 space-y-6 text-soft">
              <div>
                <p className="font-medium text-ink">Firefox</p>
                <p className="mt-1">
                  Open <code className="font-mono text-[0.85rem] text-ink">vauleto-link-{site.version}-firefox-signed.xpi</code> from the release and click Add.
                </p>
              </div>
              <div>
                <p className="font-medium text-ink">Chrome, Edge, Brave</p>
                <p className="mt-1">
                  Unzip <code className="font-mono text-[0.85rem] text-ink">vauleto-link-{site.version}-chrome.zip</code> to a folder you&rsquo;ll keep, open{' '}
                  <code className="font-mono text-[0.85rem] text-ink">chrome://extensions</code>, turn on Developer mode, then Load unpacked.
                </p>
              </div>
            </div>
            <div className="mt-8">
              <a href={site.repo + '#browser-extension'} className="btn btn-ghost">
                Extension guide
                <IconArrow className="size-4" />
              </a>
            </div>
          </Reveal>
        </div>
      </div>
    </section>
  )
}

/* ---------- FAQ ---------- */

export function Faq() {
  return (
    <section id="faq" aria-labelledby="faq-title" className="border-t border-line py-24 md:py-32">
      <div className="wrap grid gap-12 lg:grid-cols-[0.8fr_1.2fr] lg:gap-20">
        <SectionHead id="faq-title" title="Fair questions.">
          Something missing?{' '}
          <a className="underline decoration-copper underline-offset-4 hover:text-ink" href={site.issues}>
            Open an issue
          </a>
          .
        </SectionHead>
        <div>
          {faqs.map((f, i) => (
            <Reveal key={f.q} delay={i * 40}>
              <details className="group border-b border-line first:border-t" name="faq">
                <summary className="flex items-center gap-6 py-6 text-[1.2rem] tracking-[-0.02em] transition-colors hover:text-copper-ink md:text-[1.35rem]">
                  <h3 className="flex-1 font-normal">{f.q}</h3>
                  <span className="plus relative grid size-10 shrink-0 place-items-center">
                    <Shape kind="cookie9" className="faq-shape absolute inset-0 size-full" />
                    <IconPlus className="relative size-4" />
                  </span>
                </summary>
                <div className="answer">
                  <p className="overflow-hidden pb-6 pr-14 text-soft">{f.a}</p>
                </div>
              </details>
            </Reveal>
          ))}
        </div>
      </div>
    </section>
  )
}

/* ---------- Closing band and footer ---------- */

const TYPE_SHAPES = ['cookie9', 'clover4', 'sunny', 'squircle', 'flower', 'pentagon', 'cookie6', 'burst', 'triangle', 'clover8', 'cookie12', 'cookie4']
const TYPE_TONES = ['#fa6e5a', '#3c9a5f', '#3b6fd8', '#c98a12', '#8a55d8', '#2296a6']

export function Closing() {
  return (
    <section id="documents" aria-labelledby="documents-title" className="border-t border-line py-24 md:py-32">
      <div className="wrap">
        <SectionHead id="documents-title" title="Whatever's in your wallet. And the drawer.">
          Each document keeps its fields, scans, pages, tags, people and expiry date.
        </SectionHead>

        <ul className="mt-12 flex flex-wrap gap-2.5">
          {docTypes.map((t, i) => (
            <Reveal as="li" key={t} delay={(i % 9) * 35} className="doc-chip">
              <Shape kind={TYPE_SHAPES[i % TYPE_SHAPES.length]} className="size-5 shrink-0" style={{ fill: TYPE_TONES[i % TYPE_TONES.length] }} />
              {t}
            </Reveal>
          ))}
        </ul>

        <p className="eyebrow mt-16">It reads</p>
        <div className="mt-4 overflow-hidden rounded-[1.75rem] border border-line bg-paper">
          <div className="-m-px grid sm:grid-cols-2 lg:grid-cols-4">
          {reads.map(([k, v], i) => (
            <Reveal key={k} delay={i * 80} className="border-l border-t border-line p-6">
              <p className="text-[1.15rem] leading-snug tracking-[-0.02em]">{k}</p>
              <p className="mt-1 text-[0.92rem] text-soft">{v}</p>
            </Reveal>
          ))}
          </div>
        </div>

      </div>
    </section>
  )
}

export function Footer() {
  const [ref, on] = useInView({ threshold: 0.3 })
  const links = [
    ['Releases', site.releases],
    ['Source code', site.repo],
    ['Privacy policy', site.privacy],
    ['Report a bug', site.issues],
    ['Report a security issue', site.security],
    ['Licence (GPL-3.0)', site.license],
  ]
  return (
    <footer className="ink-section pt-20">
      <div className="wrap">
        <div className="flex flex-col gap-12 md:flex-row md:justify-between">
          <div className="max-w-[22rem]">
            <Mark className="size-12" />
          </div>
          <nav aria-label="Project links">
            <ul className="grid gap-x-12 gap-y-2 whitespace-nowrap text-[0.95rem] sm:grid-cols-2">
              {links.map(([l, h]) => (
                <li key={l}>
                  <a href={h} className="navlink !text-[#fcedda]/80 hover:!text-[#fcedda]">
                    {l}
                  </a>
                </li>
              ))}
            </ul>
          </nav>
        </div>

        <div ref={ref} className="mt-20">
          <div className={`wipe text-copper ${on ? 'is-on' : ''}`}>
            <Wordmark className="h-auto w-full" title="Vauleto" />
          </div>
        </div>

        <div className="flex flex-col gap-2 border-t border-line py-7 text-[0.82rem] text-soft md:flex-row md:justify-between">
          <p>
            Made by{' '}
            <a href={site.authorUrl} className="underline decoration-copper underline-offset-4 hover:text-[#fcedda]">
              {site.author}
            </a>
            . Free software under the GNU GPL v3.0.
          </p>
          <p>Wordmark drawn from Zing Script Rust by Fontfabric.</p>
        </div>
      </div>
    </footer>
  )
}

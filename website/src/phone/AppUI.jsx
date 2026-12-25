/**
 * A small HTML replica of the Vauleto app, drawn at 22.5em wide (1em = 16
 * logical px on a 360dp phone) so it scales with its container. Colours come
 * from CSS variables, so the Themes section can repaint it with any palette.
 * Everything shown is made-up specimen data.
 */
import { Mark, Wordmark } from '../lib.jsx'
import { Shape } from '../shapes.jsx'

/* ---------- Icons (Lucide-style, 24 grid) ---------- */

const P = {
  car: 'M19 17h2v-4.5a2 2 0 0 0-.6-1.4L18 8.5A2 2 0 0 0 16.6 8H7.4A2 2 0 0 0 6 8.5L3.6 11A2 2 0 0 0 3 12.5V17h2M7 17h10M5 17a2 2 0 1 0 4 0 2 2 0 1 0-4 0M15 17a2 2 0 1 0 4 0 2 2 0 1 0-4 0',
  passport: 'M6 3h11a2 2 0 0 1 2 2v14a2 2 0 0 1-2 2H6a1 1 0 0 1-1-1V4a1 1 0 0 1 1-1ZM12 8a2 2 0 1 0 0 4 2 2 0 1 0 0-4M9 16a3 3 0 0 1 6 0',
  heart: 'M19 14c1.5-1.5 3-3.2 3-5.5A5.5 5.5 0 0 0 16.5 3c-1.8 0-3 .5-4.5 2-1.5-1.5-2.7-2-4.5-2A5.5 5.5 0 0 0 2 8.5c0 2.3 1.5 4 3 5.5l7 7ZM3.5 12h4l1.5-3 2 6 1.5-3h4',
  card: 'M4 5h16a2 2 0 0 1 2 2v10a2 2 0 0 1-2 2H4a2 2 0 0 1-2-2V7a2 2 0 0 1 2-2ZM2 10h20M6 15h4',
  wifi: 'M5 12.55a11 11 0 0 1 14 0M1.5 9a16 16 0 0 1 21 0M8.5 16.1a6 6 0 0 1 7 0M12 20h.01',
  umbrella: 'M22 12a10.06 10.06 1 0 0-20 0ZM12 12v8a2 2 0 0 0 4 0M12 2v1',
  receipt: 'M5 2v20l2-1.5L9 22l2-1.5L13 22l2-1.5L17 22l2-1.5V2l-2 1.5L15 2l-2 1.5L11 2 9 3.5 7 2ZM9 8h6M9 12h6M9 16h4',
  search: 'M11 4a7 7 0 1 0 0 14 7 7 0 1 0 0-14M21 21l-4.3-4.3',
  filter: 'M22 3H2l8 9.46V19l4 2v-8.54Z',
  gear: 'M12.22 2h-.44a2 2 0 0 0-2 2v.18a2 2 0 0 1-1 1.73l-.43.25a2 2 0 0 1-2 0l-.15-.08a2 2 0 0 0-2.73.73l-.22.38a2 2 0 0 0 .73 2.73l.15.1a2 2 0 0 1 1 1.72v.51a2 2 0 0 1-1 1.74l-.15.09a2 2 0 0 0-.73 2.73l.22.38a2 2 0 0 0 2.73.73l.15-.08a2 2 0 0 1 2 0l.43.25a2 2 0 0 1 1 1.73V20a2 2 0 0 0 2 2h.44a2 2 0 0 0 2-2v-.18a2 2 0 0 1 1-1.73l.43-.25a2 2 0 0 1 2 0l.15.08a2 2 0 0 0 2.73-.73l.22-.39a2 2 0 0 0-.73-2.73l-.15-.08a2 2 0 0 1-1-1.74v-.5a2 2 0 0 1 1-1.74l.15-.09a2 2 0 0 0 .73-2.73l-.22-.38a2 2 0 0 0-2.73-.73l-.15.08a2 2 0 0 1-2 0l-.43-.25a2 2 0 0 1-1-1.73V4a2 2 0 0 0-2-2ZM12 9a3 3 0 1 0 0 6 3 3 0 1 0 0-6',
  more: 'M12 5h.01M12 12h.01M12 19h.01',
  plus: 'M12 5v14M5 12h14',
  back: 'M19 12H5M12 19l-7-7 7-7',
  edit: 'M17 3a2.85 2.83 0 1 1 4 4L7.5 20.5 2 22l1.5-5.5ZM15 5l4 4',
  calendar: 'M5 5h14a2 2 0 0 1 2 2v12a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V7a2 2 0 0 1 2-2ZM3 10h18M8 3v4M16 3v4',
  copy: 'M10 8h10a2 2 0 0 1 2 2v10a2 2 0 0 1-2 2H10a2 2 0 0 1-2-2V10a2 2 0 0 1 2-2ZM4 16a2 2 0 0 1-2-2V4a2 2 0 0 1 2-2h10a2 2 0 0 1 2 2',
  check: 'M5 12.5 9.5 17 19 7.5',
  close: 'M18 6 6 18M6 6l12 12',
  share: 'M18 3a3 3 0 1 0 0 6 3 3 0 1 0 0-6M6 9a3 3 0 1 0 0 6 3 3 0 1 0 0-6M18 15a3 3 0 1 0 0 6 3 3 0 1 0 0-6M8.6 13.5l6.8 4M15.4 6.5l-6.8 4',
  pdf: 'M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8ZM14 2v6h6M9 15h6M9 18h4',
  tag: 'M12.6 2.6A2 2 0 0 0 11.2 2H4a2 2 0 0 0-2 2v7.2a2 2 0 0 0 .6 1.4l8.7 8.7a2.4 2.4 0 0 0 3.4 0l6.6-6.6a2.4 2.4 0 0 0 0-3.4ZM7.5 7.5h.01',
}

export function I({ name, className = 'ai' }) {
  return (
    <svg viewBox="0 0 24 24" className={className} fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
      <path d={P[name]} />
    </svg>
  )
}

function StatusBar() {
  return (
    <div className="a-sb">
      <span>9:41</span>
      <span className="a-sb-icons">
        <svg viewBox="0 0 24 24" fill="currentColor">
          <path d="M12 18.5a1.6 1.6 0 1 0 0 .01ZM2 9a15 15 0 0 1 20 0l-1.6 1.8a12.6 12.6 0 0 0-16.8 0ZM5.2 12.5a10.5 10.5 0 0 1 13.6 0l-1.6 1.8a8 8 0 0 0-10.4 0ZM8.4 16a6 6 0 0 1 7.2 0L12 19.5Z" />
        </svg>
        <svg viewBox="0 0 24 24" fill="currentColor">
          <path d="M4 18h3v3H4ZM9.5 14h3v7h-3ZM15 9h3v12h-3ZM20 4h2v17h-2Z" />
        </svg>
        <svg viewBox="0 0 28 24" fill="currentColor">
          <path d="M3 7h19a2 2 0 0 1 2 2v6a2 2 0 0 1-2 2H3a2 2 0 0 1-2-2V9a2 2 0 0 1 2-2Zm0 2v6h12V9Zm22 1h1.5v4H25Z" />
        </svg>
      </span>
    </div>
  )
}

/* ---------- Data ---------- */

export const DOCS = [
  { id: 'licence', title: 'Driving licence', sub: 'DL-0000-1234', icon: 'car', hue: '#3c9a5f', tint: '#dfe3d8', who: 'AR', star: true },
  { id: 'passport', title: 'Passport', sub: 'X1234567', icon: 'passport', hue: '#3b6fd8', tint: '#e0dbe8', who: 'AR' },
  { id: 'health', title: 'Health card', sub: 'HC 9876 5432', icon: 'heart', hue: '#d4405a', tint: '#f2d4d6', who: 'SR' },
  { id: 'bank', title: 'Bank card', sub: '0000 1111 2222 3333', icon: 'card', hue: '#8a55d8', tint: '#e6d6e8', who: 'AR' },
  { id: 'bill', title: 'Electricity bill', sub: 'Due 14 Jan · 1,240.00', icon: 'receipt', hue: '#c98a12', tint: '#f4e3c9' },
  { id: 'wifi', title: 'Home Wi-Fi', sub: 'Rivera-Home', icon: 'wifi', hue: '#e38a1e', tint: '#f5dcc8' },
  { id: 'insurance', title: 'Car insurance', sub: 'POL-000-111', icon: 'umbrella', hue: '#2296a6', tint: '#d5e1e2', who: 'SR' },
]

export const FIELDS = [
  { label: 'Surname', value: 'Rivera' },
  { label: 'Given names', value: 'Alex' },
  { label: 'Licence no.', value: 'DL-0000-1234' },
  { label: 'Date of birth', value: '01 Jan 1990' },
]

/* ---------- Pieces ---------- */

export function DocRow({ d, className = '', query }) {
  let title = d.title
  if (query) {
    const i = d.title.toLowerCase().indexOf(query)
    if (i >= 0)
      title = (
        <>
          {d.title.slice(0, i)}
          <mark>{d.title.slice(i, i + query.length)}</mark>
          {d.title.slice(i + query.length)}
        </>
      )
  }
  return (
    <div className={`a-row ${className}`}>
      <span className="a-tile" style={{ '--hue': d.hue, '--tint': d.tint }}>
        <I name={d.icon} className="ai ai-lg" />
        {d.who && <span className="a-who">{d.who}</span>}
      </span>
      <span className="a-row-text">
        <span className="a-row-title">
          {title}
          {d.star && <span className="a-star">★</span>}
        </span>
        <span className="a-row-sub">{d.sub}</span>
      </span>
      <I name="more" className="ai a-muted" />
    </div>
  )
}

export function Fab({ shape = 'cookie9' }) {
  return (
    <span className="a-fab">
      <Shape kind={shape} />
      <I name="plus" className="ai ai-lg" />
    </span>
  )
}

/** A specimen licence, the same one the app's screenshots use. */
export function LicenceCard({ className = '', ocr = false }) {
  const lines = [
    ['1.', 'RIVERA', 'l1'],
    ['2.', 'ALEX', 'l2'],
    ['3.', '01.01.1990 SAMPLE CITY', 'l3 sm'],
    ['4b.', '03.02.2027', 'l4 sm'],
    ['5.', 'DL-0000-1234', 'l5'],
  ]
  return (
    <div className={`a-licence ${className}`}>
      <div className="a-licence-head">
        <b className={ocr ? 'ocr' : ''} style={{ '--k': 0 }}>
          UTOPIA
        </b>
        <small>DRIVING LICENCE</small>
      </div>
      <div className="a-licence-body">
        <span className="a-photo" />
        <span className="a-lines">
          {lines.map(([n, t, c], k) => (
            <span key={c} className={`a-line ${c} ${ocr ? 'ocr' : ''}`} style={{ '--k': k + 1 }}>
              {n} {t}
            </span>
          ))}
          <svg className="a-sign" viewBox="0 0 80 20" aria-hidden="true">
            <path d="M2 14c8-10 12 6 18-2s8-6 12 0 10-8 16 0 12-4 20-2" fill="none" stroke="currentColor" strokeWidth="1.6" strokeLinecap="round" />
          </svg>
        </span>
        <span className="a-specimen">SPECIMEN</span>
      </div>
    </div>
  )
}

function AppBarDetail() {
  return (
    <div className="a-bar">
      <I name="back" />
      <span className="a-bar-title">Driving licence</span>
      <I name="edit" />
      <I name="more" />
    </div>
  )
}

function Expiry() {
  return (
    <div className="a-expiry">
      <I name="calendar" />
      Expires in 40 days · 3 Feb 2027
    </div>
  )
}

/* ---------- Screens ---------- */

export function HomeScreen({ query = '', typing = false, intro = false, docs = DOCS.slice(0, 6) }) {
  return (
    <div className={`app ${typing ? 'a-finding' : ''} ${intro ? 'a-intro' : ''}`}>
      <StatusBar />
      <div className="a-home-head">
        <Mark className="a-mark" />
        <Wordmark className="a-wordmark" title="" />
        <span className="flex-1" />
        <I name="filter" />
        <I name="gear" />
      </div>
      <div className="a-search">
        <I name="search" className="ai a-muted" />
        {typing ? (
          <span className="a-search-typed">
            <span className="typed-q">pass</span>
            <span className="a-search-ph">Search names, numbers, text…</span>
          </span>
        ) : (
          <span className="a-search-ph">{query || 'Search names, numbers, text…'}</span>
        )}
      </div>
      <div className="a-list">
        {docs.map((d, i) => (
          <div key={d.id} className={`a-row-wrap ${intro ? 'intro' : ''} ${d.id === 'passport' ? 'is-hit' : 'is-miss'}`} style={{ '--k': i }}>
            <DocRow d={d} query={typing && d.id === 'passport' ? 'pass' : ''} />
          </div>
        ))}
      </div>
      <Fab />
    </div>
  )
}

export function DetailScreen({ mode = '' }) {
  return (
    <div className={`app a-detail ${mode}`}>
      <StatusBar />
      <AppBarDetail />
      <div className="a-scroll">
        <LicenceCard />
        <Expiry />
        <div className="a-section">
          <span>Details</span>
          <small>Tap to copy · hold to select</small>
        </div>
        <div className="a-fields">
          {FIELDS.map((f, i) => (
            <div key={f.label} className={`a-field f${i}`}>
              <span className="a-check">
                <I name="check" className="ai" />
              </span>
              <span className="a-field-text">
                <span className="a-field-label">{f.label}</span>
                <span className="a-field-value">{f.value}</span>
              </span>
              <I name="copy" className="ai a-muted a-field-copy" />
            </div>
          ))}
        </div>
      </div>

      {mode === 'copying' && (
        <>
          <div className="a-snack">
            <I name="check" className="ai" />
            <span className="flex-1">Licence no. copied</span>
            <span className="a-snack-note">Clears in 30 s</span>
            <span className="a-snack-bar" />
          </div>
        </>
      )}
      {mode === 'sharing' && (
        <>
          <div className="a-sheet a-share">
            <span className="a-grab" />
            <p className="a-sheet-title">Share 2 fields and 1 page</p>
            <p className="a-sheet-sub">Numbers on the scan are blacked out.</p>
            <div className="a-apps">
              {['#3c9a5f', '#3b6fd8', '#e38a1e', '#8a55d8'].map((c, i) => (
                <span key={c} className="a-app" style={{ '--c': c }}>
                  <Shape kind={['cookie9', 'clover4', 'sunny', 'squircle'][i]} />
                </span>
              ))}
            </div>
            <span className="a-btn">
              <I name="pdf" className="ai" /> Export PDF
            </span>
          </div>
        </>
      )}
    </div>
  )
}

export function ScanScreen() {
  return (
    <div className="app a-scan">
      <div className="a-cam">
        <StatusBar />
        <div className="a-cam-top">
          <I name="close" />
          <span>Scan a document</span>
        </div>
        <div className="a-cam-stage">
          <div className="a-cam-card">
            <LicenceCard ocr />
            <span className="a-scanline" />
          </div>
          <span className="a-corner c1" />
          <span className="a-corner c2" />
          <span className="a-corner c3" />
          <span className="a-corner c4" />
        </div>
        <span className="a-shutter" />
        <span className="a-flash" />
      </div>
      <div className="a-sheet a-picked">
        <span className="a-grab" />
        <div className="a-picked-head">
          <p className="a-sheet-title">4 fields</p>
          <span className="a-add">Add 4</span>
        </div>
        <p className="a-sheet-sub">Tap text on the page to add it as a field.</p>
        {FIELDS.map((f, i) => (
          <div key={f.label} className="a-pick" style={{ '--k': i }}>
            <span className="a-field-label">{f.label}</span>
            <span className="a-pick-value">{f.value.toUpperCase()}</span>
          </div>
        ))}
      </div>
    </div>
  )
}

/** One of the four "How it works" scenes, looping. */
export function Scene({ id }) {
  if (id === 'scan') return <ScanScreen />
  if (id === 'find') return <HomeScreen typing docs={DOCS} />
  if (id === 'copy') return <DetailScreen mode="copying" />
  return <DetailScreen mode="sharing" />
}

/** Settings › Browser link, with a request arriving from the laptop. */
export function LinkScreen() {
  return (
    <div className="app a-link">
      <StatusBar />
      <div className="a-bar">
        <I name="back" />
        <span className="a-bar-title">Browser link</span>
      </div>
      <div className="a-scroll">
        <p className="a-sheet-sub" style={{ marginTop: 0 }}>
          Copy fields and scans from this phone into Chrome or Firefox on your computer.
        </p>
        <div className="a-toggle-row">
          <span>Use Browser link</span>
          <span className="a-switch" />
        </div>
        <div className="a-section">
          <span>Paired browsers</span>
        </div>
        <div className="a-fields">
          <div className="a-field a-peer">
            <span className="a-field-text">
              <span className="a-field-value" style={{ fontFamily: 'inherit' }}>Firefox on laptop</span>
              <span className="a-field-label">Connected now</span>
            </span>
            <span className="a-dot" />
          </div>
          <div className="a-field">
            <span className="a-field-text">
              <span className="a-field-value" style={{ fontFamily: 'inherit' }}>Chrome on desktop</span>
              <span className="a-field-label">Last used 2 days ago</span>
            </span>
          </div>
        </div>
        <div className="a-request">
          <I name="share" className="ai" />
          <span className="a-field-text">
            <span className="a-field-label">Firefox asked for</span>
            <span>Licence no. · sent</span>
          </span>
          <I name="check" className="ai" />
        </div>
      </div>
    </div>
  )
}

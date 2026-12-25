/**
 * Copy, links and SEO for the landing page. One place to edit.
 * The page is served from GitHub Pages as a project site of h4636oh/vauleto,
 * which sits under the custom domain of the user site (h4636oh.com).
 */

export const site = {
  name: 'Vauleto',
  url: 'https://h4636oh.com/vauleto/',
  title: 'Vauleto: encrypted ID and document wallet for Android',
  description:
    'Keep passports, licences, ID cards, bills and policies encrypted on your phone. Scan to add, copy a number in a tap, share only what is needed. No account, no cloud, no tracking. Free and open source for Android.',
  keywords: [
    'Vauleto',
    'document wallet',
    'ID wallet app',
    'encrypted documents Android',
    'offline password and ID vault',
    'passport scanner',
    'driving licence app',
    'open source Android app',
    'no cloud',
    'privacy',
  ],
  version: '0.1.0',
  minAndroid: '7.0',
  themeColor: { light: '#fcedda', dark: '#262223' },
  ogImage: 'og.png',
  author: 'Deepanshu Choudhary',
  authorUrl: 'https://h4636oh.com',
  repo: 'https://github.com/h4636oh/vauleto',
  releases: 'https://github.com/h4636oh/vauleto/releases',
  latest: 'https://github.com/h4636oh/vauleto/releases/latest',
  issues: 'https://github.com/h4636oh/vauleto/issues/new/choose',
  security: 'https://github.com/h4636oh/vauleto/security/advisories/new',
  privacy: 'https://github.com/h4636oh/vauleto/blob/main/PRIVACY.md',
  protocol: 'https://github.com/h4636oh/vauleto/blob/main/extension/PROTOCOL.md',
  license: 'https://github.com/h4636oh/vauleto/blob/main/LICENSE',
  obtainium: 'https://github.com/ImranR98/Obtainium',
}

/** Things other wallets come with and this one doesn't. */
export const without = ['an account', 'a server', 'analytics', 'ads', 'crash reporting', 'cloud sync']

export const story = [
  {
    id: 'scan',
    seconds: 8,
    shape: 'cookie9',
    tint: '#fa6e5a',
    shot: 'scan-picker',
    alt: 'Animation: the camera scans a driving licence, the text is found, and four fields are added',
    kicker: 'Scan',
    title: 'Point the camera. The fields fill in.',
    body: 'Take a photo or import an image or PDF. Text is read on the phone, then you tap what to keep. Passport and ID machine-readable zones, QR codes and licence barcodes are read too.',
  },
  {
    id: 'find',
    seconds: 7,
    shape: 'clover4',
    tint: '#7fa7d9',
    shot: 'home',
    alt: 'Animation: typing "pass" in search narrows the document list to the passport',
    kicker: 'Find',
    title: 'Every card, one search away.',
    body: 'Search names, numbers and text across everything. Filter by person or by tag, so the family’s papers stay apart.',
  },
  {
    id: 'copy',
    seconds: 6.5,
    shape: 'sunny',
    tint: '#e3b448',
    shot: 'detail',
    alt: 'Animation: tapping the licence number copies it, and a notice says the clipboard clears in 30 seconds',
    kicker: 'Copy',
    title: 'Tap a number. It’s on the clipboard.',
    body: 'Fields copy with one tap, and the clipboard is wiped after 30 seconds.',
  },
  {
    id: 'share',
    seconds: 8,
    shape: 'flower',
    tint: '#8fbf8a',
    shot: 'edit',
    alt: 'Animation: two fields are picked, numbers on the scan are blacked out, and the share sheet opens',
    kicker: 'Share',
    title: 'Send the two fields they asked for.',
    body: 'Pick the fields and pages to share, black out numbers on a scan, or export a PDF.',
  },
]

export const features = [
  { n: '01', title: 'Expiry reminders', body: 'A nudge before a passport or licence runs out, not after.' },
  { n: '02', title: 'Present mode', body: 'Show one document at a counter. Leaving it needs your unlock.' },
  { n: '03', title: 'Encrypted backups', body: 'By hand or automatically to a folder you pick, sealed with your password.' },
]

export const specs = [
  { k: 'Documents', v: 'AES-256-GCM', note: 'Key held in the Android Keystore, released by your fingerprint or screen lock.' },
  { k: 'Backups', v: 'Argon2id + AES-256-GCM', note: 'A password you choose. Android’s cloud backup is off for the app.' },
  { k: 'Browser link', v: 'X25519 + AES-256-GCM', note: 'Local network only, end to end, paired by QR code.' },
  { k: 'Clipboard', v: 'Cleared in 30 s', note: 'On the phone and in the browser extension.' },
  { k: 'Screen', v: 'Capture blocked', note: 'No screenshots, no recent-apps preview.' },
  { k: 'Network', v: '0 requests', note: 'The app has no server to talk to.' },
]

export const docTypes = [
  'Passport', 'Driving licence', 'National ID card', 'Health card', 'Bank and credit cards', 'Visa and residence permit', 'Insurance policies',
  'Bills and receipts', 'Warranty cards', 'Vehicle registration', 'Birth and marriage certificates', 'Vaccination records', 'Student and work IDs',
  'Tax and social security numbers', 'Loyalty and membership cards', 'Wi-Fi passwords', 'Licence keys',
]

export const reads = [
  ['Machine-readable zones', 'on passports and ID cards'],
  ['QR codes and licence barcodes', 'decoded on the phone'],
  ['Printed text', 'Latin, Devanagari, Chinese, Japanese and Korean'],
  ['Photos, images and PDFs', 'from the camera, gallery or files'],
]

export const faqs = [
  {
    q: 'Is Vauleto free?',
    a: 'Yes. It is free and open source under the GNU GPL v3.0. There are no ads, no in-app purchases and no paid tier.',
  },
  {
    q: 'Where are my documents stored?',
    a: 'Only on your phone, encrypted with AES-256-GCM. The key lives in the Android Keystore and needs your fingerprint or screen lock. Nothing is uploaded anywhere.',
  },
  {
    q: 'What happens if I lose my phone?',
    a: 'Your documents go with it, unless you keep a backup. Vauleto makes encrypted backup files, by hand or automatically to a folder you choose. Restore one on the new phone with your backup password.',
  },
  {
    q: 'Does scanning send my photos to Google?',
    a: 'No. Text and barcodes are read on the phone with Google ML Kit. Some scanner parts come from Google Play services, which may send Google device and usage metrics, but not your images or the text in them. Without Play services, scanning still works with a plain photo.',
  },
  {
    q: 'Is there an iPhone version?',
    a: 'Not now. Vauleto is for Android 7.0 and newer.',
  },
  {
    q: 'Has it been audited?',
    a: 'Not yet. Version 0.1.0 is a beta and has not had an independent security audit. The code is public, and security problems can be reported privately through GitHub.',
  },
  {
    q: 'Why is it not on the Play Store?',
    a: 'It is distributed as signed APKs on GitHub Releases, with SHA-256 checksums. Add the repository to Obtainium to get updates automatically.',
  },
]

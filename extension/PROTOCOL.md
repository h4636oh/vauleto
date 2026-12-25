# Vauleto Link protocol, version 2

Vauleto Link lets a browser extension copy fields from the Vauleto app on a
phone in the same local network. There is no server, account or cloud: the
phone listens on the LAN and the extension connects to it directly.

Implementations:

- Browser: `extension/src/protocol.js` (WebCrypto + WebSocket), used by the popup
  and by the Node tests.
- Phone: `app/lib/link/link_crypto.dart` and `app/lib/link/link_server.dart`
  (`package:cryptography`, `dart:io`).

Notation: `b64u` is base64url without padding (strict alphabet; wrong lengths
are rejected). `||` is concatenation. All keys and nonces are 32 bytes.

## 1. Pairing (once per browser)

1. The extension generates a long-term X25519 key pair (`extLong`) and a
   random 32-byte pairing secret `S`. The private key is a non-extractable
   WebCrypto key kept in the extension's IndexedDB; `S`, the public key and
   the browser name are kept in `storage.local`. The record holds no vault
   data.
2. It shows a QR code (byte mode, error correction M), blurred until the user
   clicks it and blurred again after 60 s or when the page is hidden,
   containing

   ```
   vauleto-pair:2:<b64u extLong public>:<b64u S>:<percent-encoded browser name>
   ```

   (about 120 bytes, a version 8 QR code).
3. The phone scans it (camera or a picture, decoded on device by ML Kit) and
   at once stores `{id = b64u extLong public, secret = S, name, created,
   ask = true, v = 2}` in Android Keystore-backed secure storage. Scanning is
   the approval: there is no second question, and the browser's first
   connection (within 10 minutes of the scan) needs no Allow tap (it finds
   the phone and connects by itself, usually within a second). Later
   connections ask first ("Ask before connecting", section 3) until the user
   turns that off for the browser. Pairing the same key again replaces the
   old record; at most 10 browsers are kept. A `vauleto-pair:1:` code (an
   old extension) is refused with "update the extension".

**Phone identity.** The phone has a static X25519 key per browser:
`phoneStatic = X25519 key from seed HMAC-SHA256(M, "vauleto-link phone static
v2" || 0x00 || utf8(id))`, where `M` is 32 random bytes made once and kept in
Keystore-backed secure storage (it survives restarts; different browsers see
unrelated phone keys). The QR is shown by the browser, so it cannot carry the
phone's key: the extension pins `phoneStatic` (`phoneKey` in the pairing) on
its first successful handshake after the scan (trust on first use, while the
pairing is still `pending`) and from then on accepts no other key
(`phone_changed`). The browser proves itself by knowing `S` and the `extLong`
private key; the phone by knowing `S` and the `phoneStatic` private key.

**Version 1 pairings** (no phone key, static discovery tags) do not work with
version 2: the phone gives them no answer and lists them as "Update needed:
remove it and pair the browser again"; the extension replaces a version 1
record (and drops its extractable JWK) with a "Pair this browser again"
screen.

## 2. Transport and discovery

The phone runs a WebSocket server (`dart:io`) only while the user has
switched Browser link on and the vault is unlocked — or, while it is locked,
for browsers the user allowed to "Use while locked" (section 9; to every
other browser a locked phone stays silent). It binds all IPv4 interfaces on
port 47123 (or 47124..47127, else any free port). Nobody types an address:
the extension finds the phone itself. Browsers cannot send UDP, see their
own LAN address (WebRTC hides it behind random `.local` names in both Chrome
and Firefox, and `chrome.system.network` is for Chrome Apps only) or browse
mDNS; but they do resolve `.local` names through the operating system, so the
phone answers mDNS questions for a name derived from the pairing.

### Discovery tag

Every request (probe or WebSocket) carries a fresh tag:

```
n     = 16 random bytes (fresh per request)
t     = Unix time in seconds (the browser's clock plus the offset it learnt from `ready.now`)
tag   = b64u(HMAC-SHA256(S, "vauleto-link probe v2" || n || u64be(t))[0..16])   (22 characters)
proof = HMAC-SHA256(S, "vauleto-link probe reply v1" || n)
hp    = HMAC-SHA256(S, "vauleto-link probe addr v1" || n || h)
label = hex(HMAC-SHA256(S, "vauleto-link mdns v2" || u64be(floor(t / 3600)))[0..8])   (16 lowercase hex)
```

Only holders of `S` (the browser and the phone that scanned its QR) can
compute a tag. The phone checks it in constant time against every current
paired browser (the list is re-read when a browser is paired or removed, and
on a miss at most every 300 ms), accepts `t` only within 1 hour of its own
clock, and accepts each `n` once: nonces of accepted tags are kept (in
monotonic time) for 2 hours, at most 4096 of them, so a recorded probe or
upgrade request cannot be replayed to learn that the phone is there.
Exception: a browser paired less than 10 minutes ago that has never
connected may use any `t` (its clock may be off); its first `ready` tells it
the phone's time (`now`), and the extension corrects by that offset from
then on.

### What the phone answers

| Request | Answer |
|---|---|
| `GET /v2/probe?k=<tag>&n=<b64u n>&t=<t>` with a valid fresh tag, extension or no `Origin` | `200`, `{"v":2,"p":b64u(proof),"h":"a.b.c.d:port","hp":b64u(hp)}`, `Cache-Control: no-store`, and `Access-Control-Allow-Origin: <that origin>` so the extension page can read it. `h` is the phone's address on the asker's subnet (so a browser that came in by name can remember the address); the extension uses it only if `hp` checks out. |
| WebSocket upgrade `GET /v2?k=<tag>&n=<b64u n>&t=<t>` with a valid fresh tag, extension or no `Origin` | the WebSocket; the `hello` must then name the key of the browser that tag belongs to (else `unknown_browser`) |
| anything else: no tag, unknown, reused or stale tag, other path (including `/v1`) or method, web page `Origin`, missing nonce or time | **nothing**: the socket is dropped without a byte of HTTP |

So to anyone without a pairing the port is a TCP port that accepts and hangs
up; there is no banner, status code, header or error that says "Vauleto".
(Requests too malformed to parse still get Dart's generic `400`.)

### mDNS name

While the server runs, the phone answers multicast DNS (RFC 6762) questions
for `<label>.local` and `<label>-<suffix>.local` (suffix: 1-16 of `[a-z0-9]`)
for the labels of the previous, current and next hour of every paired
browser, with an `A` record of its Wi-Fi
address on the asker's subnet (TTL 120 s, cache-flush) plus an `NSEC` saying
there is no `AAAA` (so resolvers asking for both answer at once). Questions
from a port other than 5353 get a unicast "legacy" reply (RFC 6762 §6.7, id
echoed, TTL 10 s); `QU` questions also get a unicast copy. It never
announces, probes or browses, and questions for any other name are ignored,
so a scan of the network learns nothing. The responder binds UDP 5353 next to
Android's own mDNS stack (`SO_REUSEADDR`), joins 224.0.0.251 and holds the
Wi-Fi multicast lock while it runs (Android permission
`CHANGE_WIFI_MULTICAST_STATE`). If 5353 cannot be bound the link works
without the name.

The extension looks up `<label>-<6 random [a-z0-9]>.local` (the label of its
current hour), a fresh suffix per attempt, so negative caches (Firefox keeps failed lookups for 60 s, and
operating systems may too) never hide a phone that just came up.

### How the extension searches

Whenever it needs the phone (while the pairing QR is shown, and when a paired
popup opens) the extension races four lanes; the first valid proof wins and
cancels the rest:

1. **Known addresses** (up to 4, most recent first; 2.5 s timeout), then the
   other ports 47123..47127 on those hosts. A reconnect normally ends here
   within milliseconds.
2. **mDNS name**: every second a fresh `<label>-<random>.local`, all five
   ports at once (one lookup, 3 s timeout). Works on any subnet, including
   `10.x` and `172.16-31` networks. On success the extension connects to the
   address in `h` (when `hp` is valid; else to the name) and remembers it.
3. **Live-subnet detection by timing**: the `.1` gateway of each known /24,
   of the common subnets below (also `.254`), of every `192.168.x` and of a
   few others gets a probe (1.5 s timeout, at most 96 at once). A router that
   exists refuses the closed port within milliseconds (TCP RST; about 1 s on
   Windows, which retries), while a subnet that is not ours times out. Fast
   failures (under 1.2 s) mark live subnets: after 60 ms of grace the fastest
   ones (at most 4, and only those within max(3 x fastest, fastest + 50 ms))
   are swept in full, interleaved by host number, at most 112 probes at once,
   1 s timeout each. If more than 12 gateways fail fast (a firewall rejecting
   everything) the signal is ignored. A hotspot phone is its own gateway and
   is found by this probe directly.
4. **Fallback rounds** (after 2.5 s, lowest priority): the old exhaustive
   rounds — known addresses, the /24s of known addresses and of live subnets,
   `192.168.1.0/24` and `192.168.0.0/24`, then a rotating slice (about 1100
   addresses per round) of `192.168.29` (Jio), `.31` (Xiaomi), `.43` (Android
   hotspot), `.68`, `.86`, `.88`, `.100`, `.178`, `10.0.0`, `10.0.1`,
   `10.1.1`, `172.20.10` (iPhone hotspot) and the `.1` gateway of every
   `192.168.x`; 450 ms per unknown host; rounds 1.5 s apart.

At most about 230 probes are in flight (Chrome allows 256 sockets). Measured
in the tests with a simulated network (`extension/test/discovery_test.mjs`):
reconnect about 60 ms, first contact by mDNS under 100 ms after the phone
answers, a live /24 found and swept to the phone in about 140 ms; against the
real server, reconnect plus handshake about 10 ms on loopback. A probe counts
only if the reply carries the right `proof` for the extension's fresh nonce,
so another HTTP server on that address (or someone replaying a tag) cannot
pose as the phone. The first hit cancels the rest, the extension opens
`ws://host:port/v2?k=<tag>&n=…&t=…` (a fresh tag) and runs the handshake below, and on success
remembers the address (never an mDNS name) for the fast path next time.

`fetch` (with an `AbortController` per probe) is used rather than WebSocket
probes because it times out cleanly and Firefox throttles repeated failed
WebSocket connections to the same host. No extra permission is needed: the
phone's CORS header makes the reply readable from the extension page, and
the WebSocket was already allowed.

The manual address (`host:port`) is still accepted under "Can't find your
phone?" in the popup; the phone shows it under "Having trouble?". It goes
through the same tag check.

### Other transport rules

The server refuses (silently, as above) any `Origin` other than
`chrome-extension://`, `moz-extension://` or `safari-web-extension://` (or no
Origin), so ordinary web pages cannot talk to it. Limits: at most 4
authenticated connections (past the handshake; a fifth gets `busy`), at most
4 connections still in the handshake, at most 4 connections from one IP
address (further upgrades get no answer), and the handshake must complete
within 5 s of the upgrade. Idle HTTP connections close after 10 s.

Message sizes are enforced while the bytes arrive: the server upgrades the
WebSocket itself and passes the socket to `dart:io` through a filter that
reads only the frame headers (RFC 6455 §5.2) and destroys the connection as
soon as a frame, or a message summed over its continuation frames, is
announced larger than allowed — before any of it is buffered. The limit is
16 KiB until the browser has completed the handshake and 1 MiB after it
(the extension only sends small requests; scans travel phone → browser in
~175 KB frames and the browser accepts frames up to 8 MiB, so large files are
never affected). Control frames over 125 bytes are refused. Per-message
compression is off (compression next to secrets can leak
them through sizes). Plain `ws://` and `http://` are deliberate: browsers do
not accept self-signed certificates, and all security comes from the
handshake below.

## 3. Handshake

Messages 1-3 are JSON text frames.

```
ext -> phone  {"t":"hello","v":2,"id":b64u(extLong.pub),"e":b64u(eExt.pub),"n":b64u(Ne)}
phone -> ext  {"t":"hello2","s":b64u(phoneStatic.pub),"e":b64u(ePhone.pub),"n":b64u(Np),"c":b64u(confirmPhone)}
ext -> phone  {"t":"confirm","c":b64u(confirmExt)}
```

- `eExt`, `ePhone` are fresh X25519 key pairs; `Ne`, `Np` 32 random bytes.
- A `hello` with another `v` gets `{"t":"error","code":"version"}`; a
  `hello2` without `s` (a version 1 phone) is refused by the extension with
  `version`.
- The phone looks up `id`; unknown keys, or a key other than the one whose tag
  opened the socket, get `{"t":"error","code":"unknown_browser"}`. (A browser
  the phone no longer knows normally never gets this far: its tag is unknown,
  so it finds nothing.)
- Both sides compute

  ```
  dh1 = X25519(eExt, ePhone)            // forward secrecy
  dh2 = X25519(extLong, ePhone)         // authenticates the browser key
  dh3 = X25519(eExt, phoneStatic)       // authenticates the phone key
  T   = "vauleto-link v2" || 0x00 || extLong.pub || eExt.pub || Ne || phoneStatic.pub || ePhone.pub || Np
  OKM = HKDF-SHA256(ikm = dh1 || dh2 || dh3, salt = S, info = T, length = 128)
  kE2P = OKM[0..32]   kP2E = OKM[32..64]   macExt = OKM[64..96]   macPhone = OKM[96..128]
  confirmPhone = HMAC-SHA256(macPhone, "phone" || T)
  confirmExt   = HMAC-SHA256(macExt,   "ext"   || T)
  ```

  An all-zero X25519 output (low-order point) aborts the handshake.
- Before anything else the extension compares `s` with its pinned
  `phoneKey` (mismatch, or no pinned key on a pairing that is already
  `paired` → `phone_changed`, close; while the pairing is still `pending` the
  key is accepted and pinned once the session is ready), then checks
  `confirmPhone` (constant time); mismatch → `phone_auth_failed`, close. The phone checks `confirmExt`;
  mismatch → `{"t":"error","code":"bad_confirm"}`, close.
- From here on every frame is an encrypted binary frame (section 4). A
  browser whose "Ask before connecting" is off (or on its first connection
  right after the scan) is connected at once: the phone sends
  `{"type":"ready","phone":"Vauleto","device":"Pixel 8","v":2,"features":["files"],"now":<phone ms>}`
  and shows a non-blocking "<name> connected" notice with a one-tap
  Disconnect (and a small link icon that opens the connected browsers, each
  with Disconnect; the ongoing Link notification lists the connected
  browsers). When **Ask before connecting** is on for that browser
  (Settings › Browser link, per browser; on by default for every newly
  scanned browser) the phone first sends
  `{"type":"pending","why":"approval","device":"Pixel 8"}` and ask "<name> wants to connect"
  (Allow / Deny, optionally "Don't ask again until Vauleto locks"); no answer
  within 60 s counts as Deny, which sends `{"type":"error","code":"denied"}`
  and closes. The browser may send nothing before `ready`; anything it sends
  earlier closes the connection.
- `pending.why` `"pin"`: the vault is locked and this browser may use it
  with its PIN (section 9). This replaces the Allow prompt.
- `pending.why` names what the phone waits for. Extensions show "Tap Allow"
  for `approval` (or a missing `why`, as older phones send) and a generic
  "Waiting for your phone…" for any other value, and wait up to 90 s for
  `ready` or `error` either way — so a later phone can add reasons (for
  example unlocking with a PIN) without a version change.
- `device` (optional, in `pending` and `ready`, so encrypted) is the phone's
  friendly name: the device name the user set on Android (Settings › About
  phone), else its model ("Pixel 8"); trimmed, no control characters, at
  most 40 characters. The extension keeps it with the pairing and names the
  phone with it ("Connected to Pixel 8", "Enter the PIN for Pixel 8");
  without it (older phones) it says "your phone". `phone` stays "Vauleto"
  (older extensions show "Connected to Vauleto").
- The handshake must finish within 5 s of connecting (approval excluded).

## 4. Encrypted frames

```
frame = counter (8 bytes, big-endian) || AES-256-GCM(key, nonce, plaintext, aad) (ciphertext || 16-byte tag)
nonce = 0x00000000 || counter
aad   = counter (the 8 header bytes)
```

The extension encrypts with `kE2P`, the phone with `kP2E`. Each direction's
counter starts at 0 and increases by one per frame; the receiver accepts only
the exact next counter. Replays, drops, reordering, reflection of a frame back
to its sender, tampering or a decryption failure close the connection. The
plaintext is a UTF-8 JSON object with a string `type`. The phone accepts
frames up to 1 MiB (section 2, "Other transport rules").

## 5. Messages

Requests carry an integer `rid`; replies echo it.

| Direction | Message | Reply |
|---|---|---|
| ext → phone | `{"type":"list","rid":1}` | `{"type":"list","rid":1,"docs":[Doc…]}` |
| ext → phone | `{"type":"get","rid":2,"id":"…","path":"…"}` | `{"type":"value","rid":2,"label":"Number","value":"P1234567"}` |
| ext → phone | `{"type":"ping","rid":3}` | `{"type":"pong","rid":3}` |
| ext → phone | `{"type":"bye","rid":4}` | (phone closes) |
| ext → phone | `{"type":"getFile","rid":5,"id":"<doc id>","file":"<file id>"}` | file header + chunks (below) |
| phone → ext | `{"type":"push","label":"…","value":"…"}` | none |
| phone → ext | `{"type":"pushFile",…header without rid…}` + chunks | none |
| phone → ext | `{"type":"locked"}` | none: the vault locked; the phone closes next (section 9) |
| ext → phone | `{"type":"unlock",…}` (only after `pending` why `pin`) | `ready` or `pinError` (section 9) |
| either | `{"type":"error","rid":n,"code":"…"}` | |

`Doc = {"id","title","person"?,"tags":[…],"primary"?: path,"fields":[{"path","label"}],
"files":[File…],"filesPending"?: true}`;
`File = {"id","name","kind":"image"|"pdf","mime","size","pages"?}` (`size` in bytes,
`pages` only for PDFs whose page count the phone already knows).
The list never contains values or file bytes. `path` is the field's full label in the vault
(`"Passport > Number"`, `"Passport > Emails [2]"`, or the title for a
single-value document) and is unique within a document. `primary` is the
field the app shows on the document card (usually the document number).

`filesPending` means the phone has not finished decrypting that document's
scans after unlock (they decrypt in the background); the phone waits up to
10 s for them before answering `list`, and `getFile` always works because it
reads the scan from the database if it is not in memory yet.

### Scans (file transfer)

Scans are sent in chunks so that frames stay small:

```
{"type":"file","rid":5,"xfer":1,"name":"Passport 1.jpg","kind":"image","mime":"image/jpeg",
 "size":694,"sha256":"<b64u>","chunks":1}
{"type":"chunk","xfer":1,"i":0,"data":"<b64u of up to 128 KiB>"}
```

`pushFile` (phone-initiated "Send to computer") has the same header with
`type` = `pushFile` and no `rid`. Chunks carry 128 KiB of raw data each (a
~175 KB frame); `i` counts from 0 and must arrive in order. The receiver
allocates `size` bytes, rejects data beyond it, and on the last chunk checks
the length and SHA-256; any mismatch fails the transfer (and an out-of-order
or unknown chunk closes the connection). A transfer that receives nothing for
20 s fails. Other requests and replies may be interleaved with chunks.

Limits: files over 25 MiB are refused with
`{"type":"error","rid":n,"code":"too_large","size":…,"max":26214400}` (the
extension also rejects headers above 25 MiB). One `getFile` at a time per
connection (`busy` otherwise); `getFile` has its own rate limit: 4 burst, then
one per 15 s. Older phones answer `getFile` with `unsupported`; older
extensions ignore `files` — the extension is backward compatible, so the
protocol version did not change for it and `features` announces support.

Error codes: `unknown_browser`, `bad_confirm`, `denied`, `version`, `busy` (too many connections),
`protocol`, `timeout` (handshake; `unknown_browser` only after a tag/key mismatch); `not_found`, `bad_request`,
`rate_limited`, `locked`, `unsupported`, `too_large`, `busy` (requests); `pin_locked`,
`expired`, `not_enabled` (unlock, final), `idle`, `revoked` (locked-mode session end,
sent without `rid`). The browser adds `unreachable`, `phone_auth_failed`, `phone_changed`, `repair`, `closed`,
`replay`, `address`, `cancelled`, `locked` (the `locked` notice).

Limits: 30 requests burst then 2/s; `get` 10 burst then one per 3 s (per
connection). When the vault locks, every connection that was made the normal
way gets `{"type":"locked"}` and is closed (a request that races the lock is
answered `locked`); the extension shows "Phone locked" and keeps looking, so
it reconnects by itself after the next unlock. The server then stops unless a
browser has "Use while locked" (section 9). It checks every 2 s on its own,
and stops when the user switches the link off.

## 6. Security properties

- **Confidentiality and integrity on the LAN.** Everything after the
  handshake is AES-256-GCM with per-direction keys from a fresh ephemeral
  exchange: passive observers learn only sizes and timing (document count and
  title/label lengths, value lengths).
- **Mutual authentication.** Only a browser holding both the `extLong` private
  key and `S` can produce `confirmExt`; only a phone holding `S` and the
  private key of the pinned `phoneStatic` can produce `confirmPhone`. A man in
  the middle without `S` cannot derive the keys (all three DH results and `S`
  go into HKDF, together with a transcript of all public values and nonces).
- **QR leak.** The QR shows `extLong` public and `S`, not the private key.
  Someone who photographs it cannot connect as that browser, and — once the
  browser has pinned the phone's key on its first connection — cannot pose
  as the phone either (no fake documents, no pushes into its clipboard, no
  PIN prompt): that needs the phone's static private key, which never leaves
  the phone's secure storage. Remaining window: an attacker on the same LAN
  with a photo of the code who answers the browser before the real phone
  does, in the seconds between the scan and the first connection, would get
  pinned instead; the real phone then cannot connect (`phone_changed`), which
  shows. The QR is blurred until clicked and blurs again after 60 s.
- **User in the loop.** Pairing needs the user to scan the browser's code in
  the unlocked app (that scan is the approval). "Ask before connecting" is on
  for every newly scanned browser: after the first connection each
  connection needs Allow on the phone (with "Don't ask again until Vauleto
  locks"). The user can turn it off per browser; then connections are
  automatic but visible ("<name> connected" with Disconnect, the pill, and the
  connected browsers in the ongoing Link notification). Trade-off: with it
  off, someone who copies the extension profile (`S` in `storage.local` and
  the private key in IndexedDB — non-extractable only means scripts cannot
  export it, a copy of the profile files still works) can connect without a
  tap while the vault is unlocked, the link is on and they are on the same
  network — the phone shows it, and removing the browser ends it. Unpaired
  browsers can never connect (they cannot even get an answer).
- **Forward secrecy.** Session keys come from ephemeral keys; recording the
  traffic and later stealing `S` and `extLong` does not decrypt it (`dh1`
  needs an ephemeral private key that is gone).
- **Replay.** Fresh nonces from both sides make every session's keys unique;
  strict counters reject replays within a session.
- **Quiet on the network.** Without a pairing secret the phone gives no
  answer at all (section 2), so a LAN scan cannot tell it runs Vauleto.
  Tags are fresh per request and single-use, so recording the extension's
  subnet sweep does not let anyone find or track the phone later. The probe
  proof binds each reply to a fresh nonce. The mDNS responder answers only
  names derived from pairing secrets and the hour; it never announces itself,
  and the name contains nothing that says "Vauleto".
- **Minimal exposure.** The list has no values and no file bytes (only scan
  names, types and sizes); values and scans travel only when the user clicks
  them (or pushes one from the phone). File bytes are never stored by the
  extension: they live in memory and in blob: URLs that are revoked after 60 s
  or when the popup (or its window) closes; photo thumbnails in the pop-out
  window are blob: URLs revoked on disconnect. Gets are rate
  limited. While a browser is connected the phone shows a small link icon
  (tap: the connected browsers, Disconnect) and a snackbar for every value
  sent.

## 7. Versioning and extensions

The protocol version (`v`, the QR's `2`, the `vauleto-link v2` transcript label, the `/v2` paths) changes
only when old and new sides could no longer talk. Everything else is
additive and both sides ignore what they do not know: unknown JSON fields,
unknown `features` in `ready`, unknown `pending.why` values (shown as
waiting), and unknown request types (answered `unsupported`). New
capabilities are announced in `features` and new reasons to wait in `why`.

## 8. Limits

- The phone's listening port is visible to the whole LAN as an open TCP port
  that hangs up (it says nothing to anyone without a pairing, but can be
  flooded). The server only runs while the link is on and the vault is
  unlocked, or while some browser has "Use while locked".
- The mDNS label travels in clear on the local network (multicast) and
  changes every hour. Someone on the LAN who sees one lookup can, for that
  hour and the next, ask for the same label and learn the phone's address
  while the link is on, and can tell the same browser/phone pair is around
  in that window (also on another network the same hour); after that the
  label says nothing. Trade-off: a per-lookup name would need the phone to
  answer names it cannot predict, which mDNS cannot do without breaking
  instant discovery; hourly labels keep discovery instant (the phone answers
  the previous, current and next hour to allow for clock differences). The
  name itself reveals nothing. Linux needs an mDNS resolver
  (systemd-resolved with mDNS, or avahi + nss-mdns, the default on common
  desktops); macOS and Windows 10+ resolve `.local` natively; ChromeOS may
  not. Without it the subnet lanes still work.
- Tags travel in clear (`http://`, `ws://`) but are fresh per request,
  bound to a time within an hour, and accepted once, so a recorded tag cannot
  be replayed (except, within its hour, right after the phone's server
  restarted and forgot the nonces it saw; even then it only shows that the
  phone is there). A browser clock more than 1 hour off the phone's (after
  the first connection, which learns the offset) makes discovery fail.
- The `hello` key and the phone's static key in `hello2` are sent in clear,
  so someone on the LAN can tell the same browser/phone pair connecting again
  (they reveal nothing else; each browser sees its own phone key, so the
  phone cannot be linked across browsers by it).
- Without mDNS, discovery probes a few hundred gateways and up to a few
  thousand private addresses on one port while searching (only from the open
  popup). It can still miss the phone when:
  mDNS does not work (multicast filtered by the access point, no resolver on
  the computer) and the network's gateway is not one the extension checks or
  does not refuse connections quickly (e.g. corporate `10.x` or `172.16-31`
  networks, networks wider than /24 where the phone moved outside the
  remembered /24);
  the Wi-Fi isolates clients (guest networks, many hotels and offices); a VPN
  on the computer captures LAN traffic; the phone fell back to a random port;
  or a future browser "local network access" rule blocks the requests. The
  manual address under "Can't find your phone?" covers these.
- Removing a browser on the phone makes it silent to that browser: the
  extension keeps looking and its "Can't find your phone?" section suggests
  pairing again (there is no `unknown_browser` message any more in that case).
- Browser "local network access" rules: Chrome (142+) gives extension pages
  the loopback address space, so their requests to LAN addresses and `.local`
  names are not gated (Chrome 159 tested headless); Firefox (LNA on for all
  from 153, WebSockets from 154) treats top-level extension pages as "local"
  and does not prompt. An Android app targeting API 37+ will need the
  `ACCESS_LOCAL_NETWORK` runtime permission for the server and mDNS (the app
  targets a lower API today).
- Downloaded scans are ordinary files in the Downloads folder; deleting them
  is up to the user. Copied images sit in the clipboard like text values.
- Values copied in the browser sit in the system clipboard (and any clipboard
  history/manager). The popup clears it after 30 s only while it stays open
  and focused; the popup closes as soon as you click into a page. The pop-out
  window stays open, but clicking into a page takes its focus, so the same
  applies there.
- Nothing the extension stores is encrypted at rest against a copy of the
  browser profile: `storage.local` is plain, and IndexedDB keys are only
  non-extractable to scripts. Anyone with the profile gets the pairing and a
  remembered ticket (see "User in the loop": keep "Ask before connecting" on
  for browsers on shared computers).
- There is no revocation message: removing a browser on the phone closes its
  open connections and makes the phone silent to it.

## 9. Use while locked (PIN)

Off by default, per paired browser (Settings › Browser link › the browser ›
"Use while locked"). While on, that browser can list, copy and download
while Vauleto is locked, after the PIN the user chose for it is typed in the
extension. Unlocked behaviour is unchanged (no PIN).

### Turning it on (phone)

The user reads a warning, chooses a PIN (at least 6 characters, digits or
letters, at most 64; no runs like `111111` or `123456`; a strength hint is
shown), types it twice, picks an expiry (1 day, 7 days, 30 days or Never) and
confirms with fingerprint or device PIN. That fresh authentication also lets
the Keystore release the database key (`KeyGuard`), of which the phone then
makes the browser's **link copy**:

```
a    = Argon2id(PIN, salt; 64 MiB, 3 passes, 1 lane, 32 bytes)   salt: 32 random bytes per browser
h    = HMAC-SHA256(Kb, "vauleto-link pin v1" || a)                 computed inside the Android Keystore
KEK  = HKDF-SHA256(ikm = h || a, salt = salt, info = "vauleto-link escrow v1" || browser id, 32)
copy = AES-256-GCM(KEK, random 96-bit nonce, dbKey, aad = "vauleto-link escrow v1" || browser id)
```

`Kb` is a new Android Keystore HMAC-SHA256 key for this browser alone
(StrongBox when the phone has it, else the TEE): non-exportable, no user
authentication (so it works while the phone is locked), deleted with the
copy. The PIN and `a` are never stored. The record (salt, copy, Argon2id
parameters, expiry, failed-attempt count, tickets) is MAC'd with `Kb`
(`"vauleto-link record v1" || 0x00 || body`) and stored sealed with another
Keystore AES-GCM key in app-private storage (`LinkEscrowStore.kt`); a record
that does not open or verify is deleted. Before saving, the phone opens the
copy once to prove it works.

### Connecting while locked

The browser finds the phone as usual (only browsers with the feature get an
answer while locked) and runs the handshake (section 3). Instead of `ready`,
the phone sends

```
{"type":"pending","why":"pin","left":5,"device":"Pixel 8"}
```

`left` is how many wrong PINs remain. The extension shows a PIN field (typed on the keyboard) and sends,
encrypted like every frame,

```
{"type":"unlock","bind":b64u(B),"pin":"…","remember":<seconds | -1 | 0>}
{"type":"unlock","bind":b64u(B),"ticket":b64u(32 bytes)}          (remembered, see below)
B = HMAC-SHA256(macExt, "vauleto-link unlock v1" || T)              (T, macExt from section 3)
```

`B` ties the PIN to this handshake: a recorded or relayed unlock does not work
in any other session (each session also has its own frame keys). A wrong `B`
closes the connection. The phone derives `KEK` (Argon2id: about 0.5 s on a
desktop, a few seconds on a phone, on a background isolate) and answers

| Reply | Meaning |
|---|---|
| `{"type":"ready",…,"features":["files","locked"],"locked":true,"ticket"?,"ticketExpires"?,"accessExpires"}` | right PIN; the session works as in section 5 |
| `{"type":"pinError","code":"wrong_pin","left":n,"wait":ms}` | wrong; try again after `wait` |
| `{"type":"pinError","code":"try_later","left":n,"wait":ms}` | too soon after a wrong PIN (not counted) |
| `{"type":"pinError","code":"bad_ticket","left":n}` | the ticket did not open anything (not counted); ask for the PIN |
| `{"type":"error","code":"pin_locked"}` / `expired` / `not_enabled` | final; the phone closes |

Wrong PINs are counted in the sealed record across connections and restarts,
*before* each attempt (so killing the app mid-check gives no free guess), and
reset by a right PIN. Delays after 1, 2, 3, 4 wrong PINs: 2 s, 10 s, 30 s,
60 s. The 5th wrong PIN deletes the copy, its tickets and `Kb`, posts a
notification and closes; the browser then works only while Vauleto is
unlocked until the user turns the feature on again. The phone waits up to 3
minutes for the PIN.

The opened database key lives only in that connection's data source (it never
becomes the app's key; the app stays locked). It is zeroed and everything
decrypted is dropped when the connection ends, after 5 minutes without a
request (`{"type":"error","code":"idle"}`), or when access is revoked
(`revoked`). Every value and scan sent while locked posts a notification
("Chrome used Passport › Number", "While Vauleto was locked"; on the lock
screen only "A browser used your documents") and goes into an access log of
the last 50 events on the Browser link screen (encrypted storage).

### Remembering the PIN on the browser (tickets)

The PIN screen has "Remember on this browser": Don't remember (default), Until I
close the browser, 1 day, 7 days, Until access ends on the phone. For any but
the first, `remember` asks the phone for a **ticket**: 32 random bytes `R`,
valid for the chosen time (86400 s for "until I close the browser"; `-1`
means until the access expires), never longer than the access itself and
never longer than 7 days: the server turns `-1` and anything above 604800 s
into 604800 s, and the extension also forgets a ticket after 7 days. So even
with access set to "Never" on the phone, the browser asks for the PIN at
least weekly (the access itself stays on). The
phone stores only another sealed copy of the database key:

```
KEKt = HKDF-SHA256(ikm = HMAC-SHA256(Kb, "vauleto-link ticket v1" || R) || R, salt = salt_t,
                   info = "vauleto-link ticket v1" || browser id, 32)
copy_t = AES-256-GCM(KEKt, dbKey, aad = "vauleto-link ticket v1" || browser id)
```

so it keeps neither `R` nor anything that checks it except by opening
(at most 3 tickets per browser). `ready.ticket` carries `R` once. The
extension never stores the PIN; it keeps `R`
- for "until I close the browser" in `storage.session` (memory only), or
- otherwise in `storage.local`, encrypted with AES-GCM under a
  non-extractable WebCrypto key kept in the extension's IndexedDB,

with its expiry, and sends it next time before asking for the PIN. A ticket
only works over a handshake made with that browser's long-term key and
pairing secret. Tickets end with the access (expiry, turning it off, 5 wrong
PINs, removing or re-pairing the browser, "Stop all access while locked"),
with "Forget on the browser" on the phone, and with a new PIN.

### Ending it

- **Expiry**: checked on every use; expired copies are deleted, and a
  WorkManager job deletes them (and `Kb`) at the expiry time even if Vauleto
  never runs. "Never" has no expiry.
- **Turned off** for the browser, **browser removed** or **paired again**,
  **Stop all access while locked**, **5 wrong PINs**: copy, tickets and `Kb`
  deleted at once; open locked connections end with `revoked`.
- **Switching Browser link off** stops serving but deletes nothing.
- The notification's **Stop** stops the server until the next unlock.
- **Closing Vauleto from Recents** (or the system ending the app) stops it
  too: the server lives in the app's Flutter engine, which ends with the
  activity. Reopening and unlocking Vauleto starts it again.
- **Not** ended by: removing the phone's screen lock or changing its
  fingerprints. `Kb` is deliberately not bound to user authentication, so
  Android does not delete it (the vault's own unlock key *is* deleted when the
  screen lock is removed). Turn the feature off before handing the phone on.

### Keeping the phone reachable

While the link runs, Android runs a foreground service (type
`connectedDevice`) with an ongoing notification ("Vauleto Link is on — 1
browser can use your documents with a PIN", with Stop). A foreground-service
process is not frozen by the cached-app freezer and keeps network access in
Doze and App Standby; the service holds a Wi-Fi lock (low-latency mode on
Android 10+) and, while a browser is connected, a partial wake lock that
times out 6 minutes after the last request. It can only be started while
Vauleto is on screen (Android 12+), which is when the link starts (unlock,
switching it on).

### Threat model

| Attacker has | Can | Cannot |
|---|---|---|
| The **phone, locked**, no PIN | see that a browser has access (notification) | read anything: needs a paired browser's keys *and* the PIN; 5 guesses through that browser, then the copy is gone |
| The phone **with root** (or a Keystore oracle) | call `Kb` without limit, so guess the PIN offline-ish: each guess costs one Argon2id run plus one Keystore call on that phone (roughly hours for 6 digits, far longer for a long alphanumeric PIN); roll back the attempt counter by restoring old files | do it without the phone: `Kb` never leaves its secure hardware |
| A **copy of the app's storage** (backup, forensic image) | nothing useful | open the copy elsewhere (needs `Kb` and the records' Keystore key) |
| A **copy of the browser profile** (or malware running as the user) | the pairing; a remembered ticket until it expires (at most 7 days) — then, on the same LAN as the phone while access is on, read the vault while locked. The phone notifies every use; turning access off or removing the browser ends it | learn the PIN (never stored); use the ticket after expiry or revocation; anything without a ticket except 5 PIN guesses |
| **LAN sniffing** / active man in the middle | sizes and timing; that a PIN attempt happened | read or replay the PIN or ticket (encrypted, bound to the handshake), connect, or guess PINs without a paired browser's keys |
| The **PIN only** | nothing | connect: also needs a paired browser's long-term key and pairing secret |

The PIN screen trusts the phone it talks to, which is authenticated by its
pinned static key (section 1), so a photo of the pairing QR is not enough to
pose as the phone and ask for the PIN.

# Vauleto Link protocol, version 1

Vauleto Link lets a browser extension copy fields from the Vauleto app on a
phone in the same local network. There is no server, account or cloud: the
phone listens on the LAN and the extension connects to it directly.

Implementations:

- Browser: `extension/src/protocol.js` (WebCrypto + WebSocket), used by the popup
  and by the Node tests.
- Phone: `lib/link/link_crypto.dart` and `lib/link/link_server.dart`
  (`package:cryptography`, `dart:io`).

Notation: `b64u` is base64url without padding (strict alphabet; wrong lengths
are rejected). `||` is concatenation. All keys and nonces are 32 bytes.

## 1. Pairing (once per browser)

1. The extension generates a long-term X25519 key pair (`extLong`) and a
   random 32-byte pairing secret `S`. Both are kept in `storage.local`
   (private key as JWK). The record holds no vault data.
2. It shows a QR code (byte mode, error correction M) containing

   ```
   vauleto-pair:1:<b64u extLong public>:<b64u S>:<percent-encoded browser name>
   ```

   (about 120 bytes, a version 8 QR code).
3. The phone scans it (camera or a picture, decoded on device by ML Kit), asks
   "Pair with <name>?" and stores `{id = b64u extLong public, secret = S, name,
   created}` in Android Keystore-backed secure storage. Pairing the same key
   again replaces the old record; at most 10 browsers are kept.

The phone has no long-term key. It proves itself by knowing `S`; the browser
proves itself by knowing `S` and the `extLong` private key.

## 2. Transport and discovery

The phone runs a WebSocket server (`dart:io`) only while the vault is unlocked
and the user has switched Browser link on. It binds all IPv4 interfaces on
port 47123 (or 47124..47127, else any free port). Nobody types an address:
the extension finds the phone by probing (browsers cannot use mDNS or UDP,
and WebRTC hides the computer's own LAN address).

### Discovery tag

```
tag   = b64u(HMAC-SHA256(S, "vauleto-link probe v1")[0..16])      (22 characters)
proof = HMAC-SHA256(S, "vauleto-link probe reply v1" || nonce)
```

Only holders of `S` (the browser and the phone that scanned its QR) can
compute the tag. The phone keeps the tags of all paired browsers (re-read
when a browser is paired or removed, and on a miss at most every 300 ms).

### What the phone answers

| Request | Answer |
|---|---|
| `GET /v1/probe?k=<tag>&n=<b64u 16-byte nonce>` with a known tag, extension or no `Origin` | `200`, `{"v":1,"p":b64u(proof)}`, `Cache-Control: no-store`, and `Access-Control-Allow-Origin: <that origin>` so the extension page can read it |
| WebSocket upgrade `GET /v1?k=<tag>` with a known tag, extension or no `Origin` | the WebSocket; the `hello` must then name the key of the browser that tag belongs to (else `unknown_browser`) |
| anything else: no tag, unknown tag, other path or method, web page `Origin`, missing nonce | **nothing**: the socket is dropped without a byte of HTTP |

So to anyone without a pairing the port is a TCP port that accepts and hangs
up; there is no banner, status code, header or error that says "Vauleto".
(Requests too malformed to parse still get Dart's generic `400`.)

### How the extension searches

While the popup shows the pairing QR, and whenever a paired popup opens, the
extension runs rounds of probes until one succeeds or the user cancels:

1. Remembered addresses of the phone (up to 4, most recent first; 2.5 s
   timeout), then every port 47123..47127 on those hosts (1.5 s).
2. The whole /24 of each remembered address (on its port).
3. `192.168.1.0/24` and `192.168.0.0/24`.
4. A rotating slice (about 1100 addresses per round) of the other common
   home and hotspot subnets — `192.168.29` (Jio), `.31` (Xiaomi), `.43`
   (Android hotspot), `.68`, `.86`, `.88`, `.100`, `.178`, `10.0.0`,
   `10.0.1`, `10.1.1`, `172.20.10` (iPhone hotspot) — and the `.1` gateway of
   every `192.168.x` (phones running a hotspot). Four rounds cover them all.

Within a /24, `.1` goes first, then `.2`..`.254`. Unknown hosts get 450 ms;
at most 64 probes are in flight; a round takes about 10 s and rounds are
1.5 s apart. A probe counts only if the reply carries the right `proof` for
the extension's fresh nonce, so another HTTP server on that address (or
someone replaying a tag) cannot pose as the phone. The first hit cancels the
rest, the extension opens `ws://host:port/v1?k=<tag>` and runs the handshake
below, and on success remembers the address for the fast path next time.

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
Origin), so ordinary web pages cannot talk to it. At most 4 sockets are open
at once. Per-message compression is off (compression next to secrets can leak
them through sizes). Plain `ws://` and `http://` are deliberate: browsers do
not accept self-signed certificates, and all security comes from the
handshake below.

## 3. Handshake

Messages 1-3 are JSON text frames.

```
ext -> phone  {"t":"hello","v":1,"id":b64u(extLong.pub),"e":b64u(eExt.pub),"n":b64u(Ne)}
phone -> ext  {"t":"hello2","e":b64u(ePhone.pub),"n":b64u(Np),"c":b64u(confirmPhone)}
ext -> phone  {"t":"confirm","c":b64u(confirmExt)}
```

- `eExt`, `ePhone` are fresh X25519 key pairs; `Ne`, `Np` 32 random bytes.
- The phone looks up `id`; unknown keys, or a key other than the one whose tag
  opened the socket, get `{"t":"error","code":"unknown_browser"}`. (A browser
  the phone no longer knows normally never gets this far: its tag is unknown,
  so it finds nothing.)
- Both sides compute

  ```
  dh1 = X25519(eExt, ePhone)            // forward secrecy
  dh2 = X25519(extLong, ePhone)         // authenticates the browser key
  T   = "vauleto-link v1" || 0x00 || extLong.pub || eExt.pub || Ne || ePhone.pub || Np
  OKM = HKDF-SHA256(ikm = dh1 || dh2, salt = S, info = T, length = 128)
  kE2P = OKM[0..32]   kP2E = OKM[32..64]   macExt = OKM[64..96]   macPhone = OKM[96..128]
  confirmPhone = HMAC-SHA256(macPhone, "phone" || T)
  confirmExt   = HMAC-SHA256(macExt,   "ext"   || T)
  ```

  An all-zero X25519 output (low-order point) aborts the handshake.
- The extension checks `confirmPhone` (constant time) before sending anything
  else; mismatch → `phone_auth_failed`, close. The phone checks `confirmExt`;
  mismatch → `{"t":"error","code":"bad_confirm"}`, close.
- From here on every frame is an encrypted binary frame (section 4). The phone
  sends `{"type":"pending"}`, then asks the user: "<name> wants to connect"
  (Allow / Deny, optionally "Don't ask again until Vauleto locks"). No answer
  within 60 s counts as Deny. Then it sends `{"type":"ready","phone":"Vauleto","v":1,"features":["files"]}`
  or `{"type":"error","code":"denied"}` and closes. The browser may send
  nothing before `ready`; anything it sends earlier closes the connection.
- The handshake must finish within 15 s of connecting (approval excluded).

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
frames up to 64 KiB.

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
protocol version stays 1 and `features` announces support.

Error codes: `unknown_browser`, `bad_confirm`, `denied`, `version`,
`protocol`, `timeout` (handshake; `unknown_browser` only after a tag/key mismatch); `not_found`, `bad_request`,
`rate_limited`, `locked`, `unsupported`, `too_large`, `busy` (requests). The browser adds
`unreachable`, `phone_auth_failed`, `closed`, `replay`, `address`.

Limits: 30 requests burst then 2/s; `get` 10 burst then one per 3 s (per
connection). When the vault locks the server answers `locked` and stops; it
also stops within 2 s of locking on its own, and when the user switches it off.

## 6. Security properties

- **Confidentiality and integrity on the LAN.** Everything after the
  handshake is AES-256-GCM with per-direction keys from a fresh ephemeral
  exchange: passive observers learn only sizes and timing (document count and
  title/label lengths, value lengths).
- **Mutual authentication.** Only a browser holding both the `extLong` private
  key and `S` can produce `confirmExt`; only a phone holding `S` for that key
  can produce `confirmPhone`. A man in the middle without `S` cannot derive the
  keys (both DH results and `S` go into HKDF, together with a transcript of all
  public values and nonces).
- **QR leak.** The QR shows `extLong` public and `S`, not the private key.
  Someone who photographs it cannot connect as that browser, but could
  pretend to be the phone to that browser (show fake documents, push values
  into its clipboard). Keep the code private; unpair and pair again if it
  leaks.
- **User in the loop.** Each connection needs Allow on the unlocked phone,
  so a stolen extension profile (key + `S` in `storage.local`) still cannot
  read the vault without the user approving on the phone.
- **Forward secrecy.** Session keys come from ephemeral keys; recording the
  traffic and later stealing `S` and `extLong` does not decrypt it (`dh1`
  needs an ephemeral private key that is gone).
- **Replay.** Fresh nonces from both sides make every session's keys unique;
  strict counters reject replays within a session.
- **Quiet on the network.** Without a pairing secret the phone gives no
  answer at all (section 2), so a LAN scan cannot tell it runs Vauleto.
  The probe proof binds each reply to a fresh nonce.
- **Minimal exposure.** The list has no values and no file bytes (only scan
  names, types and sizes); values and scans travel only when the user clicks
  them (or pushes one from the phone). File bytes are never stored by the
  extension: they live in memory and in blob: URLs that are revoked after 60 s
  or when the popup closes. Gets are rate
  limited. The phone shows a "Connected to <name>" pill and a snackbar for
  every value sent.

## 7. Limits

- The phone's listening port is visible to the whole LAN as an open TCP port
  that hangs up (it says nothing to anyone without a pairing, but can be
  flooded). The server only runs while the vault is unlocked and the link is
  on.
- The tag is static per pairing and travels in clear (`http://`, `ws://`).
  Someone on the same LAN who records a probe can replay it to learn that the
  phone is there (they cannot fake the proof, connect, or read anything);
  they could tell that much from the traffic anyway. Like the `hello` key, it
  also lets them recognise the same browser again.
- Discovery probes up to a few thousand private addresses on one port while
  searching (only from the open popup). It can still miss the phone when:
  the network uses a subnet not in the list and the phone was never found
  there before (e.g. an Android 11+ hotspot with a random `192.168.x.y`
  address that is not `.1`, corporate `10.x` or `172.16-31` networks,
  networks wider than /24 where the phone moved outside the remembered /24);
  the Wi-Fi isolates clients (guest networks, many hotels and offices); a VPN
  on the computer captures LAN traffic; the phone fell back to a random port;
  or a future browser "local network access" rule blocks the requests. The
  manual address under "Can't find your phone?" covers these.
- Removing a browser on the phone makes it silent to that browser: the
  extension keeps looking and its "Can't find your phone?" section suggests
  pairing again (there is no `unknown_browser` message any more in that case).
- `ws://` and `fetch` from an extension page to a LAN address may be affected
  by future browser "local network access" rules (Chrome 159 allows both
  without extra permissions; tested headless).
- Downloaded scans are ordinary files in the Downloads folder; deleting them
  is up to the user. Copied images sit in the clipboard like text values.
- Values copied in the browser sit in the system clipboard (and any clipboard
  history/manager). The popup clears it after 30 s only while it stays open
  and focused; the popup closes as soon as you click into a page.
- `storage.local` is not encrypted at rest; anyone with access to the browser
  profile gets the pairing (but still needs Allow on the phone).
- The `hello` message shows the browser's public key in clear, so someone on
  the LAN can tell the same browser connecting again (it reveals nothing else).
- There is no revocation message: removing a browser on the phone closes its
  open connections and makes the phone silent to it.

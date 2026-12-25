# Privacy policy

*Applies to the Vauleto Android app and the Vauleto Link browser extension,
version 0.1.0 and later. Last updated: December 2026.*

## In short

Vauleto does not collect any data. There is no account, no server, no
analytics, no advertising and no crash reporting service. Your documents stay
on your phone, encrypted, unless you choose to move them.

## What stays on your phone

- Your documents, their fields, tags, people, dates and scans. They are
  encrypted (AES-256-GCM) with a key protected by the Android Keystore that
  needs your fingerprint or screen lock. On Android 11 and newer it opens
  only for Vauleto's own unlock prompt, once per unlock; on older versions,
  within 30 seconds of unlocking.
- Settings (theme, lock delay, scan languages, backup schedule) in the app's
  private storage.
- For expiry reminders: a small encrypted list of document names and dates,
  read by the daily reminder job to show notifications.
- The error log: error types, cleaned error messages and code locations, kept
  so you can send them with a bug report if you want to. It is not sent
  anywhere by the app.

Android's own cloud backup is turned off for Vauleto, so none of this is
copied to Google's backup service.

## When data leaves your phone

Only when you do it:

- **Backups.** You save or share an encrypted backup file, or choose a
  folder for automatic backups. Where that file goes (another app, a cloud
  folder, a USB drive) is your choice; it is encrypted with your backup
  password.
- **Sharing.** You share fields, scans or a PDF of a document through
  Android's share sheet. The receiving app gets what you chose.
- **Copying.** Values you copy go to the clipboard and are cleared after
  30 seconds.
- **Browser link.** If you turn it on and pair a browser, the app sends the
  values and scans you request to that browser over your local network,
  end-to-end encrypted. See below.
- **Error log.** You share it from Settings › Error log.

## Local network use (Browser link)

Browser link is off until you turn it on. While it is on, the app listens for
connections on your local network (Wi-Fi) and answers only browsers you have
paired by scanning their code. Traffic goes directly between your phone and
your computer; it does not pass through any server, ours or anyone else's.
The extension stores only its pairing (keys, the browser name, the phone's
recent addresses) and, if you choose to be remembered for *Use while locked*,
a ticket issued by the phone. It never stores your PIN, document values or
files. Details: [extension/PROTOCOL.md](extension/PROTOCOL.md).

The extension's permissions: `storage` (the pairing), `clipboardWrite` (to
copy values), `alarms` and `offscreen` (to clear the clipboard 30 seconds
after a copy). It has no access to the websites you visit.

## Google Play services and ML Kit

Text recognition and barcode reading use Google ML Kit and run on the phone:
your images and the text read from them are not uploaded.

Some parts are provided by Google Play services rather than bundled in the
app: the camera document scanner, the live QR code scanner used for pairing,
and text recognition for Devanagari, Chinese, Japanese and Korean. Play
services may download these modules from Google the first time they are
needed (or when the app is installed). According to Google's
[ML Kit data disclosure](https://developers.google.com/ml-kit/android-data-disclosure),
ML Kit may send Google information such as device and app details and
performance and usage metrics; it does not send your images or recognised
text. Vauleto has no control over this and receives none of it. Without Play
services, scanning still works with a plain camera photo and Latin text.

## Permissions

| Permission | Why |
| --- | --- |
| `INTERNET` | Browser link: Android requires it for any network socket, including on the local network. The app makes no internet requests. |
| `ACCESS_NETWORK_STATE` | Added by the Android WorkManager library, which runs the daily expiry reminder job and ends *Use while locked* access when it expires. |
| `CHANGE_WIFI_MULTICAST_STATE` | Browser link: lets the paired computer find the phone by its local (mDNS) name. |
| `FOREGROUND_SERVICE`, `FOREGROUND_SERVICE_CONNECTED_DEVICE` | Browser link: keeps the link running, with an ongoing notification, while it is in use or *Use while locked* is on. |
| `WAKE_LOCK` | Keeps the phone awake only while a paired browser is connected (with a time limit); WorkManager also uses it for its jobs. |
| `USE_BIOMETRIC`, `USE_FINGERPRINT` | Unlocking with your fingerprint or face (screen lock as a fallback). |
| `POST_NOTIFICATIONS` | Expiry reminders, automatic backup results and Browser link notices. |
| `RECEIVE_BOOT_COMPLETED` | Added by WorkManager so these scheduled jobs continue after a restart. |

The app does not request access to your camera, photos, files, contacts or
location. Photos and PDFs come only through the system camera, photo
picker, file picker or share sheet, and only the items you pick.

## Children

Vauleto is not directed at children and collects no data from anyone.

## Changes

Changes to this policy are made in this file in the public repository; its
history shows every change.

## Contact

Questions and concerns: open an issue at
<https://github.com/h4636oh/vauleto/issues>. For a security problem, please
use GitHub's private vulnerability reporting for the repository instead of a
public issue.

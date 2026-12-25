# Releasing Vauleto

Releases are built by `.github/workflows/release.yml` when a `vX.Y.Z` tag is
pushed. The workflow runs the tests, builds signed APKs and the browser
extension, and creates a **draft pre-release** with these files attached:

| File | What it is |
| --- | --- |
| `vauleto-<ver>-arm64-v8a.apk` | Most phones from about 2017 on |
| `vauleto-<ver>-armeabi-v7a.apk` | Older 32-bit phones |
| `vauleto-<ver>-x86_64.apk` | Emulators, Chromebooks |
| `vauleto-<ver>-universal.apk` | All ABIs in one (larger) |
| `vauleto-link-<ver>-chrome.zip` | Browser extension for Chrome/Chromium |
| `vauleto-link-<ver>-firefox.zip` | The same extension, unsigned (load as a temporary add-on) |
| `vauleto-link-<ver>-firefox-signed.xpi` | Mozilla-signed Firefox add-on (only when the AMO secrets exist) |
| `SHA256SUMS.txt` | SHA-256 of every file above |

`.github/workflows/ci.yml` runs `flutter analyze`, `flutter test` and the
headless extension tests on every push and pull request to `main`.

## One-time setup

### 1. Back up the release keystore

`app/android/app/vauleto-release.jks` and its passwords are the only way to ship
updates that install over existing copies of the app. If they are lost, every
user has to uninstall (and lose their vault) to get a new version.

- Copy `app/android/app/vauleto-release.jks` to at least two places you control
  (for example an encrypted USB drive and a password manager attachment).
- Store the store password, key alias and key password in your password manager.
- Neither the keystore nor `app/android/key.properties` is committed (`app/android/.gitignore`).

GitHub secrets **cannot be read back** once set, so they are **not** a backup.

### 2. Add the signing secrets to GitHub

Run these from the repository root. `gh secret set` without `--body` prompts for
the value and does not echo it or store it in your shell history.

```sh
base64 -w0 app/android/app/vauleto-release.jks | gh secret set ANDROID_KEYSTORE_BASE64 -R h4636oh/vauleto
gh secret set ANDROID_KEYSTORE_PASSWORD -R h4636oh/vauleto   # storePassword
gh secret set ANDROID_KEY_ALIAS -R h4636oh/vauleto           # keyAlias
gh secret set ANDROID_KEY_PASSWORD -R h4636oh/vauleto        # keyPassword
```

(On macOS use `base64 -i app/android/app/vauleto-release.jks | tr -d '\n'` instead of `base64 -w0`.)

In CI the keystore is decoded to a temporary file, passed to Gradle through the
`VAULETO_KEYSTORE_PATH`, `VAULETO_KEYSTORE_PASSWORD`, `VAULETO_KEY_ALIAS` and
`VAULETO_KEY_PASSWORD` environment variables, and deleted after the build. The
workflow prints the signing certificate's SHA-256; check it matches your key:

```sh
keytool -list -v -keystore app/android/app/vauleto-release.jks | grep SHA256
```

### 3. (Optional) Firefox signing

Firefox only installs signed add-ons permanently. Mozilla signs "unlisted"
(self-distributed) add-ons for free; they are not published on the store.

1. Create a free account at <https://addons.mozilla.org>.
2. Generate API credentials at <https://addons.mozilla.org/developers/addon/api/key/>.
3. Add them as secrets:

   ```sh
   gh secret set AMO_JWT_ISSUER -R h4636oh/vauleto   # "JWT issuer"
   gh secret set AMO_JWT_SECRET -R h4636oh/vauleto   # "JWT secret"
   ```

Without these secrets the release still succeeds; it shows a notice and only
the unsigned Firefox zip is attached. The add-on ID is fixed in
`extension/manifest.json` (`browser_specific_settings.gecko.id`,
`vauleto-link@h4636oh.github.io`); do not change it, or Firefox treats it as a
different add-on. AMO signs each version only once, so a re-run of a release
whose version was already signed fails at the signing step: bump the version.

## Every release

1. Bump `version:` in `app/pubspec.yaml`, e.g. `0.1.0+1` -> `0.2.0+2`.
   - `X.Y.Z` is the version users see; the tag must be `vX.Y.Z`.
   - The `+N` build number is the Android `versionCode`. It **must be higher than
     every previous release**, or Android refuses to install the update.
   - `extension/build.sh` stamps the same `X.Y.Z` into the extension manifest;
     run `bash extension/build.sh` once and commit `extension/manifest.json` if it changed.
2. Commit and push to `main`; wait for CI to pass.
3. Tag and push the tag:

   ```sh
   git tag -a v0.2.0 -m "Vauleto 0.2.0"
   git push origin v0.2.0
   ```

   The workflow fails early if the tag does not equal the pubspec version.
4. Open the draft on the repository's Releases page, edit the generated notes,
   optionally install an APK to check it, and click **Publish release** (untick
   "pre-release" once the app leaves beta).

The workflow can also be started by hand (Actions -> Release -> Run workflow);
it then builds the pubspec version as `v<version>`, and the tag is created when
you publish the draft.

## Building a release locally

With `app/android/key.properties` in place (see `app/android/key.properties.example`),
`flutter build apk --release` (run in `app/`) signs with your key as before. Without it (and
without the `VAULETO_*` environment variables) a release build now **fails**
instead of silently signing with the debug key. To get a debug-signed release
build on purpose (e.g. for performance testing):

```sh
flutter build apk --release --android-project-arg=allowDebugSigning=true
```

`-PvauletoSigning=file` or `-PvauletoSigning=env` (or `ORG_GRADLE_PROJECT_vauletoSigning=...`)
forces one signing source; the default `auto` prefers `key.properties`.

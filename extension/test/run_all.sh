#!/usr/bin/env bash
# Runs every Vauleto Link test. From anywhere: extension/test/run_all.sh
# Set VAULETO_CHROME_E2E=1 to include the headless Chrome popup test.
set -euo pipefail
export TERM=dumb
root="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$root"
echo "== QR round trip (zbarimg)"; node extension/test/qr_test.mjs | tail -n 1
echo "== Discovery (fake network)"; node extension/test/discovery_test.mjs | tail -n 1
echo "== Dart analyze"; (cd app && flutter analyze lib/link lib/screens/link_screen.dart test/link_*.dart)
echo "== Dart unit + e2e"; (cd app && flutter test test/link_*_test.dart)
echo "== Chrome load check"; node extension/test/chrome_check.mjs </dev/null | tail -n 1
echo "== web-ext lint"; npx --yes web-ext lint --source-dir extension --ignore-files "test/**" "dist/**" build.sh "*.md" .gitignore || echo "(web-ext lint failed or offline)"

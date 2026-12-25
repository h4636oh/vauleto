#!/usr/bin/env bash
# Opt-in: the phone's mDNS responder answering this computer's real resolver
# and Chrome. Needs docker, an image with glibc (VAULETO_MDNS_IMAGE, e.g.
# debian:stable-slim), a resolver doing mDNS on the docker bridge
# (systemd-resolved with MulticastDNS, or avahi + nss-mdns), and Chrome.
#   VAULETO_MDNS_IMAGE=debian:stable-slim extension/test/mdns_resolver_check.sh
set -euo pipefail
export TERM=dumb
root="$(cd "$(dirname "$0")/../.." && pwd)"
image="${VAULETO_MDNS_IMAGE:?set VAULETO_MDNS_IMAGE to a local glibc image}"
work="$(mktemp -d)"
trap 'docker rm -f vauleto-mdns-check >/dev/null 2>&1 || true; rm -rf "$work"' EXIT
dart compile exe "$root/extension/test/mdns_responder_cli.dart" -o "$work/mdnscli" >/dev/null
label=0123456789abcdef
docker run -d --rm --name vauleto-mdns-check -v "$work/mdnscli:/mdnscli:ro" --entrypoint /mdnscli "$image" "$label" >/dev/null
sleep 1.5
ms() { echo $(( ($(date +%s%N) - $1) / 1000000 )); }
t=$(date +%s%N); getent ahosts "$label-chk$RANDOM.local" | head -n1; echo "  resolved by the OS in $(ms "$t") ms"
t=$(date +%s%N)
out=$(timeout 30 "${CHROME:-google-chrome-stable}" --headless=new --disable-gpu --user-data-dir="$work/chrome" \
  --dump-dom "http://$label-c$RANDOM.local:47123/" 2>/dev/null)
echo "  Chrome fetched by mDNS name in $(ms "$t") ms (including Chrome start)"
grep -q hello-from-responder <<<"$out" && echo "MDNS PASS" || { echo "MDNS FAIL"; exit 1; }
if getent ahosts "fedcba9876543210-x$RANDOM.local" >/dev/null; then echo "MDNS FAIL (answered a stranger's name)"; exit 1; fi
echo "  a name of no pairing gets no answer"

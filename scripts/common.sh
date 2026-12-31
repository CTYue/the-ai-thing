# shellcheck shell=bash
set -euo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
NAME=the-ai-thing
REMOTE=/opt/nocturne/$NAME
OLD=/opt/nocturne/ai-keys   # the name before 2026-12-29
# Removes our block from kiosk-env, under either name.
STRIP="sed -e '/^# >>> the-ai-thing >>>\$/,/^# <<< the-ai-thing <<<\$/d' -e '/^# >>> ai-keys >>>\$/,/^# <<< ai-keys <<<\$/d'"

MAX_MACS=5   # KnownMac.most says the same in the Mac app
# Runs on the Car Thing in its folder, with this Mac's key as input. Fails if there is no room for one more Mac.
# `secret` is the only key from before there could be several, and may not be in keys/ yet.
ROOM='read -r k; [ -n "$k" ] || exit 2
  grep -qsx "$k" secret keys/* && exit 0
  n=$(ls keys 2>/dev/null | wc -l)
  [ ! -s secret ] || grep -qsx "$(head -n 1 secret)" keys/* || n=$((n + 1))
  [ "$n" -lt '$MAX_MACS' ]'

find_device() {
  if [ -n "${CARTHING:-}" ]; then echo "$CARTHING"; return; fi
  local last
  last=$(ifconfig | awk '$1=="inet" && $2 ~ /^10\.42\.1\./ {split($2,a,"."); print a[4]; exit}')
  if [ -z "$last" ]; then
    echo "Your Mac does not see the Car Thing over USB. Plug it straight into the Mac with a data cable, wait for it to start, and try again." >&2
    return 1
  fi
  echo "10.42.1.$(( (last & 248) + 2 ))"
}

on_device() {
  ssh -o BatchMode=yes -o ConnectTimeout=6 -o LogLevel=ERROR \
    -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null "root@$DEVICE" "$@"
}

require_nocturne() {
  on_device 'test -x /usr/bin/chromium-kiosk-launch && mountpoint -q /var/lib/bandaid && test -d /opt/nocturne/webapps' ||
    { echo "This does not look like a Car Thing running Nocturne 4.1. Nothing was changed." >&2; exit 11; }
}

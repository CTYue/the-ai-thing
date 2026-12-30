# shellcheck shell=bash
set -euo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
REMOTE=/opt/nocturne/ai-keys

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
    { echo "This does not look like a Car Thing running Nocturne 4.1. Nothing was changed." >&2; exit 1; }
}

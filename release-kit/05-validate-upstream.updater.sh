#!/bin/sh
set -eu
# Administrator-controlled upstream, not a browser-supplied destination.
if ! printf '%s\n' "${NAVIDROME_UPSTREAM:-}" | grep -Eq '^http://[A-Za-z0-9][A-Za-z0-9.-]*:[0-9]{1,5}$'; then
  echo "NAVIDROME_UPSTREAM must be http://HOST:PORT (no path, credentials or trailing slash)." >&2
  exit 1
fi
port="${NAVIDROME_UPSTREAM##*:}"
if [ "$port" -lt 1 ] || [ "$port" -gt 65535 ]; then
  echo "Invalid upstream port." >&2; exit 1
fi
test -s /usr/share/nginx/html/current/index.html
test -s /usr/share/nginx/html/current/main.dart.js

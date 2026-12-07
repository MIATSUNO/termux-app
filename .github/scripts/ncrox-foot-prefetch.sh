set -euo pipefail
archive="$RUNNER_TEMP/termux-packages/foot-1.23.1.tar.gz"
sha256=e42cc9d43f26d048cbe0eca9fc7e25a4759f2e6f4bca5835b12a17629cb10192
sha512=d07c4ca1bb46c6575066304218758a1f88ba8a1055025d1d0f819207713b17dbb5812de55bc69d646eeb27fb84bb657d23a5ae70ebfb17478ae170c8ff2888c4
selected=''
for url in \
  https://distfiles.gentoo.org/distfiles/a7/foot-1.23.1.tar.gz \
  https://ftp.fau.de/gentoo/distfiles/a7/foot-1.23.1.tar.gz \
  https://mirror.umd.edu/gentoo/distfiles/a7/foot-1.23.1.tar.gz; do
  rm -f "$archive"
  if curl --fail --location --connect-timeout 15 --max-time 90 --retry 2 -o "$archive" "$url" && \
     echo "$sha256  $archive" | sha256sum --check --status && \
     echo "$sha512  $archive" | sha512sum --check --status && \
     tar -tzf "$archive" >/dev/null; then
    selected="$url"
    break
  fi
  echo "Source failed download or integrity verification: $url"
done
test -n "$selected" || { rm -f "$archive"; echo 'No verified foot source available'; exit 1; }
python3 - "$RUNNER_TEMP/termux-packages/x11-packages/foot/build.sh" "$selected" "$sha256" <<'PYCODE'
from pathlib import Path
import sys
p = Path(sys.argv[1])
text = p.read_text()
guards = [
    'TERMUX_PKG_VERSION="1.23.1"',
    'TERMUX_PKG_SRCURL=https://codeberg.org/dnkl/foot/archive/${TERMUX_PKG_VERSION}.tar.gz',
    'TERMUX_PKG_SHA256=02072b8f0aaf26907b6b02293c875539ce52fc59079344e7cf811ab03394cfa3',
]
if any(text.count(line) != 1 for line in guards):
    raise SystemExit("Pinned foot recipe drifted; refusing release archive override")
text = text.replace(guards[1], 'TERMUX_PKG_SRCURL=' + sys.argv[2], 1)
text = text.replace(guards[2], 'TERMUX_PKG_SHA256=' + sys.argv[3], 1)
p.write_text(text)
print("Selected verified foot release mirror:", sys.argv[2])
PYCODE

#!/usr/bin/env bash
# Local, fail-closed staging patch for the pinned Termux packages commit.
# Apply after ncrox-foot-prefetch.sh and before building bootstrap; no network writes.
set -euo pipefail
: "${RUNNER_TEMP:?RUNNER_TEMP must name the isolated build staging directory}"
root="$RUNNER_TEMP/termux-packages"
archive="$root/foot-1.23.1.tar.gz"
recipe="$root/packages/ncurses/build.sh"

python3 - "$archive" "$recipe" <<'PY'
from pathlib import Path
import hashlib
import os
import sys
import tarfile
import tempfile

archive, recipe = map(Path, sys.argv[1:])
expected_sha256 = "e42cc9d43f26d048cbe0eca9fc7e25a4759f2e6f4bca5835b12a17629cb10192"
expected_sha512 = "d07c4ca1bb46c6575066304218758a1f88ba8a1055025d1d0f819207713b17dbb5812de55bc69d646eeb27fb84bb657d23a5ae70ebfb17478ae170c8ff2888c4"
expected_recipe_sha256 = "d5b2d659ec52e04aeb66e0b6ad75939a935c297be290548317e95e69b62f347c"
old = '"$TERMUX_PKG_SRCDIR/foot/foot.info"'
new = '"$TERMUX_PKG_SRCDIR/foot-1.23.1/foot.info"'

if not archive.is_file() or not recipe.is_file():
    raise SystemExit("Expected verified foot archive and pinned ncurses recipe are missing")
data = archive.read_bytes()
if hashlib.sha256(data).hexdigest() != expected_sha256 or hashlib.sha512(data).hexdigest() != expected_sha512:
    raise SystemExit("foot release archive checksum mismatch; refusing source-layout patch")
try:
    with tarfile.open(archive, "r:gz") as tf:
        members = [m for m in tf.getmembers() if m.name.endswith("/foot.info") or m.name == "foot.info"]
except (tarfile.TarError, OSError) as exc:
    raise SystemExit(f"Invalid foot release archive: {exc}")
if len(members) != 1 or members[0].name != "foot-1.23.1/foot.info" or not members[0].isfile():
    raise SystemExit("Unexpected foot archive layout; expected only foot-1.23.1/foot.info")

raw = recipe.read_bytes()
if hashlib.sha256(raw).hexdigest() != expected_recipe_sha256:
    raise SystemExit("Pinned ncurses build.sh drifted; refusing to patch")
text = raw.decode("utf-8")
if text.count(old) != 1 or new in text:
    raise SystemExit("Expected the single pinned ncurses foot.info lookup; refusing ambiguous patch")
updated = text.replace(old, new, 1).encode("utf-8")
if updated.count(new.encode()) != 1 or old.encode() in updated:
    raise SystemExit("Patched ncurses lookup did not validate")

# Atomic replacement avoids a partial recipe if the runner is interrupted.
fd, temp_name = tempfile.mkstemp(prefix=recipe.name + ".", dir=recipe.parent)
try:
    with os.fdopen(fd, "wb") as out:
        out.write(updated)
        out.flush()
        os.fsync(out.fileno())
    os.chmod(temp_name, recipe.stat().st_mode)
    os.replace(temp_name, recipe)
finally:
    if os.path.exists(temp_name):
        os.unlink(temp_name)
if new not in recipe.read_text(encoding="utf-8"):
    raise SystemExit("ncurses source-layout patch did not persist")
print("Patched pinned ncurses foot.info lookup for verified foot 1.23.1 release archive")
PY

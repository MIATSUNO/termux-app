set -euo pipefail
# Capture both provisioning and build output; the pinned source requires NDK r28c.
log="$RUNNER_TEMP/bootstrap-build.log"
: > "$log"
build_status=0
./scripts/run-docker.sh ./scripts/setup-android-sdk.sh >"$log" 2>&1 || build_status=$?
if [ "$build_status" -eq 0 ]; then
  ./scripts/run-docker.sh bash -lc 'set -euo pipefail; f=/home/builder/termux-packages/foot-1.23.1.tar.gz; echo "e42cc9d43f26d048cbe0eca9fc7e25a4759f2e6f4bca5835b12a17629cb10192  $f" | sha256sum -c; install -D -m 0644 "$f" "$HOME/.termux-build/foot/cache/foot-1.23.1.tar.gz"; echo "e42cc9d43f26d048cbe0eca9fc7e25a4759f2e6f4bca5835b12a17629cb10192  $HOME/.termux-build/foot/cache/foot-1.23.1.tar.gz" | sha256sum -c' >>"$log" 2>&1 || build_status=$?
fi
if [ "$build_status" -eq 0 ]; then
  ./scripts/run-docker.sh ./scripts/build-bootstraps.sh --architectures aarch64 --packages-post-additional git >>"$log" 2>&1 || build_status=$?
fi
if [ "$build_status" -eq 0 ] && [ ! -s bootstrap-aarch64.zip ]; then
  printf '%s\n' 'Builder exited successfully but bootstrap-aarch64.zip is missing.' > "$log"
  build_status=1
fi
if [ "$build_status" -ne 0 ]; then
  marker="$(python3 -c 'import secrets; print(secrets.token_hex(16))')"
  printf '::stop-commands::%s\n' "$marker"
  python3 "$GITHUB_WORKSPACE/.github/scripts/sanitize-bootstrap-diagnostic.py" "$log" "$RUNNER_TEMP/bootstrap-build-tail.txt"
  {
    printf '# Bootstrap build failed\n\nExit code: `%s`\n\n```text\n' "$build_status"
    cat "$RUNNER_TEMP/bootstrap-build-tail.txt"
    printf '```\n'
  } >> "$GITHUB_STEP_SUMMARY"
  printf '::%s::\n' "$marker"
  python3 - "$RUNNER_TEMP/bootstrap-build-tail.txt" <<'PY'
import sys
from pathlib import Path
lines = Path(sys.argv[1]).read_text().splitlines()
payload = '\n'.join(lines)[-15000:]
payload = payload.replace('%', '%25').replace('\r', '%0D').replace('\n', '%0A')
print('::error title=Bootstrap diagnostic tail::' + payload)
PY
  echo "::error title=Bootstrap build failed::Builder exit code $build_status; redacted diagnostic annotations follow."
  exit "$build_status"
fi
test -s bootstrap-aarch64.zip

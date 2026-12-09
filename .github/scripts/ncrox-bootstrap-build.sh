set -euo pipefail
trap 'status=$?; trap - ERR; printf "::error title=Bootstrap script aborted::line %s (exit %s)\n" "$LINENO" "$status"; exit "$status"' ERR
# Build with the Dockerfile from the pinned packages commit, not the mutable
# published :latest image. The staging runner's Python is not visible inside
# Docker; this source Dockerfile is Ubuntu 24.04 and provides host Python 3.12.
builder_image="ncrox-termux-package-builder:fb44d31f"
export TERMUX_BUILDER_IMAGE_NAME="$builder_image"
export CONTAINER_NAME="ncrox-termux-bootstrap-builder"

# Capture image creation, the in-container Python check, provisioning and build.
log="$RUNNER_TEMP/bootstrap-build.log"
: > "$log"
build_status=0
# Fix an unreachable pkgconf origin in the pinned builder setup; retain the upstream checksum.
python3 - <<'PY_NCROX_PKGCONF'
from pathlib import Path
p = Path('scripts/setup-ubuntu.sh')
s = p.read_text()
old = 'curl -O https://distfiles.ariadne.space/pkgconf/pkgconf-${PKGCONF_VERSION}.tar.xz'
new = 'curl --fail --location --connect-timeout 15 --max-time 90 --retry 2 -o "pkgconf-${PKGCONF_VERSION}.tar.xz" https://distfiles.ariadne.space/pkgconf/pkgconf-${PKGCONF_VERSION}.tar.xz || curl --fail --location --connect-timeout 15 --max-time 90 --retry 2 -o "pkgconf-${PKGCONF_VERSION}.tar.xz" https://mirror.clarkson.edu/gentoo/distfiles/43/pkgconf-${PKGCONF_VERSION}.tar.xz'
for guard in ('PKGCONF_VERSION=2.3.0', 'PKGCONF_SHA256=3a9080ac51d03615e7c1910a0a2a8df08424892b5f13b0628a204d3fcce0ea8b'):
    if s.count(guard) != 1:
        raise SystemExit('Pinned pkgconf setup changed; refusing patch')
if s.count(old) != 1:
    raise SystemExit('Pinned pkgconf source changed; refusing patch')
p.write_text(s.replace(old, new, 1))
PY_NCROX_PKGCONF

# Stage the upstream SWIG placeholder fix in the pinned libunbound recipe.
libunbound_recipe="packages/libunbound/build.sh"
libunbound_patcher="scripts/build/termux_step_patch_package.sh"
test -f "$libunbound_recipe"
test -f "$libunbound_patcher"
grep -Fqx 'TERMUX_PKG_VERSION="1.23.1"' "$libunbound_recipe"
grep -Fqx 'TERMUX_PKG_SHA256=6a6b117c799d8de3868643397e0fd71591f6d42f4473f598bdb22609ff362590' "$libunbound_recipe"
grep -Fq 'find $TERMUX_PKG_BUILDER_DIR' "$libunbound_patcher"
grep -Fq -- '-name \*.patch' "$libunbound_patcher"
libunbound_patch="packages/libunbound/0001-ncrox-swig-action.patch"
cat > "$libunbound_patch" <<'PATCH'
--- a/libunbound/python/libunbound.i
+++ b/libunbound/python/libunbound.i
@@ -855,3 +855,3 @@
   Py_BEGIN_ALLOW_THREADS 
-  $function 
+  $action
   Py_END_ALLOW_THREADS 
PATCH
test -s "$libunbound_patch"
grep -Fq -- '-  $function' "$libunbound_patch"
grep -Fq -- '+  $action' "$libunbound_patch"
echo "Staged fail-closed libunbound 1.23.1 SWIG compatibility patch"

docker build --pull --file scripts/Dockerfile --tag "$builder_image" scripts >"$log" 2>&1 || build_status=$?
if [ "$build_status" -eq 0 ]; then
 docker run --rm --entrypoint /usr/bin/python3.12 "$builder_image" -c 'import sys; assert sys.version_info[:2] == (3, 12), sys.version; print("Docker host Python:", sys.version.split()[0])' >>"$log" 2>&1 || build_status=$?
fi
if [ "$build_status" -eq 0 ]; then
 ./scripts/run-docker.sh ./scripts/setup-android-sdk.sh >>"$log" 2>&1 || build_status=$?
fi
if [ "$build_status" -eq 0 ]; then
 ./scripts/run-docker.sh bash -lc 'set -euo pipefail; f=/home/builder/termux-packages/foot-1.23.1.tar.gz; echo "e42cc9d43f26d048cbe0eca9fc7e25a4759f2e6f4bca5835b12a17629cb10192 $f" | sha256sum -c; install -D -m 0644 "$f" "$HOME/.termux-build/foot/cache/foot-1.23.1.tar.gz"; echo "e42cc9d43f26d048cbe0eca9fc7e25a4759f2e6f4bca5835b12a17629cb10192 $HOME/.termux-build/foot/cache/foot-1.23.1.tar.gz" | sha256sum -c' >>"$log" 2>&1 || build_status=$?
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
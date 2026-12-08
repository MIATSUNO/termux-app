set -euo pipefail
python3 - "$RUNNER_TEMP/termux-packages/packages/xcb-proto/build.sh" <<'PY'
from pathlib import Path
import sys
p = Path(sys.argv[1])
text = p.read_text()
guards = [
    'TERMUX_PKG_VERSION="1.17.0"',
    'TERMUX_PKG_SHA256=2c1bacd2110f4799f74de6ebb714b94cf6f80fb112316b1219480fd22562148c',
    'PYTHON=python${TERMUX_PYTHON_VERSION}',
    'am_cv_python_pythondir=$TERMUX_PYTHON_HOME/site-packages',
]
if any(text.count(line) != 1 for line in guards):
    raise SystemExit("Pinned xcb-proto recipe drifted; refusing host Python override")
text = text.replace(guards[2], 'PYTHON=/usr/bin/python3', 1)
hook = r'''
termux_step_pre_configure() {
  if [[ "${TERMUX_PKG_NAME:-}" != "xcb-proto" ]]; then
    return
  fi
  local host_python="/usr/bin/python3"
  local host_version
  if [[ "${TERMUX_PKG_EXTRA_CONFIGURE_ARGS:-}" != *"PYTHON=${host_python}"* ]]; then
    termux_error_exit "xcb-proto configure does not pin the expected absolute host Python"
  fi
  if [[ ! -x "${host_python}" ]]; then
    termux_error_exit "Required host Python is missing: ${host_python}"
  fi
  host_version="$("${host_python}" -c 'import sys; print(".".join(map(str, sys.version_info[:2])))')"
  if ! "${host_python}" -c 'import sys; assert sys.version_info >= (3, 8)'; then
    termux_error_exit "Host Python 3.8 or newer required, got ${host_version} from ${host_python}"
  fi
  echo "xcb-proto configure host Python: ${host_python} (version ${host_version})"
}
'''
if 'termux_step_pre_configure() {' in text:
    raise SystemExit("xcb-proto recipe already defines a pre-configure hook; refusing overwrite")
text = text.rstrip() + "\n\n" + hook
p.write_text(text)
updated = p.read_text()
if updated.count('PYTHON=/usr/bin/python3') != 1 or updated.count('termux_step_pre_configure() {') != 1:
    raise SystemExit("Staged xcb-proto Python override did not persist exactly once")
print("Staged xcb-proto host Python: /usr/bin/python3; fail-closed check runs immediately before configure")
PY


python3 - "$RUNNER_TEMP/termux-packages/packages/python/build.sh" <<'PY'
from pathlib import Path
import sys
p = Path(sys.argv[1])
text = p.read_text()
guards = [
    'TERMUX_PKG_VERSION="3.12.11"',
    'TERMUX_PKG_SHA256=c30bb24b7f1e9a19b11b55a546434f74e739bb4c271a3e3a80ff4380d49f7adb',
    'TERMUX_PKG_EXTRA_CONFIGURE_ARGS+=" --with-build-python=python$_MAJOR_VERSION"',
]
if any(text.count(line) != 1 for line in guards):
    raise SystemExit("Pinned Python 3.12.11 recipe drifted; refusing host interpreter override")
text = text.replace(guards[2], 'TERMUX_PKG_EXTRA_CONFIGURE_ARGS+=" --with-build-python=/usr/bin/python3.12"', 1)
target = '\t\tTERMUX_PKG_EXTRA_CONFIGURE_ARGS+=" --with-build-python=/usr/bin/python3.12"\n'
if text.count(target) != 1:
    raise SystemExit(f"Expected exactly one pinned Python configure assignment; found {text.count(target)}")
check = """        local host_python="/usr/bin/python3.12"
        local host_version
        if [[ "${TERMUX_PKG_EXTRA_CONFIGURE_ARGS:-}" != *"--with-build-python=${host_python}"* ]]; then
            termux_error_exit "Python cross-configure does not pin absolute host interpreter ${host_python}"
        fi
        if [[ ! -x "${host_python}" ]]; then
            termux_error_exit "Required host Python is missing: ${host_python}"
        fi
        host_version="$("${host_python}" -c 'import sys; print(".".join(map(str, sys.version_info[:2])))')"
        if [[ "${host_version}" != "3.12" ]]; then
            termux_error_exit "Expected host Python 3.12, got ${host_version} from ${host_python}"
        fi
        echo "Python cross-configure host interpreter: ${host_python} (version ${host_version})"
"""
text = text.replace(target, target + check, 1)
p.write_text(text)
updated = p.read_text()
if updated.count('--with-build-python=/usr/bin/python3.12') != 1 or updated.count('Expected host Python 3.12') != 1:
    raise SystemExit("Python cross-build host interpreter guard did not persist exactly once")
print("Pinned Python cross-build host interpreter: /usr/bin/python3.12; version check runs in the Docker builder before configure")
PY

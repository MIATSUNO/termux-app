set -euo pipefail
mkdir -p dist
python3 output/ncrox-termuxfork-bootstrap/sanitize_bootstrap.py \
  "$RUNNER_TEMP/termux-packages/bootstrap-aarch64.zip" dist/bootstrap-aarch64.zip
unzip -t dist/bootstrap-aarch64.zip
sha256sum dist/bootstrap-aarch64.zip > dist/SHA256SUMS.txt
BOOTSTRAP_SHA256="$(cut -d ' ' -f 1 dist/SHA256SUMS.txt)"
cat > dist/ncrox-bootstrap-prefix-verified.txt <<EOF
app_id=org.ncrox.termuxfork
architecture=aarch64
bootstrap_variant=apt-android-7
packages_commit=fb44d31f3445d7efd2cee6dada47aa19401c1329
apt_sources=empty
bootstrap_sha256=${BOOTSTRAP_SHA256}
EOF
cp output/ncrox-termuxfork-bootstrap/config.json dist/build-config.json
printf '%s\n' \
  'packages source: https://github.com/agnostic-apollo/termux-packages.git' \
  'packages commit: fb44d31f3445d7efd2cee6dada47aa19401c1329' \
  'builder: scripts/build-bootstraps.sh --architectures aarch64 --packages-post-additional git' \
  'APT source list: intentionally empty; no custom signed repository exists yet' \
  'APK: not built or signed' > dist/BUILD-NOTES.txt

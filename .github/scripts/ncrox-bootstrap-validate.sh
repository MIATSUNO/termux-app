set -euo pipefail
: "${RUNNER_TEMP:?RUNNER_TEMP is required}"
mkdir -p dist
rm -f dist/SHA256SUMS.txt dist/ncrox-bootstrap-prefix-verified.txt \
  dist/BUILD-NOTES.txt dist/build-config.json
python3 output/ncrox-termuxfork-bootstrap/sanitize_bootstrap.py \
  "$RUNNER_TEMP/termux-packages/bootstrap-aarch64.zip" dist/bootstrap-aarch64.zip
unzip -tq dist/bootstrap-aarch64.zip
python3 .github/scripts/ncrox-bootstrap-attest.py \
  --archive dist/bootstrap-aarch64.zip \
  --dist dist \
  --config output/ncrox-termuxfork-bootstrap/config.json \
  --workflow .github/workflows/ncrox-apk-build.yml \
  --properties "$RUNNER_TEMP/termux-packages/scripts/properties.sh" \
  --packages-dir "$RUNNER_TEMP/termux-packages" \
  --build-script .github/scripts/ncrox-bootstrap-build.sh

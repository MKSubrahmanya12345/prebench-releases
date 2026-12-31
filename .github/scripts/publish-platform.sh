#!/usr/bin/env bash
# Upload one platform's finished release files to R2 under releases/<tag>/.
#
#   publish-platform.sh <label> <dir> <file>...
#
# <label> names the checksum list (SHA256SUMS-<label>.txt): linux, windows,
# macos-arm64, macos-x64. Update manifests are rewritten first so the bundle
# they name is downloaded from R2, not GitHub, then signed: installed apps refuse a
# manifest without a valid <manifest>.sig next to it. Nothing goes to releases/latest/
# here; the finalize job does that once every required platform is up.
set -euo pipefail

label="${1:?label}"; dir="${2:?dir}"; shift 2
[[ $# -gt 0 ]] || { echo "No files given." >&2; exit 1; }
: "${PREBENCH_RELEASE_TAG:?}" "${PREBENCH_REPO:?}" "${R2_ACCOUNT_ID:?}" "${R2_BUCKET:?}" "${R2_PUBLIC_URL:?}"
tag="$PREBENCH_RELEASE_TAG"
base="${R2_PUBLIC_URL%/}"
endpoint="https://${R2_ACCOUNT_ID}.r2.cloudflarestorage.com"

root="$PWD"
cd "$dir"
for f in "$@"; do [[ -f "$f" ]] || { echo "The build did not produce $f" >&2; exit 1; }; done
# The Arduino core manifest (arduino-cores-<platform>.json, written by build-arduino-cores.sh)
# goes up too, so finalize knows which archives under cores/shared/ are still in use.
for f in arduino-cores-*.json; do [[ -f "$f" ]] && set -- "$@" "$f"; done

for f in "$@"; do
  [[ "$f" == update-manifest-*.json ]] || continue
  sed -i.bak "s#https://github.com/${PREBENCH_REPO}/releases/download/${tag}/#${base}/releases/${tag}/#g" "$f"
  rm -f "$f.bak"
  if grep -q 'github.com/.*/releases/download' "$f"; then echo "$f still points at GitHub." >&2; exit 1; fi
  node "$root/app/scripts/sign-update-manifest.cjs" "$f"
  set -- "$@" "$f.sig"
done

sha() { if command -v sha256sum >/dev/null 2>&1; then sha256sum "$@"; else shasum -a 256 "$@"; fi; }
sums="SHA256SUMS-${label}.txt"
sha "$@" | sed 's/ \*/  /' > "$sums"

content_type() {
  case "$1" in
    *.json) echo application/json ;;
    *.txt) echo text/plain ;;
    *.zip) echo application/zip ;;
    *.deb) echo application/vnd.debian.binary-package ;;
    *.dmg) echo application/x-apple-diskimage ;;
    *.gz) echo application/gzip ;;
    *) echo application/octet-stream ;;
  esac
}

for f in "$@" "$sums"; do
  echo "uploading $f ($(du -h "$f" | cut -f1))"
  aws s3 cp "$f" "s3://${R2_BUCKET}/releases/${tag}/$f" --endpoint-url "$endpoint" --only-show-errors \
    --content-type "$(content_type "$f")" --cache-control 'public, max-age=31536000, immutable'
done
echo "Published $label for $tag."

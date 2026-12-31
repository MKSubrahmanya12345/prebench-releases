#!/usr/bin/env bash
# Make an uploaded release the latest one, then prune old releases.
#
#   finalize.sh <required labels...>      for example: finalize.sh linux windows
#
# 1. Checks that every required platform's checksum list is in releases/<tag>/ and
#    that each file it lists is there.
# 2. Copies releases/<tag>/ to releases/latest/ (server-side, no re-upload).
# 3. Writes releases/latest.json, which prebench.space/download reads. Assets of a
#    platform missing from this release (macOS, if its build failed) are kept from the
#    previous latest.json, so its download does not disappear.
# 4. Points releases/feeds/stable/<os>.txt at <tag> for each required platform. Installed apps
#    follow it to releases/<tag>/update-manifest-<os>.json and check its signature.
# 5. Deletes releases/<tag>/ and cores/<tag>/ for all but the newest KEEP_RELEASES tags
#    (default 2), never a tag that latest.json still points at. R2's free tier is 10 GB.
set -euo pipefail

: "${PREBENCH_RELEASE_TAG:?}" "${R2_ACCOUNT_ID:?}" "${R2_BUCKET:?}" "${R2_PUBLIC_URL:?}"
tag="$PREBENCH_RELEASE_TAG"
base="${R2_PUBLIC_URL%/}"
bucket="$R2_BUCKET"
keep="${KEEP_RELEASES:-2}"
s3() { aws --endpoint-url "https://${R2_ACCOUNT_ID}.r2.cloudflarestorage.com" "$@"; }
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

echo "== Checking releases/$tag"
s3 s3api list-objects-v2 --bucket "$bucket" --prefix "releases/$tag/" --output json > "$work/objects.json"
node -e '
  const list = JSON.parse(require("fs").readFileSync(process.argv[1], "utf8")).Contents || []
  for (const o of list) console.log(o.Key.split("/").pop())
' "$work/objects.json" > "$work/names.txt"
for label in "$@"; do
  grep -Fxq "SHA256SUMS-$label.txt" "$work/names.txt" || { echo "Missing the $label build (SHA256SUMS-$label.txt)." >&2; exit 1; }
  s3 s3 cp "s3://$bucket/releases/$tag/SHA256SUMS-$label.txt" "$work/sums.txt" --only-show-errors
  while read -r _hash name; do
    name="${name#\*}"
    grep -Fxq "$name" "$work/names.txt" || { echo "$label lists $name, which is not uploaded." >&2; exit 1; }
  done < "$work/sums.txt"
  echo "  $label is complete"
done

echo "== Copying releases/$tag to releases/latest"
s3 s3 cp "s3://$bucket/releases/$tag/" "s3://$bucket/releases/latest/" --recursive --only-show-errors \
  --metadata-directive REPLACE --cache-control 'no-cache'

echo "== Writing releases/latest.json"
s3 s3 cp "s3://$bucket/releases/latest.json" "$work/previous.json" --only-show-errors 2>/dev/null || echo '{}' > "$work/previous.json"
BASE="$base" TAG="$tag" node -e '
  const fs = require("fs")
  const [objectsFile, previousFile, outFile] = process.argv.slice(1)
  const base = process.env.BASE, tag = process.env.TAG
  const objects = JSON.parse(fs.readFileSync(objectsFile, "utf8")).Contents || []
  let previous = {}
  try { previous = JSON.parse(fs.readFileSync(previousFile, "utf8")) } catch {}
  const platformOf = (name) => {
    if (/windows/i.test(name)) return "windows"
    if (/macos|darwin/i.test(name)) return /x64/.test(name) ? "macos-x64" : "macos-arm64"
    if (/linux|\.deb$|^PreBench-Installer$/i.test(name)) return "linux"
    return "other"
  }
  const fresh = objects.map((o) => {
    const name = o.Key.split("/").pop()
    return { name, url: `${base}/releases/${tag}/${name}`, size: o.Size }
  }).filter((a) => !a.name.startsWith("prebench-arduino-") && !a.name.startsWith("arduino-cores-"))
  const mine = new Set(fresh.map((a) => platformOf(a.name)))
  const kept = (Array.isArray(previous.assets) ? previous.assets : [])
    .filter((a) => a && typeof a.name === "string" && typeof a.url === "string" && a.url.startsWith(`${base}/`))
    .filter((a) => !mine.has(platformOf(a.name)) && !fresh.some((f) => f.name === a.name))
  const manifest = { version: tag.replace(/^v/, ""), publishedAt: new Date().toISOString(), assets: [...fresh, ...kept] }
  fs.writeFileSync(outFile, JSON.stringify(manifest, null, 2) + "\n")
  console.log(`  ${fresh.length} assets from ${tag}, ${kept.length} kept from earlier releases`)
' "$work/objects.json" "$work/previous.json" "$work/latest.json"
s3 s3 cp "$work/latest.json" "s3://$bucket/releases/latest.json" --only-show-errors \
  --content-type application/json --cache-control 'no-cache'

echo "== Pointing the update feeds at $tag"
for label in "$@"; do
  case "$label" in linux|windows) os="$label" ;; macos-arm64) os=darwin ;; *) continue ;; esac
  grep -Fxq "update-manifest-$os.json.sig" "$work/names.txt" || { echo "The $os update manifest is not signed." >&2; exit 1; }
  printf '%s' "$tag" > "$work/feed.txt"
  s3 s3 cp "$work/feed.txt" "s3://$bucket/releases/feeds/stable/$os.txt" --only-show-errors \
    --content-type text/plain --cache-control 'no-store'
  echo "  $os"
done

echo "== Pruning old releases (keeping the newest $keep and anything latest.json uses)"
s3 s3api list-objects-v2 --bucket "$bucket" --prefix releases/ --delimiter / --output json > "$work/prefixes.json"
node -e '
  const fs = require("fs")
  const [prefixFile, latestFile, keep] = process.argv.slice(1)
  const prefixes = (JSON.parse(fs.readFileSync(prefixFile, "utf8")).CommonPrefixes || []).map((p) => p.Prefix.split("/")[1])
  const tags = prefixes.filter((t) => /^v\d+\.\d+\.\d+/.test(t))
  const key = (t) => t.slice(1).split(/[.+-]/).map((n) => Number.parseInt(n, 10) || 0)
  tags.sort((a, b) => { const x = key(a), y = key(b); for (let i = 0; i < 4; i++) if ((x[i] || 0) !== (y[i] || 0)) return (y[i] || 0) - (x[i] || 0); return 0 })
  const used = new Set((JSON.parse(fs.readFileSync(latestFile, "utf8")).assets || []).map((a) => (a.url.match(/\/releases\/(v[^/]+)\//) || [])[1]).filter(Boolean))
  for (const t of tags.slice(Number(keep))) if (!used.has(t)) console.log(t)
' "$work/prefixes.json" "$work/latest.json" "$keep" > "$work/prune.txt"
if [[ -s "$work/prune.txt" ]]; then
  while read -r old; do
    echo "  deleting $old"
    s3 s3 rm "s3://$bucket/releases/$old/" --recursive --only-show-errors
    s3 s3 rm "s3://$bucket/cores/$old/" --recursive --only-show-errors
  done < "$work/prune.txt"
else
  echo "  nothing to prune"
fi

echo "== Pruning Arduino core archives no kept release uses"
# Archives live once per core version under cores/shared/<platform>/. Each release lists the
# ones its installers download in releases/<tag>/arduino-cores-<platform>.json.
s3 s3 ls "s3://$bucket/releases/" --recursive > "$work/release-files.txt" || true
grep -oE 'releases/v[^ ]+/arduino-cores-[a-z0-9-]+\.json$' "$work/release-files.txt" > "$work/core-manifests.txt" || true
: > "$work/cores-used.txt"
read_failed=0
while read -r manifest; do
  if s3 s3 cp "s3://$bucket/$manifest" "$work/m.json" --only-show-errors; then
    grep -oE '/cores/shared/[^"]+\.tar\.gz' "$work/m.json" | sed 's#^/##' >> "$work/cores-used.txt" || true
  else
    read_failed=1
  fi
done < "$work/core-manifests.txt"
if [[ "$read_failed" == 1 || ! -s "$work/cores-used.txt" ]]; then
  echo "  skipped: no complete list of core archives in use, so nothing is deleted"
else
  s3 s3 ls "s3://$bucket/cores/shared/" --recursive | awk '{print $4}' | grep -E '\.tar\.gz$' > "$work/cores-all.txt" || true
  pruned=0
  while read -r key; do
    grep -qxF "$key" "$work/cores-used.txt" && continue
    echo "  deleting $key"
    s3 s3 rm "s3://$bucket/$key" --only-show-errors
    s3 s3 rm "s3://$bucket/$key.json" --only-show-errors || true
    pruned=$((pruned + 1))
  done < "$work/cores-all.txt"
  echo "  $(sort -u "$work/cores-used.txt" | wc -l | tr -d ' ') in use, $pruned deleted"
fi

echo "== Checking the public copies"
for path in releases/latest.json releases/latest/update-manifest-linux.json; do
  code="$(curl -s -o /dev/null -w '%{http_code}' "$base/$path?check=$(date +%s)")"
  [[ "$code" == 200 ]] || { echo "$base/$path answered HTTP $code" >&2; exit 1; }
  echo "  $base/$path is live"
done
echo "PreBench $tag is the latest release."

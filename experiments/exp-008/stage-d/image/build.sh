#!/usr/bin/env bash
# Build one EXP-008 Stage D0 Herdr image variant LOCALLY with podman (no push).
#
#   build.sh <hA|hB|hB2> [rebuild-label]
#
#   hA  = Herdr 0.9.4        hB = Herdr 0.9.5
#   hB2 = digest-only control: byte-identical content to hB; only the
#         io.herdrnetes.exp008d.digest-control label differs (D-5 control).
#
# Reproducibility: base image and apt snapshot pinned, --no-cache, a clean
# staged build context, and --source-date-epoch + --rewrite-timestamp (epoch =
# the pinned base image's creation time). Outputs (digest, image id, layer
# diff-ids) go to $OUT_DIR (default: a scratch dir). Nothing is pushed.
#
# hn-attach comes from the build context (image/hn-attach). If it is missing the
# build aborts unless ALLOW_MISSING_HN_ATTACH=1, which installs a stub that
# exits 99 and is flagged PLACEHOLDER (tests/image/run.sh FAILS on it).
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
OUT_DIR=${OUT_DIR:-${TMPDIR:-/tmp}/exp008d-image-build}
SOURCE_DATE_EPOCH=${SOURCE_DATE_EPOCH:-1793827419}   # 2026-11-04T21:23:39Z, pinned base creation time
variant=${1:?variant hA|hB|hB2}
label=${2:-r1}

case "$variant" in
hA)  HERDR_VERSION=0.9.4 DIGEST_CONTROL=none ;;
hB)  HERDR_VERSION=0.9.5 DIGEST_CONTROL=none ;;
hB2) HERDR_VERSION=0.9.5 DIGEST_CONTROL=control-b2 ;;
*) echo "unknown variant $variant" >&2; exit 2 ;;
esac
case "$HERDR_VERSION" in
0.9.5) HERDR_SHA256=14d9e8bc8b4a9e0118d77c32266f76d461f09b40342eb23752960bd89f59929d ;;
0.9.4) HERDR_SHA256=493304fbefb0ed0ea0455f373b47f48d24e8774bc7974f4c916ad2e937675b23 ;;
esac

ctx="$OUT_DIR/ctx-$variant-$label"
rm -rf "$ctx"; mkdir -p "$ctx"
for f in Containerfile entrypoint.sh config.toml ssh_config bashrc pane-shell; do cp -p "$HERE/$f" "$ctx/$f"; done
if [ -f "$HERE/hn-attach" ]; then
  cp -p "$HERE/hn-attach" "$ctx/hn-attach"
else
  [ "${ALLOW_MISSING_HN_ATTACH:-0}" = 1 ] || { echo "image/hn-attach missing (set ALLOW_MISSING_HN_ATTACH=1 for a placeholder)" >&2; exit 3; }
  printf '#!/bin/sh\n# PLACEHOLDER hn-attach: not the real wrapper\nexit 99\n' >"$ctx/hn-attach"
fi
chmod 0755 "$ctx/hn-attach" "$ctx/entrypoint.sh" "$ctx/pane-shell"
find "$ctx" -exec touch -h -d "@$SOURCE_DATE_EPOCH" {} +

tag="localhost/exp008d-herdr:$variant-$label"
podman build --platform linux/amd64 --format oci --no-cache --pull=missing \
  --source-date-epoch "$SOURCE_DATE_EPOCH" --rewrite-timestamp \
  --build-arg "HERDR_VERSION=$HERDR_VERSION" --build-arg "HERDR_SHA256=$HERDR_SHA256" \
  --build-arg "DIGEST_CONTROL=$DIGEST_CONTROL" \
  -t "$tag" -f "$ctx/Containerfile" "$ctx" >"$OUT_DIR/build-$variant-$label.log" 2>&1

rec="$OUT_DIR/$variant-$label"
mkdir -p "$rec"
sha256sum "$ctx/hn-attach" | cut -d" " -f1 >"$rec/hn-attach-sha256"
podman image inspect --format '{{.Digest}}' "$tag" >"$rec/manifest-digest"
podman image inspect --format '{{.Id}}' "$tag" >"$rec/image-id"
podman image inspect --format '{{range .RootFS.Layers}}{{.}}{{"\n"}}{{end}}' "$tag" >"$rec/layers"
podman image inspect --format '{{json .Config.Labels}}' "$tag" >"$rec/labels.json"
echo "$tag manifest=$(cat "$rec/manifest-digest") id=$(cat "$rec/image-id")"

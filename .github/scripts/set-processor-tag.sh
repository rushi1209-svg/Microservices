#!/usr/bin/env bash
# Set image.tag in a processor values file. usage: set-processor-tag.sh <values-file> <tag>
# Edits only the `tag:` line inside the top-level `image:` block and fails unless
# exactly one line changed.
set -euo pipefail
file="${1:?values file}"; tag="${2:?tag}"
[[ "$tag" =~ ^[0-9a-f]{40}$ ]] || { echo "tag must be a full 40-char commit SHA, got: $tag" >&2; exit 1; }
sed -i -E '/^image:/,/^[A-Za-z]/ s|^(  tag: ).*$|\1"'"$tag"'"|' "$file"
n=$(grep -c "^  tag: \"$tag\"" "$file" || true)
[ "$n" -eq 1 ] || { echo "expected exactly one image tag in $file, found $n" >&2; exit 1; }
echo "$file: image.tag = $tag"

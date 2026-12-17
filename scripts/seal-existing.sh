#!/usr/bin/env bash
# Re-seal the CURRENT value of a live Secret so it can be committed to Git,
# optionally replacing individual keys (rotation).
#
# Usage: scripts/seal-existing.sh <namespace> <secret-name> [key=value | key=@file ...]
#   no overrides      -> re-seal the live values unchanged (adopting a Secret)
#   key=value         -> replace that key with the given value, keep the rest
#   key=@path         -> replace that key with the contents of a file
# Writes secrets/<namespace>/<secret-name>.sealedsecret.yaml
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
NS="$1"; NAME="$2"; shift 2
TMP="$ROOT/.tools/tmp-$NAME"; rm -rf "$TMP"; mkdir -p "$TMP"
trap 'rm -rf "$TMP"' EXIT

# 1. dump every live key to a file
for k in $(kubectl -n "$NS" get secret "$NAME" -o go-template='{{range $k,$v := .data}}{{$k}} {{end}}'); do
  kubectl -n "$NS" get secret "$NAME" -o go-template="{{index .data \"$k\"}}" | base64 -d > "$TMP/$k"
done
# 2. apply overrides (printf %s: no trailing newline in the stored value)
for kv in "$@"; do
  k="${kv%%=*}"; v="${kv#*=}"
  [ -e "$TMP/$k" ] || { echo "unknown key '$k' in $NS/$NAME" >&2; exit 1; }
  case "$v" in @*) cp "${v#@}" "$TMP/$k" ;; *) printf %s "$v" > "$TMP/$k" ;; esac
done
# 3. seal all keys
ARGS=(); for f in "$TMP"/*; do ARGS+=("$(basename "$f")=@$f"); done
mkdir -p "$ROOT/secrets/$NS"
OUT="$ROOT/secrets/$NS/$NAME.sealedsecret.yaml"
"$ROOT/scripts/kubeseal.sh" "$NS" "$NAME" "${ARGS[@]}" > "$OUT"
echo "wrote $OUT"

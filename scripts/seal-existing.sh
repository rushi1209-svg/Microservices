#!/usr/bin/env bash
# Re-seal the CURRENT value of a live Secret so it can be committed to Git.
# Keeps the existing passwords (DB roles were initialised with them).
# Usage: scripts/seal-existing.sh <namespace> <secret-name>
# Writes secrets/<namespace>/<secret-name>.sealedsecret.yaml
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
NS="$1"; NAME="$2"
TMP="$ROOT/.tools/tmp-$NAME"; rm -rf "$TMP"; mkdir -p "$TMP"
trap 'rm -rf "$TMP"' EXIT
ARGS=()
for k in $(kubectl -n "$NS" get secret "$NAME" -o go-template='{{range $k,$v := .data}}{{$k}} {{end}}'); do
  kubectl -n "$NS" get secret "$NAME" -o go-template="{{index .data \"$k\"}}" | base64 -d > "$TMP/$k"
  ARGS+=("$k=@$TMP/$k")
done
mkdir -p "$ROOT/secrets/$NS"
OUT="$ROOT/secrets/$NS/$NAME.sealedsecret.yaml"
"$ROOT/scripts/kubeseal.sh" "$NS" "$NAME" "${ARGS[@]}" > "$OUT"
echo "wrote $OUT"

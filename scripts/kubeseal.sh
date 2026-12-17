#!/usr/bin/env bash
# Seal a Secret using kubeseal in Docker (Windows Application Control blocks the
# native .exe). Offline mode: encrypts with secrets/pub-cert.pem, no cluster needed.
#
# Usage: scripts/kubeseal.sh <namespace> <secret-name> key=value [key=value ...]
#        scripts/kubeseal.sh <namespace> <secret-name> key=@path/to/file
# Prints the SealedSecret YAML on stdout.
set -euo pipefail
VER=0.41.2
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BIN="$ROOT/.tools/kubeseal"
if [ ! -x "$BIN" ]; then
  mkdir -p "$ROOT/.tools"
  curl -sL "https://github.com/bitnami/sealed-secrets/releases/download/v$VER/kubeseal-$VER-linux-amd64.tar.gz" \
    | tar -xz -C "$ROOT/.tools" kubeseal
fi
NS="$1"; NAME="$2"; shift 2
ARGS=()
for kv in "$@"; do
  case "$kv" in
    *=@*) ARGS+=(--from-file="${kv%%=@*}=${kv#*=@}") ;;
    *)    ARGS+=(--from-literal="$kv") ;;
  esac
done
WIN_ROOT="$(cd "$ROOT" && pwd -W 2>/dev/null || echo "$ROOT")"
kubectl create secret generic "$NAME" -n "$NS" --dry-run=client -o json "${ARGS[@]}" \
  | MSYS_NO_PATHCONV=1 docker run --rm -i -v "$WIN_ROOT/.tools/kubeseal:/kubeseal:ro" \
      -v "$WIN_ROOT/secrets/pub-cert.pem:/pub-cert.pem:ro" alpine:3.20 \
      /kubeseal --cert /pub-cert.pem --format yaml

#!/usr/bin/env bash
# Run Trivy from a digest-pinned container image, so the security gate does not
# depend on a third-party GitHub Action (whose tags can be moved: see the March
# 2026 trivy-action tag compromise, CVE-2026-33634).
#
# Usage: .github/scripts/trivy.sh <fs|config|image> <target> <gate|report>
#   fs      scan files in <target> (a directory) for fixable HIGH/CRITICAL
#           vulnerabilities in lockfiles and for committed secrets
#   config  scan Kubernetes/Helm/Dockerfile/Terraform misconfigurations
#   image   scan the vulnerabilities of a local image (name:tag)
#   gate    exit 1 when something is found (fails the job)
#   report  always exit 0 (informational)
#
# On failure an ::error:: annotation with the tail of the report is emitted, so the
# reason is visible on the run page without downloading the full log.
set -uo pipefail

# Trivy v0.77.0
TRIVY_IMAGE="aquasec/trivy@sha256:6c905f47039ccead7e05e9c452b9a880e02d5a410d7eb6b70fa71fd9f7f54a36"

mode="${1:?mode}"; target="${2:?target}"; behavior="${3:?gate|report}"
case "$behavior" in gate) exit_code=1 ;; report) exit_code=0 ;; *) echo "bad behavior" >&2; exit 2 ;; esac

work="$(pwd -W 2>/dev/null || pwd)"   # -W: native path when run from Git Bash on Windows
common=(--severity HIGH,CRITICAL --exit-code "$exit_code" --format table --cache-dir /tmp/trivy-cache)
mounts=(-v "$work:/src:ro" -v trivy-cache:/tmp/trivy-cache)

case "$mode" in
  fs)     args=(fs --no-progress --scanners vuln,secret --ignore-unfixed --skip-dirs node_modules,.tools "/src/$target") ;;
  config) args=(config --skip-dirs node_modules,.tools "/src/$target") ;;
  image)  args=(image --no-progress --scanners vuln --ignore-unfixed "$target")
          mounts+=(-v /var/run/docker.sock:/var/run/docker.sock) ;;
  *)      echo "unknown mode $mode" >&2; exit 2 ;;
esac

out="$(mktemp)"
MSYS_NO_PATHCONV=1 docker run --rm "${mounts[@]}" "$TRIVY_IMAGE" "${args[@]}" "${common[@]}" 2>&1 | tee "$out"
rc=${PIPESTATUS[0]}

if [ "$rc" -ne 0 ]; then
  summary="$(grep -E "Total:|Secrets|CRITICAL:|HIGH:|FATAL" "$out" | tr -d "\r" | head -12)"
  [ -n "$summary" ] || summary="$(tail -n 15 "$out" | tr -d "\r")"
  msg="$(printf "%s\n" "$summary" | sed "s/%/%25/g" | awk "{printf \"%s%%0A\", \$0}")"
  echo "::error title=Trivy $mode scan failed (exit $rc)::${msg}"
fi
rm -f "$out"
exit "$rc"

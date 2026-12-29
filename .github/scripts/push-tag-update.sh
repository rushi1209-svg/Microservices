#!/usr/bin/env bash
# Apply an image-tag edit to a values file on the latest main and push it, retrying
# when another run pushed first.
#
# usage: push-tag-update.sh <values-file> <tag> <commit-message> <setter> [setter-args...]
#   <setter> [args...] is run as:  <setter> [args...] <values-file> <tag>
#   e.g.  python3 set-image-tag.py   or   bash set-processor-tag.sh
#
# Never rebases: another run may have changed the same tag lines (two merges close
# together), which would conflict. Every attempt resets to the latest origin/main and
# re-applies the edit, so it cannot conflict.
#
# This script and the setter must live OUTSIDE the checkout (copy them to
# $RUNNER_TEMP first): `git reset --hard` rewrites the checkout while they run.
# Requires git user.name / user.email to be configured by the caller.
set -euo pipefail

values="${1:?values file}"; tag="${2:?tag}"; message="${3:?commit message}"
shift 3
[ "$#" -ge 1 ] || { echo "usage: $0 <values-file> <tag> <commit-message> <setter> [args...]" >&2; exit 2; }

max_attempts=5
for attempt in $(seq 1 "$max_attempts"); do
  echo "Attempt ${attempt}/${max_attempts}"
  git fetch origin main
  git reset --hard origin/main
  "$@" "$values" "$tag"

  if git diff --quiet -- "$values"; then
    echo "$values already uses this tag."
    exit 0
  fi

  git add "$values"
  git commit -m "$message"
  if git push origin HEAD:main; then
    echo "Pushed."
    exit 0
  fi
  echo "Push rejected because main changed. Retrying..."
  sleep $((attempt * 2))
done

echo "ERROR: could not push after ${max_attempts} attempts." >&2
exit 1

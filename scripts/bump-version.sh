#!/usr/bin/env bash
# Sets the app version in project.yml.
#
#   scripts/bump-version.sh 1.2.0
#
# MARKETING_VERSION becomes the given semantic version; CURRENT_PROJECT_VERSION becomes the number
# of commits on HEAD, so every release has a higher build number than the last (Sparkle compares it).
# Nothing else in project.yml changes. Run scripts/bootstrap.sh afterwards to regenerate the project.
set -euo pipefail
cd "$(dirname "$0")/.."

version="${1:-}"
if ! [[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.]+)?$ ]]; then
  echo "usage: scripts/bump-version.sh <semver>, for example 1.2.0 or 1.2.0-rc1" >&2
  exit 2
fi
build="$(git rev-list --count HEAD)"

for key in MARKETING_VERSION CURRENT_PROJECT_VERSION; do
  if [ "$(grep -cE "^ +$key: " project.yml)" != "1" ]; then
    echo "error: expected exactly one $key line in project.yml" >&2
    exit 1
  fi
done

sed -i '' -E \
  -e "s/^( +MARKETING_VERSION: ).*/\1\"$version\"/" \
  -e "s/^( +CURRENT_PROJECT_VERSION: ).*/\1\"$build\"/" \
  project.yml

echo "Version $version (build $build)"

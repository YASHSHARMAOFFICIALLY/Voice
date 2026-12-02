#!/usr/bin/env bash
# Builds the Debug app. Unsigned unless DEVELOPMENT_TEAM is set in the environment.
set -euo pipefail
cd "$(dirname "$0")/.."

if [ ! -d Voice.xcodeproj ]; then
  ./scripts/bootstrap.sh
fi

signing_args=()
if [ -n "${DEVELOPMENT_TEAM:-}" ]; then
  signing_args+=("DEVELOPMENT_TEAM=${DEVELOPMENT_TEAM}")
else
  signing_args+=("CODE_SIGNING_ALLOWED=NO")
fi

xcodebuild \
  -project Voice.xcodeproj \
  -scheme Voice \
  -configuration Debug \
  -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath build \
  -skipPackagePluginValidation \
  -skipMacroValidation \
  "${signing_args[@]}" \
  build | tail -n 40
echo "Built build/Build/Products/Debug/Voice.app"

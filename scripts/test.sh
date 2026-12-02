#!/usr/bin/env bash
# Runs the VoiceCore unit tests. No network and no models are needed.
set -euo pipefail
cd "$(dirname "$0")/.."

swift test --package-path Packages/VoiceCore "$@"

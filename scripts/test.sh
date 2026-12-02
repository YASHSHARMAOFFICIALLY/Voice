#!/usr/bin/env bash
# Runs the VoiceCore unit tests. No network and no models are needed.
#
#   ./scripts/test.sh                 unit tests only
#   ./scripts/test.sh --integration   also run the tests that use a real model. The first run
#                                     downloads openai_whisper-tiny (about 77 MB) to
#                                     ~/Library/Caches/VoiceIntegrationTests.
# Any other arguments are passed to `swift test`.
set -euo pipefail
cd "$(dirname "$0")/.."

args=()
for arg in "$@"; do
  if [ "$arg" = "--integration" ]; then
    export VOICE_INTEGRATION=1
  else
    args+=("$arg")
  fi
done

swift test --package-path Packages/VoiceCore ${args[@]+"${args[@]}"}

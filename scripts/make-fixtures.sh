#!/usr/bin/env bash
# Writes the 16 kHz mono WAV test fixtures with macOS `say` and `afconvert`.
# `say` output is not bit-identical between runs, so existing fixtures are kept. Pass --force to rebuild.
set -euo pipefail
cd "$(dirname "$0")/.."

out="Packages/VoiceCore/Tests/VoiceCoreTests/Fixtures"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$out"
force="${1:-}"

needed() {
  [ "$force" = "--force" ] || [ ! -f "$out/$1.wav" ]
}

speak() {
  local name="$1" voice="$2" text="$3"
  needed "$name" || return 0
  say -v "$voice" -o "$tmp/$name.aiff" "$text"
  afconvert -f WAVE -d LEI16@16000 -c 1 "$tmp/$name.aiff" "$out/$name.wav"
}

speak hello Samantha "Hello world, this is a test."
speak meeting_a Samantha "Let's start the budget review. Marketing spent forty thousand dollars this \
quarter, which is ten percent over plan. We decided to freeze new hiring until January. \
Priya will send the revised forecast by Friday."
speak meeting_b Daniel "Thanks everyone. On the engineering side, the release is on track for next \
Tuesday. We still need a decision on the database migration. I will write up the options tomorrow."
speak indian_english Rishi "Good morning. Kindly do the needful and share the revised timeline. \
We may have to prepone the client meeting to Thursday."

# 10 s of digital silence: 16 kHz, mono, 16-bit.
needed silence_10s && python3 - "$out/silence_10s.wav" <<'PY'
import sys
import wave

with wave.open(sys.argv[1], "wb") as wav:
    wav.setnchannels(1)
    wav.setsampwidth(2)
    wav.setframerate(16000)
    wav.writeframes(b"\x00\x00" * 16000 * 10)
PY

du -ch "$out"/*.wav | tail -n 1

# Privacy

Voice is local-first. Recording, transcription, search and export all run on your Mac. This page
lists every case in which the app talks to the network. Settings → Privacy shows the same list for
your current settings.

## Stays on your Mac, always

- **Audio.** Microphone and system-audio recordings are written to the data folder
  (`~/Library/Application Support/Voice/` unless you move it) and are never uploaded.
- **Speech-to-text.** Whisper runs on this Mac.
- **Search, history and exports.**

## Stays on your Mac unless you turn on cloud AI

- **Meeting transcripts, your notes and the summaries.** Written by a local model (MLX).
- **Dictated text.** Raw and Clean modes never use any LLM service; Email and Bullets use the
  local model.

## What can leave your Mac

| What | Goes to | When |
|---|---|---|
| Transcript text and your typed notes | Anthropic or OpenAI | Only with "Use cloud AI" on, a key saved, and "Meeting notes" ticked |
| Dictated text (Email and Bullets modes) | Anthropic or OpenAI | Only with "Use cloud AI" on, a key saved, and "Dictation rewrites" ticked |
| The name of a model being downloaded | Hugging Face | When you download a speech or notes model |
| App version | The Voice website | Update checks |
| License key and activation ID | Dodo Payments (`live.dodopayments.com`) | When you activate, and at revalidation |
| Crash reports (stack trace, app and macOS version) | The Voice developers | Only if you opt in; off by default |

Cloud AI is off by default. Each meeting's notes say where they were written: "Processed on this
Mac" or "Sent to Anthropic (your key)".

## Secrets

API keys are stored in the macOS Keychain (service `<bundle ID>.secrets`), never in preferences or
log files. The app's logs never contain transcript, note or dictation text.

## Dictation history

The last 200 dictations are kept locally so "Paste Last Dictation" works. Settings → Privacy →
"Keep dictation history" turns this off and deletes what was saved.

## Deleting your data

Settings → Storage → Delete All Data removes every meeting, recording, transcript, dictation and
model. Audio retention (7, 30 or 90 days) deletes old audio and keeps the transcripts.

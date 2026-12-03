# Voice

Voice (working name) is a native macOS menu bar app that does two things privately on your Mac:

1. **Meeting notes without a bot.** It records system audio and the microphone during any call, transcribes
   on-device, labels lines "You" or "Others", and writes a summary, decisions and action items.
2. **A voice keyboard.** Hold a hotkey, speak, release. Cleaned-up text is typed into the focused app.

The full build plan, architecture and task list are in [PLAN.md](PLAN.md).

## Privacy

Audio, transcripts, notes and dictation text stay on the Mac by default. Speech-to-text and summarization
run on Apple Silicon. Cloud LLMs are opt-in and use your own API key. The only other network calls are model
downloads from Hugging Face, update checks, license validation and opt-in crash reports.

## Requirements

- macOS 14 or later on Apple Silicon
- Xcode 26 (full Xcode, not only the Command Line Tools)
- [Homebrew](https://brew.sh), used by `bootstrap.sh` to install XcodeGen and SwiftLint

## Build and run

```sh
git clone https://github.com/YASHSHARMAOFFICIALLY/Voice.git
cd Voice
./scripts/bootstrap.sh   # installs xcodegen + swiftlint if missing, generates Voice.xcodeproj
./scripts/build.sh       # Debug build into build/ (unsigned unless DEVELOPMENT_TEAM is set)
open build/Build/Products/Debug/Voice.app
```

The app appears as a waveform icon in the menu bar; it has no Dock icon until you choose "Open Voice".

| Script | What it does |
|---|---|
| `scripts/bootstrap.sh` | Installs build tools and regenerates `Voice.xcodeproj` from `project.yml` |
| `scripts/build.sh` | Builds the Debug app with `xcodebuild` |
| `scripts/test.sh` | Runs the VoiceCore unit tests (`swift test`); no network or models needed. `--integration` adds the tests that run real models (downloads Whisper tiny, about 77 MB, and the diarization models) |
| `scripts/lint.sh` | Runs `swiftlint --strict` |
| `scripts/make-fixtures.sh` | Regenerates the `say`-based test audio fixtures (`--force` to overwrite) |
| `scripts/bump-version.sh` | Sets `MARKETING_VERSION` and the build number in `project.yml` |
| `scripts/release.sh` | Builds, signs, notarizes and packages the DMG (`--dry-run` skips signing; see `docs/RELEASE.md`) |

`Voice.xcodeproj` is generated and git-ignored. Never edit it by hand: change `project.yml`, then rerun
`bootstrap.sh`. Rerun it too after adding or removing files under `App/`.

To see the app's logs: `log stream --predicate 'subsystem == "com.example.voice"'`.

## Folder map

```
PLAN.md                  plan, architecture, task list (source of truth for progress)
project.yml              XcodeGen project definition
.swiftlint.yml           lint rules
.github/workflows/       CI: bootstrap, lint, build, test
scripts/                 bootstrap, build, test, lint, fixtures, version bump, release
App/                     app target: SwiftUI, AppKit glue, system integration
  MenuBar/ History/      menu bar extra, main window
  Meeting/ Dictation/    live meeting mode, voice keyboard
  Onboarding/            permissions walkthrough
  Debug/                 DEBUG-only menu items
  Resources/             Info.plist, entitlements
Packages/VoiceCore/      Swift package with all unit-testable logic and its tests
  Sources/VoiceCore/     Support, Permissions, Audio, Storage, Transcription, Notes, Dictation, Export
  Tests/VoiceCoreTests/  unit tests + Fixtures/*.wav
docs/                    MANUAL_QA.md (checks that need a human), PERFORMANCE.md, PRIVACY.md, RELEASE.md, LAUNCH.md
site/                    landing page, privacy and terms (plain HTML and CSS), and appcast.xml
```

## Data on disk

Everything is stored under `~/Library/Application Support/Voice/`: `voice.sqlite` and
`Recordings/<meeting-uuid>/mic.caf` and `system.caf` (16 kHz mono 16-bit PCM), `Models/whisper/` for the
speech model and `Models/llm/<org>/<model>/` for the optional local notes model (Qwen3 4B on Macs with
16 GB or more, Llama 3.2 3B below that). Once a meeting is transcribed its recordings are converted to `mic.m4a` and `system.m4a`
(AAC, 48 kbps); a CAF is deleted only after its m4a is verified.

## Transcription

After a recording ends, `MeetingProcessor` transcribes each track with WhisperKit in 5-minute windows,
drops hallucinated segments, labels the mic `You` and system audio `Others`, removes mic echoes of system
audio and stores the segments in `voice.sqlite`. Progress is saved per window, so a meeting interrupted by
a quit or crash resumes on the next launch without duplicate segments. Splitting `Others` into
`Speaker 1`, `Speaker 2`… is experimental and off by default (`experimentalDiarization`).

## Notes

Once the transcript is stored the meeting moves to `summarizing`. `Summarizer` asks the LLM for structured
notes (title, summary, decisions, action items): one call when the transcript fits the model's budget,
otherwise one call per chunk and a final merge. `NotesEnhancer` expands the notes you typed during the
meeting and keeps every line you wrote word for word. The notes, the action items and the provider that
wrote them are stored in `voice.sqlite`. With no LLM available the meeting is `ready` with its transcript
only, and notes can be generated later; regenerating replaces the notes and action items.

`LLMRouter` picks the LLM. The local MLX model is the default. A cloud provider (Anthropic or OpenAI) is
used only when "Use cloud AI" is on **and** your API key for it is in the Keychain; the provider is stored
with the notes and shown as "Processed on this Mac" or "Sent to Anthropic (your key)". Cloud AI is off by
default; turn it on and save your key in Settings → AI Providers, where you can also allow it separately
for meeting notes and dictation rewrites.

## Settings

Settings (⌘,) has nine tabs: General (launch at login, sounds), Recording (input device, call prompts per
app, consent reminder), Dictation (hotkeys, hold or toggle, default rewrite mode), Models (download,
delete, choose; keep-warm time), Language (spoken language, custom vocabulary and replacements), Storage
(move the data folder, audio retention, delete all data), AI Providers, Privacy ("What leaves my Mac",
see [docs/PRIVACY.md](docs/PRIVACY.md)) and License (plan, license key, Buy Pro).

## History and search

The main window lists every meeting under Today, Yesterday, Previous 7 days and Earlier and updates live
while a meeting is processed. The detail pane shows the notes (lines added by AI are grey), the summary,
decisions, checkable action items and the transcript. Titles, notes and transcripts are indexed with
SQLite FTS5 (`SearchService`); a search matches word prefixes and ignores case and accents.
Clicking a transcript timestamp plays both tracks from that moment. Clicking a speaker name renames
that speaker for the whole meeting, exports included. Deleting a meeting removes its rows and then its
recording folder.

`MarkdownExporter` writes a meeting as Markdown: YAML front matter (title, date, duration, source app),
then Notes, Summary, Decisions, Action items (`- [ ]`) and, optionally, the transcript. Empty sections
are left out.

## Voice keyboard

Hold Right ⌥ alone (or ⌃⌥Space), speak, release. `DictationRecorder` captures the microphone into
memory at 16 kHz, the Whisper model already loaded for meetings transcribes it, `TextCleaner` removes
fillers and repeated words, applies "scratch that", "new line" and "new paragraph" and fixes capitals and
punctuation, and `TextInserter` pastes the result into the frontmost app and then restores the clipboard.
The dictation mode in the menu bar is Raw, Clean (default), Email or Bullets; the last two use the notes
LLM and fall back to Clean after 8 s. A small HUD shows the level while listening and never takes focus.
Password fields are refused. Without Accessibility the text is left on the clipboard for ⌘V. Escape
cancels. The last 200 dictations are kept in `voice.sqlite` for "Paste Last Dictation".

## Status

Progress is tracked by the checkboxes in [PLAN.md](PLAN.md). Checks that need a human (permission dialogs,
real calls, hardware) are listed in [docs/MANUAL_QA.md](docs/MANUAL_QA.md).

| Milestone | State |
|---|---|
| M0 Project setup | done (M0.5 manual check pending) |
| M1 Permissions and onboarding | done (manual checks pending) |
| M2 Mic and system audio capture | done (manual checks pending) |
| M3 On-device transcription | done (M3.2 and M3.10 manual checks pending) |
| M4 Live meeting mode | done (manual checks pending) |
| M5 Notes | done (M5.2 and M5.3 manual checks pending) |
| M6 History, search, export | done (manual checks pending) |
| M7 Voice keyboard | done (manual checks pending; latency not yet measured, see docs/PERFORMANCE.md) |
| M8 Settings | done (manual checks pending; M8.8 needs your own API key to check) |
| M9 Performance and battery | done (measured on a cloud VM only; real-Mac numbers pending in `docs/PERFORMANCE.md`) |
| M10 Packaging | code done; signing, notarization, release CI and clean-machine QA are BLOCKED on a Developer ID and secrets (see `docs/RELEASE.md`) |
| M11 Landing page and licensing | licensing and gates done (manual checks need a Dodo Payments test key); `site/` written but not deployed |

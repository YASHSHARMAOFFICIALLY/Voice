# Performance

Measured numbers go here. Sections marked _pending_ need a real Mac with a microphone.

## Dictation latency (M7.10)

Target: for a 10 s utterance, p50 of key-up → inserted under 1.5 s on an M1 with the turbo model,
once the model is warm.

How to measure:

1. Run a Debug build with the turbo model selected. Dictate once to warm the model.
2. Dictate a 10 s utterance into TextEdit ten times.
3. Menu bar → Debug → "Show dictation latency stats" shows the count, p50 and p90 over the stored
   dictations. The per-stage timings (transcribed, cleaned, inserted, each in ms after key-up) are in
   Console.app under the `dictation` category.

The latency stored per dictation ends when ⌘V is posted; the clipboard restore 200 ms later is not
counted. Dictations that could not be pasted (no Accessibility) have no latency.

| Mac | Model | Utterance | Runs | p50 | p90 |
| --- | --- | --- | --- | --- | --- |
| _pending_ | | | | | |

## Two-hour synthetic meeting (M9.4)

`scripts/make-long-fixture.swift <dir> [hours]` writes `mic.caf` and `system.caf` by looping the
`meeting_a` and `meeting_b` fixtures every 20 s with silence between them. `LongMeetingIntegrationTests`
runs `MeetingProcessor` on them with a real model, samples `phys_footprint` every 0.5 s and asserts
that transcript segments overlap more than 90% of the spoken clips on each track.

```sh
./scripts/test.sh --integration --filter LongMeetingIntegrationTests                        # small
VOICE_LONG_MODEL=turbo ./scripts/test.sh --integration --filter LongMeetingIntegrationTests
VOICE_LONG_HOURS=0.05 ./scripts/test.sh --integration --filter LongMeetingIntegrationTests  # quick check
```

Measured on a cloud macOS VM (Apple M4 Pro, virtual, 16 GB), 2 h of audio per track, debug build:

| Model | Wall time | Speed | Peak `phys_footprint` | Segments | Mic coverage | System coverage |
| --- | --- | --- | --- | --- | --- | --- |
| small | 510 s | 14.1x real time | 394 MB | 2229 | 100% | 100% |
| turbo | 1754 s | 4.1x real time | 609 MB | 3136 | 100% | 100% |

Turbo's peak is under the 1.5 GB target. Caveats: a virtual Mac may not use the Neural Engine, so
the speed on real hardware will differ, and `phys_footprint` may not count all memory Core ML holds
outside the process. The run on the user's 8 GB Mac is still pending.

| Mac | Model | Wall time | Peak memory |
| --- | --- | --- | --- |
| _pending (8 GB Apple Silicon)_ | | | |

## Capture overhead (M9.5)

What keeps recording cheap:

- `AudioFileWriter` holds at most 200 buffers (about 20 s) waiting for the disk. Past that, new
  buffers are dropped and counted; the count is logged in the `audio` category ("backlog full",
  and again when the file closes). A healthy recording logs nothing.
- The ScreenCaptureKit stream asks for 2×2 px video at 1 frame per second; the frames are ignored.
- Level meters publish one value per 50 ms (20 Hz), whatever the buffer size.

Target: during a 30-minute recording with live transcription deferred, CPU averages under 5% and
memory stays flat within ±20 MB in Activity Monitor.

| Mac | Average CPU | Memory at start | Memory at end | Dropped buffers |
| --- | --- | --- | --- | --- |
| _pending_ | | | | |

## Launch (M9.7)

The database is opened and migrated on a background thread (`AppServices.whenReady`); the menu bar
icon does not wait for it. Crash recovery, the call detector, hotkeys, the model host and the storage
job start once it is ready. Console, category `app`, logs "Services ready in N ms".

Target: icon visible within 1 s of launch with 500 meetings in the database
(Debug → "Seed 500 fake meetings").

| Mac | Meetings | Icon visible | "Services ready" |
| --- | --- | --- | --- |
| _pending_ | 500 | | |

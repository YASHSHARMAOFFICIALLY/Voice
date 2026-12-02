# Performance

Measured numbers go here. Nothing below has been measured yet: the figures need a real Mac with a
microphone and a downloaded model.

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

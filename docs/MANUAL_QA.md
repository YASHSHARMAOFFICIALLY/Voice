# Manual QA

Checks that need a human: permission dialogs, real calls, hardware. Each entry is listed under the PLAN.md
task that produced it. When you run one, fill in the result line with pass/fail, the date, the Mac model and
the macOS version.

Build and launch first: `./scripts/bootstrap.sh && ./scripts/build.sh && open build/Build/Products/Debug/Voice.app`.

## M0.5 Menu bar skeleton

1. Launch the app. Expect a waveform icon in the menu bar and no Dock icon.
2. Click the icon and choose "Open Voice". Expect a window titled "Voice" and a Dock icon.
3. Close the window. Expect the Dock icon to disappear while the menu bar icon stays.
4. Choose "Settings…" and then "Quit". Expect the settings window, then the app to exit.

Result: _pending_

## M1.1 PermissionsService

1. Run `log stream --predicate 'subsystem == "com.example.voice"'` in Terminal, then launch a Debug build.
2. Expect three lines: `permission microphone: …`, `permission screenRecording: …`, `permission accessibility: …`.
3. Compare each with System Settings → Privacy & Security (Microphone, Screen & System Audio Recording,
   Accessibility). `granted` must match an enabled toggle; `denied` or `notDetermined` must match a missing
   or disabled entry.

Result: _pending_

## M1.2 Usage strings

1. Run `tccutil reset Microphone com.example.voice`, launch the app and trigger the microphone request
   (onboarding → Microphone → Grant).
2. Expect the system dialog to show: "Voice records your microphone to transcribe meetings and dictation.
   The audio is processed on this Mac and stays on this Mac."

Result: _pending_

## M1.4 Onboarding window UI

1. Quit Voice. Run `tccutil reset All com.example.voice` and
   `defaults delete com.example.voice` (ignore "not found").
2. Launch. Expect the "Welcome to Voice" window. Click Continue.
3. Microphone: click Grant, allow the dialog. Expect a green check within 1 s and Continue to enable.
4. Screen & System Audio Recording: click Grant, enable Voice in System Settings, click Quit & Reopen.
   Expect the app to relaunch and onboarding to resume at Accessibility (not at Welcome).
5. Accessibility: click Grant, enable Voice in System Settings. Expect a green check within 1 s.
6. Continue. Expect the "You're set" screen; Close dismisses the window.
7. Repeat from step 1 but click Skip on the screen-recording and accessibility steps. Expect to reach
   "You're set".

Result: _pending_

## M1.5 First run and re-entry

1. After completing onboarding once, quit and relaunch. Expect no onboarding window.
2. Choose "Permissions…" from the menu. Expect onboarding to reopen at Welcome.
3. Turn the microphone off for Voice in System Settings → Privacy & Security → Microphone. Open the
   menu. Expect the menu bar icon to change to a warning triangle within 5 s and a "Fix permissions"
   item at the top of the menu, which opens onboarding.

Result: _pending_

## M2.3 MicCapture

Covered by the M2.7 check below: the 10 s debug recording's `mic.caf` must be playable and contain
your voice.

Result: _pending_

## M2.4 SystemAudioCapture

Covered by the M2.7 check below: with Screen Recording granted and a YouTube video playing, the 10 s
debug recording's `system.caf` must contain the video's audio.

Result: _pending_

## M2.7 Debug "Record 10 s test"

Needs a Debug build with Microphone and Screen Recording granted.

1. Play a YouTube video through the speakers or headphones.
2. Choose Debug → "Record 10 s test" from the menu bar and speak for the 10 seconds.
3. Finder reveals `~/Library/Application Support/Voice/Recordings/<uuid>/`. Expect `mic.caf` and
   `system.caf`.
4. Open both in QuickTime. Expect `mic.caf` to contain your voice, `system.caf` to contain the video
   audio, and each to last 10 s ± 0.3 s (`afinfo <file>` shows the exact duration).
5. Revoke Screen Recording and repeat. Expect only `mic.caf`.

Result: _pending_

## M3.2 Model step in onboarding

Needs a fresh install (delete `~/Library/Application Support/Voice/Models` and run
`defaults delete com.example.voice`) and an internet connection.

1. Launch Voice and go through onboarding to the "Speech model" step. Expect the model name and its
   size to be shown before anything downloads, and Continue to be disabled.
2. Click Download. Expect a progress bar that moves and a Cancel button.
3. Click Cancel. Expect "Download cancelled" and a "Resume download" button.
4. Click Resume download. Expect it to finish, show "Model downloaded" and enable Continue.
5. Click Continue. Expect the "You're set" screen.
6. Expect `~/Library/Application Support/Voice/Models/whisper/models/argmaxinc/whisperkit-coreml/`
   to contain the model folder.

Result: _pending_

## M3.10 Experimental remote-speaker diarization

Automated so far: `./scripts/test.sh --integration` runs FluidAudio on `meeting_a.wav` followed by
`meeting_b.wav` and finds 2 speakers. In that run the change of speaker was placed at 20.0 s; the real
boundary is at 12.2 s. Speaker labels near a change of speaker can therefore be wrong, which is why the
feature is off by default.

Still to check by hand, on a real call with two or more remote speakers:

1. Turn the setting on: `defaults write <bundle id> experimentalDiarization -bool YES` (a Settings toggle
   comes in M8).
2. Record a meeting and wait for it to become ready. The first run downloads the diarization models to
   `~/Library/Application Support/Voice/Models/diarization`.
3. Expected: remote speech is labeled `Speaker 1`, `Speaker 2`… instead of `Others`, your own speech stays
   `You`, and most segments carry the right speaker.
4. Turn the setting off and record again. Expected: remote speech is labeled `Others`.

Result: _pending_

## M4.1 MeetingController and menu bar controls

Needs microphone permission and a downloaded speech model (finish onboarding first).

1. Click the menu bar icon and choose "Start Recording". Expected: the icon turns into a red record
   symbol and the menu shows "Recording 0:05" (counting up) and "Stop Recording".
2. Talk for 30 s, then choose "Stop Recording". Expected: the icon returns to the waveform and the menu
   shows "Transcribing…" until the transcript is stored.
3. Check the database:
   ```sh
   sqlite3 ~/Library/Application\ Support/Voice/voice.sqlite \
     "select title, status from meetings order by createdAt desc limit 1;
      select speaker, startMs, text from segments
      where meetingId = (select id from meetings order by createdAt desc limit 1);"
   ```
   Expected: the title is "Meeting <date time>", the status is `ready`, and the segments hold what you said.
4. Without a downloaded model: stop a recording. Expected: the menu shows "Download the speech model to
   transcribe this meeting.", the row stays `transcribing`, and it becomes `ready` on the next launch
   after the model is downloaded.

Result: _pending_

## M4.2 Live notes panel

1. Start a recording, then choose "Show Live Notes" in the menu. Expected: a small floating window appears
   near the top right, stays above other windows and does not cover the screen.
2. Speak. Expected: the "Mic" meter moves. Play audio in another app. Expected: the "System" meter moves.
   Without screen-recording permission the panel says "System audio is not being recorded".
3. Change the title and type a few lines of notes. Wait 2 s, then force-quit: `killall -9 Voice`.
4. Check the row:
   ```sh
   sqlite3 ~/Library/Application\ Support/Voice/voice.sqlite \
     "select title, userNotes from meetings order by createdAt desc limit 1;"
   ```
   Expected: the title and notes you typed.
5. "Hide Live Notes" and the window's close button both hide the panel; the recording continues.

Result: _pending_

## M4.3 MicUsageMonitor

1. Run the app from Xcode or watch its log:
   `log stream --predicate 'subsystem == "com.example.voice" && category == "app"'`.
2. Join a Zoom test call at https://zoom.us/test. Expected: within 3 s the log shows
   `Mic in use by: us.zoom.xos`.
3. Leave the call. Expected: within 3 s the log shows `Mic in use by: nobody`.
4. Start a Voice recording with no call open. Expected: no line naming `com.example.voice`.

Result: _pending_

## M4.5 Call-detected prompt and auto-stop

Allow notifications for Voice when asked on first launch.

1. With Voice idle, join a Zoom test call at https://zoom.us/test. Expected: after about 5 s a
   notification "Zoom detected — Record this call?" with a "Record" action appears, and the menu shows
   "Zoom detected" with "Record This Call". Nothing is recorded yet (the icon is still the waveform).
2. Do nothing for 30 s. Expected: still not recording.
3. Click "Record" on the notification (or "Record This Call" in the menu). Expected: recording starts and
   the menu shows "Recording 0:03 · Zoom".
4. Leave the call. Expected: within 20 s the recording stops and a "Recording saved" notification appears.
5. Join again, ignore the prompt and leave. Expected: the menu prompt disappears about 15 s after leaving.
6. Turn the behaviors off and repeat steps 1 and 4 (a Settings toggle comes in M8.9):
   `defaults write com.example.voice promptOnCallDetected -bool NO` and
   `defaults write com.example.voice autoStopWhenCallEnds -bool NO`. Expected: no prompt, no auto-stop.

Result: _pending_

## M4.6 Live transcription

Needs the speech model downloaded and an Apple Silicon Mac (the target is an M1).

1. Start a recording and keep audio going (talk, or play a podcast) for 10 minutes.
2. While it records, watch progress: `sqlite3 ~/Library/Application\ Support/Voice/voice.sqlite "select micDoneMs, systemDoneMs from meetings order by startedAt desc limit 1"`. Both marks should grow about every 30 s and stay within about 70 s of the elapsed time.
3. Stop the recording and time how long the menu shows "Transcribing…". Expected: the meeting's `status` is `ready` within 60 s.
4. Read the transcript segments around a few chunk boundaries (every 25–35 s). Expected: no sentence is repeated or missing at a boundary.

Result: _pending_

## M4.7 Crash recovery

1. Start a recording and talk for about 30 s.
2. Kill the app without stopping: `killall -9 Voice`.
3. Relaunch Voice. Expected: the log (`log stream --predicate 'subsystem BEGINSWITH "com.example.voice"'`) shows "Recovered 1 interrupted recording(s)", and the menu shows "Transcribing…".
4. Check the row: `sqlite3 ~/Library/Application\ Support/Voice/voice.sqlite "select status, endedAt from meetings order by startedAt desc limit 1"`. Expected: `ready` once transcription ends, with `endedAt` about 30 s after the start, and the meeting has transcript segments.

Known limit: the track offsets are only known from the last live pass, so in a recovered meeting "You" and "Others" can be up to a few hundred milliseconds out of step.

Result: _pending_

## M4.8 Device-change resilience

Needs AirPods (or any Bluetooth headset) and, for step 4, a USB microphone.

1. Start a recording with the built-in microphone and play a video so the system track has audio. Talk.
2. After about 20 s, connect the AirPods so they become the input device. Keep talking for 20 s.
3. Expected in the log (`log stream --predicate 'subsystem BEGINSWITH "com.example.voice"'`): "Input device changed; microphone capture restarted at … Hz" and "Bridged a … ms gap", with the gap under 1000 ms. Both level meters keep moving.
4. Optional: repeat with a USB mic, unplugging it mid-recording.
5. Stop. Expected: `mic.caf` plays your voice before and after the switch, the transcript has "You" segments after the switch, and the two tracks stay in step.

Result: _pending_

## M5.2 MLX local client

Needs a Debug build and the notes model on disk under
`~/Library/Application Support/Voice/Models/llm/mlx-community/` (downloaded by the onboarding step
from M5.3). The test uses the selected notes model: Qwen3 4B on Macs with 16 GB or more, Llama 3.2 3B
below that.

1. Turn Wi-Fi off.
2. Menu bar → Debug → "LLM smoke test".
3. Expected: after a few seconds an alert shows a sensible one-line greeting of about five words. Without the model the alert says the notes model is not downloaded.

Result: _pending_

## M5.3 LLM model management

1. Reset onboarding (`defaults delete` the app's domain) and launch a Debug build.
2. Go through the steps to "Download notes model (~… GB)", after the speech model step.
3. Click Skip. Expected: onboarding finishes and nothing is downloaded.
4. Reopen onboarding from Permissions…, reach the step again and click Download. Expected: the
   progress bar advances, Cancel then Resume continues without starting over, and it ends on
   "Model downloaded".
5. Expected on disk: `Models/llm/mlx-community/<model>/` holds `config.json`, `tokenizer.json`,
   `*.safetensors` and `.voice-download-complete`.

Result: _pending_

## M6.1 History list

1. Open Voice from the menu bar with a few meetings recorded on different days.
2. Expected: the sidebar groups them under Today, Yesterday, Previous 7 days and Earlier, newest first.
3. Start a recording, then stop it. Expected: the meeting appears at once with "Recording", changes to
   "Processing" and then loses its badge when ready, without reopening the window.
4. For a meeting marked "Failed", click Retry. Expected: it goes back to "Processing".

Result: _pending_

## M6.2 Meeting detail

1. Select a 30-minute meeting with notes. Expected: the header shows the title, date, duration and source
   app; editing the title and pressing Return renames it in the sidebar.
2. Notes tab: your own lines are in the normal text colour, lines added by AI are grey, followed by
   Summary, Decisions and Action items. Scrolling has no visible lag.
3. Transcript tab: rows show a timestamp and a coloured speaker name. Scrolling has no visible lag.
4. Tick an action item, quit Voice and reopen it. Expected: the item is still ticked.
5. For a meeting without notes, "Generate notes" writes them; "Regenerate notes" replaces them.

Result: _pending_

## M6.4 Search UI

1. In a DEBUG build choose Debug → "Seed 100 fake meetings", then open the main window.
2. Type `budg` in the sidebar search field. Expected: results appear as you type, with no perceptible
   delay (under 200 ms), each with a snippet in which the hit is bold.
3. Click a result. Expected: the meeting opens on the Transcript tab, scrolled to the first hit, which
   is highlighted.
4. Search for a word said in a real past meeting. Expected: that meeting is found.
5. Clear the field. Expected: the grouped list returns.

Result: _pending_

## M6.5 Playback from the transcript

1. Open a recorded meeting of at least 10 minutes on the Transcript tab.
2. Click the timestamp of a row about 10 minutes in. Expected: both tracks play and you hear the words
   of that row within ±1 s.
3. Press the pause button (or Space). Expected: playback stops and the position stays; play resumes there.
4. Expected: the position counter advances while playing, and stops at the end of the recording.

Result: _pending_

## M6.7 Export actions

1. Open a meeting with notes. Click "Copy notes" and paste into Notion or Obsidian. Expected: headings,
   bullets and action-item checkboxes render correctly, and there is no transcript.
2. Click "Copy transcript" and paste into a text editor. Expected: one `[mm:ss] Speaker: text` line per row.
3. Click "Export .md…", save the file and open it. Expected: the same notes plus a `## Transcript` section.
4. Click "Show audio in Finder". Expected: Finder opens with the meeting's audio files selected.

Result: _pending_

## M6.8 Rename speakers and delete meetings

1. On the Transcript tab click a speaker name ("Others" or "Speaker 1"), type a real name and confirm.
   Expected: every row of that speaker shows the new name, and "Copy transcript" and "Export .md…" use it.
2. Rename it to an empty name. Expected: the original label returns.
3. Right-click a meeting in the sidebar and choose "Delete…". Expected: a confirmation appears; Cancel
   keeps the meeting.
4. Confirm the delete. Expected: the meeting leaves the list, a search no longer finds it, and its folder
   under `~/Library/Application Support/Voice/Recordings/` is gone.

Result: _pending_

## M7.2 Combo hotkey

1. Run a Debug build and open Console.app filtered on the subsystem's `dictation` category.
2. Hold ⌃⌥Space for a second, then release. Expected: "Dictation recording started" on key down and
   "Dictation recording stopped" on release.
3. Tap ⌃⌥Space very briefly (under 300 ms). Expected: "Dictation recording discarded".

Result: _pending_

## M7.3 Modifier-only hotkey (Right ⌥ hold)

Needs Accessibility granted to Voice.

1. Open TextEdit and Console.app (filter: category `dictation`).
2. Hold Right ⌥ alone for a second and release. Expected: "Dictation recording started", then "stopped".
3. Tap Right ⌥ quickly (under 150 ms). Expected: nothing is logged.
4. Type Right ⌥+e then e in TextEdit. Expected: `é` is typed and no dictation starts.
5. Hold Left ⌥. Expected: nothing is logged.

Result: _pending_

## M7.4 DictationRecorder

Checked together with M7.9, once dictation inserts text.

1. Press the dictation key and start speaking immediately. Expected: the first word is not clipped.
2. Start a meeting recording, then dictate into TextEdit. Expected: dictation works, the meeting keeps
   recording, and its transcript later contains what was said during the dictation.
3. Expected: the orange microphone indicator is off while Voice is idle (no meeting, no dictation).

Result: _pending_

## M7.5 Dictation HUD

1. Click into a text field in another app and hold the dictation key. Expected: a small panel appears at
   the bottom centre of the screen with a moving waveform, "Listening" and the current mode.
2. Expected: the text cursor in the other app keeps blinking and that app stays frontmost throughout.
3. Release the key. Expected: "Transcribing", then the panel fades out about 150 ms after the insert.
4. With two displays, move the mouse to the other display and dictate. Expected: the HUD appears there.
5. Run `defaults write <bundle id> dictationSounds -bool YES`. Expected: a short sound on start and stop.

Result: _pending_

## M7.7 TextInserter

Checked together with M7.9. Copy an image or rich text first so the clipboard restore is visible.

1. Dictate a sentence into each of: TextEdit, Slack, Chrome (Gmail compose), VS Code, Terminal.
   Expected: the text appears at the cursor in every one.
2. Press ⌘V afterwards. Expected: the content copied before dictating is pasted, not the dictation.
3. Click into a password field (for example Safari's login form) and dictate. Expected: nothing is typed
   and the HUD shows "Secure field".
4. Remove Voice from Accessibility, relaunch and dictate. Expected: the HUD shows "Copied — press ⌘V" and
   ⌘V pastes the dictation.
5. With a clipboard manager installed (for example Maccy): the dictated text does not appear in its history.

Result: _pending_

## M7.8 Rewrite modes

Needs the notes model downloaded (M5.3). Checked together with M7.9.

1. Menu bar → Dictation Mode → Email. Dictate "hi asha the report is ready I will send it tomorrow".
   Expected: a short email body is inserted, with nothing that was not said.
2. Pick Bullets and dictate three things to buy. Expected: three "- " lines.
3. Pick Raw. Expected: Whisper's text is inserted unchanged (fillers included).
4. Quit and relaunch. Expected: the menu still shows the mode picked last.
5. Delete the notes model, pick Email and dictate. Expected: the cleaned text is inserted and the HUD
   shows "Rewrite skipped".

Result: _pending_

## M7.9 End-to-end dictation and history

Needs a downloaded speech model, microphone permission and Accessibility.

1. Open TextEdit, hold Right ⌥ and say "um so this is a test new line second line", then release.
   Expected: "So this is a test." and "Second line." on two lines.
2. Menu bar → Paste Last Dictation with the cursor in TextEdit. Expected: the same text again.
3. Hold the key and press Escape. Expected: the HUD disappears and nothing is inserted.
4. Press Escape while the HUD shows "Transcribing". Expected: nothing is inserted.
5. `sqlite3 ~/Library/Application\ Support/Voice/voice.sqlite "select count(*) from dictations"`.
   Expected: one row per dictation, never more than 200.
6. Also run the checks listed under M7.4, M7.5, M7.7 and M7.8.

Result: _pending_

## M7.10 Dictation latency

Follow "Dictation latency" in `docs/PERFORMANCE.md` and fill in its table.
Expected: p50 under 1.5 s for a 10 s utterance on an M1 with the turbo model, warm.

Result: _pending_

## M8.1 Settings scene

1. Menu bar → Settings… (or ⌘, while the menu is open). Expected: the Settings window opens in front of
   other apps' windows.
2. Click each tab: General, Recording, Dictation, Models, Language, Storage, AI Providers, Privacy,
   License. Expected: every tab opens.

Result: _pending_

## M8.2 General settings

Use a build in /Applications; login items of apps run from a build folder are unreliable.

1. Settings → General → turn on "Launch Voice at login". Expected: Voice appears in System Settings →
   General → Login Items. Turn it off. Expected: it disappears.
2. Turn on the sound setting and dictate. Expected: a short sound on start and stop.
3. Turn off "Show live notes panel when recording" and start a recording. Expected: no panel appears;
   with it on, the panel appears when the recording starts.

Result: _pending_

## M8.3 Hotkeys and dictation settings

1. Settings → Dictation → record a new dictation shortcut (for example ⌃⌥D). Expected: without
   relaunching, the new shortcut starts dictation and ⌃⌥Space no longer does.
2. Choose "Shortcut only". Expected: holding Right ⌥ no longer starts dictation; choosing "Hold Right ⌥
   alone" brings it back at once.
3. Choose "Press to start, press to stop". Expected: one press starts, the next press stops and inserts.
4. Press ⌃⌥R. Expected: a meeting recording starts; pressing it again stops it.
5. Change the default rewrite mode. Expected: the menu bar's Dictation Mode shows the same choice.

Result: _pending_

## M8.4 Models settings

1. Settings → Models. Expected: both Whisper models and both notes models are listed with size and
   state, and "Models on disk" shows a total.
2. Download the model that is not in use, then click Use on it and dictate. Expected: the next dictation
   uses it (Console: the model name in the `transcription` category).
3. Click Delete on the model in use. Expected: a message says to choose another model first, and the
   model stays.
4. Delete a model that is not in use. Expected: it returns to "not downloaded" and the total drops.
5. Set "Keep dictation model warm" to 1 min, dictate, wait over a minute. Expected: Console shows
   "Speech model unloaded: idle"; the next dictation still works (slower once).

Result: _pending_

## M8.5 Language and custom vocabulary

1. Dictate a sentence containing "Kubernetes" (or a name Whisper gets wrong). Note the result.
2. Settings → Language → add the term to Custom vocabulary and dictate the same sentence.
   Expected: the term is now spelled correctly.
3. Add the replacement "cube control" → "kubectl" and dictate "run cube control". Expected: "Run kubectl."
4. Set Language to Hindi and dictate in Hindi. Expected: Devanagari text. Set it back to Auto-detect.

Result: _pending_

## M8.6 Storage settings

1. Settings → Storage. Expected: the data folder path and its disk usage are shown; Reveal in Finder
   opens it.
2. Click Change… while recording. Expected: a message asks you to stop first.
3. While idle, Change… to an empty folder on another volume. Expected: progress, Voice restarts,
   history and playback still work, and the old folder is gone.
4. Change… to a folder that already has files. Expected: "Choose an empty folder"; nothing moves.
5. Set Delete audio to "After 7 days" with a meeting older than that. Expected: its audio is gone, the
   transcript and notes remain, playback is unavailable.
6. Delete All Data… → Continue → Delete Everything. Expected: two confirmations, then Voice restarts
   with empty history and onboarding's model download needed again.

Result: _pending_

## M8.8 AI Providers settings

Needs your own Anthropic or OpenAI API key.

1. Settings → AI Providers. Expected: "Use cloud AI" is off and nothing else is shown.
2. Turn it on. Expected: a warning that transcript text is sent to the provider; Cancel leaves it off.
3. Turn it on, paste a valid key, Save. Expected: the field is replaced by "•••• saved".
4. Test Connection. Expected: "Connected."
5. Remove the key, save a wrong one, Test Connection. Expected: "Invalid key".
6. `defaults read com.example.voice | grep -i sk-` Expected: no output (the key is only in the Keychain,
   service `com.example.voice.secrets`).
7. With a valid key, record a short meeting. Expected: the notes show "Sent to Anthropic (your key)".
   Turn off "Meeting notes" under "Use cloud AI for" and regenerate: "Processed on this Mac".

Result: _pending_

## M8.9 Recording settings

1. Settings → Recording. Expected: the input device list shows every connected microphone.
2. Plug in an external mic, choose it, record 10 s while tapping only that mic. Expected: the mic
   track contains the taps. Repeat with dictation.
3. Unplug it and record again. Expected: the picker shows "Not connected" and the system default is used.
4. Turn off Zoom under "Offer to record calls in" and start a Zoom call. Expected: no prompt. Start a
   FaceTime call. Expected: the prompt appears.
5. Turn off "Offer to record when a call starts". Expected: no prompts at all, and the app list hides.
6. Start a recording. Expected: a "Recording started" consent reminder. Turn the setting off and
   start again: no reminder.

Result: _pending_

## M8.10 Privacy settings

1. Dictate twice, then Settings → Privacy → turn off "Keep dictation history".
   Expected: `sqlite3 ~/Library/Application\ Support/Voice/voice.sqlite 'select count(*) from dictations'`
   prints 0, and "Paste Last Dictation" does nothing.
2. Dictate again. Expected: the text is inserted, and the count is still 0.
3. Look at "What leaves my Mac" with cloud AI off. Expected: only model downloads, update checks and
   license checks.
4. Turn on cloud AI in AI Providers and return. Expected: transcript and dictation rows naming the
   provider appear, and "What stays" shrinks. Untick "Dictation rewrites": that row goes away.
5. "Send crash reports" is off by default (it does nothing until M10.6).

Result: _pending_

## M9.3 Power policy

1. On battery, turn off Settings → Recording → "Transcribe live on battery" and record for 2 minutes.
   Expected: no live transcript lines; Console shows "Live transcription deferred to save power";
   the full transcript appears after stopping.
2. Plug in and record again. Expected: live lines appear about every 30 s.
3. Turn on Low Power Mode (System Settings → Battery) and record. Expected: deferred, as in step 1.

Result: _pending_

## M9.4 Two-hour synthetic meeting on a real Mac

Run both commands in `docs/PERFORMANCE.md` → "Two-hour synthetic meeting" on the target Mac.
Expected: both pass, turbo's peak is under 1.5 GB. Add the numbers to the table there.

Result: _pending_ (passed on the cloud VM: small 394 MB, turbo 609 MB)

## M9.5 Capture overhead

1. Settings → Recording: turn off "Transcribe live on battery" and unplug (or turn on Low Power Mode),
   so live transcription is deferred.
2. Record for 30 minutes with Activity Monitor open on the Voice process.
   Expected: CPU averages under 5%; Memory stays within ±20 MB of its value one minute in.
3. Console.app, category `audio`: expected no "backlog full" or "dropped buffers" lines.
4. Write the numbers in `docs/PERFORMANCE.md` → "Capture overhead".

Result: _pending_

## M9.6 Disk and retention job

1. Record (or keep) a 2 h meeting, let it reach Ready, quit and relaunch. Console, category `storage`:
   expected "Storage job: archived …, expired …, freed …". The meeting's folder in
   Settings → Storage → Reveal in Finder holds `.m4a` files totalling 60 MB or less.
2. Settings → Storage: set retention to 7 days. With a meeting older than that, relaunch.
   Expected: its audio files are gone, its transcript and notes still open, playback is unavailable.
3. Leave the app running for more than 24 h. Expected: a second "Storage job" line.

Result: _pending_

## M9.7 Launch performance

1. Debug build: menu bar → Debug → "Seed 500 fake meetings". Quit.
2. Launch from Finder with a stopwatch (or screen recording).
   Expected: the menu bar icon appears within 1 s. Console, category `app`: "Services ready in N ms".
3. Right after launch, press the meeting hotkey and the dictation hotkey. Expected: both work.
4. Write the numbers in `docs/PERFORMANCE.md` → "Launch".

Result: _pending_

## M10.1 Versioning

1. `scripts/bump-version.sh 0.1.1 && scripts/bootstrap.sh && scripts/build.sh`, then run the app.
2. Menu bar → "About Voice". Expected: "Version 0.1.1 (N)" where N is `git rev-list --count HEAD`.

Result: _pending_ (script output and the built Info.plist were checked; the panel was not looked at)

## M10.4 Sparkle

Needs a build with a public key (`VOICE_SPARKLE_PUBLIC_KEY`, see `docs/RELEASE.md` → "Update keys").

1. Without a key (plain Debug build): "Check for Updates…" is greyed out and Settings → General says
   the build cannot update itself.
2. Build version 0.1.0 with a key and `VOICE_FEED_URL = http:/$()/localhost:8000/appcast.xml`
   (add `NSAppTransportSecurity` → `NSAllowsLocalNetworking` for this test only). Build 0.2.0, run
   `generate_appcast` on a folder holding its zip, and serve the folder: `python3 -m http.server`.
3. Run 0.1.0 → "Check for Updates…". Expected: Sparkle's window offers 0.2.0.
4. Settings → General: turn "Automatically check for updates" off and on. Expected: it sticks after
   relaunch (`defaults read <bundle id> SUEnableAutomaticChecks`).

Result: _pending_

## M10.5 Appcast and update

1. Generate the keys (`docs/RELEASE.md` → "Update keys") and put the public key in
   `Config/Release.xcconfig`.
2. Release 0.1.0 and install its DMG. Release 0.2.0 (add `## 0.2.0` to `docs/CHANGELOG.md`).
   Expected: `site/appcast.xml` has two items, each with `sparkle:edSignature`.
3. Publish the feed and the 0.2.0 DMG, then in the installed 0.1.0: "Check for Updates…".
   Expected: the 0.2.0 notes from the changelog are shown; Install and Relaunch ends in 0.2.0.

Result: _pending_ (a dry run with a throwaway key produced a signed entry for 0.1.0)

## M10.6 Opt-in crash reporting

Needs a Sentry project; put its DSN in `Config/Debug.xcconfig` as `VOICE_SENTRY_DSN` for the test.

1. Privacy → "Send crash reports" off. Debug → "Crash now", relaunch. Expected: no event in Sentry
   (or no request to `*.sentry.io` in a proxy such as Proxyman).
2. Turn it on, "Crash now", relaunch (Sentry sends the crash on the next launch). Expected: one
   event with a stack trace, the app and macOS versions; no user, IP address, host name, extras or
   breadcrumbs.
3. Turn it off again. Expected: Console shows "Crash reporting stopped".

Result: _pending_

## M10.8 Clean-machine install

On a new macOS user account (or a second Mac) that has never run Voice:

1. Download `Voice-<version>.dmg` from the GitHub Release with Safari, open it, drag Voice to
   Applications, open it. Expected: only the "downloaded from the Internet" dialog; no "cannot be
   opened" or "unidentified developer" warning.
2. Go through onboarding: microphone, screen recording (relaunch), accessibility, model download.
   Record a 1-minute meeting and dictate one sentence.
3. Install the previous release instead, then "Check for Updates…". Expected: it updates to the
   current release and relaunches.

Result: _pending_ (blocked: no notarized DMG yet)

## M11.3 License UI and paywall

Needs a Dodo Payments test-mode product and key (M11.6). Put the test business and product IDs in
`Config/Debug.xcconfig` (`VOICE_DODO_BUSINESS_ID`, `VOICE_DODO_PRODUCT_IDS`, `VOICE_CHECKOUT_URL`).

1. Settings → License shows "Free plan". Paste the test key → Activate. Expected: the status line
   changes to "Pro · key ••••XXXX · last checked <today>" at once; the key appears in the Dodo
   dashboard with one activation named "<Mac model> <8 characters>".
2. A wrong key shows "That license key was not found". A key of another product shows "That key is
   for a different product" and leaves no activation behind in the dashboard.
3. "Deactivate on this Mac". Expected: back to "Free plan"; the activation is gone in the dashboard.
4. Debug → "Show paywall". Expected: a window with Buy (opens the checkout URL), Enter key (shows a
   key field; activating closes the window) and Not now.
5. Without the IDs (plain Debug build): Activate is disabled and the tab says keys cannot be
   activated.

Result: _pending_

## M11.4 Gates

On a build with the free plan (Debug → "Force Pro tier" off, no license):

1. Debug → "Seed 100 fake meetings" does not matter here: only meetings started this month count.
   Record five short meetings, then start a sixth. Expected: the paywall "You have used this
   month's 5 free meetings" appears and no recording starts. The five earlier meetings still open.
2. Start the fifth meeting, and while it records open the paywall from Debug. Expected: the
   recording keeps running until you stop it.
3. Menu → Dictation Mode → Email. Expected: the paywall appears and the mode stays Clean.
4. Settings → AI Providers → "Use cloud AI". Expected: the paywall, and the toggle stays off.
5. Settings → Language: add an 11th vocabulary term. Expected: the paywall, and no term is added.
6. Debug → "Force Pro tier" on: all four work.

Result: _pending_

## M11.5 Landing page

Needs GitHub Pages turned on (docs/RELEASE.md, "Website") and one published release.

1. Open the deployed site. Expected: the three pages load and link to each other; the browser's
   network panel shows requests to the site's own host only.
2. Click "Download for Mac". Expected: the newest release's DMG downloads.
3. `curl -I https://<domain>/appcast.xml`. Expected: 200, and the newest version is the first item.
4. Read `terms.html` and `privacy.html` and have them reviewed.

Result: _pending_

## M11.6 Dodo Payments test purchase

Follow docs/RELEASE.md, "Dodo Payments setup", in Test mode.

1. Buy each of the three products with a test card. Expected: each purchase emails a license key.
2. Activate each key in a Debug build configured with the test IDs. Expected: "Pro".
3. Activate one key on a fourth install (or with three activations already in the dashboard).
   Expected: "This key is already active on the maximum number of Macs".
4. Cancel the test subscription, then Settings → License → check again. Expected: "Free plan · the
   key … is no longer active".

Result: _pending_

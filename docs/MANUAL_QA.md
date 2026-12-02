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

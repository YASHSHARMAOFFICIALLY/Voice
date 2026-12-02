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

# Releasing Voice

## Version numbers

`project.yml` holds the two version values:

- `MARKETING_VERSION`: the version users see, for example `1.2.0`.
- `CURRENT_PROJECT_VERSION`: the build number. Sparkle compares it to decide what is newer.

Set both with:

```sh
scripts/bump-version.sh 1.2.0
scripts/bootstrap.sh          # regenerates Voice.xcodeproj
```

The build number is `git rev-list --count HEAD`, so commit your work first and bump last. The script
changes only those two lines. Menu bar → "About Voice" shows "Version 1.2.0 (N)".

## Signing

Release builds read `Config/Release-Base.xcconfig` (committed), which includes
`Config/Release.xcconfig` if it exists. That file is git-ignored and holds your team and bundle ID:

```sh
cp Config/Release.xcconfig.template Config/Release.xcconfig   # then edit it
security find-identity -v -p codesigning                      # must list "Developer ID Application: …"
scripts/bootstrap.sh
```

Without `Config/Release.xcconfig` a Release build is ad-hoc signed: it runs on the Mac that built
it, but it cannot be notarized or distributed.

Check a build:

```sh
xcodebuild -project Voice.xcodeproj -scheme Voice -configuration Release \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath build build
codesign --verify --deep --strict --verbose=2 build/Build/Products/Release/Voice.app
codesign -d -vv --entitlements - build/Build/Products/Release/Voice.app
```

Expected with a certificate: `Authority=Developer ID Application: <you> (<team>)` and
`flags=0x10000(runtime)`.

### Entitlements

The hardened runtime is on and the app is not sandboxed (it posts ⌘V to other apps and records
system audio). `App/Resources/Voice.entitlements` holds one entitlement:

| Entitlement | Why |
| --- | --- |
| `com.apple.security.device.audio-input` | The microphone, under the hardened runtime. |

Not needed, and deliberately absent: `cs.allow-jit`, `cs.allow-unsigned-executable-memory`,
`cs.disable-library-validation` (all code is linked in or signed by the same team), and
`cs.allow-dyld-environment-variables`. Screen Recording and Accessibility are TCC permissions, not
entitlements.

Changing the bundle ID changes the UserDefaults domain and the Keychain service
(`<bundleID>.secrets`), so pick it before the first release.

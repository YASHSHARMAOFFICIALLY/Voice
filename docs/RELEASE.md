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

## Building a release

One-time setup on the release Mac:

1. Signing, as above.
2. Notarization credentials. Create an app-specific password at https://account.apple.com →
   Sign-In and Security → App-Specific Passwords, then store it in the keychain:

   ```sh
   xcrun notarytool store-credentials voice-notary \
     --apple-id you@example.com --team-id ABCDE12345 --password <app-specific-password>
   ```

Each release:

```sh
scripts/bump-version.sh 1.2.0
git commit -am "chore: version 1.2.0"
scripts/release.sh
```

`scripts/release.sh` empties `dist/` and then:

1. archives the Release configuration,
2. exports it with `App/Resources/ExportOptions.plist` (method `developer-id`),
3. zips the app and submits it to the notary service, waiting for the result,
4. staples the ticket to the app,
5. builds `dist/Voice-<version>.dmg` (UDZO) holding the app and an `/Applications` link,
6. signs, notarizes and staples the DMG,
7. runs `spctl -a -t open --context context:primary-signature -v` on it.

Expected last lines: `accepted`, `source=Notarized Developer ID`, then
`Release ready: dist/Voice-1.2.0.dmg`.

`scripts/release.sh --dry-run` needs no credentials. It runs the archive and DMG steps with an ad-hoc
signature and skips notarization, stapling and the Gatekeeper check. Use it to test packaging; never
ship its output.

If notarization fails, read the log:
`xcrun notarytool log <submission-id> --keychain-profile voice-notary`.

## Updates (Sparkle)

The app uses Sparkle 2. Info.plist gets three values from the xcconfig files:

| Info.plist key | xcconfig setting | Notes |
| --- | --- | --- |
| `SUFeedURL` | `VOICE_FEED_URL` | `https://<domain>/appcast.xml`. Write `https:/$()/…` in xcconfig. |
| `SUPublicEDKey` | `VOICE_SPARKLE_PUBLIC_KEY` | Empty turns updates off (Debug builds). |
| `SUEnableSystemProfiling` | fixed `NO` | Sparkle sends no system profile. |

Menu bar → "Check for Updates…" opens Sparkle's window. Settings → General → "Automatically check
for updates" sets Sparkle's `automaticallyChecksForUpdates`.

### Update keys (once)

Sparkle signs every update with an EdDSA key. Generate it once, on the release Mac:

```sh
scripts/bootstrap.sh && scripts/build.sh      # fetches Sparkle's tools
build/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_keys
```

It stores the private key in your login keychain (item "Private key for signing Sparkle updates",
account `ed25519`) and prints the public key. Put the public key in `Config/Release.xcconfig`:

```
VOICE_SPARKLE_PUBLIC_KEY = <the printed key>
```

Back the private key up somewhere safe (`generate_keys -x private-key-file`, then delete the file
from disk). If it is lost, installed copies can never be updated again. Never commit it.

### Appcast

After the DMG is built, `scripts/release.sh`:

1. copies the `## <version>` section of `docs/CHANGELOG.md` to use as release notes (it stops if
   the section is missing),
2. runs Sparkle's `generate_appcast` on `dist/`, starting from the current `site/appcast.xml` so
   older versions stay listed,
3. checks that the new entry has `sparkle:edSignature` and the right version,
4. writes `site/appcast.xml`.

The feed points at `https://github.com/<owner>/<repo>/releases/download/v<version>/Voice-<version>.dmg`.
Set `DOWNLOAD_URL_PREFIX` to host the DMG elsewhere. Then upload the DMG to that GitHub release and
publish `site/appcast.xml` at `VOICE_FEED_URL`.

Environment variables for CI: `SPARKLE_KEY_FILE` (private key file instead of the keychain),
`VOICE_SPARKLE_PUBLIC_KEY` (instead of the xcconfig), `SPARKLE_ACCOUNT` (keychain account name).

## Crash reporting (Sentry, opt-in)

Off by default. Sentry starts only when Settings → Privacy → "Send crash reports" is on **and** the
build has a DSN. Put the DSN in `Config/Release.xcconfig` as `VOICE_SENTRY_DSN` (write
`https:/$()/…`); with it empty the SDK is never started.

What is configured in `App/Crash/CrashReporting.swift`: `sendDefaultPii = false`; no breadcrumbs,
sessions, tracing, hang or network tracking; `beforeSend` removes extras, breadcrumbs, the user and
the host name, and drops any message or exception text longer than 200 characters.

## Release CI

`.github/workflows/release.yml` runs on a tag `v<version>` (the tag must equal `MARKETING_VERSION`
in `project.yml`, so run `scripts/bump-version.sh` and push that commit first):

```sh
scripts/bump-version.sh 0.1.0 && git commit -am "chore: version 0.1.0" && git push
git tag v0.1.0 && git push origin v0.1.0
```

It imports the certificate into a temporary keychain, runs `scripts/release.sh`, attaches the DMG
to a GitHub Release (a prerelease when the version has a `-suffix`), commits `site/appcast.xml` to
`main`, and always deletes the keychain and key files at the end.

Repository **secrets** (Settings → Secrets and variables → Actions):

| Secret | Value |
| --- | --- |
| `DEVELOPER_ID_P12_BASE64` | `base64 -i DeveloperID.p12` of the exported "Developer ID Application" certificate with its private key |
| `DEVELOPER_ID_P12_PASSWORD` | The password chosen when exporting the `.p12` |
| `DEVELOPMENT_TEAM` | The 10-character Apple team ID |
| `ASC_KEY_P8_BASE64` | `base64 -i AuthKey_XXXX.p8`, an App Store Connect API key (Users and Access → Integrations) |
| `ASC_KEY_ID` | That key's ID |
| `ASC_ISSUER_ID` | The issuer ID shown on the same page |
| `SPARKLE_PRIVATE_KEY` | Contents of the file from `generate_keys -x private-key-file` |
| `VOICE_SENTRY_DSN` | Optional. Sentry DSN |

Repository **variables** (same page, Variables tab): `VOICE_BUNDLE_ID`, `VOICE_FEED_URL`,
`VOICE_SPARKLE_PUBLIC_KEY`, and for licensing `VOICE_DODO_BUSINESS_ID`, `VOICE_DODO_PRODUCT_IDS`
(comma-separated) and `VOICE_CHECKOUT_URL` (see "Dodo Payments setup"). CI builds always use the
live Dodo Payments host. Without the licensing variables the release cannot activate keys.

If `main` is a protected branch, the appcast commit step needs permission to push to it.

## Website (`site/`)

`site/` is the whole website: `index.html`, `privacy.html`, `terms.html`, `style.css` and, after the
first release, `appcast.xml`. It is plain HTML and CSS with no scripts, cookies, web fonts or
trackers. Keep it that way: the page says so.

- **Download link.** `https://github.com/YASHSHARMAOFFICIALLY/Voice/releases/latest/download/Voice.dmg`.
  Release CI uploads each DMG twice, as `Voice-<version>.dmg` and as `Voice.dmg`, so this URL always
  serves the newest release that is not a prerelease. It returns 404 until the first release.
- **Prices and plan limits** are in the pricing table in `site/index.html` and must match
  `FeatureGate` and the Dodo Payments products.
- **`privacy.html`** must list the same network calls as `docs/PRIVACY.md` and Settings → Privacy.
- **`terms.html`** is a plain-language draft. Have it reviewed before selling.

### Deploy (GitHub Pages)

1. Repository Settings → Pages → Source: **GitHub Actions**.
2. Settings → Secrets and variables → Actions → Variables: add `VOICE_PAGES_ENABLED` = `true`.
3. Run the **Site** workflow once (Actions → Site → Run workflow). After that it runs on every push
   to `main` that changes `site/`, which includes the appcast commit made by release CI.
4. For a custom domain, set it under Settings → Pages and add the DNS records GitHub shows. Then
   set `VOICE_FEED_URL` to `https://<domain>/appcast.xml`. Without a custom domain the feed is
   `https://yashsharmaofficially.github.io/Voice/appcast.xml`.

Cloudflare Pages also works: connect the repository, no build command, output directory `site`.

### Checks before publishing a change

```sh
for f in site/*.html; do
  curl -s -H "Content-Type: text/html; charset=utf-8" --data-binary @"$f" \
    "https://validator.w3.org/nu/?out=gnu"        # prints nothing when the page is valid
done
(cd site && python3 -m http.server 8765) &
npx lighthouse http://localhost:8765/index.html --only-categories=accessibility   # at least 95
```

## Dodo Payments setup

Licensing uses Dodo Payments' public license endpoints (`/licenses/activate`, `/licenses/validate`,
`/licenses/deactivate`). The app holds no API key. Do every step first in **Test mode** (the
toggle in the dashboard), then repeat in Live mode: test and live have separate products and IDs.

1. **Account.** Sign up at dodopayments.com and complete business verification for Live mode.
   Note the business ID (`bus_…`) from the dashboard.
2. **Products.** Create three, with the prices from the pricing table (`site/index.html`,
   `FeatureGate`):

   | Product | Type | Price |
   | --- | --- | --- |
   | Voice Pro Monthly | Subscription, every month | $8 |
   | Voice Pro Yearly | Subscription, every year | $72 |
   | Voice Pro Lifetime | One-time payment | $129 |

   Dodo Payments has no variants, so each price is its own product with its own ID (`pdt_…`).
3. **License key entitlement.** Entitlements → create a License Key entitlement with automatic
   fulfillment, Activations Limit **3**, License Length **No expiration**. Attach it to all three
   products. Put "Paste this key in Voice → Settings → License" in the activation message.
   For subscriptions Dodo Payments disables the key when the subscription is cancelled, expires,
   is paused or goes on hold; a refund disables a one-time key. The app then returns to the Free
   plan at its next weekly check.
4. **Checkout URLs.** Each product's link is `https://checkout.dodopayments.com/buy/<product_id>`.
   In Test mode, copy the product's payment link from the dashboard instead: the documentation
   gives only the live form. `VOICE_CHECKOUT_URL` is
   the one page "Buy Pro" opens, so use the product you want to lead with, or a page of your own
   that links to all three.
5. **App configuration.** In `Config/Release.xcconfig` (and the CI variables, see "Release CI"):

   ```
   VOICE_DODO_HOST = https:/$()/live.dodopayments.com
   VOICE_DODO_BUSINESS_ID = bus_…
   VOICE_DODO_PRODUCT_IDS = pdt_monthly,pdt_yearly,pdt_lifetime
   VOICE_CHECKOUT_URL = https:/$()/checkout.dodopayments.com/buy/pdt_…
   ```

   To test, put the **test-mode** values in `Config/Debug.xcconfig` with
   `VOICE_DODO_HOST = https:/$()/test.dodopayments.com`. Do not commit them.
6. **Test purchase.** In Test mode open the checkout URL, pay with a Dodo Payments test card, and
   check that the email contains a license key. Activate it in a Debug build and run the M11.3
   steps in `docs/MANUAL_QA.md`. Cancel the test subscription, then Settings → License → check
   again: the app must return to the Free plan.

The app rejects a key whose `business_id` or `product.product_id` is not in this configuration, and
deactivates the instance it just created, so a key for another seller's product cannot unlock Pro.
`/licenses/validate` returns only `valid`, so that identity check happens at activation.

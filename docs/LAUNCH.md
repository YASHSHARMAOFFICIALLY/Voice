# Launch checklist

Run this top to bottom for every public release. Each step names the script or doc that does the
work. Steps marked **(human)** cannot be automated.

## Once, before the first release

- [ ] Developer ID certificate and `Config/Release.xcconfig`: [RELEASE.md](RELEASE.md), "Signing".
- [ ] Notarization keychain profile `voice-notary`: [RELEASE.md](RELEASE.md), "Building a release".
- [ ] Sparkle keys, `VOICE_SPARKLE_PUBLIC_KEY`, `VOICE_FEED_URL`: [RELEASE.md](RELEASE.md),
      "Updates (Sparkle)".
- [ ] Dodo Payments products and IDs, test purchase: [RELEASE.md](RELEASE.md), "Dodo Payments
      setup".
- [ ] Website on GitHub Pages: [RELEASE.md](RELEASE.md), "Website".
- [ ] CI secrets and variables: [RELEASE.md](RELEASE.md), "Release CI".
- [ ] Sentry DSN (optional): [RELEASE.md](RELEASE.md), "Crash reporting".
- [ ] **(human)** `site/terms.html` and `site/privacy.html` reviewed.

## Every release

1. **Clean tree on `main`, green CI.**

   ```sh
   git switch main && git pull && git status --short     # prints nothing
   ./scripts/lint.sh && ./scripts/build.sh && ./scripts/test.sh
   ./scripts/test.sh --integration                        # needs the downloaded models
   ```

2. **Version bump.** [RELEASE.md](RELEASE.md), "Version numbers".

   ```sh
   scripts/bump-version.sh 0.2.0 && ./scripts/bootstrap.sh
   ```

3. **Changelog.** Add a `## 0.2.0` section at the top of [CHANGELOG.md](CHANGELOG.md). The text
   under that heading becomes the Sparkle release notes and the GitHub Release notes, and
   `release.sh` fails without it.

4. **Dry run.** Builds and packages without signing with Developer ID, notarizing or touching
   `site/appcast.xml`. With `SPARKLE_KEY_FILE` set it also makes and checks the appcast entry in
   `dist/`.

   ```sh
   scripts/release.sh --dry-run        # → dist/Voice-0.2.0.dmg
   ```

5. **Commit and push the bump.**

   ```sh
   git commit -am "chore: version 0.2.0" && git push origin main
   ```

6. **Release candidate (human).** Tag `v0.2.0-rc1` only if `MARKETING_VERSION` is `0.2.0-rc1`;
   otherwise build locally with `scripts/release.sh` and test that DMG. Run on it:
   - the M10.8 clean-machine steps in [MANUAL_QA.md](MANUAL_QA.md);
   - every section of [MANUAL_QA.md](MANUAL_QA.md) touched by this release, and for a first
     release all of them. Fill in each "Result:" line.

7. **Release.** Either let CI do it ([RELEASE.md](RELEASE.md), "Release CI"):

   ```sh
   git tag v0.2.0 && git push origin v0.2.0
   ```

   or locally: `scripts/release.sh`, then upload `dist/Voice-0.2.0.dmg` to a GitHub Release twice,
   as `Voice-0.2.0.dmg` and as `Voice.dmg`, and commit `site/appcast.xml`.

8. **Appcast and site deploy.** CI commits `site/appcast.xml`, and that push runs
   `.github/workflows/site.yml`. Check:

   ```sh
   curl -s "$VOICE_FEED_URL" | grep -m1 shortVersionString          # the new version
   curl -sIL https://github.com/YASHSHARMAOFFICIALLY/Voice/releases/latest/download/Voice.dmg | grep -i "^HTTP"
   spctl -a -t open --context context:primary-signature -v ~/Downloads/Voice.dmg   # accepted, Notarized Developer ID
   ```

9. **Sparkle update test from the previous version (human).** Install the previous release, then
   follow M10.5 in [MANUAL_QA.md](MANUAL_QA.md): "Check for Updates…" must offer the new version,
   show its release notes, install it and relaunch. Meetings, settings and the license must
   survive the update.

10. **Licensing (human).** On the released build, Settings → License → "Buy Pro" opens the live
    checkout. Activate a real key (M11.3 in [MANUAL_QA.md](MANUAL_QA.md)).

11. **Manual QA sign-off (human).** No "Result: _pending_" or failed result is left in
    [MANUAL_QA.md](MANUAL_QA.md) for a section this release touches, and no BLOCKED note in
    [PLAN.md](../PLAN.md) covers something this release claims. Commit the filled-in results.

12. **Announce.** Only after steps 8 to 11 pass.

## If a release is bad

Do not delete the tag. Fix forward: bump to the next patch version and run this list again. To
stop updates meanwhile, remove the bad `<item>` from `site/appcast.xml` and push; the Site workflow
republishes the feed.

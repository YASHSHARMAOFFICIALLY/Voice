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

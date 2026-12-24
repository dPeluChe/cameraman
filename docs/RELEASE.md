# Release

`make release` turns the current commit into a notarized `.dmg` and installs that same app in `/Applications`.
It never publishes: no tag, no GitHub release, no version change.

## Before the first release on a Mac

1. `brew install create-dmg`
2. The *Developer ID Application* certificate of team `NQHHJ85736` in the login keychain.
3. The notary profile, with an app-specific password from appleid.apple.com:

   ```bash
   xcrun notarytool store-credentials cameraman-notary \
       --apple-id antonio@dpeluche.dev --team-id NQHHJ85736
   ```

`make check` says what is missing.

## Every release

1. Set `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` in the Xcode project, and the version in `README.md`
   (`make check` compares them). Add that version to `App/Sources/Cameraman/ReleaseNotes.swift`: the 4–6 changes
   from the changelog a user will notice, shown once after the update (`make check` requires it). In `docs/CHANGELOG.md`, rename `[Unreleased]` to the version and date.
2. Merge to `main` with CI green, and quit Cameraman if it is open.
3. `make release`
4. Open the installed app and try it: record, edit, export, watch the file.
5. Publish by hand, only when decided: tag `vX.Y.Z` and a GitHub release with the `.dmg`, not a ZIP.

## What it runs

| Step | Command | Does |
|------|---------|------|
| 1 | `make check` | Certificate, notary profile, tools, clean tree, version in the README and in What's New |
| 2 | `make build` | Universal build signed with Developer ID, in `CameramanApp/build/` |
| 3 | `make verify` | App, `cameraman-mcp` and `ffmpeg`: universal, Developer ID, timestamp, hardened runtime, no debug entitlement |
| 4 | `make dmg` | Signed `dist/Cameraman-beta-X.Y.Z.B.dmg` |
| 5 | `make notarize` | Sends the DMG to Apple, waits, staples the ticket |
| 6 | `make clean-build` | Removes the build and staging, says how much it freed; keeps the DMGs |
| 7 | `make install` | Replaces `/Applications/CameramanApp.app` with the app in the DMG |

Each step runs on its own, so a failure is fixed and continued from there.

## When a step fails

| Message | Do |
|---------|-----|
| `Uncommitted changes` | Commit them; `ALLOW_DIRTY=1 make release` only for a test |
| `Notary profile … does not work` | Check the network, then store the profile again (above) |
| `Could not resolve package dependencies` | Run it again; the shared SwiftPM cache was cleaned meanwhile |
| Apple answers `Invalid` | `xcrun notarytool log <submission id> --keychain-profile cameraman-notary` |
| `Cameraman is open` | Quit it, then `make install`; the DMG is already done |

Another certificate, team, profile or folder: `SIGN_ID`, `TEAM_ID`, `PROFILE`, `INSTALL_DIR`.

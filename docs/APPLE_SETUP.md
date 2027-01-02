# Apple build and device proof

**Status** Built and tested in the simulator on a GitHub-hosted Mac. No signed run on an iPad yet. Results are in [progress](PROGRESS.md).

## What gets built

| Item | Contents |
| --- | --- |
| [tools/apple/build-core.sh](../tools/apple/build-core.sh) | Builds the pinned OCCT 8.0.2 commit, `src/` and `bridge/` as static Release libraries, once for iOS arm64 and once for simulator arm64 |
| `build/apple/AtlasCADCore.xcframework` | Both libraries, `AtlasCAD.h` and the C module `AtlasCADCore`. Generated and ignored by Git. |
| [apple/AtlasCAD.xcodeproj](../apple/AtlasCAD.xcodeproj) | iPad app `AtlasCAD`, hosted tests `AtlasCADTests` and the shared scheme `AtlasCAD` |
| [tools/apple/test-app.sh](../tools/apple/test-app.sh) | Builds and runs the tests on a simulator or an iPad |

The project targets iPadOS 17 and later, arm64 only, in Swift 5 mode. Files added to `apple/AtlasCAD` and `apple/AtlasCADTests` join their targets automatically.

## Requirements

- An Apple silicon Mac. There is no x86_64 simulator slice.
- Xcode 16 or later, opened once to finish its setup, with an iOS platform and an iPad simulator on iOS 17 or later. If `xcodebuild -version` fails, select it with `sudo xcode-select -s /Applications/Xcode.app`.
- CMake 3.25 or later on PATH. Xcode supplies the compiler and `make`.
- For Xcode 26 and later, the Metal compiler is a separate download: `xcodebuild -downloadComponent MetalToolchain`.
- For the device proof, an iPad on iPadOS 17 or later and an Apple account in Xcode.

Clone the repository on the Mac rather than copying a Windows checkout, whose shell scripts can have CRLF line endings. Prefer a path without spaces.

## Build the core

From the repository root:

```bash
bash tools/apple/build-core.sh
```

The first run downloads the source archive to `build/occt.tar.gz` and checks its SHA-256. Later runs need no network, and `--offline` guarantees that. `--jobs N` limits memory use. Run it again after any change in `src/` or `bridge/`, because Xcode does not rebuild the framework itself.

For each platform the script checks the following before it replaces an earlier framework:

- exactly the 26 expected OCCT toolkits were built
- the library is arm64 for the right platform with a minimum of iOS 17.0
- the header imports as a C99 module, and every function it declares links

Work happens in a private `build/apple/.staging.*` directory, removed on exit. On failure the earlier framework stays in place. Compiled objects are kept per SDK and Xcode build under `build/apple`.

## Hosted Mac and Sideloadly

[The Apple workflow](../.github/workflows/apple.yml) runs the steps on this page on a GitHub-hosted Mac, for work without a Mac of our own. It uses the `macos-26` runner with Xcode 26.6 and tests on an iOS 26.5 iPad simulator. Every pull request gets its result as the check `proof`. A pull request into `master` that changes only Markdown files, `.kalfa/` or `.cirak.toml` passes without using a Mac. Every other pull request, every run on `master` and every run started by hand gets the full build, and so does any pull request whose changed files cannot be determined for certain ([D9](DECISIONS.md)). A new push cancels older runs of the same pull request.

To start it by hand, use the Actions tab or `gh workflow run apple.yml`. It type-checks first with [typecheck.sh](../tools/apple/typecheck.sh), then builds the core, an unsigned app with [package-ipa.sh](../tools/apple/package-ipa.sh) and the simulator tests. The packaging step prints lines that start with `size:`. They give the size of the app executable, and an estimate of what shell, sweep and loft will add once the app uses them. The estimate comes from two small test libraries, so it is not the size of an app. Only the OCCT source and the compiled OCCT are cached between runs.

Only a run started by hand uploads the app, because anyone signed in to GitHub can download it. Download its `AtlasCAD-unsigned-ipa` artifact, delete the artifact from the run page, unzip the file, and install `AtlasCAD.ipa` from Windows with Sideloadly over USB. The iPad needs Developer Mode on, and the developer trusted under Settings, General, VPN & Device Management. With a free Apple ID the app stops opening after 7 days until it is installed again. Sideloadly is a third-party tool that receives the Apple ID credentials.

## Simulator tests

```bash
bash tools/apple/test-app.sh simulator          # newest available iPad simulator
bash tools/apple/test-app.sh simulator <UDID>   # from: xcrun simctl list devices available
```

No signing team is needed. A run where no test passes counts as a failure. Simulator results are a preflight and do not satisfy Phase 2.

## Signed run on an iPad

1. In Xcode Settings, add the Apple account. A free personal team is enough, and its profiles expire after 7 days.
2. Connect the iPad by USB, trust the Mac and turn on Developer Mode under Settings, Privacy & Security. The iPad restarts.
3. Find the device UDID with `xcrun xctrace list devices`. The 10-character team ID is in the certificate details in Keychain Access, under Organizational Unit.
4. Build, sign and test. The bundle ID must be unique to the team, so override it if `org.atlascad.proof` is refused.

```bash
export ATLASCAD_TEAM_ID=<team ID>
export ATLASCAD_BUNDLE_ID=<your.unique.id>   # optional
bash tools/apple/test-app.sh device <UDID> --provision
```

`--provision` lets Xcode contact Apple to create profiles and register the iPad with the team. Omit it once a valid profile exists. If iPadOS refuses to open the app, trust the developer under Settings, General, VPN & Device Management.

To use the Xcode interface, open the project, choose the team for both targets under Signing & Capabilities, select the iPad and run. That writes the team ID into `project.pbxproj`. Do not commit it.

### Offline check

Keep the USB cable connected.

```bash
bash tools/apple/test-app.sh device <UDID> --build-only
# On the iPad: Airplane Mode on, Wi-Fi off
bash tools/apple/test-app.sh device <UDID> --run-only
```

With a free team, open the app once while online first so that iPadOS can verify the developer. Then also launch the app by hand while offline and work through the [Phase 2 exit tests](ROADMAP.md), including orbit, pan, zoom and the 30 second frame time recording.

### Evidence to record

- Date, commit, Mac, macOS, Xcode build, iPad model and iPadOS version
- Script output, including the library SHA-256 values
- The `.xcresult` path printed by the script, under `build/apple/results`
- A device capture, frame times, peak memory and Metal validation output

Both test commands use the Debug app configuration. The C++ core is always Release. Use the Release configuration for frame times (Product, Profile) and state which one was used.

## Known limits

- `test-app.sh device` has never run. Only the simulator and unsigned app paths have.
- The app executable links OCCT statically. That is for the local proof only. LGPL relinking duties and notices must be settled before any distribution, as described in [licensing](LICENSING.md).
- There is no app icon, archive or distribution setup.

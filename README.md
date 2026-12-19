# iOS app template (xtool)

A starting point for SwiftUI iOS apps built with [xtool](https://xtool.sh): SwiftPM instead of an Xcode project, and a GitHub Actions workflow that builds an unsigned `.ipa` on every push (any branch) and publishes `main`'s builds as the `latest` release.

What's here:

- `Package.swift`, `xtool.yml`, `Sources/MyApp/`: a placeholder "Hello, world!" SwiftUI app, so the template builds as-is.
- `MyApp-Info.plist`: the app's shown name and version.
- `rename-app.sh`: renames the placeholder to your app.
- `.github/workflows/build-ipa.yml`: lints, builds the `.ipa` on macOS, and publishes it.
- `Sources/MyApp/swiftgen.yml`, `Sources/MyApp/Resources/`: typed Swift for the app's text (below).
- `.swiftlint.yml`, `.swift-format`: lint and style rules used by the workflow.
- `RELEASE_NOTES.md`: shown on the release page and in `source.json`.
- `.claude/skills/using-xtool/`: a Claude Code skill with xtool reference notes.
- `.claude/skills/`: design and accessibility skills too: `design-brief`, `information-architecture`, `design-tokens`, `ui-ux-pro-max` (palettes, fonts, UX rules), `web-design-guidelines` (UI review), `mobile-app-ui-design`, the `accessibility-*` skills, plus `humanizer` (de-AI text) and `handoff` (carry a long chat into a new one). Sources and licenses: `.claude/skills/THIRD_PARTY_SKILLS.md`.

## Start a new app

1. On GitHub, click **Use this template → Create a new repository** (or clone this repo and push it to a new one).
2. Clone your new repo and rename the app (below).
3. Commit and push to `main`. The workflow builds your IPA.

## Rename the app

```bash
./rename-app.sh CoffeeLog com.yourname.CoffeeLog
```

The first argument is the app name. It becomes a Swift module and type name, so use letters, digits and `_` only (no spaces or hyphens). The second is the bundle ID.

The script updates the names in `Package.swift`, sets `product:`, `bundleID:` and `infoPath:` in `xtool.yml`, renames `Sources/MyApp/` and `MyAppApp.swift`, renames the `MyAppApp` struct, and renames `MyApp-Info.plist` (and the shown name inside it). To show a name with spaces on the home screen, edit `CFBundleDisplayName` in the plist afterwards.

## Versions and build numbers

- **Version:** `CFBundleShortVersionString` in `<AppName>-Info.plist`. Change it by hand for a new version.
- **Build number:** set by the workflow. It counts the builds of the current version: the first build of a new version is 1, then 2, 3... It goes into `CFBundleVersion` and the app's `BuildInfo.label` ("Version 1.0 (build 3)").
- **File name:** `MyApp-1.0.ipa` for the first build of a version, then `MyApp-1.0-2.ipa`, `MyApp-1.0-3.ipa`.

## Download the IPA

Every push to `main` replaces the `latest` release. The direct link is:

```
https://github.com/<owner>/<repo>/releases/download/latest/<AppName>-<version>-<build>.ipa
```

The release notes and the end of the workflow log show the exact link. Builds run by hand (**Actions → Build IPA → Run workflow**) and builds of other branches don't publish a release; download those from the run page under **Artifacts**.

The IPA is **unsigned**. Sign it when installing, for example with Signulous, Sideloadly or AltStore, or `xtool install` after `xtool auth login`.

## Source feed (source.json)

Each release also has `source.json`, an AltStore-format source listing the latest build:

```
https://github.com/<owner>/<repo>/releases/download/latest/source.json
```

Add that URL in a sideloading app that supports sources, and it shows new builds as updates. It only works for public repos.

## Lint

Branch builds run SwiftLint (rules in `.swiftlint.yml`) and swift-format before building. `main` skips lint: a fast-forward merge puts on main the same commit the branch build already linted. SwiftLint errors (`force_try`, `force_cast`) stop the run; warnings and style notes show up on the run page.

## App text (SwiftGen)

Put the app's text in `Sources/<AppName>/Resources/en.lproj/Localizable.strings`:

```
"save_button" = "Save";
```

Build, and use it as `Text(L10n.saveButton)`. A typo in a key is a compile error instead of blank text. Settings are in `Sources/<AppName>/swiftgen.yml`.

## Rust core (rust/)

`rust/` is a Rust library the app can call for fast or shared logic (audio, images, search, parsing). Android apps from `android-app-template` have the same `rust/` folder, so the iPhone and Android versions of an app can share one copy: copy `rust/` between the two repos to keep them in sync.

Add a function in `rust/src/lib.rs`:

```rust
#[uniffi::export]
pub fn add(a: i32, b: i32) -> i32 {
    a + b
}
```

Then call it from Swift:

```swift
import AppCore

let sum = add(a: 2, b: 3)
```

The workflow runs the Rust tests and Clippy (a mistake fails there with a clear error), builds the library for iPhone and writes the Swift bindings to `Sources/AppCore` and `Sources/AppCoreFFI` (not committed). Rust packages go in `rust/Cargo.toml`. An app that doesn't need Rust can delete `rust/`; it then builds without it. The Claude skill `.claude/skills/rust-core` has the details.

## Claude skills

`.claude/skills/` has the design and accessibility skills (`design-brief`, `information-architecture`, `design-tokens`, `ui-ux-pro-max`, `web-design-guidelines`, `mobile-app-ui-design`, the `accessibility-*` skills, `humanizer`, `handoff`; sources in `THIRD_PARTY_SKILLS.md`), plus `using-xtool`, `rust-core`, `rust-recipes` (waveform, visualizer, artwork colors, search in Rust), `app-theme` (a style as app code and injected CSS) and `webview-wrapper` (make a wrapped site feel like an app).

## Build speed

The workflow caches Homebrew downloads, SwiftPM's `.build` folder and the Rust build, so later builds only recompile what changed. A new Xcode version on GitHub's runners starts a fresh cache. Pushes that only change a README or `.claude/` don't build.

## Build locally

With xtool installed ([macOS](https://xtool.sh/documentation/xtooldocs/installation-macos), [Linux/Windows](https://xtool.sh/documentation/xtooldocs/installation-linux)):

```bash
xtool dev build --ipa   # unsigned IPA at xtool/<AppName>.ipa
xtool dev               # build, sign and run on a connected device
```

## Checks before each build

- **JavaScript check:** `scripts/check-js.py` runs `node --check` on every script held in a Swift multi-line string. A syntax error stops the build and points at the Swift file and line.
- **Dependabot:** `.github/dependabot.yml` opens a pull request each week when the build's GitHub Actions, Swift packages or Rust packages have updates. Merge it to update.

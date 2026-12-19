# IPA ID Editor

An iPhone app (SwiftUI, iOS 17+, built with xtool) that edits an IPA before you sign it:

- Import a `.mobileprovision` file and read its allowed bundle ID (explicit or wildcard), expiry and memory entitlements.
- Choose an IPA from Files and see its name, version, bundle ID and the memory entitlements in its original signature.
- Change the bundle ID (match the profile or type one), and optionally turn on file sharing (`UIFileSharingEnabled` and `LSSupportsOpeningDocumentsInPlace`).
- Remove entitlements the profile doesn't allow (for example `com.apple.developer.declared-age-range`), so the signed app installs. The app lists every entitlement in the IPA and pre-selects the ones missing from the profile; features that need a removed entitlement won't work.
- Export a new IPA. Only the main app's `Info.plist` (and, when removing entitlements, the app and extension executables) changes; every other file is checked against the original. The original is never touched.

Then sign the exported IPA in Feather or Signulous. Editing `Info.plist` breaks the old signature, so re-signing is required.

Removing entitlements edits them inside the old code signature, which the signer then replaces. Profiles saved by version 1.0 don't include their entitlement list: import them again.

Everything stays on the phone: no account, server, network, certificate or password. Only profile metadata is saved.

## Limits

- Apps with embedded extensions or nested apps can't have their bundle ID changed (those need matching IDs and profiles).
- The profile check isn't a signature or trust check; Apple decides when you sign and install.
- Don't give two apps the same bundle ID: installing one can replace the other and its data.
- Allow about three times the IPA size in free storage while exporting.

## Download

Every push to `main` publishes the `latest` release:

```
https://github.com/hotwheelz3000/ipa-id-editor-app/releases/latest
```

The IPA is unsigned. Sign it with Signulous or Feather.

## Development

- App code: `Sources/IPAIDEditor/`. IPA and profile logic: `Sources/IPAEditorCore/` (uses [ZIPFoundation](https://github.com/weichsel/ZIPFoundation), MIT).
- Unit tests: `Tests/IPAEditorCoreTests/` (`swift test` on a Mac).
- Manual device checklist: `TESTING.md`.
- Built from [my-ios-app-template](https://github.com/hotwheelz3000/my-ios-app-template); the Build IPA workflow, versions and build numbers work as described there.

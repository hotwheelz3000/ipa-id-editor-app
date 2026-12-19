# Manual device smoke test (not yet run)

- Import one valid explicit profile: display authorized app ID and both
  memory flags correctly. Import two profiles, switch between them, quit and
  reopen to confirm metadata persists.
- Import a valid IPA: show identifier, name, version. Original file stays
  untouched. An unsupported archive shows an error.
- Profile mismatch/expired profile prevents export. Manual mode allows valid
  identifiers. Invalid IDs and nested extension apps are blocked.
- Choose an IPA with no file sharing and enable it; export a separate IPA.
- Inspect exported archive and confirm only Payload/Main.app/Info.plist
  contents changed; other ZIP entries remain present and original untouched.
- Save file via share sheet. Reopen saved copy in Feather, sign with a valid
  compatible profile, install with a distinct authorized ID and test its
  document picker.
- With a large IPA, verify responsiveness during import/export, no partial
  exported file on error, and sufficient disk space.
- Test Accessibility: enable larger Dynamic Type and VoiceOver, confirm
  controls remain legible and easily actionable.
- Import a profile, then an IPA whose signature has an entitlement the
  profile lacks (e.g. com.apple.developer.declared-age-range). It shows as
  "Not in profile" and is pre-selected. Export, sign with Signulous, and
  confirm the app installs. A profile saved by 1.0 shows the re-import note.

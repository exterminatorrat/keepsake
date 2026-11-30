# Keepsake Recorder Pilot

This is a test-only iPhone app for one deliberate walk. The separate
`KeepsakeRecorderPilot` project and scheme do not change Keepsake or the
StorageValidation host. Opening the app does not open a store, construct a
location client, request permission or start recording.

- **Start** checks the local profile and requests **While Using App** if needed.
  Tap Start again after granting it. Wait for a confirmed save before locking.
- **Stop** closes recorder admission and waits for the shared recorder’s
  quiescence barrier and current durable stopped control. A failed or
  unverified Stop is not shown as stopped. The pilot does not retry,
  rebind, clear data or run a second walk from the same installation.
- **Check previous session** never requests location or resumes. If the
  protected store proves an older session is active, the pilot offers only
  Stop. Unreadable, partial, mismatched or unconfirmed state blocks capture.

The single UUID identifies a synthetic, local pilot profile, not an
authenticated account. In the pilot app’s separate container the protected
claim is `Library/Application Support/RecorderPilot-v1.owner`. The same
UUID owns the existing account-store profile under
`Library/Application Support/RecorderPilot-v1/Keepsake/Accounts/<uuid>/LocalCapture-v3`.
No legacy archive is opened or repaired. The marker and account store
retain protection until first unlock and backup exclusion. Nothing uses the
network. The UI reports counts and timestamps only; a reported background
save is not proof of continuity or of where the phone was locked.

The checked-in project is generated from this directory’s `project.yml`
with XcodeGen. It targets iPhone on iOS 18 or later and uses the Swift 6.2+
toolchain without any checked-in signing team or custom entitlements. Only
after the separate native and device admission gates, set a unique local
`KEEPSAKE_PILOT_BUNDLE_IDENTIFIER` ending in `.keepsake-recorder-pilot` in
the ignored `Pilot.local.xcconfig` and select your Personal Team for the
pilot app target in a disposable local checkout. Never sign or install the
normal app for this pilot.

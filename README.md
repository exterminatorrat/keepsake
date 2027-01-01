# Keepsake

Keepsake is a native iOS prototype for recording and revisiting daily routes, and for seeing where family and friends are.

The joined app is `Tracking/KeepsakeTracking.xcodeproj`: [what it does and how to run it](Tracking/README.md), [how places reach other people](Sync/README.md), [one day with it on an iPhone](Tracking/PHONE-TEST.md). The sections below describe the older app in `Keepsake.xcodeproj`.

## Local recorder foundation

The app uses SwiftUI, Core Location and MapKit on iOS 18 or later. Recording is explicitly started and stopped by the person using the app. The default store is local JSONL with a 90-day retention cutoff; a separate SQLite implementation is prepared for synthetic compatibility testing but is not selected by the app.

There is no backend connection, upload, account system or automatic recording restoration. Recording intent is currently in memory. iOS can delay or interrupt location delivery, and a drawn route is not evidence of uninterrupted capture.

## Development

Open `Keepsake.xcodeproj` for the app or `StorageValidation/KeepsakeStorageValidation.xcodeproj` for the isolated synthetic test host. The matching `project.yml` files describe the projects for XcodeGen users; generating projects is not required to read the checked-in source.

Personal signing configuration and bundle identifiers are not checked in. Supply your own values as Xcode build settings:

| Setting | Used by |
| --- | --- |
| `KEEPSAKE_APP_BUNDLE_IDENTIFIER` | App target |
| `KEEPSAKE_VALIDATION_BUNDLE_IDENTIFIER` | Isolated validation host |
| `KEEPSAKE_VALIDATION_TEST_BUNDLE_IDENTIFIER` | Isolated validation test bundle |

For unsigned simulator validation, set `CODE_SIGNING_ALLOWED=NO` and provide the two validation identifiers, for example `com.example.keepsake.validation` and `com.example.keepsake.validation.tests`. Physical-device signing and installation require separate local configuration and consent; no profiles, certificates or signing account values are included.

Tests construct synthetic routes in owned temporary directories. Simulator fixtures explicitly model unavailable protection readback; they cannot establish physical-device encryption or background reliability. See [local recorder boundaries](docs/local-recorder.md).

## Lifecycle and storage hardening

Runtime generations now fence old stream/session completions. Start waits for storage readiness, clear/write operations serialize, permission refreshes coalesce, and storage faults do not disable an active Stop control. JSONL verifies protection before writing location bytes; SQLite post-COMMIT failures are reported as uncertain rather than falsely rolled back. Fake platform handles and deterministic barriers cover the intended interleavings in tests.

These changes do not make Stop durable or activate automatic recovery. The SQLite store remains separate from the app's default JSONL path.

## Synthetic durable capture foundation

An explicitly created schema-v2 store now provides durable capture epochs, Begin/Stop fences, bounded ordered batches and retained operation receipts. A separate coordinator serializes those commands, closes runtime admission immediately on Stop and keeps uncertainty vetoed until explicit reconciliation. Neither is selected by the default app; its Stop remains runtime-only. See [the local capture foundation](docs/local-capture-foundation.md) for limits and validation boundaries.

The synthetic store also has bounded history pages, deletion-aware cursors, stopped-only logical clear receipts and chunked physical pruning. A separate [coordinator clear contract](docs/local-capture-clear-ordering.md) orders clear behind admitted writes/Stop and vetoes Start while clear is pending or uncertain. A fresh isolated host at `14bab3c` passed the coordinator/lifecycle suites: 40 declarations / 42 invocations, all three parameter rows, zero skips/failures/issues, with independently verified artifact and process/simulator closure and accepted actual handback. The default UI does not use these APIs; synthetic assertions do not establish field or resource reliability. The earlier `8e4c2eb` synthetic storage result, with two hardware-only skips, remains separate provenance.

An opt-in [durable lifecycle adapter](docs/local-capture-lifecycle.md) prepares the real location/session seams for the existing coordinator, explicit persisted-intent resume and durable Stop. The unsigned arm64 main-app `build-for-testing` at `a20e515` succeeded with SDK 27.1. A separate fresh isolated-host build at the same source then passed the lifecycle and coordinator suites on iOS 26.5: 25 test declarations / 27 case invocations, including all three parameter rows, with no skips, failures or issues. Independent artifact, preservation, process and simulator-Shutdown closure was verified and accepted. Only the inert synthetic host ran; the adapter remains unwired in default builds, JSONL remains default, and real-app UI, hardware/field reliability and measured resource behavior remain unverified.

## Disabled local-capture consumer experiment

An [experimental consumer](docs/local-capture-consumers.md) prepares observable lifecycle controls, explicit persisted-intent resume and one bounded history page. It is excluded from app entry unless `KEEPSAKE_EXPERIMENTAL_LOCAL_CAPTURE` is explicitly defined; no checked-in configuration defines that condition. Even then, the person must explicitly create or open the separate isolated store before any capture controls appear. No legacy routes are read or migrated, and opening never starts recording or prompts for permission.

The experiment also opts into downstream movement/stationary write admission. It does not change Core Location duty cycling, and its deterministic admission-count assertions are not measured battery, accuracy or write-amplification improvements. See the [resource-validation plan](docs/local-capture-resource-validation.md) for the bounded workloads and required measurements.

The consumer, policy, isolated wrapper and UI are source-only and uncompiled/unrun. The inherited JSONL unlink-directory barrier, circular-longitude framing and receipt-aware control-readback corrections are also newer than the historical native results above. No current-head native, visual, device or performance pass is claimed.

## Validation status

This is a curated source checkpoint, not a release. The portable isolated host at commit `49a6c1f` built unsigned with the iOS Simulator 27.1 SDK, and all nine `RouteRepositoryTests` passed on iOS 26.5, including the corrected post-rename regression. The test now checks exact prepared-to-published bytes and bit-exact decoded sample values without assuming a stable key order across independent JSON encodings.

The earlier original local staging result remains part of the provenance: 53 passed, one failed and two hardware-only checks were skipped among 56 selected tests. The new narrow run did not rerun the other three suites, compile the main app target or validate Wave 2, hardware protection, field coverage or app resource performance.

The corrected combined isolated host at PR3 commit `8e4c2eb` built unsigned with SDK 27.1 and completed 80 tests across five suites: 78 passed, none failed, and two hardware-only checks skipped. All four metadata-fault boundary cases passed with the normalized selector and exact injection-count assertion. This qualifies that synthetic snapshot, not the main app, hardware protection or field/resource performance. The earlier `628b0d3` build's 77-pass/1-fail/2-skip result remains preserved.

## Scope boundary

Default-store activation and measured resource acceptance remain gated; the experimental consumer is disabled and unverified. Backend sync, group sharing, saved-place alerts, memories and chat are not enabled by this prototype.

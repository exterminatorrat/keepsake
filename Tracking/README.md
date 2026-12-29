# Keepsake · persistent local tracking

This target owns acquisition and local history for one iPhone. It runs the recorder, not the single-walk diagnostic or the JSONL app. It has no account login, uploader, outbox, analytics or memories dependency. The map and activity screens in `Screens/` only read what it saved. No pre-existing archive is imported. The application container and a protected local profile separate this installation from other targets. The profile UUID identifies the local namespace; it is not authentication.

## Run and integrate

For everyday feedback, open **View tracking summary** and select the last 7, 30 or 90 days. The report is a snapshot of saved observations, including those from earlier compatible builds. Reopen it to refresh. Review the preview and use **Share report** only if you want to send the aggregate text. No account, new recording, permission change or manual test is required.

An estimated trip segment is a run of at least two precise moving fixes within a session, with no break marker or interval over 60 seconds. A mode change alone does not split a segment. Gaps over 60 seconds with movement at either endpoint may include normal stops. Background counts describe receipt, not lock state or commit timing. Break counts reflect stored markers only; the report cannot see completely unobserved trips or prove uptime, actual location error or battery cost.

Open `Tracking/KeepsakeTracking.xcodeproj`, scheme `KeepsakeTracking` (iOS 18+, Swift 6.2+ toolchain). `project.yml` is the XcodeGen source. Select a unique bundle identifier and team locally for a private device build. Keep signing settings out of source. Do not replace the recorder pilot. Simulator tests inject synthetic locations; the production protection checks are not loosened to let the simulator behave like a phone.

1. Start in the foreground. Grant While Using, then request Always. If iOS doesn't offer the upgrade, use Settings → Privacy & Security → Location Services → Keepsake Tracking → Always. Use Precise for route detail. Permission changes alone never create a recording. Tap Start again after granting access.
2. Motion recognition is optional. Enable it during a recording to request Motion & Fitness access. Without it, activity labels are estimates from speed and displacement, not reliable transport identification. A vehicle label does not imply the owner was driving.
3. Wait for a confirmed save. Locking, going offline or changing power mode does not end a recording. Stop closes admission, disarms restoration, joins the collector and checks the durable state. Resolve an unconfirmed Stop before starting again. Clear is a separate, stopped-only logical deletion with bounded physical cleanup.

Keep a single app-lifetime `TrackingService` and call `restore()` at application launch, protected-data availability and foreground reentry. Do not instantiate a tracker per scene or map. `start()` and `stop()` are explicit controls. Consumers get committed data only:

```swift
var cursor: CapturePageCursor?
var timeline = MovementTimeline()
repeat {
    let page = try await tracker.history(from: start, to: end, cursor: cursor)
    for item in page.items {
        consume(item.sample, item.epoch, item.sequence)
    }
    for interval in timeline.consume(page) { consume(interval) }
    cursor = page.nextCursor
} while cursor != nil
if let interval = timeline.current { consume(interval) }
```

The interval is half-open. Preserve the same dates and cursor until the page chain ends. Restart on invalidation, never stitch two snapshots. Each page has at most 128 rows and 256 KiB of encoded samples. Keep the timestamp, accuracy, movement, confidence, source of inference, power state, delivery time, interruption boundary and epoch. Do not draw through an unknown span, cross epochs, or treat an observed point as proof of when it was committed. The status counters are process-local; history, recording intent and the Stop receipt survive relaunch.

## Screens

`MapHome` is the root: the map with everyone on it, the group's sheet, and one person's card that opens into their day. `GroupActivity`, `DayHistoryScreen` and `GroupDayScreen` are the feeds, `ItemScreen` is one journey or stop, and `Settings.swift` holds settings, location sharing, location access and the recorder's own controls. Sizes, colors and type come from the Keepsake UI design file, pages 02, 05, 07 and 08, and `Stage` keeps its positions on other phone sizes. Inter is bundled under the SIL Open Font License (`Resources/`).

- `DayJournal` turns one day of saved observations into stops, journeys and missing time. A silence over five minutes becomes a row. A route line never crosses a break marker, an epoch or an interval over 60 seconds, so distances exclude what was not observed. Waking near a resting point counts as a stay. Pauses under five minutes stay inside a journey, and a walking label under three minutes between two halves of a drive counts as traffic. `DaySummary` adds up distance and time by movement.
- `SavedHistory` is all the screens need from the store. `PeopleSource` is all they need from a backend: groups, people, sharing, sync state and, if available, someone's day. `SampleFamily` fills it with made-up people. Its sharing switch changes nothing outside the app until a real source replaces it.
- Streets without a saved name are looked up with Apple's geocoder, so those coordinates go to Apple. Names stay in memory only.
- Parts of the design that aren't built yet are drawn and say so when tapped (`comesLater`).
- Debug builds accept `-demo <screen>` to show a designed state with made-up people without touching the store, for example `-demo member-card`. The names are in `Demo.swift`. `-boards YES` leaves out the status bar for a comparison with the design.
- Not yet checked: any of this on a phone, and whether raw coordinates line up with Apple's map in mainland China, where map data uses a shifted coordinate system.

## Decisions and limits

- One `CLLocationUpdate.liveUpdates(.default)` sequence, `CLBackgroundActivitySession` and `CLServiceSession(.always)` per active generation. Location permission and identity remain prerequisites on reentry. A matching protected intent **and** active SQLite epoch are required to resume. Stop removes the intent independently of SQL. Missing or mismatched proof never starts a collector. iOS decides when the app runs. System termination, loss of authorization, reboot before first unlock, force-quit and power-off can leave gaps. No keep-alive hack, periodic wake alarm or second location stream.
- Loss of access closes the runtime. An ended or failed stream retries after 1, 4, 15, 60 and 300 seconds if iOS allows execution, then waits for a lifecycle event. Retrying never starts a second generation before the old one drains. Storage uncertainty is not a reason to silently restart, create a new database or claim success.
- `TrackingPolicy` rejects invalid, pre-session, implausibly future and non-increasing observations. It isolates a single impossible jump and requires corroboration to establish a new track. A delayed but chronologically admissible observation is history only. Already out-of-order points are rejected, not inserted into an earlier gap. Weak or approximate samples are labeled unknown. No interpolation. Raw Apple measurements stay separate from derived metadata in the existing payload; legacy payloads decode with no metadata.
- Motion evidence is checked against speed. Without a reliable hint, sustained speed, displacement and dwell drive a low-confidence fallback. Motion labels are provisional. Stop-and-go traffic, cycling versus running, trains and indoor drift need independent labeled field traces. Unknown is a legitimate result.
- Core Location owns stationary pause and resume. When new samples arrive the app preserves turns, mode transitions, material movement and recovery; moving admission uses 5 or 10 second thresholds, stationary 120 or 300 seconds. These are **write decisions**, not GPS requests or guaranteed delivery intervals. Low Power Mode, low unplugged battery or thermal pressure relax stationary writes, not moving precision. There is no unsaved timer buffer. SQLite retains FULL synchronization and protected, backup-excluded storage; history is filtered at 90 days. Keep tuning conditional on actual energy evidence.

## Validation plan

| Stage | Evidence required |
| --- | --- |
| Synthetic | Run `TrackingTests` against a fresh simulator. Verify no implicit start, real SQLite receipts, old callbacks, permission loss, Stop/restart, interrupted reentry, blocked restoration, one collector, quality changes, motion transitions, history pagination and deletion. Exercise matched 1 Hz stationary and moving fixtures with power mode on/off. These are write counts, not battery data. |
| First phone | Fresh authorized install. Confirm a foreground save, record external lock and unlock times, walk for five minutes offline, then Stop. Require at least three background confirmations with the last ≥60 s after lock and before unlock. Verify observation and receipt times separately. Repeat Start/Stop and check after reopening. A simulator pass does not qualify the phone. |
| Reliability | Repeat locked walk, drive as passenger, cycling, running and mixed travel. Include exits from stillness, underground/weak signal, approximate permission, access changes, low storage faults, system termination, reboot/first unlock, and manual force-quit. Classify interruptions rather than inventing coordinates. Require zero post-Stop and wrong-profile writes. |
| Accuracy | Prelabel intervals independently. Count every second of expected motion, including cold start, missing callbacks and recovery. For precise outdoor trials, target ≥99% moving seconds covered by a confirmed, precise sample observed in the preceding 60 s, p95 cold fix ≤30 s, p95 independent reference error ≤50 m. Report p95/worst gaps, reacquisition, lag and all exclusions. Do not use Apple's accuracy radius as measured error. Report per-mode precision, recall, confusion, unknown time and transition latency on held-out routes. |
| Efficiency | Rotate matched pairs on the same model, iOS, route, network, permissions and lock schedule. Separate Low Power on/off, no-recorder control, overnight stationary and actual mixed 24-hour runs. Target ≤5 extra battery percentage points per 24 h over matched control without regressing coverage. Measure acquisition, writes, CPU, thermal state and storage separately. Repeat on multiple devices. |
| Soak and comparison | Run a seven-day no-open trial with adequate signing lifetime. Compare only matched visible outcomes with Life360; no equivalence claim from internal counters. Keep raw traces on the phone; share only nonidentifying aggregates. |

References: [Apple background sessions](https://developer.apple.com/documentation/corelocation/handling-location-updates-in-the-background), [live configurations](https://developer.apple.com/documentation/corelocation/cllocationupdate/liveconfiguration), [Life360’s own operating recommendations](https://support.life360.com/hc/en-us/articles/23053384044311-Improve-Location-Accuracy). The numerical thresholds above are Keepsake goals, not Life360 measurements.

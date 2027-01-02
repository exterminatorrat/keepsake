# Keepsake · the app

This target is the whole app: the tracker in `Core/`, the designed screens in `Screens/`, and `Join/`, which connects both to an account and to the queue in [`Sync/`](../Sync/README.md). The tracker still owns acquisition and local history for one iPhone and knows nothing about accounts. It runs the recorder, not the single-walk diagnostic or the JSONL app. There are no analytics. No pre-existing archive is imported. The application container and a protected local profile separate this installation from other targets. The profile UUID identifies the local namespace; it is not authentication.

## Run and integrate

For everyday feedback, open **View tracking summary** and select the last 7, 30 or 90 days. The report is a snapshot of saved observations, including those from earlier compatible builds. Reopen it to refresh. Review the preview and use **Share report** only if you want to send the aggregate text. No account, new recording, permission change or manual test is required.

An estimated trip segment is a run of at least two precise moving fixes within a session, with no break marker or interval over 60 seconds. A mode change alone does not split a segment. Gaps over 60 seconds with movement at either endpoint may include normal stops. Background counts describe receipt, not lock state or commit timing. Break counts reflect stored markers only; the report cannot see completely unobserved trips or prove uptime, actual location error or battery cost.

Open `Tracking/KeepsakeTracking.xcodeproj`, scheme `KeepsakeTracking` (iOS 18+, Swift 6.2+ toolchain). `project.yml` is the XcodeGen source. For a server and for a device build, copy `Configuration/Backend.xcconfig.example` to `Configuration/Backend.xcconfig` and fill in the project's address and publishable key, your team and a bundle identifier of your own. Git ignores that file. Without it the app only records on the phone. Do not replace the recorder pilot. Simulator tests inject synthetic locations; the production protection checks are not loosened to let the simulator behave like a phone.

1. Start in the foreground. Grant While Using, then request Always. If iOS doesn't offer the upgrade, use Settings → Privacy & Security → Location Services → Keepsake → Always. Use Precise for route detail. Permission changes alone never create a recording. Tap Start again after granting access.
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

## Sign-in, groups and other people

- `Account` signs in with a code sent by email and keeps it in the keychain. A sign-in ends only when the server says so, never because there is no connection.
- `Sharing` is the `PeopleSource` behind the screens. While the map is on screen it asks every 5 seconds who is where. It also hands every saved place to the queue, which keeps those measured while the person was sharing with someone.
- Your own dot and your own day come from this phone. `RemoteDays` reads someone else's places from the server and builds their day with the same code as yours.
- `JoinRoot` picks the page: sign in, your name, or the map.
- Clearing the history on the phone also deletes it from the server.
- Supabase's built-in sender mails only the members of the project's team, and on new free projects its email has a link and no code. The first part of [the phone test](PHONE-TEST.md) sets up a sender.
- Not here yet, and the app says so: saved places, group pictures and descriptions, joining by link, handing over or deleting a family group, friends, chat and photos.

`Simulation/two-phones.sh` runs the real app on two simulators as two people, against a throwaway database made from `supabase/migrations`.

## What the app can read

`TrackingService` is the only entry point. Screens and the upload queue read the same confirmed rows and never write.

- `position` is the newest saved place, also right after a relaunch, with `age(at:)` and `freshness(at:)` (live under a minute, recent under 15 minutes, otherwise old). `health` says whether recording works and lists what the person can fix.
- `day(containing:)` returns a `DayTimeline`: stops, trips made of walking, running, cycling, vehicle, flying or unknown parts, gaps, and `totals`. Every part has a confidence. `days(last:)` lists days with saved points, newest first.
- `savedSamples(after:limit:)` returns rows in commit order. `sequence` never repeats and never goes down, even after a clear. `savedState()` gives the highest sequence and what was cleared. `savedEvents()` is only a nudge to read again.
- `freshFix(timeout:)` saves the next usable fix from after you asked, even if nothing moved.
- `MapCoordinate.display` is for drawing only. Apps that draw raw fixes on Apple's map in mainland China land roughly 100 to 700 m off. Apple does not document this, so check it on a phone there.

## How a day is told apart

A trip is a drive when a vehicle part covers at least 800 m and exceeds 24 km/h. That is close to the [rule Life360 publishes](https://www.life360.com/blog/life360-driver-report-guide): half a mile and over 15 mph. Shorter or slower trips are just trips. Slow traffic inside a drive stays in the drive, and a short stop at a light or a bus stop is a pause.

`DayTimelineTests` replays made-up mixed days with noisy fixes: walks, a traffic jam, a bus, stops and drives. On 400 other simulated days that were not used for tuning, about 97% of minutes were labelled right. Walks and vehicles were not confused when motion hints were available. Without them, the worst day had 30% of its walking minutes labelled as a vehicle. Simulated noise is kinder than a real street, so these numbers are not a promise.

Underground, fixes of up to 500 m count only between good ones that lie more than 1 km apart, so they can lengthen a ride but never invent one.

A bus or train cannot be told from a car, and nothing here knows who was driving.

## Tested without a phone

[Simulated days](Simulation/README.md) play the real tracker through Low Power Mode, a swiped-away app, restarts, lost signal and a full phone, with marks set beforehand. The page lists the results, the misses, the assumptions and what Life360 says about the same cases. [One day with one iPhone](PHONE-TEST.md) answers what no simulation can.

## Screens

`MapHome` is the root: the map with everyone on it, the group's sheet, and one person's card that opens into their day. `GroupActivity`, `DayHistoryScreen` and `GroupDayScreen` are the feeds, `ItemScreen` is one journey or stop, and `Settings.swift` holds settings, location sharing and location access. The Keepsake catalog's appearance, spacing, motion and typography tokens live in `Screens/MapStyleTokens.swift`; `Stage` resolves the reference positions for other phone sizes. Nunito Sans is bundled under the SIL Open Font License (`Resources/NunitoSans-OFL.txt`).

- `DayJournal` turns one day of saved observations into stops, journeys and missing time. A silence over five minutes becomes a row. A route line never crosses a break marker, an epoch or an interval over 60 seconds, so distances exclude what was not observed. Waking near a resting point counts as a stay. Pauses under five minutes stay inside a journey, and a walking label under three minutes between two halves of a drive counts as traffic. `DaySummary` adds up distance and time by movement.
- `SavedHistory` is all the screens need from the store. `PeopleSource` is all they need from a backend: groups, people, sharing, sync state and, if available, someone's day. `Sharing` fills it from the server. `SampleFamily` fills it with made-up people for tests, previews and `-demo`.
- Streets without a saved name are looked up with Apple's geocoder, so those coordinates go to Apple. Names stay in memory only.
- Parts of the design that aren't built yet are drawn and say so when tapped (`comesLater`).
- Debug builds accept `-demo <screen>` to show a designed state with made-up people without touching the store, for example `-demo member-card`. The names are in `Demo.swift`. `-boards YES` leaves out the status bar for a comparison with the design.
- Not yet checked: any of this on a phone, and whether raw coordinates line up with Apple's map in mainland China, where map data uses a shifted coordinate system.

## Decisions and limits

- One `CLLocationUpdate.liveUpdates(.default)` sequence, `CLBackgroundActivitySession` and `CLServiceSession(.always)` per active generation. Location permission and identity remain prerequisites on reentry. A matching protected intent **and** active SQLite epoch are required to resume. Stop removes the intent independently of SQL. Missing or mismatched proof never starts a collector. iOS decides when the app runs. System termination, loss of authorization, reboot before first unlock, force-quit and power-off can leave gaps. No keep-alive hack or periodic wake alarm.
- While a recording is wanted, iOS also watches significant changes, visits and a 200 m circle around the last saved place. These can launch the app again after iOS ended it, usually after 500 m or more. `TrackingAppDelegate` must create the service during launch. Stop removes all three. Apple documents this for system termination. Its older guide also covers a person swiping the app away, but current reports conflict, so treat that as a gap until the app is opened. After a restart iOS delivers nothing before the first unlock.
- 8 MB is set aside so that recording goes on for a while when the phone is full. It is given back to the disk at the first save that finds no room, and set aside again later.
- The rough fix that comes with a wake is saved only when the real stream has been silent for 30 seconds, and it is labelled weak.
- Loss of access closes the runtime. An ended or failed stream restarts after 1, 4, 15, 60 and then every 300 seconds inside the same generation, so the background session stays open: iOS lets an app begin a new one only on screen. A stream that falls silent while moving for 90 seconds is restarted too. Silence at rest is normal. A second stream never starts before the old one drains. When a save has an unknown outcome, the receipt is looked up. If that can't settle it, the store is closed and read again as after a relaunch. It never creates a new database or claims success. An unconfirmed Stop or clear stays with the person.
- `TrackingPolicy` rejects invalid, pre-session, implausibly future and non-increasing observations. It isolates a single impossible jump. A second fix that agrees, or 30 seconds of disagreement, establishes a new track. A delayed but chronologically admissible observation is history only. Already out-of-order points are rejected, not inserted into an earlier gap. Weak or approximate samples are labeled unknown. No interpolation. Raw Apple measurements stay separate from derived metadata in the existing payload; legacy payloads decode with no metadata.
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

# Simulated days

The real tracker, with its rules, restarts, wake-ups, storage queue and day summary, runs against a scripted iPhone. A second of the day takes no real second, so a day plays in a fraction of a second. Every run comes from a seed and can be played again.

```sh
cd Tracking/Simulation
./build.sh build -c release                       # Linux with Docker
.build/release/simulate 20 301 swipedNoRelaunch   # 20 phones from seed 301, one scenario
.build/release/simulate 1 306 everything notes    # what happened to one of them
./sweep.sh .build/release/simulate 10 1 results   # every scenario
```

On a Mac, `SimulationTests` plays the same days on the real protected store. `simulator-routes.sh` drives the app through a route in Apple's simulator. `.github/workflows/simulation.yml` runs all three.

## What the days are made of

- **Movement:** walks, runs, bikes, cars, buses, metros and trains, with street speeds, traffic lights, queues, bus stops, stations and tunnels from published numbers. Nights are long and still.
- **Position errors:** slow drift that grows between tall buildings and indoors, jumps of a few hundred metres, rough fixes from phone masts underground, old and repeated fixes, and an accuracy radius that holds the true place about two thirds of the time.
- **The phone:** the app runs only on screen, while fixes arrive, or in short borrowed time. iOS can close it, launch it again and deny it location, the disk can fill up, a save can be cut off, and the battery can die.

All places are made up around 0°, 0°. No real person's route is used here. Two public data sets with suitable licences exist, MTL Trajet 2017 and Occitania-TM, but they were out of reach where this was built, so labels are checked against made-up travel only.

## Marks

`PassMarks.swift` was written before the first scored run and no mark was loosened after it. Two things about scoring changed and a check on point accuracy was added later, all three noted there.

"Owed" time is when the app existed and the phone gave it permission, signal and room. A mark on owed time judges the tracker. "All moving time" also counts what iOS or the owner took away, and is what a family would notice.

The last full run used 20 phones (seeds 601 to 620) that no fix was tuned on: 1600 simulated days and 2.4 million points in 20 cases. 16 cases passed every mark. No point was lost, repeated, out of order, invented or saved after Stop in any of the 20.

| Case | Result | Owed moving time covered | Worst phone | Longest gap while owed | All moving time |
| --- | --- | --- | --- | --- | --- |
| Ordinary days | pass | 99.7% | 98.1% | 243 s | 98.5% |
| No Motion access | pass | 99.7% | 98.5% | 236 s | 98.7% |
| Low Power Mode | pass | 99.2% | 97.3% | 380 s | 97.3% |
| Swiped away, iOS starts it again | pass | 99.7% | 98.4% | 256 s | 97.5% |
| Swiped away, iOS does not | pass | 99.7% | 98.6% | 251 s | 72.2% |
| Closed by iOS | pass | 99.8% | 98.8% | 236 s | 95.4% |
| Crash during a save | pass | 99.6% | 98.9% | 236 s | 95.5% |
| iPhone restarted | pass | 99.8% | 99.0% | 236 s | 90.5% |
| Background App Refresh off | pass | 99.6% | 98.0% | 251 s | 78.1% |
| Low Power Mode also stops wake-ups | miss | 98.7% | 6.6% | 414 s | 27.3% |
| Battery runs out | pass | 99.7% | 97.6% | 380 s | 81.1% |
| Permission lowered | pass | 99.8% | 99.0% | 236 s | 85.5% |
| Precise Location off | pass | 99.7% | 97.4% | 254 s | 92.2% |
| Location feed goes silent | pass | 99.7% | 99.0% | 236 s | 94.6% |
| Location feed breaks | miss | 98.7% | 95.4% | 477 s | 96.5% |
| Phone full | pass | 99.7% | 99.0% | 256 s | 98.4% |
| Clock changed by hand | miss | 98.2% | 91.4% | 1643 s | 96.7% |
| Three weeks unopened | pass | 99.7% | 99.5% | 259 s | 97.2% |
| Stopped by the owner | pass | 99.8% | 97.6% | 236 s | 55.4% |
| Everything at once | miss | 99.4% | 94.9% | 341 s | 89.9% |

On ordinary days the newest point was at most a minute old for 98.0% of the time on the move, 96.4% of minutes had the right label, and half of the days had their distance right to within 0.8%, 95% of them to within 3.3%.

A 20 phone set is small, so the misses move around. On earlier unseen sets Low Power Mode, the swiped-away app, a full phone and lowered permission each missed a mark once, either by the worst phone or by made-up trips from indoor jumps. The jumps are fixed since, and the set before this one missed the same four cases. On 100 more phones (seeds 1001 to 1100) Low Power Mode covered 99.3% on average and 95.9% on the worst one.

## Known misses

No mark was moved for these. `sweep.sh` prints them and fails when one falls below 95% on average or 90% on the worst phone. Lost, repeated, out of order or invented points and saving after Stop fail everywhere.

- **lowPower:** averages about 99%, but a phone here and there loses the first minutes of a walk, because the simulated feed wakes up late from a rest. How late a real iPhone is in Low Power Mode is unknown.
- **stoppedByPerson:** tracking is on for only part of the day, so one late wake-up weighs more. After Stop nothing is saved.
- **lowPowerStopsWakes:** assumes that Low Power Mode, which turns Background App Refresh off, also stops iOS from launching the app. Then a closed app stays closed. Nobody has documented this, and [the phone test](../PHONE-TEST.md) checks it. It has no lower limit.
- **streamFails:** breaks the location feed four times a day and often refuses a new one for minutes. No source says iOS does this. It is there to see the tracker come back, which it always did. When the feed breaks while the phone rests, nothing can notice before the next wake-up by iOS.
- **clockMoves:** when someone sets the clock back an hour by hand, points are refused until the clock passes the last saved one. Points from that time carry the wrong hour, so they look out of place. Time zones and daylight saving are fine.
- **everything:** all troubles at once, so one bad phone can miss the mark for the worst run.

The code was also broken on purpose, one fault at a time. The simulation or a unit test noticed all but two: ignoring the motion hint in the day summary, and never retrying a failed start. Both have another path that covers them here.

## Assumptions without a source

The feed resumes 4 to 40 s after a rest ends, sometimes after 200 s, and twice as slowly in Low Power Mode. Indoor jumps are 60 to 380 m for up to 70 s. A save takes 2 KB. Low Power Mode stretches fixes to at most 5 s apart. If a real iPhone behaves differently, these numbers move first.

What iOS does after someone swipes the app away is disputed: [Apple's older guide](https://developer.apple.com/library/archive/documentation/UserExperience/Conceptual/LocationAwarenessPG/CoreLocation/CoreLocation.html) says it launches the app again, [one developer](https://developer.apple.com/forums/thread/826964) drove 30 km without a launch. Both are played.

## What Apple's simulator can't do

It has no battery, Low Power Mode, Motion data or real suspension, it can't swipe an app away, and reports say its wake-ups after about 500 m come far more often than on a phone. The route script therefore requires saved points on screen, after a restart and after permission returns, and only prints what it sees in the background. There, on December 29, 2026, the app kept saving behind another app, and after it was ended mid-drive the simulator started it again and it went on by itself.

## Beside Life360

These are Life360's own words and this simulation's numbers. They are not measurements of the two apps side by side, so none of this shows that Keepsake matches Life360.

| Case | Life360 | Keepsake in the simulation |
| --- | --- | --- |
| Updates on the move | [More often at driving speed, less when still](https://www.life360.com/blog/how-life360-works). No interval is published. | Newest point at most a minute old for 98.0% of the time on the move |
| Low Power Mode | ["Low Power Mode needs to be Off."](https://support.life360.com/hc/en-us/articles/23053384044311-Improve-Location-Accuracy) | 99.2% of owed moving time covered, if iOS keeps waking a closed app. If it doesn't, a closed app stays closed until opened. |
| App swiped away | ["If you close the app completely from the task bar, your location will no longer update"](https://www.life360.com/blog/life360-and-ios7-update-from-the-team), written for iOS 7 and still online | 97.5% of all moving time if iOS starts the app again, 72.2% if it doesn't |
| Not opened for long | ["Open Life360 every two days to prevent the app from entering ‘sleep mode’."](https://support.life360.com/hc/en-us/articles/23053384044311-Improve-Location-Accuracy) | 97.2% of all moving time over three weeks, with the app closed by iOS about once a day |
| Low battery | [Drive detection stops at 10% or less](https://support.life360.com/hc/en-us/articles/23053499870487-Drive-Detection-Analysis) | Recording and drives go on until the phone is off. The phone's last hours count like any others. |
| No internet | [Updates pause until the connection returns](https://www.life360.com/blog/does-life360-work-offline) | Recording doesn't need a connection. Sending is not part of this target. |
| Phone off | [The last known place stays on the map in airplane mode](https://www.life360.com/blog/does-life360-work-offline); nothing was found for a phone that is off | The last saved place stays, with its age |
| Battery use | ["about 10% shorter battery life in a 24-hour period"](https://support.life360.com/hc/en-us/articles/23053716563223-Life360-and-Battery-Usage) | Unknown. Only a phone can measure it. |
| What counts as a drive | [Half a mile and over 15 mph](https://www.life360.com/blog/life360-driver-report-guide) | The same limits |

# One day with one iPhone, beside Life360

A simulator cannot show what iOS does to a closed app, Low Power Mode or the battery. This day can. It needs one iPhone with Life360 already sharing, a second person or device that can see that iPhone in Life360, and a debug build of Keepsake Tracking.

## Before you leave

1. Open `Tracking/KeepsakeTracking.xcodeproj` in Xcode, pick your team and a bundle identifier of your own, and run it on the iPhone. Don't commit those settings.
2. Tap **Start persistent recording**. Set Location to **Always** with **Precise Location** on, and turn on motion recognition.
3. Wait for the first saved point, then tap **Begin phone test**. From here on, start the app from its icon and not from Xcode, because Xcode changes how iOS treats an app.
4. Charge to about 100%, note the time and unplug.

## During the day

Every trip should go at least 1 km. iOS only reacts to a closed app after roughly 500 m, and sometimes a few minutes later.

| Trip | Do this | Life360 comparison |
| --- | --- | --- |
| 1 | Lock the phone and go. Touch neither app. | Halfway, the second person looks at how old your place is in Life360. |
| 2 | Note **Swiped away**, then swipe Keepsake away. Swipe Life360 away too. Lock the phone and go. Open neither app until you have arrived and waited 10 minutes. | The second person notes whether you move, and when. |
| 3 | Turn on Low Power Mode, open Keepsake once, lock the phone and go. | Same as trip 1. |
| 4 | Leave Low Power Mode on. Note **Swiped away**, swipe both apps away, lock the phone and go. This is the hardest case and the one nobody has documented. | Same as trip 2. |
| 5 | Turn Low Power Mode off. Restart the iPhone, unlock it once, open nothing and go. | Same as trip 2. |

Whenever the second person tells you what they see, open Keepsake and use **Note what is happening** to choose **Life360 up to date** or **Life360 behind**. On trips 2, 4 and 5 wait until the end, because opening Keepsake brings it back. In a vehicle, a passenger does the tapping.

Skipping trips is fine. Trips 2 and 4 matter most.

## In the evening

Tap **Show result**. It holds no places and answers these:

| Line in the result | Good | Bad |
| --- | --- | --- |
| Swiped away at … | iOS started it again within about 10 minutes of leaving | It stayed closed until it was opened by hand |
| Gaps over 2 minutes next to movement | None on trips 1 and 3 | Any on trip 1, or several on trip 3 |
| App starts | “by iOS” is at least 1 after trips 2, 4 and 5 | Only “by hand” |
| Life360 up to date / behind | Keepsake's newest point is no older than what Life360 showed | Keepsake is older |

The battery line covers the whole phone. For Keepsake alone, look in Settings > Battery at the end of the day and compare its share with Life360's there.

**Share result, no places** sends only that text. **Share full log, with your real places** sends every place of the day, so send it only to someone you would tell where you live, and never put it in this repository. **Erase test** removes it from the phone.

One day on one iPhone shows what can happen, not how often. If trip 2 or 4 fails, repeat it once before deciding anything.

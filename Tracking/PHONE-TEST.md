# One day with Keepsake on an iPhone, beside Life360

A simulator cannot show what iOS does to a closed app, Low Power Mode or the battery, and it never opened a link from a real email. This day does both. It needs one iPhone with Life360 already sharing, a second person or device that can see that iPhone in Life360, and a Mac with Xcode 26 or later.

The second person in Keepsake can be someone else's iPhone or the simulator on your Mac.

## Once: let the sign-in link lead back to Keepsake

Keepsake uses the email that Supabase sends by itself, and the link in it signs you in. In the Supabase dashboard open **Authentication > URL Configuration**, add `keepsake://sign-in` under **Redirect URLs** and save. Nothing else needs changing.

That built-in email has limits. Supabase sends it only to members of the project's team, at most two an hour for the whole project, and can change that without notice. So a second person who isn't on the team needs the sender described at the end of this page.

A free project goes to sleep after about a week without use. If the app can't reach it, open the project in the dashboard and wake it.

## Once: put Keepsake on the iPhone

1. Check out the branch of the joined app. Copy `Configuration/Backend.xcconfig.example` to `Configuration/Backend.xcconfig` and fill in the project's address, its publishable key, your Apple team and a bundle identifier of your own. Git ignores that file.
2. Open `Tracking/KeepsakeTracking.xcodeproj`, connect the iPhone, choose it at the top and press Run. The first time, iOS asks you to turn on Developer Mode, and with a free Apple account also to trust yourself under **Settings > General > VPN & Device Management**. With a free account the app stops opening after 7 days until you run it again.
3. Press Stop in Xcode and open Keepsake from its icon. From here on never start it from Xcode, because Xcode changes how iOS treats an app.

## Once: the two of you in one group

1. Enter your email in Keepsake and ask for a link. Use only the newest email, because asking again makes the earlier link stop working.
   - **Reading it on that iPhone:** tap the link. If iOS asks whether to open Keepsake, agree.
   - **Reading it on a computer:** don't open the link, because it works only once. Right-click it, copy it, and paste it into Keepsake with the **Paste** button. With Handoff on, what you copy on a Mac can be pasted on your iPhone.

   Then enter your name.
2. Make a group and read the invite code to the second person. They sign in on their iPhone, or in the simulator on your Mac, and join with it.
3. On your iPhone open **Settings > Location Sharing** in Keepsake and turn sharing on. Allow location, then choose **Change to Always Allow** when iOS asks, and allow motion. The second person does the same if they want to be seen.
4. Both of you open the map. Each should see the other within about 10 seconds.

## Before you leave

1. In Keepsake open **Settings > Location Sharing > Location precision**. Check that it is recording and has a saved point, then tap **Begin phone test**.
2. Charge to about 100%, note the time and unplug.

## During the day

Every trip should go at least 1 km. iOS only reacts to a closed app after roughly 500 m, and sometimes a few minutes later.

| Trip | Do this | The second person compares |
| --- | --- | --- |
| 1 | Lock the phone and go. Touch neither app. | Halfway: how old is your place in Keepsake, and in Life360? |
| 2 | Note **Swiped away**, then swipe Keepsake away. Swipe Life360 away too. Lock the phone and go. Open neither app until you have arrived and waited 10 minutes. | In which app do you move, and when? |
| 3 | Turn on Low Power Mode, open Keepsake once, lock the phone and go. | Same as trip 1. |
| 4 | Leave Low Power Mode on. Note **Swiped away**, swipe both apps away, lock the phone and go. This is the hardest case and the one nobody has documented. | Same as trip 2. |
| 5 | Turn Low Power Mode off. Restart the iPhone, unlock it once, open nothing and go. | Same as trip 2. |
| 6 | Turn on Airplane Mode and leave Location Services on. Lock the phone, go, and turn Airplane Mode off when you arrive. Open nothing for 10 minutes. | You stand still in both apps. Then, does the whole way appear in **View day** without a hole? |

Whenever the second person tells you what they see, open Keepsake and use **Note what is happening** to choose **Life360 up to date** or **Life360 behind**. On trips 2, 4, 5 and 6 wait until the end, because opening Keepsake brings it back. In a vehicle, a passenger does the tapping.

Skipping trips is fine. Trips 2 and 4 matter most.

Once during the day, turn sharing off for 10 minutes while you walk, then on again. The second person should see you as paused, and those 10 minutes should never show up in your day on their phone.

## In the evening

Tap **Show result**. It holds no places and answers these:

| Line in the result | Good | Bad |
| --- | --- | --- |
| Swiped away at … | iOS started it again within about 10 minutes of leaving | It stayed closed until it was opened by hand |
| Gaps over 2 minutes next to movement | None on trips 1, 3 and 6 | Any on trip 1, or several on trip 3 |
| App starts | “by iOS” is at least 1 after trips 2, 4 and 5 | Only “by hand” |
| Life360 up to date / behind | Keepsake's newest point is no older than what Life360 showed | Keepsake is older |

Then compare **View day** on both phones: the trips should be the same, and walking and driving told apart.

The battery line covers the whole phone. For Keepsake alone, look in Settings > Battery at the end of the day and compare its share with Life360's there.

**Share result, no places** sends only that text. **Share full log, with your real places** sends every place of the day, so send it only to someone you would tell where you live, and never put it in this repository. **Erase test** removes it from the phone.

One day on one iPhone shows what can happen, not how often. If trip 2 or 4 fails, repeat it once before deciding anything.

## Later: an email sender of your own, for people outside the team

1. An email account as the sender is enough for a family. In a Google account, turn on 2-Step Verification and make an **app password** for Keepsake.
2. In the Supabase dashboard open **Authentication > Emails > SMTP Settings** and turn on custom SMTP. Sender and username are the Gmail address, the host is `smtp.gmail.com`, the port is `465`, the password is the app password.
3. Links keep working as they are. To send a code to type as well, open **Authentication > Emails > Templates**, and add `<p>Or enter this code in Keepsake: {{ .Token }}</p>` to both **Magic link or OTP** and **Confirm sign up**.

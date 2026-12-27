# Watchu deep robot, group: flip
App: com.watchu.timer versionName=1.46 versionCode=59
Screen: 1080x2340, density 440, picture tools: yes

## First start
- screenshot: 01-first-launch.jpg
- NOT FOUND: Got it
- tapped: Next (guide step 1)
- screenshot: 02-guide-step-1.jpg
- NOT FOUND: Got it
- tapped: Next (guide step 2)
- screenshot: 03-guide-step-2.jpg
- NOT FOUND: Got it
- tapped: Next (guide step 3)
- screenshot: 04-guide-step-3.jpg
- NOT FOUND: Got it
- tapped: Next (guide step 4)
- screenshot: 05-guide-step-4.jpg
- NOT FOUND: Got it
- tapped: Next (guide step 5)
- screenshot: 06-guide-step-5.jpg
- tapped: Got it
- screenshot: 07-after-guide.jpg
- ✅ PASS: first start: guide done, main screen with 4 tabs shows

## Flip look: bubble tests and every option
- tapped: tab Timer
- tapped: mode Timer
- tapped: quick chip 5m
- tapped: tab Style
- tapped: Look Flip
- not shown (fine): More style options
- tapped: Start floating timer
- floating service (after start): RUNNING
- ✅ PASS: Flip: floating timer starts
- screenshot: 08-Flip-bubble.jpg
- ✅ PASS: Flip: the bubble changes while it runs
- ✅ PASS: Flip: tapping the bubble pauses it (it stands still)
- screenshot: 09-Flip-paused.jpg
- ❌ FAIL: Flip: tapping again resumes it
- screenshot: 10-Flip-after-hold.jpg
- ❌ FAIL: Flip: holding the bubble resets it, and one tap starts it again
- (picture difference, after hold against the first picture: 0 pixels)
- tapped: tab Style

### Every option on: Flip Style page, bubble at the top
- (the app was not in front before the sweep of Flip Style page, bubble at the top, it was com.google.android.apps.nexuslauncher; opening it)
- screenshot: 11-sweep-start-flip-style-page-bubble-a.jpg
- columns found: [(0, 736, 1080, 1850)], app screen: com.google.android.apps.nexuslauncher.NexusLauncherActivity
- after scrolling to the top the front window is: com.google.android.apps.nexuslauncher
- tap 'Thin' at (320,1337)
- ↗️ left the app (com.google.android.apps.nexuslauncher) after tapping 'Thin'; pressing Back
- tap 'Your name' at (540,892)
- ↗️ left the app (com.google.android.apps.nexuslauncher) after tapping 'Your name'; pressing Back
- tap 'Skip' at (656,1031)
- ↗️ left the app (com.google.android.apps.nexuslauncher) after tapping 'Skip'; pressing Back
- tap 'Timer is running' at (540,1436)
- ↗️ left the app (com.google.android.apps.nexuslauncher) after tapping 'Timer is running'; pressing Back
- (bubble window not found in the window list; using the default start position)
- tap 'Resume' at (890,1399)
- ↗️ left the app (com.google.android.apps.nexuslauncher) after tapping 'Resume'; pressing Back
- tap '5 min' at (159,1739)
- ↗️ left the app (com.google.android.apps.nexuslauncher) after tapping '5 min'; pressing Back
- tap 'Timer is running' at (540,994)
- ↗️ left the app (com.google.android.apps.nexuslauncher) after tapping 'Timer is running'; pressing Back
- (bubble window not found in the window list; using the default start position)
- tap 'Start 05:00 timer' at (540,1764)
- ↗️ left the app (com.google.android.apps.nexuslauncher) after tapping 'Start 05:00 timer'; pressing Back
- tap '15 min' at (412,1297)
- ↗️ left the app (com.google.android.apps.nexuslauncher) after tapping '15 min'; pressing Back
- tap '25 min' at (666,1297)
- ↗️ left the app (com.google.android.apps.nexuslauncher) after tapping '25 min'; pressing Back
- tap '45 min' at (920,1297)
- ↗️ left the app (com.google.android.apps.nexuslauncher) after tapping '45 min'; pressing Back
- tap 'View stats →' at (907,1530)
- ↗️ left the app (com.google.android.apps.nexuslauncher) after tapping 'View stats →'; pressing Back
- not shown (fine): (last) Discard
- 12 options tapped on this page
- tapped: tab Style
- tapped: Look Flip (again)

### Every option on: Flip Style page, bubble moved down
- (the app was not in front before the sweep of Flip Style page, bubble moved down, it was com.google.android.apps.nexuslauncher; opening it)
- screenshot: 12-sweep-start-flip-style-page-bubble-m.jpg
- columns found: [(0, 736, 1080, 1850)], app screen: com.google.android.apps.nexuslauncher.NexusLauncherActivity
- after scrolling to the top the front window is: com.google.android.apps.nexuslauncher
- tap 'Digital' at (935,1337)
- ↗️ left the app (com.google.android.apps.nexuslauncher) after tapping 'Digital'; pressing Back
- tap 'Timer is running' at (540,994)
- ↗️ left the app (com.google.android.apps.nexuslauncher) after tapping 'Timer is running'; pressing Back
- (bubble window not found in the window list; using the default start position)
- tap 'Resume' at (890,1514)
- ↗️ left the app (com.google.android.apps.nexuslauncher) after tapping 'Resume'; pressing Back
- tap '5 min' at (159,1297)
- ↗️ left the app (com.google.android.apps.nexuslauncher) after tapping '5 min'; pressing Back
- tap '15 min' at (412,1297)
- ↗️ left the app (com.google.android.apps.nexuslauncher) after tapping '15 min'; pressing Back
- tap '25 min' at (666,1297)
- ↗️ left the app (com.google.android.apps.nexuslauncher) after tapping '25 min'; pressing Back
- tap '45 min' at (920,1297)
- ↗️ left the app (com.google.android.apps.nexuslauncher) after tapping '45 min'; pressing Back
- tap 'View stats →' at (907,1530)
- ↗️ left the app (com.google.android.apps.nexuslauncher) after tapping 'View stats →'; pressing Back
- not shown (fine): (last) Discard
- 8 options tapped on this page
- tapped: tab Style
- tapped: Stop floating timer
- tapped: tab Timer
- tapped: mode Clock
- tapped: tab Style
- not shown (fine): More style options
- tapped: Start floating timer
- floating service (after start): RUNNING

### Every option on: Flip Style page in Clock mode
- (the app was not in front before the sweep of Flip Style page in Clock mode, it was com.google.android.apps.nexuslauncher; opening it)
- screenshot: 13-sweep-start-flip-style-page-in-clock.jpg
- columns found: [(0, 736, 1080, 1850)], app screen: com.google.android.apps.nexuslauncher.NexusLauncherActivity
- after scrolling to the top the front window is: com.google.android.apps.nexuslauncher
- tap 'Digital' at (935,1337)
- ↗️ left the app (com.google.android.apps.nexuslauncher) after tapping 'Digital'; pressing Back
- tap 'Timer is running' at (540,994)
- ↗️ left the app (com.google.android.apps.nexuslauncher) after tapping 'Timer is running'; pressing Back
- (bubble window not found in the window list; using the default start position)
- tap 'Start clock' at (540,1551)
- ↗️ left the app (com.google.android.apps.nexuslauncher) after tapping 'Start clock'; pressing Back
- tap '5 min' at (159,1297)
- ↗️ left the app (com.google.android.apps.nexuslauncher) after tapping '5 min'; pressing Back
- tap '15 min' at (412,1297)
- ↗️ left the app (com.google.android.apps.nexuslauncher) after tapping '15 min'; pressing Back
- tap '25 min' at (666,1297)
- ↗️ left the app (com.google.android.apps.nexuslauncher) after tapping '25 min'; pressing Back
- tap '45 min' at (920,1297)
- ↗️ left the app (com.google.android.apps.nexuslauncher) after tapping '45 min'; pressing Back
- tap 'View stats →' at (907,1530)
- ↗️ left the app (com.google.android.apps.nexuslauncher) after tapping 'View stats →'; pressing Back
- 8 options tapped on this page
- tapped: tab Style
- tapped: Stop floating timer
- tapped: tab Timer
- tapped: mode Timer (back)

## Crash check
- no crash and no ANR in the log

## Summary
- ✅ passed: 4   ❌ failed: 2   ⚠️ to check: 0   💥 crashes: 0   ↗️ left the app: 28
- taps made: 28, pictures: 13, minutes used: 14

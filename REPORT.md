# Watchu deep robot, group: core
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

## A 5-minute timer, start to finish
- tapped: tab Timer
- tapped: mode Timer
- tapped: quick chip 5m
- ✅ PASS: 5m chip sets 5 min 0 sec (screen shows ['5 min', '0 sec'])
- ✅ PASS: minus on Minutes gives 4 min (shows ['4 min'])
- ✅ PASS: plus on Seconds gives 5 sec (shows ['5 sec'])
- ✅ PASS: typing 6 in the Minutes box gives 6 min (shows ['6 min'])
- tapped: quick chip 5m again
- screenshot: 08-timer-5min-ready.jpg
- tapped: Start floating timer
- floating service (after start): RUNNING
- ✅ PASS: Start floating timer: the timer service is running
- screenshot: 09-timer-after-start-app-goes-away.jpg
- ✅ PASS: back in the app, the bar says Stop floating timer
- screenshot: 10-timer-5min-running.jpg
- screenshot: 11-5-minute timer-bubble.jpg
- ✅ PASS: 5-minute timer: the bubble changes while it runs
- ✅ PASS: 5-minute timer: tapping the bubble pauses it (it stands still)
- screenshot: 12-5-minute timer-paused.jpg
- ✅ PASS: 5-minute timer: tapping again resumes it
- screenshot: 13-5-minute timer-after-hold.jpg
- ✅ PASS: 5-minute timer: holding the bubble resets it, and one tap starts it again
- (picture difference, after hold against the first picture: 538 pixels)
- ✅ PASS: 5-minute timer: the bubble can be dragged to another place
- screenshot: 14-5-minute timer-dragged.jpg
- floating service (after dropping on the delete zone): NOT running
- ✅ PASS: 5-minute timer: dropping the bubble on the delete zone stops the timer
- screenshot: 15-5-minute timer-after-delete.jpg
- ✅ PASS: after the delete zone, the bar says Start floating timer again

## A 10-second timer runs out
- tapped: tab Timer
- tapped: mode Timer
- finish test: timer set to ['0 min', '10 sec']
- tapped: Start floating timer
- floating service (after start): RUNNING
- screenshot: 16-finish-after.jpg
- reading the bubble after the finish: — Om | — Om
- ✅ PASS: 10-second timer: the bubble looks different once the time is up
- ⚠️ CHECK: 10-second timer: did not read the word DONE on the bubble (see photo)
- floating service (after the timer finished): RUNNING
- (the service is still running after the finish)
- sound check (best guess): AudioAttributes: usage=USAGE_ALARM content=CONTENT_TYPE_UNKNOWN flags=0x800 tags= bundle=null forVolume: true stream: STREAM_ALARM(4)
- notifications seen: NotificationRecord(0x094db1ac: pkg=com.watchu.timer user=UserHandle{0} id=1 tag=null importance=2 key=0|com.watchu.timer|1|null|10192: Notification(channel=watchu_timer shortcut=null contentView=null vibrate=null sound=null defaults=0x0 flags=0x6a color=0x00000000 actions=2 vis=PRIVATE))       opPkg
- tapped: tab Style
- tapped: Stop floating timer

## Stopwatch
- tapped: tab Timer
- tapped: mode Stopwatch
- ✅ PASS: Stopwatch mode explains itself on screen
- tapped: Start floating timer
- floating service (after start): RUNNING
- screenshot: 17-Stopwatch-bubble.jpg
- ✅ PASS: Stopwatch: the bubble changes while it runs
- ✅ PASS: Stopwatch: tapping the bubble pauses it (it stands still)
- screenshot: 18-Stopwatch-paused.jpg
- ✅ PASS: Stopwatch: tapping again resumes it
- screenshot: 19-Stopwatch-after-hold.jpg
- ✅ PASS: Stopwatch: holding the bubble resets it, and one tap starts it again
- (picture difference, after hold against the first picture: 63 pixels)
- tapped: tab Style
- tapped: Stop floating timer

## Pomodoro
- tapped: tab Timer
- tapped: mode Pomodoro
- screenshot: 20-pomodoro-page.jpg
- Pomodoro values now: ['1 min', '1 min', '1 min']
- tapped: Start floating timer
- floating service (after start): RUNNING
- screenshot: 21-pomodoro-focus.jpg
- reading the bubble (focus): — im FOCUS 1/4 | — im FOCUS 1/4
- screenshot: 22-pomodoro-after-focus.jpg
- reading the bubble (after 66 s): IETAP TO START | 1ETAP TO START
- ✅ PASS: Pomodoro: the bubble changed after the 1-minute focus time
- ✅ PASS: Pomodoro: after the focus time the bubble offers the break (reads: IETAP TO START | 1ETAP TO START)
- tapped: tab Style
- tapped: Stop floating timer

## Clock mode
- tapped: tab Timer
- tapped: mode Clock
- tapped: Show seconds
- tapped: 24-hour clock
- screenshot: 23-clock-settings.jpg
- tapped: Start floating timer
- floating service (after start): RUNNING
- clock test: the pretend phone says 10:40; bubble reads: — 10:40 | — 10:40
- screenshot: 24-clock-bubble.jpg
- ✅ PASS: Clock mode: the bubble shows the right time (10:40)
- tapped: tab Style
- tapped: Stop floating timer
- tapped: tab Timer
- tapped: mode Timer (back)

## Killed mid-timer, then Resume
- tapped: tab Timer
- tapped: mode Timer
- tapped: quick chip 5m
- tapped: Start floating timer
- floating service (after start): RUNNING
- tapped: tab Timer
- screenshot: 25-resume-card.jpg
- ❌ FAIL: after the app is killed mid-timer, an 'Unfinished timer' card shows
- not shown (fine): Resume
- ⚠️ CHECK: no Resume button found on the Unfinished timer card

## Timer tab, every option in every mode
- tapped: tab Style
- not shown (fine): Stop floating timer
- tapped: tab Timer
- tapped: mode Timer
- screenshot: 26-timer-tab-timer.jpg

### Every option on: Timer tab, mode Timer
- (the app was not in front before the sweep of Timer tab, mode Timer, it was com.google.android.apps.nexuslauncher; opening it)
- screenshot: 27-sweep-start-timer-tab-mode-timer.jpg
- columns found: [(0, 290, 1080, 1850)], app screen: com.google.android.apps.nexuslauncher.NexusLauncherActivity
- after scrolling to the top the front window is: com.google.android.apps.nexuslauncher
- tap 'LIVE PREVIEW' at (540,508)
- ↗️ left the app (com.google.android.apps.nexuslauncher) after tapping 'LIVE PREVIEW'; pressing Back
- tap 'Your name' at (540,892)
- ↗️ left the app (com.google.android.apps.nexuslauncher) after tapping 'Your name'; pressing Back
- tap 'Skip' at (656,1031)
- ↗️ left the app (com.google.android.apps.nexuslauncher) after tapping 'Skip'; pressing Back
- tap 'Start 05:00 timer' at (540,1551)
- ↗️ left the app (com.google.android.apps.nexuslauncher) after tapping 'Start 05:00 timer'; pressing Back
- tap 'Timer is running' at (540,1551)
- ↗️ left the app (com.google.android.apps.nexuslauncher) after tapping 'Timer is running'; pressing Back
- tap 'Resume' at (890,1514)
- ↗️ left the app (com.google.android.apps.nexuslauncher) after tapping 'Resume'; pressing Back
- tap 'Timer is running' at (540,994)
- ↗️ left the app (com.google.android.apps.nexuslauncher) after tapping 'Timer is running'; pressing Back
- tap 'Start 05:00 timer' at (540,1764)
- ↗️ left the app (com.google.android.apps.nexuslauncher) after tapping 'Start 05:00 timer'; pressing Back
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
- 13 options tapped on this page
- tapped: tab Timer
- tapped: mode Stopwatch
- screenshot: 28-timer-tab-stopwatch.jpg

### Every option on: Timer tab, mode Stopwatch
- (the app was not in front before the sweep of Timer tab, mode Stopwatch, it was com.google.android.apps.nexuslauncher; opening it)
- screenshot: 29-sweep-start-timer-tab-mode-stopwatch.jpg
- columns found: [(0, 290, 1080, 1850)], app screen: com.google.android.apps.nexuslauncher.NexusLauncherActivity
- after scrolling to the top the front window is: com.google.android.apps.nexuslauncher
- tap 'LIVE PREVIEW' at (540,508)
- ↗️ left the app (com.google.android.apps.nexuslauncher) after tapping 'LIVE PREVIEW'; pressing Back
- tap 'Timer is running' at (540,1551)
- ↗️ left the app (com.google.android.apps.nexuslauncher) after tapping 'Timer is running'; pressing Back
- (bubble window not found in the window list; using the default start position)
- tap 'Resume' at (890,1514)
- ↗️ left the app (com.google.android.apps.nexuslauncher) after tapping 'Resume'; pressing Back
- tap 'Timer is running' at (540,994)
- ↗️ left the app (com.google.android.apps.nexuslauncher) after tapping 'Timer is running'; pressing Back
- (bubble window not found in the window list; using the default start position)
- tap 'Start stopwatch' at (540,1764)
- ↗️ left the app (com.google.android.apps.nexuslauncher) after tapping 'Start stopwatch'; pressing Back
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
- 10 options tapped on this page
- tapped: tab Timer
- tapped: mode Pomodoro
- screenshot: 30-timer-tab-pomodoro.jpg

### Every option on: Timer tab, mode Pomodoro
- (the app was not in front before the sweep of Timer tab, mode Pomodoro, it was com.google.android.apps.nexuslauncher; opening it)
- screenshot: 31-sweep-start-timer-tab-mode-pomodoro.jpg
- columns found: [(0, 290, 1080, 1850)], app screen: com.google.android.apps.nexuslauncher.NexusLauncherActivity
- after scrolling to the top the front window is: com.google.android.apps.nexuslauncher
- tap 'LIVE PREVIEW' at (540,508)
- ↗️ left the app (com.google.android.apps.nexuslauncher) after tapping 'LIVE PREVIEW'; pressing Back
- tap 'Timer is running' at (540,1551)
- ↗️ left the app (com.google.android.apps.nexuslauncher) after tapping 'Timer is running'; pressing Back
- (bubble window not found in the window list; using the default start position)
- tap 'Resume' at (890,1533)
- ↗️ left the app (com.google.android.apps.nexuslauncher) after tapping 'Resume'; pressing Back
- tap 'Timer is running' at (540,994)
- ↗️ left the app (com.google.android.apps.nexuslauncher) after tapping 'Timer is running'; pressing Back
- (bubble window not found in the window list; using the default start position)
- tap 'Start 01:00 focus' at (540,1802)
- ↗️ left the app (com.google.android.apps.nexuslauncher) after tapping 'Start 01:00 focus'; pressing Back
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
- 10 options tapped on this page
- tapped: tab Timer
- tapped: mode Clock
- screenshot: 32-timer-tab-clock.jpg

### Every option on: Timer tab, mode Clock
- (the app was not in front before the sweep of Timer tab, mode Clock, it was com.google.android.apps.nexuslauncher; opening it)
- screenshot: 33-sweep-start-timer-tab-mode-clock.jpg
- columns found: [(0, 290, 1080, 1850)], app screen: com.google.android.apps.nexuslauncher.NexusLauncherActivity
- after scrolling to the top the front window is: com.google.android.apps.nexuslauncher
- tap '24-hour clock' at (928,1259)
- ↗️ left the app (com.google.android.apps.nexuslauncher) after tapping '24-hour clock'; pressing Back
- tap 'Timer is running' at (540,1551)
- ↗️ left the app (com.google.android.apps.nexuslauncher) after tapping 'Timer is running'; pressing Back
- (bubble window not found in the window list; using the default start position)
- tap 'Start clock' at (540,1551)
- ↗️ left the app (com.google.android.apps.nexuslauncher) after tapping 'Start clock'; pressing Back
- tap 'Timer is running' at (540,994)
- ↗️ left the app (com.google.android.apps.nexuslauncher) after tapping 'Timer is running'; pressing Back
- (bubble window not found in the window list; using the default start position)
- (bubble window not found in the window list; using the default start position)
- tap 'Start clock' at (540,994)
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
- 10 options tapped on this page
- tapped: tab Timer
- tapped: mode Timer (back)
- tap 'small button Sound' at (121,1949)
- ↗️ left the app (com.google.android.apps.nexuslauncher) after tapping 'small button Sound'; pressing Back
- tap 'small button Sound' at (121,1949)
- ↗️ left the app (com.google.android.apps.nexuslauncher) after tapping 'small button Sound'; pressing Back
- tap 'small button Vibration' at (303,1949)
- ↗️ left the app (com.google.android.apps.nexuslauncher) after tapping 'small button Vibration'; pressing Back
- tap 'small button Vibration' at (303,1949)
- ↗️ left the app (com.google.android.apps.nexuslauncher) after tapping 'small button Vibration'; pressing Back

## Desk mode
- tapped: tab Home
- tapped: Desk mode button
- screenshot: 34-desk-warning.jpg
- tapped: Start desk mode
- tapped: Got it (Android hint)
- screenshot: 35-desk-running.jpg
- ✅ PASS: Desk mode: the clock keeps time (the picture changes within a minute)
- Desk tap test: picture after the tap changed by 10.5%, still for 4 s afterwards: no
- screenshot: 36-desk-after-hold.jpg
- screenshot: 37-desk-empty-space.jpg

### Every option on: Desk mode buttons
- (the app was not in front before the sweep of Desk mode buttons, it was com.google.android.apps.nexuslauncher; opening it)
- screenshot: 38-sweep-start-desk-mode-buttons.jpg
- columns found: [(0, 234, 1080, 2059)], app screen: com.google.android.apps.nexuslauncher.NexusLauncherActivity
- after scrolling to the top the front window is: com.google.android.apps.nexuslauncher
- tap 'Today 16 m of 3 h
One more round. That i' at (540,1040)
- ↗️ left the app (com.google.android.apps.nexuslauncher) after tapping 'Today 16 m of 3 h
One more round. That i'; pressing Back
- tap 'Timer is running' at (540,1551)
- ↗️ left the app (com.google.android.apps.nexuslauncher) after tapping 'Timer is running'; pressing Back
- (bubble window not found in the window list; using the default start position)
- tap 'Resume' at (890,1514)
- ↗️ left the app (com.google.android.apps.nexuslauncher) after tapping 'Resume'; pressing Back
- tap '5 min' at (159,1854)
- ↗️ left the app (com.google.android.apps.nexuslauncher) after tapping '5 min'; pressing Back
- tap '15 min' at (412,1854)
- ↗️ left the app (com.google.android.apps.nexuslauncher) after tapping '15 min'; pressing Back
- tap '25 min' at (666,1854)
- ↗️ left the app (com.google.android.apps.nexuslauncher) after tapping '25 min'; pressing Back
- tap '45 min' at (920,1854)
- ↗️ left the app (com.google.android.apps.nexuslauncher) after tapping '45 min'; pressing Back
- tap 'View stats →' at (907,2051)
- ↗️ left the app (com.google.android.apps.nexuslauncher) after tapping 'View stats →'; pressing Back
- tap 'Timer is running' at (540,994)
- ↗️ left the app (com.google.android.apps.nexuslauncher) after tapping 'Timer is running'; pressing Back
- (bubble window not found in the window list; using the default start position)
- tap 'Start 45:00 timer' at (540,1764)
- ↗️ left the app (com.google.android.apps.nexuslauncher) after tapping 'Start 45:00 timer'; pressing Back
- tap 'View stats →' at (907,1530)
- ↗️ left the app (com.google.android.apps.nexuslauncher) after tapping 'View stats →'; pressing Back
- not shown (fine): (last) Discard
- 11 options tapped on this page

## Screen turned sideways
- screenshot: 39-rotated-home.jpg
- NOT FOUND: tab Style (rotated)
- screenshot: 40-rotated-style.jpg
- floating service (after rotating): RUNNING
- ✅ PASS: screen turned sideways and back without a crash

## Crash check
- no crash and no ANR in the log

## Summary
- ✅ passed: 25   ❌ failed: 1   ⚠️ to check: 2   💥 crashes: 0   ↗️ left the app: 58
- taps made: 58, pictures: 40, minutes used: 33

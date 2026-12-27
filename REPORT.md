# Watchu deep robot, group: digital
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

## Digital look: bubble tests and every option
- tapped: tab Timer
- tapped: mode Timer
- tapped: quick chip 5m
- tapped: tab Style
- tapped: Look Digital
- tapped: More style options
- tapped: Start floating timer
- floating service (after start): RUNNING
- ✅ PASS: Digital: floating timer starts
- screenshot: 08-Digital-bubble.jpg
- ✅ PASS: Digital: the bubble changes while it runs (6 seconds apart)
- ✅ PASS: Digital: tapping the bubble pauses it (still for 5 seconds)
- ✅ PASS: Digital: tapping again resumes it
- ✅ PASS: Digital: holding the bubble restarts it (looks like the start again)
- screenshot: 09-Digital-after-hold.jpg
- tapped: tab Style

### Every option on: Digital Style page, bubble at the top
- screenshot: 10-sweep-start-digital-style-page-bubbl.jpg
- columns found: [(0, 737, 1080, 1850)], app screen: com.floaty.timer.MainActivity
- after scrolling to the top the front window is: com.watchu.timer
- tap 'Digital' at (355,1363)
- tap 'Analog' at (628,1363)
- tap 'Flip' at (901,1084)
- tap 'Thin' at (320,1337)
- tap 'Regular' at (525,1337)
- tap 'Bold' at (730,1337)
- tap 'Digital' at (935,1337)
- tap 'Custom colour…' at (390,1707)
- tap 'Off' at (300,1825)
- tap 'Thin' at (463,1825)
- tap 'Metal' at (627,1825)
- tap 'Gold' at (791,1825)
- tap 'Silver' at (955,1825)
- tap '+  Save current look' at (420,1210)
- tap 'Look 1' at (309,1209)
- tap '✕' at (413,1209)
- tap 'Card' at (292,1464)
- tap 'Digits' at (470,1464)
- tap 'Background' at (710,1464)
- tap 'Auto' at (293,1585)
- tap 'chip@1+5' at (233,1585)
- tap 'chip@2+5' at (233,1585)
- tap 'chip@3+5' at (233,1585)
- tap 'chip@4+5' at (233,1585)
- tap 'chip@5+5' at (233,1585)
- tap 'chip@6+5' at (233,1585)
- tap 'Close picker' at (358,909)
- tap 'Off' at (320,1359)
- tap 'Thin' at (525,1359)
- tap 'Medium' at (730,1359)
- tap 'Thick' at (935,1359)
- tap 'Blink' at (355,1497)
- tap 'Steady' at (628,1497)
- tap 'Off' at (901,1497)
- tap 'Card' at (292,829)
- tap 'Digits' at (470,829)
- tap 'Background' at (710,829)
- tap 'Auto' at (293,950)
- tap 'chip@1+5' at (233,950)
- tap 'chip@2+5' at (233,950)
- tap 'chip@3+5' at (233,950)
- tap 'chip@4+5' at (233,950)
- tap 'chip@5+5' at (233,950)
- tap 'chip@6+5' at (233,950)
- tap 'Custom colour…' at (390,1072)
- tap 'Close picker' at (358,1072)
- tap 'Dim' at (355,1221)
- tap 'Off' at (901,1221)
- tap 'Off' at (423,1359)
- tap 'Last 10%' at (832,1359)
- tap 'Auto' at (293,950)
- tap 'chip@1+5' at (233,950)
- tap 'chip@2+5' at (233,950)
- tap 'chip@3+5' at (233,950)
- tap 'chip@4+5' at (233,950)
- tap 'chip@5+5' at (233,950)
- tap 'chip@6+5' at (233,950)
- tapped: (last) Reset Flip style
- not shown (fine): (last) Clear
- tapped: (last) Reset Flip style
- 61 options tapped on this page
- ℹ️ no visible change after tapping (an option that was already selected shows nothing): Auto, Dim, Look 1, Off, Silver, chip@2+5, chip@3+5, chip@4+5, chip@5+5, chip@6+5
- ⚠️ CHECK: the page changed but the real floating timer did not: Background, Close picker, Custom colour…, Digits, ✕

### Every option on: Digital Style page, bubble moved down
- screenshot: 11-sweep-start-digital-style-page-bubbl.jpg
- columns found: [(0, 736, 1080, 1850)], app screen: com.floaty.timer.MainActivity
- after scrolling to the top the front window is: com.watchu.timer
- tap 'Digital' at (355,1083)
- tap 'Flip' at (901,1363)
- tap 'Analog' at (628,1083)
- tap 'Dark' at (423,1222)
- tap 'Light' at (832,1222)
- tap 'Mechanical' at (832,1360)
- tap 'More style options  ▾' at (251,1837)
- tap 'Countdown' at (423,1135)
- tap 'More style options  ▾' at (251,1630)
- tap 'Bauhaus' at (369,1257)
- tap 'Railway' at (687,1257)
- tap 'Studio' at (945,1257)
- tap 'Pilot' at (674,1257)
- tap 'Chrono' at (384,1257)
- tap 'Focus' at (319,1257)
- tap 'Heritage' at (593,1257)
- 18 options tapped on this page
- ℹ️ no visible change after tapping (an option that was already selected shows nothing): Dark
- tapped: tab Style
- tapped: Stop floating timer
- tapped: tab Timer
- tapped: mode Clock
- tapped: tab Style
- not shown (fine): More style options
- not shown (fine): Start floating timer

### Every option on: Digital Style page in Clock mode
- screenshot: 12-sweep-start-digital-style-page-in-cl.jpg
- columns found: [(0, 1094, 1080, 1850)], app screen: com.floaty.timer.MainActivity
- after scrolling to the top the front window is: com.watchu.timer
- 0 options tapped on this page
- tapped: tab Style
- tapped: Stop floating timer
- tapped: tab Timer
- tapped: mode Timer (back)

## Crash check
- no crash and no ANR in the log

## Summary
- ✅ passed: 6   ❌ failed: 0   ⚠️ to check: 1   💥 crashes: 0   ↗️ left the app: 0
- taps made: 79, pictures: 12, minutes used: 16

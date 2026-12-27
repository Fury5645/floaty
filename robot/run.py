#!/usr/bin/env python3
"""Watchu robot: walks through the app on a pretend Android phone and takes screenshots.

It only looks. It never taps Reset, Share, Download or anything that changes data outside the app.
Results: PNG screenshots, REPORT.md and logcat.txt in the folder given by ROBOT_OUT.
"""
import os
import re
import subprocess
import sys
import time
import xml.etree.ElementTree as ET

PKG = "com.watchu.timer"
OUT = os.environ.get("ROBOT_OUT", "robot-out")
os.makedirs(OUT, exist_ok=True)

report = []
shots = 0
missing = 0
W, H = 1080, 1920


def adb(*args, timeout=90):
    try:
        r = subprocess.run(["adb", *args], capture_output=True, text=True, timeout=timeout)
        return r.stdout
    except Exception as e:  # keep going whatever happens
        report.append("- ERROR running adb %s: %s" % (" ".join(args), e))
        return ""


def note(line):
    print(line, flush=True)
    report.append(line)


def screen_size():
    global W, H
    m = re.search(r"(\d+)x(\d+)", adb("shell", "wm", "size"))
    if m:
        W, H = int(m.group(1)), int(m.group(2))


def shot(name):
    global shots
    shots += 1
    fn = "%02d-%s.png" % (shots, name)
    try:
        with open(os.path.join(OUT, fn), "wb") as f:
            subprocess.run(["adb", "exec-out", "screencap", "-p"], stdout=f, timeout=60)
        note("- screenshot: %s" % fn)
    except Exception as e:
        note("- ERROR screenshot %s: %s" % (fn, e))


def nodes():
    local = os.path.join(OUT, "ui.xml")
    for _ in range(3):
        if os.path.exists(local):
            os.remove(local)
        adb("shell", "uiautomator", "dump", "/sdcard/ui.xml")
        adb("pull", "/sdcard/ui.xml", local)
        try:
            return list(ET.parse(local).getroot().iter("node"))
        except Exception:
            time.sleep(1.5)
    return []


def centre(n):
    m = re.findall(r"\d+", n.get("bounds", ""))
    if len(m) != 4:
        return None
    l, t, r, b = map(int, m)
    return (l + r) // 2, (t + b) // 2


def find(text=None, desc=None, exact=True, last=False):
    hits = []
    for n in nodes():
        t = n.get("text", "")
        d = n.get("content-desc", "")
        if text is not None and t and ((t == text) if exact else (text in t)):
            hits.append(n)
        elif desc is not None and d and ((d == desc) if exact else (desc in d)):
            hits.append(n)
    if not hits:
        return None
    return hits[-1] if last else hits[0]


def tap_xy(x, y):
    adb("shell", "input", "tap", str(x), str(y))
    time.sleep(1.2)


def swipe_up():
    adb("shell", "input", "swipe", str(W // 2), str(int(H * 0.78)), str(W // 2), str(int(H * 0.28)), "350")
    time.sleep(0.8)


def swipe_down():
    adb("shell", "input", "swipe", str(W // 2), str(int(H * 0.28)), str(W // 2), str(int(H * 0.78)), "350")
    time.sleep(0.8)


def to_top():
    for _ in range(4):
        swipe_down()


def tap(text=None, desc=None, exact=True, scroll=True, label=None, last=False, quiet=False):
    """Tap an item by its words. Scrolls down looking for it. Returns True if tapped."""
    global missing
    what = label or text or desc
    for attempt in range(6 if scroll else 1):
        n = find(text=text, desc=desc, exact=exact, last=last)
        if n is not None:
            c = centre(n)
            if c:
                tap_xy(*c)
                note("- tapped: %s" % what)
                return True
        if scroll:
            swipe_up()
    if quiet:
        note("- not shown (fine): %s" % what)
        return False
    missing += 1
    note("- NOT FOUND: %s" % what)
    return False


def back():
    adb("shell", "input", "keyevent", "KEYCODE_BACK")
    time.sleep(1.0)


def home():
    adb("shell", "input", "keyevent", "KEYCODE_HOME")
    time.sleep(2.5)


def open_app():
    adb("shell", "monkey", "-p", PKG, "-c", "android.intent.category.LAUNCHER", "1")
    time.sleep(3.0)


def svc_state(label):
    out = adb("shell", "dumpsys", "activity", "services", PKG)
    running = "FloatingService" in out
    note("- floating service (%s): %s" % (label, "RUNNING" if running else "NOT running"))
    return running


def bar_state(label):
    if find(text="Stop floating timer") is not None:
        st = "Stop (timer is on)"
    elif find(text="Start floating timer") is not None:
        st = "Start (timer is off)"
    else:
        st = "bar not visible"
    note("- start bar (%s): %s" % (label, st))


def ensure_main():
    """Get back to the main screen with the four tabs, whatever is open."""
    for _ in range(3):
        if find(text="Style", last=True) is not None and find(text="Stats", last=True) is not None:
            return True
        back()
    open_app()
    return find(text="Style", last=True) is not None


def section(title):
    note("")
    note("## " + title)


def page_with_scroll(name):
    """Screenshot a page at the top and once more after scrolling."""
    shot(name)
    swipe_up()
    shot(name + "-down")
    swipe_up()
    shot(name + "-bottom")
    to_top()


def guard(title, fn):
    section(title)
    try:
        fn()
    except Exception as e:
        note("- ERROR in step: %s" % e)


# ---------------------------------------------------------------- steps

def step_first_run():
    open_app()
    shot("first-launch")
    for i in range(1, 9):
        if tap("Got it", scroll=False, label="Got it"):
            time.sleep(1.5)
            shot("after-guide")
            return
        if not tap("Next", scroll=False, label="Next (guide step %d)" % i):
            break
        shot("guide-step-%d" % i)
    shot("after-guide-fallback")


def step_home():
    shot("home")
    for tab in ("Timer", "Style", "Stats", "Home"):
        if tap(tab, scroll=False, label="tab " + tab, last=True):
            page_with_scroll("tab-" + tab.lower())


def step_start_timer():
    tap("Style", scroll=False, label="tab Style", last=True)
    if tap("Start floating timer", scroll=False):
        time.sleep(4)
        svc_state("after start")
        shot("style-after-start")
        home()
        time.sleep(3)
        svc_state("on launcher")
        shot("bubble-on-launcher-default")
        open_app()
        svc_state("back in the app")


def step_looks():
    for look in ("Digital", "Analog", "Flip"):
        tap("Style", scroll=False, label="tab Style", last=True)
        to_top()
        if tap(look, scroll=False, label="Look " + look):
            time.sleep(1.5)
            bar_state("after choosing " + look)
            svc_state("after choosing " + look)
            page_with_scroll("style-" + look.lower())
            if look != "Flip" and tap("More style options", exact=False, scroll=True, label="More style options", quiet=True):
                shot("style-%s-more" % look.lower())
                swipe_up()
                shot("style-%s-more-down" % look.lower())
                to_top()
            home()
            time.sleep(1.5)
            svc_state("on launcher, " + look)
            shot("bubble-%s" % look.lower())
            open_app()
    # leave it on Digital
    tap("Style", scroll=False, label="tab Style", last=True)
    to_top()
    tap("Digital", scroll=False, label="Look Digital again")


def step_desk():
    tap("Home", scroll=False, label="tab Home", last=True)
    if tap(None, desc="Desk mode", scroll=False, label="Desk mode button"):
        time.sleep(1.5)
        shot("desk-warning")
        tap("Start desk mode", scroll=False, quiet=True)
        time.sleep(3)
        tap("Got it", scroll=False, quiet=True, label="Got it (Android full screen hint)")
        shot("desk")
        tap_xy(W // 2, H // 2)
        time.sleep(1)
        shot("desk-buttons")
        back()
        time.sleep(1.5)
        back()
        time.sleep(1.5)
        ensure_main()
        shot("after-desk")


def step_stop_timer():
    ensure_main()
    svc_state("before stop")
    tap("Style", scroll=False, label="tab Style", last=True)
    tap("Stop floating timer", scroll=False)
    time.sleep(2)
    shot("style-after-stop")


HUB_PAGES = ["Theme and colour", "Timer", "Floating bubble", "Statistics", "Desk mode",
             "Help", "Share Watchu", "Privacy", "About"]


def open_settings():
    ensure_main()
    tap("Home", scroll=False, label="tab Home", last=True)
    return tap(None, desc="Settings", scroll=False, label="Settings gear")


def walk_settings(prefix, pages):
    if not open_settings():
        return
    time.sleep(1)
    shot(prefix + "hub")
    swipe_up()
    shot(prefix + "hub-down")
    to_top()
    for title in pages:
        to_top()
        if tap(title, scroll=True, label="Settings row " + title):
            time.sleep(1.2)
            slug = re.sub(r"[^a-z0-9]+", "-", title.lower()).strip("-")
            page_with_scroll(prefix + "page-" + slug)
            back()
    back()  # leave settings hub


def step_settings():
    walk_settings("", HUB_PAGES)


def step_advanced():
    # switch "Show advanced options" on, look at the pages that grow, then switch it back off
    if not open_settings():
        return
    if tap("Show advanced options", scroll=True):
        time.sleep(2)
        to_top()
        shot("advanced-on-hub")
        for title in ("Timer", "Floating bubble", "Statistics", "Desk mode"):
            to_top()
            if tap(title, scroll=True, label="Settings row " + title + " (advanced)"):
                time.sleep(1.2)
                slug = re.sub(r"[^a-z0-9]+", "-", title.lower()).strip("-")
                page_with_scroll("adv-page-" + slug)
                back()
        tap("Show advanced options", scroll=True, label="Show advanced options (switch back off)")
        time.sleep(1.5)
    back()


def step_rotate():
    adb("shell", "settings", "put", "system", "accelerometer_rotation", "0")
    adb("shell", "settings", "put", "system", "user_rotation", "1")
    time.sleep(2.5)
    open_app()
    ensure_main()
    shot("rotated-home")
    tap("Style", scroll=False, label="tab Style (rotated)", last=True)
    shot("rotated-style")
    adb("shell", "settings", "put", "system", "user_rotation", "0")
    time.sleep(2.5)


# ---------------------------------------------------------------- main

def main():
    screen_size()
    note("# Watchu robot report")
    note("")
    info = adb("shell", "dumpsys", "package", PKG)
    ver = re.findall(r"versionName=(\S+)", info)
    code = re.findall(r"versionCode=(\d+)", info)
    note("App: %s  versionName=%s  versionCode=%s" % (PKG, ver[0] if ver else "?", code[0] if code else "?"))
    note("Screen: %dx%d" % (W, H))

    # allow what the app needs, like a person would in the first minute
    adb("shell", "appops", "set", PKG, "SYSTEM_ALERT_WINDOW", "allow")
    adb("shell", "pm", "grant", PKG, "android.permission.POST_NOTIFICATIONS")
    adb("logcat", "-c")

    guard("First launch and guide", step_first_run)
    guard("Home and the four tabs", step_home)
    guard("Start the floating timer", step_start_timer)
    guard("Digital, Analog and Flip looks (page and real bubble)", step_looks)
    guard("Desk mode", step_desk)
    guard("Stop the floating timer", step_stop_timer)
    guard("Settings pages", step_settings)
    guard("Settings with advanced options on", step_advanced)
    guard("Rotated screen", step_rotate)

    # crash check
    log = adb("logcat", "-d", timeout=120)
    with open(os.path.join(OUT, "logcat.txt"), "w") as f:
        f.write(log)
    crashes = [l for l in log.splitlines() if "FATAL EXCEPTION" in l or ("ANR in" in l and PKG in l)]
    pkg_lines = [l for l in log.splitlines() if PKG in l and (" E " in l or "AndroidRuntime" in l)]
    section("Crash check")
    if crashes:
        note("- CRASH FOUND: %d" % len(crashes))
        for l in crashes[:5]:
            note("  - " + l.strip()[:200])
        idx = log.find("FATAL EXCEPTION")
        if idx >= 0:
            for l in log[idx:idx + 2500].splitlines()[:14]:
                note("    " + l.strip()[:200])
    else:
        note("- no crash and no ANR found in the log")
    if pkg_lines:
        note("- error lines that mention the app: %d (see logcat.txt)" % len(pkg_lines))

    section("Summary")
    note("- screenshots taken: %d" % shots)
    note("- things the robot could not find: %d" % missing)
    with open(os.path.join(OUT, "REPORT.md"), "w") as f:
        f.write("\n".join(report) + "\n")
    try:
        os.remove(os.path.join(OUT, "ui.xml"))
    except OSError:
        pass
    return 1 if crashes else 0


if __name__ == "__main__":
    sys.exit(main())

#!/usr/bin/env python3
"""Watchu random testers. Each seed is one pretend person tapping, swiping and turning things at random.

MONKEY_SETUP: normal, small (small phone), dark (dark mode), bigtext (biggest text, dark).
MONKEY_SEEDS: for example 1-25. Every seed is a different person, so a crash can be repeated with the same number.
"""
import os
import re
import subprocess
import sys
import time

PKG = "com.watchu.timer"
OUT = os.environ.get("ROBOT_OUT", "robot-out")
SETUP = os.environ.get("MONKEY_SETUP", "normal")
LO, HI = (int(x) for x in os.environ.get("MONKEY_SEEDS", "1-5").split("-"))
EVENTS = int(os.environ.get("MONKEY_EVENTS", "350"))
THROTTLE = int(os.environ.get("MONKEY_THROTTLE", "120"))
BUDGET = int(os.environ.get("ROBOT_MINUTES", "75")) * 60
START = time.time()
os.makedirs(OUT, exist_ok=True)


def adb(*args, timeout=600):
    try:
        return subprocess.run(["adb", *args], capture_output=True, text=True, timeout=timeout).stdout
    except Exception as e:
        return "ERROR %s" % e


def note(line):
    print(line, flush=True)
    with open(os.path.join(OUT, "REPORT.md"), "a") as f:
        f.write(line + "\n")


def prepare():
    if SETUP == "small":
        adb("shell", "wm", "size", "720x1280")
        adb("shell", "wm", "density", "280")
        adb("shell", "cmd", "uimode", "night", "yes")
    elif SETUP == "dark":
        adb("shell", "cmd", "uimode", "night", "yes")
    elif SETUP == "bigtext":
        adb("shell", "settings", "put", "system", "font_scale", "2.0")
        adb("shell", "cmd", "uimode", "night", "yes")


def grant():
    adb("shell", "appops", "set", PKG, "SYSTEM_ALERT_WINDOW", "allow")
    adb("shell", "pm", "grant", PKG, "android.permission.POST_NOTIFICATIONS")


def one(seed):
    adb("shell", "am", "force-stop", PKG)
    fresh = (seed % 5 == 1)
    if fresh:
        adb("shell", "pm", "clear", PKG)  # a brand-new person who has never opened the app
    grant()
    adb("logcat", "-c")
    adb("logcat", "-b", "crash", "-c")
    adb("shell", "am", "start", "-n", PKG + "/com.floaty.timer.MainActivity")
    time.sleep(3)
    out = adb("shell", "monkey", "-p", PKG, "-s", str(seed), "--throttle", str(THROTTLE),
              "--pct-touch", "65", "--pct-motion", "20", "--pct-trackball", "0", "--pct-nav", "0",
              "--pct-majornav", "5", "--pct-syskeys", "0", "--pct-appswitch", "3", "--pct-anyevent", "0",
              "--ignore-security-exceptions", "-v", str(EVENTS), timeout=900)
    crash = "// CRASH" in out
    anr = "// NOT RESPONDING" in out
    done = "Events injected" in out
    early = "Monkey aborted" in out
    pid = adb("shell", "pidof", PKG).strip()
    sig = ""
    if crash or anr or not pid:
        log = adb("logcat", "-b", "crash", "-d")
        lines = [l.strip() for l in log.splitlines() if "Exception" in l or "Error" in l or PKG in l]
        sig = (lines[0] if lines else "no crash text found")[:170]
        shot = os.path.join(OUT, "seed-%d.png" % seed)
        try:
            with open(shot, "wb") as f:
                subprocess.run(["adb", "exec-out", "screencap", "-p"], stdout=f, timeout=60)
        except Exception:
            pass
    m = re.search(r"Events injected: (\d+)", out)
    return crash, anr, (done and not early), bool(pid), (m.group(1) if m else "?"), fresh, sig, out


def main():
    note("# Watchu random testers, setup: %s, people (seeds) %d to %d" % (SETUP, LO, HI))
    prepare()
    size = adb("shell", "wm", "size").strip().replace("\n", " ")
    note("Screen: %s, %d events each, %d ms between touches" % (size, EVENTS, THROTTLE))
    bad = 0
    ran = 0
    sigs = {}
    for seed in range(LO, HI + 1):
        if time.time() - START > BUDGET:
            note("- stopped early: out of time before person %d" % seed)
            break
        crash, anr, done, alive, injected, fresh, sig, out = one(seed)
        ran += 1
        flag = []
        if crash:
            flag.append("CRASH")
        if anr:
            flag.append("FROZE (not responding)")
        note_early = ""
        if not done and not crash and not anr:
            note_early = " (stopped early: the app closed itself, e.g. Back on the first screen)"
        status = ("ok" if not flag else "; ".join(flag)) + note_early
        if flag:
            bad += 1
            sigs[sig] = sigs.get(sig, 0) + 1
        note("- person %d%s: %s events, %s%s" % (seed, " (brand new user)" if fresh else "", injected, status,
                                                   (" -> " + sig) if sig else ""))
        if flag:
            tail = "\n".join(out.strip().splitlines()[-14:])
            with open(os.path.join(OUT, "seed-%d.txt" % seed), "w") as f:
                f.write(tail)
    note("")
    note("## Summary")
    note("- people tested: %d, with a problem: %d, without: %d" % (ran, bad, ran - bad))
    for k, v in sorted(sigs.items(), key=lambda kv: -kv[1]):
        note("- %d x %s" % (v, k))
    return 0


if __name__ == "__main__":
    sys.exit(main())

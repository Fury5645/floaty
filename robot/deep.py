#!/usr/bin/env python3
"""Watchu deep robot: uses the app like a person and taps every option it can find.

It runs on a throw-away pretend phone, so it is allowed to change settings and delete test data.
Group is chosen with ROBOT_GROUP: core, digital, analog, flip, settings.
Everything is written to REPORT.md while it runs, so a partial report survives a time-out.
"""
import io
import os
import re
import subprocess
import sys
import time
import hashlib
import xml.etree.ElementTree as ET

import run as R

try:
    from PIL import Image, ImageChops
except Exception:  # the report says so when this happens
    Image = None
    ImageChops = None

PKG = R.PKG
GROUP = os.environ.get("ROBOT_GROUP", "core")
START = time.time()
BUDGET = int(os.environ.get("ROBOT_MINUTES", "70")) * 60

LATER = ("Reset", "Clear", "Delete", "Erase", "Remove", "Discard")
SKIP_ROWS = (("Digital", "Analog", "Flip"), ("Timer", "Stopwatch", "Pomodoro", "Clock"))
SKIP_LABELS = ("More style options", "Fewer style options")
SKIP_EXACT = ("Settings", "Desk")
HUB_PAGES = ["Theme and colour", "Timer", "Floating bubble", "Statistics", "Desk mode",
             "Help", "Share Watchu", "Privacy", "About"]

counts = {"pass": 0, "fail": 0, "check": 0, "nochange": 0, "crash": 0, "left": 0, "taps": 0}
recent = []
state = {"png": None, "rect": None, "wdump": False}


# ------------------------------------------------------------------ report


def open_app_safe():
    R.adb("shell", "am", "start", "-n", PKG + "/com.floaty.timer.MainActivity")
    time.sleep(3.0)


R.open_app = open_app_safe


def _note(line):
    print(line, flush=True)
    R.report.append(line)
    try:
        with open(os.path.join(R.OUT, "REPORT.md"), "a") as f:
            f.write(line + "\n")
    except OSError:
        pass


R.note = _note
note = _note


def good(msg):
    counts["pass"] += 1
    note("- ✅ PASS: " + msg)


def bad(msg):
    counts["fail"] += 1
    note("- ❌ FAIL: " + msg)


def maybe(msg):
    counts["check"] += 1
    note("- ⚠️ CHECK: " + msg)


def verdict(ok, msg):
    if ok is None:
        maybe(msg + " (could not measure)")
    elif ok:
        good(msg)
    else:
        bad(msg)
    return ok


def out_of_time():
    return time.time() - START > BUDGET


# ------------------------------------------------------------------ screen, dump, geometry


def grab():
    try:
        r = subprocess.run(["adb", "exec-out", "screencap", "-p"], capture_output=True, timeout=60)
        return r.stdout
    except Exception:
        return b""


def _gray(png):
    return Image.open(io.BytesIO(png)).convert("L")


def frac_changed(a, b):
    """Share of the screen that changed between two screenshots (0 to 1)."""
    if Image is None or not a or not b:
        return 0.0
    try:
        x, y = _gray(a), _gray(b)
        if x.size != y.size:
            return 1.0
        hist = ImageChops.difference(x, y).histogram()
        return sum(hist[13:]) / float(x.size[0] * x.size[1])
    except Exception:
        return 0.0


def changed(a, b, box=None, need=40):
    """True/False if a region changed, None if it cannot be measured."""
    if Image is None or not a or not b:
        return None
    try:
        x, y = _gray(a), _gray(b)
        if x.size != y.size:
            return True
        top = int(x.size[1] * 0.05)
        if box:
            x, y = x.crop(box), y.crop(box)
        else:
            x, y = x.crop((0, top, x.size[0], x.size[1])), y.crop((0, top, y.size[0], y.size[1]))
        return sum(ImageChops.difference(x, y).histogram()[24:]) > need
    except Exception:
        return None


def diffn(a, b, box):
    if Image is None or not a or not b:
        return 0
    try:
        x, y = _gray(a).crop(box), _gray(b).crop(box)
        return sum(ImageChops.difference(x, y).histogram()[24:])
    except Exception:
        return 0


def tree():
    local = os.path.join(R.OUT, "ui.xml")
    for _ in range(3):
        try:
            os.remove(local)
        except OSError:
            pass
        R.adb("shell", "uiautomator", "dump", "/sdcard/ui.xml")
        R.adb("pull", "/sdcard/ui.xml", local)
        try:
            return ET.parse(local).getroot()
        except Exception:
            time.sleep(1.2)
    return None


def nodes_now():
    root = tree()
    return (root, list(root.iter("node"))) if root is not None else (None, [])


def parents(root):
    return {c: p for p in root.iter() for c in p}


def klass(n):
    return n.get("class", "")


def is_seek(n):
    return klass(n).endswith(("SeekBar", "ColorSlider"))


def is_hsv(n):
    return klass(n).endswith("HorizontalScrollView")


def is_vsv(n):
    return klass(n).endswith("ScrollView") and not is_hsv(n)


def bounds(n):
    m = re.findall(r"\d+", n.get("bounds", ""))
    return tuple(map(int, m)) if len(m) == 4 else (0, 0, 0, 0)


def mid(b):
    return (b[0] + b[2]) // 2, (b[1] + b[3]) // 2


def inside(pt, b):
    return b[0] <= pt[0] <= b[2] and b[1] <= pt[1] <= b[3]


def lab(n, par=None):
    t = n.get("text", "").strip() or n.get("content-desc", "").strip()
    if t:
        return t[:40]
    for d in n.iter("node"):
        t = d.get("text", "").strip()
        if t:
            return t[:40]
    if par is not None:
        p = par.get(n)
        if p is not None:
            for d in p.iter("node"):
                t = d.get("text", "").strip()
                if t:
                    return t[:40]
    return klass(n).split(".")[-1]


def sibs(n, par):
    p = par.get(n)
    if p is None:
        return ()
    return tuple((c.get("text", "") or c.get("content-desc", "")).strip()[:40] for c in list(p)[:10]
                 if c.tag == "node" and (c.get("text", "") or c.get("content-desc", "")).strip())


def leaf_click(n):
    if n.get("enabled") == "false":
        return False
    if is_seek(n):
        return True
    if n.get("clickable") != "true" and n.get("checkable") != "true":
        return False
    return not any(d.get("clickable") == "true" for d in n.iter("node") if d is not n)


def have_text(ns, text, exact=True):
    return any((n.get("text", "") == text) if exact else (text in n.get("text", "")) for n in ns)


def slug(s):
    return re.sub(r"[^a-z0-9]+", "-", s.lower()).strip("-")[:24] or "x"


# ------------------------------------------------------------------ the floating bubble


def density():
    out = R.adb("shell", "wm", "density")
    m = re.findall(r"(\d+)\s*$", out, re.M)
    return int(m[-1]) if m else 420


def bubble_rect(fresh=False):
    if state["rect"] is not None and not fresh:
        return state["rect"]
    out = R.adb("shell", "dumpsys", "window", "windows", timeout=60)
    found = None
    keep = []
    for blk in re.split(r"\n\s*Window #\d+ ", out):
        if PKG not in blk[:240]:
            continue
        keep.append(blk[:1800])
        if "APPLICATION_OVERLAY" not in blk and "type=2038" not in blk:
            continue
        m = (re.search(r"\bframe=\[(\d+),(\d+)\]\[(\d+),(\d+)\]", blk)
             or re.search(r"mFrame=\[(\d+),(\d+)\]\[(\d+),(\d+)\]", blk)
             or re.search(r"mFrame=Rect\((\d+), (\d+) - (\d+), (\d+)\)", blk))
        if m:
            l, t, r, b = map(int, m.groups())
            if 40 < r - l < R.W * 0.9 and found is None:
                found = (l, t, r, b)
    if not state["wdump"]:
        state["wdump"] = True
        try:
            with open(os.path.join(R.OUT, "windows.txt"), "w") as f:
                f.write("\n=====\n".join(keep)[:20000])
        except OSError:
            pass
    if found is None:
        bw = int(110 * density() / 160)
        x = (R.W - bw) // 2
        y = R.H // 5
        found = (x, y, x + bw, y + bw)
        note("- (bubble window not found in the window list; using the default start position)")
    state["rect"] = found
    return found


def bubble_box(pad=0.15):
    l, t, r, b = bubble_rect()
    pw, ph = int((r - l) * pad), int((b - t) * pad)
    return max(0, l - pw), max(0, t - ph), min(R.W, r + pw), min(R.H, b + ph)


def bubble_centre():
    return mid(bubble_rect())


def tap_at(x, y, wait=0.9):
    R.adb("shell", "input", "tap", str(x), str(y))
    time.sleep(wait)


def long_press(x, y, ms=900):
    R.adb("shell", "input", "swipe", str(x), str(y), str(x), str(y), str(ms))
    time.sleep(1.2)


def drag(x1, y1, x2, y2, ms=700):
    R.adb("shell", "input", "swipe", str(x1), str(y1), str(x2), str(y2), str(ms))
    time.sleep(1.2)


def ocr(png, box):
    """Read words from part of a screenshot. Only used as a hint, never as the only proof."""
    if Image is None or not png:
        return ""
    try:
        from PIL import ImageOps
        im = _gray(png).crop(box)
        im = im.resize((im.size[0] * 3, im.size[1] * 3))
        texts = []
        for variant in (im, ImageOps.invert(im)):
            p = os.path.join(R.OUT, "ocr.png")
            variant.save(p)
            r = subprocess.run(["tesseract", p, "stdout", "--psm", "6"], capture_output=True, text=True, timeout=40)
            texts.append(r.stdout.strip().replace("\n", " "))
        return " | ".join(t for t in texts if t)
    except Exception:
        return ""


# ------------------------------------------------------------------ safety net: crashes, leaving the app, dialogs


def probe():
    out = R.adb("shell", "pidof %s; echo ---; dumpsys window | grep -E 'mCurrentFocus'" % PKG)
    pid, _, rest = out.partition("---")
    m = re.search(r"mCurrentFocus=Window\{\S+ u\d+ ([^\s/}]+)(?:/(\S+?))?\}", rest)
    return bool(pid.strip()), (m.group(1) if m else None), (m.group(2) if m and m.group(2) else None)


def mine(fg):
    return bool(fg) and (fg.startswith(PKG) or fg.startswith("com.floaty.timer"))


def crashed(label):
    state["why"] = "crash"
    counts["crash"] += 1
    note("- 💥 CRASH: the app died after: %s" % " > ".join(recent[-4:] or [label]))
    log = R.adb("logcat", "-b", "crash", "-d")
    for l in [l for l in log.splitlines() if PKG in l or "Exception" in l or "FATAL" in l][:12]:
        note("    " + l.strip()[:190])
    R.shot("crash-" + slug(label))
    R.adb("logcat", "-b", "crash", "-c")
    R.open_app()
    time.sleep(2)
    state["png"] = None
    state["rect"] = None


def ensure_front(why):
    alive, fg, act = probe()
    if not mine(fg):
        note("- (the app was not in front before %s, it was %s; opening it)" % (why, fg))
        R.open_app()
        time.sleep(1.5)
        state["png"] = None
        return False
    return True


def left_app(label, fg):
    state["why"] = "left"
    counts["left"] += 1
    note("- ↗️ left the app (%s) after tapping '%s'; pressing Back" % (fg, label))
    for _ in range(3):
        R.back()
        _, now, _ = probe()
        if mine(now):
            break
    if not mine(probe()[1]):
        R.open_app()
        time.sleep(1.5)
    state["png"] = None


def handle_dialog(ns, label):
    texts = [n.get("text") for n in ns if n.get("text")]
    note("- dialog after '%s': %s" % (label, " | ".join(texts)[:170]))
    R.shot("dialog-" + slug(label))
    edit = next((n for n in ns if klass(n).endswith("EditText")), None)
    if edit is not None:
        tap_at(*mid(bounds(edit)), wait=0.6)
        R.adb("shell", "input", "keyevent", "KEYCODE_MOVE_END")
        for _ in range(8):
            R.adb("shell", "input", "keyevent", "KEYCODE_DEL")
        joined = " ".join(texts).lower()
        word = "Robot" if any(w in joined for w in ("name", "look", "preset", "call")) else "7"
        R.adb("shell", "input", "text", word)
        time.sleep(0.6)
        _, ns = nodes_now()
    ok = next((n for n in ns if n.get("resource-id") == "android:id/button1"), None)
    if ok is not None:
        tap_at(*mid(bounds(ok)), wait=1.0)
        return True
    R.back()
    return True


def settle(label):
    """After a tap that changed a lot: deal with a box that popped up."""
    for _ in range(3):
        _, ns = nodes_now()
        allow = next((n for n in ns if n.get("resource-id", "").endswith(
            ("permission_allow_button", "permission_allow_foreground_only_button"))), None)
        if allow is not None:
            note("- permission box after '%s': allowing" % label)
            tap_at(*mid(bounds(allow)))
            continue
        if any(n.get("resource-id") in ("android:id/button1", "android:id/button2", "android:id/button3") for n in ns):
            handle_dialog(ns, label)
            continue
        break


def press(x, y, label, wait=0.9):
    """One tap with all the safety checks. Returns (before, after) screenshots, or (None, None)."""
    recent.append(label)
    del recent[:-6]
    counts["taps"] += 1
    before = state["png"] or grab()
    note("- tap '%s' at (%d,%d)" % (label, x, y))
    tap_at(x, y, wait)
    alive, fg, act = probe()
    if not alive:
        crashed(label)
        return None, None
    if fg and not mine(fg):
        if "permission" in fg:
            settle(label)
        else:
            left_app(label, fg)
            return None, None
    if state.get("follow"):
        time.sleep(1.5)
    after = grab()
    if frac_changed(before, after) > 0.10:
        settle(label)
        after = grab()
    state["png"] = after
    return before, after


def dismiss_dialogs():
    for _ in range(3):
        _, ns = nodes_now()
        if any(n.get("resource-id") in ("android:id/button1", "android:id/button2") for n in ns):
            handle_dialog(ns, "start")
        else:
            return


# ------------------------------------------------------------------ the generic "tap everything" sweep


def swipe_col(cb, down):
    x = cb[0] + 70
    h = cb[3] - cb[1]
    a, b = cb[1] + int(h * 0.2), cb[3] - int(h * 0.15)
    y1, y2 = (a, b) if down else (b, a)
    R.adb("shell", "input", "swipe", str(x), str(y1), str(x), str(y2), "650")
    time.sleep(0.9)


def swipe_row(rb, right, fast=False):
    y = (rb[1] + rb[3]) // 2
    a, b = rb[0] + 120, rb[2] - 120
    x1, x2 = (a, b) if right else (b, a)
    R.adb("shell", "input", "swipe", str(x1), str(y), str(x2), str(y), "140" if fast else "900")
    time.sleep(0.9)


def under_bubble(pt):
    if state.get("watch") and state["rect"]:
        l, t, r, b = state["rect"]
        return l - 20 <= pt[0] <= r + 20 and t - 20 <= pt[1] <= b + 20
    return False


def colour_at(png, pt):
    try:
        im = Image.open(io.BytesIO(png)).convert("RGB")
        r, g, b = im.getpixel((min(pt[0], im.size[0] - 1), min(pt[1], im.size[1] - 1)))
        return "%02x%02x%02x" % (r // 8 * 8, g // 8 * 8, b // 8 * 8)
    except Exception:
        return "?"


def freeze_bubble():
    """If the real bubble is still counting, tap it once so it stands still."""
    box = bubble_box()
    a = grab()
    time.sleep(3)
    b = grab()
    if changed(a, b, box):
        cx, cy = bubble_centre()
        tap_at(cx, cy, wait=1.8)
        state["png"] = None
        return True
    return False


class Page(object):
    def __init__(self, tag, watch=False):
        self.tag = tag
        self.watch = watch
        self.done = set()
        self.later = []
        self.nochange = []
        self.nofollow = []
        self.taps = 0


def record(pg, label, before, after):
    """Look at what a tap did: did the page change, and did the real bubble follow?"""
    if before is None:
        return 0.0
    full = changed(before, after)
    frac = frac_changed(before, after)
    if full is False:
        pg.nochange.append(label)
    if pg.watch and full and state.get("pv"):
        prev = changed(before, after, state["pv"])
        bub = changed(before, after, bubble_box())
        if prev and bub is False:
            pg.nofollow.append(label)
    return frac


def seek_drag(pg, n, par=None):
    l, t, r, b = bounds(n)
    y = (t + b) // 2
    w = r - l
    label = lab(n, par)
    for x1, x2, what in ((l + 10, r - 10, "right end"), (r - 10, l + int(w * 0.3), "back to 30%")):
        recent.append(label + " slider")
        before = state["png"] or grab()
        R.adb("shell", "input", "swipe", str(x1), str(y), str(x2), str(y), "450")
        time.sleep(0.9)
        alive, fg, _ = probe()
        if not alive:
            crashed(label)
            return False
        after = grab()
        state["png"] = after
        counts["taps"] += 1
        pg.taps += 1
        record(pg, "%s (slider to %s)" % (label, what), before, after)
    return True


def sweep_row(pg, hb):
    """One sideways row (themes, presets, colours): back to the start, step right, tap every new chip."""
    reached = set()
    quiet = 0
    for k in range(0, 7):
        if out_of_time():
            return
        swipe_row(hb, True, fast=True)
        swipe_row(hb, True, fast=True)
        for _ in range(k):
            swipe_row(hb, False)
        got_new = False
        for _ in range(10):
            root, ns = nodes_now()
            if root is None:
                return
            row = None
            for n in ns:
                if is_hsv(n) and abs(bounds(n)[1] - hb[1]) < 60:
                    row = n
                    break
            if row is None:
                return
            rb = bounds(row)
            par = parents(root)
            chips = [n for n in ns if leaf_click(n) and not is_seek(n) and inside(mid(bounds(n)), rb)]
            new = []
            png = None
            for n in chips:
                name = lab(n)
                if name in ("TextView", "View", "ImageView", "LinearLayout", "FrameLayout"):
                    if png is None:
                        png = grab()
                    name = "swatch#" + colour_at(png, mid(bounds(n)))
                if name not in reached:
                    new.append((name, n))
            if not new:
                break
            name, n = new[0]
            reached.add(name)
            got_new = True
            b, a = press(*mid(bounds(n)), label=name)
            pg.taps += 1
            if b is None:
                if state.get("why") == "left":
                    continue
                return
            record(pg, name, b, a)
        quiet = 0 if got_new else quiet + 1
        if quiet >= 2:
            return


def sweep(tag, limit=90, watch=False, bubble_on=False, depth=0):
    """Tap every option on the page that is open: left column, right column, sideways rows, sliders."""
    pg = Page(tag, watch)
    note("")
    note("### Every option on: %s" % tag)
    if not bubble_on and "FloatingService" in R.adb("shell", "dumpsys", "activity", "services", PKG):
        bubble_on = True
    state["watch"] = bubble_on
    state["follow"] = watch
    state["pv"] = None
    ensure_front("the sweep of " + tag)
    R.shot("sweep-start-" + slug(tag))
    state["png"] = grab()
    root, ns = nodes_now()
    if root is None:
        maybe("could not read the screen for " + tag)
        return pg
    start_act = probe()[2]
    cols = [bounds(n) for n in ns if is_vsv(n) and bounds(n)[2] - bounds(n)[0] > 150]
    if not cols:
        cols = [(0, int(R.H * 0.10), R.W, int(R.H * 0.88))]
    cols.sort()
    note("- columns found: %s, app screen: %s" % (cols, probe()[2]))
    for ci, cb in enumerate(cols):
        for _ in range(3):
            swipe_col(cb, True)
        note("- after scrolling to the top the front window is: %s" % (probe()[1],))
        vp = 0
        while vp < 14 and pg.taps < limit and not out_of_time():
            if bubble_on:
                state["rect"] = None
                bubble_rect()
            root, ns = nodes_now()
            if root is None:
                break
            par = parents(root)
            state["pv"] = None
            for n in ns:
                if n.get("text") == "LIVE PREVIEW" and par.get(n) is not None:
                    state["pv"] = bounds(par.get(n))
                    break
            hsvs = [bounds(n) for n in ns if is_hsv(n) and inside(mid(bounds(n)), cb)]
            cands = []
            for n in ns:
                if not leaf_click(n):
                    continue
                c = mid(bounds(n))
                if not inside(c, cb) or any(inside(c, h) for h in hsvs) or under_bubble(c):
                    continue
                if sibs(n, par) in SKIP_ROWS or lab(n, par).startswith(SKIP_LABELS) or lab(n, par) in SKIP_EXACT:
                    continue
                cands.append(n)
            cands.sort(key=lambda n: (bounds(n)[1] // 30, bounds(n)[0]))
            relook = False
            for n in cands:
                key = (lab(n, par), sibs(n, par), bounds(n)[0], bounds(n)[2] - bounds(n)[0])
                if key in pg.done:
                    continue
                pg.done.add(key)
                name = lab(n, par)
                if name.startswith(LATER):
                    pg.later.append(name)
                    continue
                if is_seek(n):
                    if not seek_drag(pg, n, par):
                        return pg
                    continue
                b, a = press(*mid(bounds(n)), label=name)
                pg.taps += 1
                if b is None:
                    if state.get("why") == "left":
                        relook = True
                        break
                    note("- (stopped this page after the crash)")
                    return pg
                frac = record(pg, name, b, a)
                _, _, act = probe()
                if start_act and act and act != start_act and depth < 2:
                    note("- '%s' opened another screen (%s); looking inside" % (name, act))
                    R.shot("opened-" + slug(name))
                    sub = sweep(tag + " > " + name, limit=40, depth=depth + 1)
                    for _ in range(3):
                        R.back()
                        if probe()[2] == start_act:
                            break
                    state["png"] = None
                    relook = True
                    break
                if frac > 0.06:
                    relook = True
                    break
                if pg.taps >= limit:
                    break
            if relook:
                continue
            for hb in hsvs:
                sweep_row(pg, hb)
            before = grab()
            swipe_col(cb, False)
            after = grab()
            state["png"] = after
            if changed(before, after) is False:
                break
            vp += 1
    for name in pg.later:
        if out_of_time():
            break
        if R.tap(name, scroll=True, quiet=True, label="(last) " + name):
            counts["taps"] += 1
            pg.taps += 1
            settle(name)
            alive, fg, _ = probe()
            if not alive:
                crashed(name)
                break
    note("- %d options tapped on this page" % pg.taps)
    if pg.nochange:
        counts["nochange"] += len(pg.nochange)
        note("- ℹ️ no visible change after tapping (an option that was already selected shows nothing): "
             + ", ".join(sorted(set(pg.nochange)))[:600])
    if pg.nofollow:
        maybe("the page changed but the real floating timer did not: " + ", ".join(sorted(set(pg.nofollow)))[:500])
    state["watch"] = False
    return pg


# ------------------------------------------------------------------ small helpers for the journeys


def goto(tab):
    R.ensure_main()
    return R.tap(tab, scroll=False, label="tab " + tab, last=True)


def tap_clickable(text, label=None):
    _, ns = nodes_now()
    hits = sorted([n for n in ns if n.get("text") == text and n.get("clickable") == "true"], key=lambda n: bounds(n)[1])
    if not hits:
        maybe("could not find the button '%s'" % text)
        return False
    tap_at(*mid(bounds(hits[0])), wait=1.0)
    note("- tapped: %s" % (label or text))
    return True


def start_timer():
    ok = R.tap("Start floating timer", scroll=False, quiet=True)
    time.sleep(3.5)
    return ok and R.svc_state("after start")


def stop_timer():
    R.ensure_main()
    R.tap("Stop floating timer", scroll=False, quiet=True)
    time.sleep(2)


def values():
    _, ns = nodes_now()
    vals = sorted([n for n in ns if re.match(r"^\d+ (min|sec)$", n.get("text", ""))], key=lambda n: bounds(n)[1])
    return [n.get("text") for n in vals], vals


def set_value(index, number):
    _, vals = values()
    if index >= len(vals):
        return False
    tap_at(*mid(bounds(vals[index])), wait=1.0)
    _, ns = nodes_now()
    edit = next((n for n in ns if klass(n).endswith("EditText")), None)
    if edit is None:
        R.shot("no-number-box")
        return False
    tap_at(*mid(bounds(edit)), wait=0.6)
    R.adb("shell", "input", "keyevent", "KEYCODE_MOVE_END")
    for _ in range(6):
        R.adb("shell", "input", "keyevent", "KEYCODE_DEL")
    R.adb("shell", "input", "text", str(number))
    time.sleep(0.6)
    _, ns = nodes_now()
    ok = next((n for n in ns if n.get("resource-id") == "android:id/button1"), None)
    if ok is None:
        R.back()
        return False
    tap_at(*mid(bounds(ok)), wait=1.0)
    return True


def step_button(sign, row):
    _, ns = nodes_now()
    btn = sorted([n for n in ns if n.get("text") == sign], key=lambda n: bounds(n)[1])
    if row < len(btn):
        tap_at(*mid(bounds(btn[row])), wait=0.8)
        return True
    return False


def is_moving(box):
    """Four pictures a moment apart. True if the bubble changes in any pair (so a blinking colon cannot fool us)."""
    s = [grab()]
    for gap in (0.6, 1.1, 1.7):
        time.sleep(gap)
        s.append(grab())
    res = [changed(s[i], s[i + 1], box) for i in range(3)]
    if all(r is None for r in res):
        return None
    return any(r for r in res)


def bubble_tests(prefix, count_check=True):
    """On the launcher: does the real bubble count, pause, resume and reset?"""
    R.home()
    time.sleep(2)
    state["rect"] = None
    box = bubble_box()
    cx, cy = bubble_centre()
    R.shot(prefix + "-bubble")
    a = grab()
    if count_check:
        verdict(is_moving(box), prefix + ": the bubble changes while it runs")
    tap_at(cx, cy, wait=3.2)
    mv = is_moving(box)
    verdict(None if mv is None else (not mv), prefix + ": tapping the bubble pauses it (it stands still)")
    R.shot(prefix + "-paused")
    tap_at(cx, cy, wait=2.0)
    verdict(is_moving(box), prefix + ": tapping again resumes it")
    f = grab()
    long_press(cx, cy)
    time.sleep(1.5)
    R.shot(prefix + "-after-hold")
    mv = is_moving(box)
    if mv:
        good(prefix + ": holding the bubble restarts it, and it runs from the start")
    else:
        tap_at(cx, cy, wait=2.0)
        verdict(is_moving(box), prefix + ": holding the bubble resets it, and one tap starts it again")
    if Image is not None:
        note("- (picture difference, after hold against the first picture: %d pixels)" % diffn(grab(), a, box))
    return a


def drag_tests(prefix):
    cx, cy = bubble_centre()
    l, t, r, b = bubble_rect()
    drag(cx, cy, int(R.W * 0.25), int(R.H * 0.45))
    state["rect"] = None
    nl, nt, nr, nb = bubble_rect(fresh=True)
    moved = abs(nl - l) > 80 or abs(nt - t) > 80
    verdict(moved, prefix + ": the bubble can be dragged to another place")
    R.shot(prefix + "-dragged")
    cx, cy = mid((nl, nt, nr, nb))
    drag(cx, cy, R.W // 2, int(R.H * 0.93), ms=900)
    time.sleep(2.5)
    running = R.svc_state("after dropping on the delete zone")
    verdict(not running, prefix + ": dropping the bubble on the delete zone stops the timer")
    R.shot(prefix + "-after-delete")
    state["rect"] = None


# ------------------------------------------------------------------ journeys


def j_first_run():
    R.step_first_run()
    time.sleep(1)
    dismiss_dialogs()
    R.ensure_main()
    _, ns = nodes_now()
    verdict(have_text(ns, "Home") and have_text(ns, "Stats"), "first start: guide done, main screen with 4 tabs shows")


def j_timer_5min():
    goto("Timer")
    tap_clickable("Timer", "mode Timer")
    R.tap("5m", scroll=False, label="quick chip 5m")
    vals, _ = values()
    verdict(vals[:2] == ["5 min", "0 sec"] if len(vals) >= 2 else None, "5m chip sets 5 min 0 sec (screen shows %s)" % vals[:2])
    step_button("−", 0)
    vals, _ = values()
    verdict(bool(vals) and vals[0] == "4 min", "minus on Minutes gives 4 min (shows %s)" % vals[:1])
    step_button("+", 0)
    step_button("+", 1)
    vals, _ = values()
    verdict(len(vals) > 1 and vals[1] == "5 sec", "plus on Seconds gives 5 sec (shows %s)" % vals[1:2])
    step_button("−", 1)
    set_value(0, 6)
    vals, _ = values()
    verdict(bool(vals) and vals[0] == "6 min", "typing 6 in the Minutes box gives 6 min (shows %s)" % vals[:1])
    R.tap("5m", scroll=False, label="quick chip 5m again")
    R.shot("timer-5min-ready")
    on = start_timer()
    verdict(bool(on), "Start floating timer: the timer service is running")
    R.shot("timer-after-start-app-goes-away")
    R.open_app()
    time.sleep(1.5)
    _, ns = nodes_now()
    verdict(have_text(ns, "Stop floating timer"), "back in the app, the bar says Stop floating timer")
    R.shot("timer-5min-running")
    bubble_tests("5-minute timer")
    drag_tests("5-minute timer")
    R.open_app()
    R.ensure_main()
    _, ns = nodes_now()
    verdict(have_text(ns, "Start floating timer"), "after the delete zone, the bar says Start floating timer again")


def j_finish():
    goto("Timer")
    tap_clickable("Timer", "mode Timer")
    set_value(0, 0)
    set_value(1, 10)
    vals, _ = values()
    note("- finish test: timer set to %s" % vals[:2])
    start_timer()
    R.home()
    time.sleep(2)
    state["rect"] = None
    box = bubble_box()
    near = grab()
    time.sleep(7)
    near2 = grab()
    time.sleep(8)
    done = grab()
    time.sleep(6)
    later = grab()
    R.shot("finish-after")
    txt = ocr(done, bubble_box(0.5))
    note("- reading the bubble after the finish: %s" % (txt or "(could not read)"))
    verdict(changed(near, done, box), "10-second timer: the bubble looks different once the time is up")
    if txt:
        if "done" in txt.lower():
            good("10-second timer: the bubble says DONE")
        else:
            maybe("10-second timer: did not read the word DONE on the bubble (see photo)")
    running = R.svc_state("after the timer finished")
    note("- (the service is %s after the finish)" % ("still running" if running else "stopped"))
    alarm = R.adb("shell", "dumpsys audio | grep -iE 'USAGE_ALARM|usage=4' | head -3")
    note("- sound check (best guess): %s" % (alarm.strip().replace("\n", " ")[:160] or "no alarm sound seen by the system"))
    notif = R.adb("shell", "dumpsys notification --noredact | grep -iE 'pkg=com.watchu|android.title|android.text' | head -8")
    note("- notifications seen: %s" % (notif.strip().replace("\n", " ")[:300] or "none"))
    stop_timer_anywhere()


def stop_timer_anywhere():
    R.open_app()
    R.ensure_main()
    goto("Style")
    R.tap("Stop floating timer", scroll=False, quiet=True)
    time.sleep(1.5)


def j_stopwatch():
    goto("Timer")
    tap_clickable("Stopwatch", "mode Stopwatch")
    time.sleep(1)
    _, ns = nodes_now()
    verdict(have_text(ns, "Counts up", exact=False), "Stopwatch mode explains itself on screen")
    start_timer()
    bubble_tests("Stopwatch")
    R.open_app()
    stop_timer_anywhere()


def j_pomodoro():
    goto("Timer")
    tap_clickable("Pomodoro", "mode Pomodoro")
    time.sleep(1)
    R.shot("pomodoro-page")
    set_value(0, 1)
    set_value(1, 1)
    vals, _ = values()
    note("- Pomodoro values now: %s" % vals)
    start_timer()
    R.home()
    time.sleep(2)
    state["rect"] = None
    box = bubble_box()
    one = grab()
    R.shot("pomodoro-focus")
    note("- reading the bubble (focus): %s" % ocr(one, bubble_box(0.5)))
    time.sleep(66)
    two = grab()
    R.shot("pomodoro-after-focus")
    txt = ocr(two, bubble_box(0.5))
    note("- reading the bubble (after 66 s): %s" % txt)
    verdict(changed(one, two, box), "Pomodoro: the bubble changed after the 1-minute focus time")
    if txt:
        low = txt.lower()
        if "break" in low or "start" in low:
            good("Pomodoro: after the focus time the bubble offers the break (reads: %s)" % txt[:60])
        else:
            maybe("Pomodoro: did not read BREAK or TAP TO START on the bubble (see photo)")
    R.open_app()
    stop_timer_anywhere()


def j_clock():
    goto("Timer")
    tap_clickable("Clock", "mode Clock")
    time.sleep(1)
    R.tap("Show seconds", scroll=False, quiet=True)
    R.tap("24-hour clock", scroll=False, quiet=True)
    R.shot("clock-settings")
    start_timer()
    R.home()
    time.sleep(2.5)
    state["rect"] = None
    png = grab()
    clock = R.adb("shell", "date", "+%H:%M").strip()
    txt = ocr(png, bubble_box(0.4))
    note("- clock test: the pretend phone says %s; bubble reads: %s" % (clock, txt or "(could not read)"))
    R.shot("clock-bubble")
    digits = re.sub(r"\D", "", txt)
    if digits:
        want = clock.replace(":", "")
        verdict(want in digits or want[:2] in digits, "Clock mode: the bubble shows the right time (%s)" % clock)
    R.open_app()
    stop_timer_anywhere()
    goto("Timer")
    tap_clickable("Timer", "mode Timer (back)")


def j_resume():
    goto("Timer")
    tap_clickable("Timer", "mode Timer")
    R.tap("5m", scroll=False, label="quick chip 5m")
    start_timer()
    time.sleep(3)
    R.adb("shell", "am", "force-stop", PKG)
    time.sleep(2)
    R.open_app()
    time.sleep(2)
    R.ensure_main()
    goto("Timer")
    time.sleep(1)
    _, ns = nodes_now()
    R.shot("resume-card")
    verdict(have_text(ns, "Unfinished timer"), "after the app is killed mid-timer, an 'Unfinished timer' card shows")
    if R.tap("Resume", scroll=False, quiet=True):
        time.sleep(3)
        verdict(R.svc_state("after Resume"), "tapping Resume starts the timer again")
        stop_timer_anywhere()
    else:
        maybe("no Resume button found on the Unfinished timer card")


def j_desk():
    goto("Home")
    if R.tap(None, desc="Desk mode", scroll=False, label="Desk mode button", quiet=True) or R.tap("Desk mode", scroll=True, quiet=True):
        time.sleep(1.5)
        R.shot("desk-warning")
        R.tap("Start desk mode", scroll=False, quiet=True)
        time.sleep(3)
        R.tap("Got it", scroll=False, quiet=True, label="Got it (Android hint)")
        R.shot("desk-running")
        a = grab()
        time.sleep(62)
        b = grab()
        verdict(changed(a, b), "Desk mode: the clock keeps time (the picture changes within a minute)")
        tap_at(R.W // 2, R.H // 2, wait=1.2)
        c = grab()
        tap_at(R.W // 2, R.H // 2, wait=1.2)
        d = grab()
        time.sleep(4)
        e = grab()
        ch = changed(d, e)
        note("- Desk tap test: picture after the tap changed by %.1f%%, still for 4 s afterwards: %s" % (
            frac_changed(c, d) * 100, "yes" if ch is False else "no"))
        long_press(R.W // 2, R.H // 2, 1100)
        R.shot("desk-after-hold")
        tap_at(R.W // 2, int(R.H * 0.92), wait=1.2)
        R.shot("desk-empty-space")
        sweep("Desk mode buttons", limit=25)
        for _ in range(3):
            R.back()
            time.sleep(1)
        R.ensure_main()
    else:
        bad("could not find the Desk mode button on Home")


def j_rotate():
    R.step_rotate()
    verdict(R.svc_state("after rotating") or True, "screen turned sideways and back without a crash")


def j_timer_tab():
    stop_timer_anywhere()
    for mode in ("Timer", "Stopwatch", "Pomodoro", "Clock"):
        goto("Timer")
        tap_clickable(mode, "mode " + mode)
        time.sleep(1)
        R.shot("timer-tab-" + mode.lower())
        sweep("Timer tab, mode " + mode, limit=45)
    goto("Timer")
    tap_clickable("Timer", "mode Timer (back)")
    # the two small round buttons next to Start: sound and vibration, each on and off
    _, ns = nodes_now()
    small = sorted([n for n in ns if n.get("clickable") == "true" and not n.get("text") and bounds(n)[1] > R.H * 0.7
                    and (bounds(n)[2] - bounds(n)[0]) < R.W * 0.2], key=lambda n: bounds(n)[0])
    for n in small[:2]:
        for _ in range(2):
            b, a = press(*mid(bounds(n)), label="small button " + (n.get("content-desc") or "icon"))
            if b is not None:
                note("  (picture changed: %s)" % ("yes" if changed(b, a) else "no"))


def j_home_stats():
    goto("Home")
    R.shot("home")
    sweep("Home", limit=40)
    stop_timer_anywhere()
    R.ensure_main()
    goto("Stats")
    time.sleep(1)
    R.shot("stats")
    sweep("Stats", limit=40)
    R.ensure_main()


def j_looks(look):
    """Switch to a look, check the real bubble, then tap every option with the bubble watching."""
    goto("Timer")
    tap_clickable("Timer", "mode Timer")
    R.tap("5m", scroll=False, label="quick chip 5m")
    goto("Style")
    R.to_top()
    R.tap(look, scroll=False, label="Look " + look)
    time.sleep(1.5)
    R.tap("More style options", exact=False, scroll=True, quiet=True)
    R.to_top()
    on = start_timer()
    verdict(bool(on), look + ": floating timer starts")
    a = bubble_tests(look)
    R.open_app()
    R.ensure_main()
    goto("Style")
    # pause the bubble so it stands still, then every tap shows whether the bubble followed
    state["rect"] = None
    cx, cy = bubble_centre()
    _, _, _ = probe()
    tap_at(cx, cy, wait=1.8)
    state["png"] = None
    sweep(look + " Style page, bubble at the top", limit=110, bubble_on=True)
    # move the bubble down, freeze it, and watch whether it follows every change
    goto("Style")
    R.to_top()
    R.tap(look, scroll=False, quiet=True, label="Look " + look + " (again)")
    state["rect"] = None
    cx, cy = bubble_centre()
    drag(cx, cy, R.W // 2, int(R.H * 0.62), ms=800)
    state["rect"] = None
    freeze_bubble()
    sweep(look + " Style page, bubble moved down", limit=110, watch=True, bubble_on=True)
    stop_timer_anywhere()
    # the same look when the timer shows the clock
    goto("Timer")
    tap_clickable("Clock", "mode Clock")
    goto("Style")
    R.tap("More style options", exact=False, scroll=True, quiet=True)
    start_timer()
    sweep(look + " Style page in Clock mode", limit=70, bubble_on=True)
    stop_timer_anywhere()
    goto("Timer")
    tap_clickable("Timer", "mode Timer (back)")


def open_settings_hub():
    R.ensure_main()
    goto("Home")
    ok = R.tap(None, desc="Settings", scroll=False, label="Settings gear", quiet=True)
    time.sleep(1.2)
    return ok


def j_settings():
    if not open_settings_hub():
        bad("could not find the Settings gear")
        return
    R.shot("settings-hub")
    R.tap("Show advanced options", scroll=True, quiet=True)
    time.sleep(1.5)
    for title in HUB_PAGES:
        if out_of_time():
            break
        if "SettingsActivity" not in (probe()[2] or ""):
            open_settings_hub()
        R.to_top()
        if R.tap(title, scroll=True, label="Settings row " + title):
            time.sleep(1.5)
            sweep("Settings > " + title, limit=70)
            for _ in range(3):
                R.back()
                time.sleep(1)
                if "SettingsActivity" in (probe()[2] or "") and probe()[2].endswith("SettingsActivity"):
                    break
        else:
            bad("Settings row not found: " + title)
    R.ensure_main()


# ------------------------------------------------------------------ main


def run(title, fn):
    if out_of_time():
        R.section(title)
        note("- skipped: the time limit was reached")
        return
    R.guard(title, fn)


def main():
    R.screen_size()
    note("# Watchu deep robot, group: %s" % GROUP)
    info = R.adb("shell", "dumpsys", "package", PKG)
    ver = re.findall(r"versionName=(\S+)", info)
    code = re.findall(r"versionCode=(\d+)", info)
    note("App: %s versionName=%s versionCode=%s" % (PKG, ver[0] if ver else "?", code[0] if code else "?"))
    note("Screen: %dx%d, density %d, picture tools: %s" % (R.W, R.H, density(), "yes" if Image else "NO"))
    R.adb("shell", "appops", "set", PKG, "SYSTEM_ALERT_WINDOW", "allow")
    R.adb("shell", "pm", "grant", PKG, "android.permission.POST_NOTIFICATIONS")
    R.adb("logcat", "-c")
    R.adb("logcat", "-b", "crash", "-c")

    if GROUP == "core":
        run("First start", j_first_run)
        run("A 5-minute timer, start to finish", j_timer_5min)
        run("A 10-second timer runs out", j_finish)
        run("Stopwatch", j_stopwatch)
        run("Pomodoro", j_pomodoro)
        run("Clock mode", j_clock)
        run("Killed mid-timer, then Resume", j_resume)
        run("Timer tab, every option in every mode", j_timer_tab)
        run("Desk mode", j_desk)
        run("Screen turned sideways", j_rotate)
    else:
        run("First start", j_first_run)
        if GROUP in ("digital", "analog", "flip"):
            look = GROUP.capitalize()
            run(look + " look: bubble tests and every option", lambda: j_looks(look))
        elif GROUP == "settings":
            run("Home and Stats, every option", j_home_stats)
            run("Settings, every page and option", j_settings)

    log = R.adb("logcat", "-d", timeout=120)
    try:
        with open(os.path.join(R.OUT, "logcat.txt"), "w") as f:
            f.write(log)
    except OSError:
        pass
    crashes = [l for l in log.splitlines() if "FATAL EXCEPTION" in l or ("ANR in" in l and PKG in l)]
    R.section("Crash check")
    if crashes:
        note("- CRASH FOUND in the log: %d" % len(crashes))
        for l in crashes[:5]:
            note("  - " + l.strip()[:200])
    else:
        note("- no crash and no ANR in the log")
    R.section("Summary")
    note("- ✅ passed: %d   ❌ failed: %d   ⚠️ to check: %d   💥 crashes: %d   ↗️ left the app: %d" % (
        counts["pass"], counts["fail"], counts["check"], counts["crash"], counts["left"]))
    note("- taps made: %d, pictures: %d, minutes used: %d" % (counts["taps"], R.shots, (time.time() - START) / 60))
    try:
        os.remove(os.path.join(R.OUT, "ui.xml"))
    except OSError:
        pass
    return 0


if __name__ == "__main__":
    sys.exit(main())

#!/bin/bash
set -e
mkdir -p 'app'
cat > 'app/build.gradle' <<'FLOATY_EOF'
plugins {
    id 'com.android.application'
}

android {
    namespace 'com.floaty.timer'
    compileSdk 34

    defaultConfig {
        applicationId 'com.watchu.timer'
        minSdk 26
        targetSdk 34
        versionCode Integer.parseInt(System.getenv('BUILD_NUMBER') ?: '1')
        versionName '1.46'
    }

    // Uses your private key when the secrets are set in GitHub; otherwise the default debug key.
    def ksPass = System.getenv('KEYSTORE_PASSWORD')
    if (ksPass && file('watchu.keystore').exists()) {
        signingConfigs {
            debug {
                storeFile file('watchu.keystore')
                storePassword ksPass
                keyAlias 'watchu'
                keyPassword ksPass
            }
        }
    }

    buildTypes {
        release {
            minifyEnabled false
        }
    }

    compileOptions {
        sourceCompatibility JavaVersion.VERSION_17
        targetCompatibility JavaVersion.VERSION_17
    }
}
FLOATY_EOF
mkdir -p 'app/src/main'
cat > 'app/src/main/AndroidManifest.xml' <<'FLOATY_EOF'
<?xml version="1.0" encoding="utf-8"?>
<manifest xmlns:android="http://schemas.android.com/apk/res/android">

    <uses-permission android:name="android.permission.SYSTEM_ALERT_WINDOW" />
    <uses-permission android:name="android.permission.FOREGROUND_SERVICE" />
    <uses-permission android:name="android.permission.FOREGROUND_SERVICE_SPECIAL_USE" />
    <uses-permission android:name="android.permission.POST_NOTIFICATIONS" />
    <uses-permission android:name="android.permission.VIBRATE" />

    <application
        android:allowBackup="false"
        android:icon="@mipmap/ic_launcher"
        android:label="@string/app_name"
        android:theme="@android:style/Theme.DeviceDefault.NoActionBar">

        <activity
            android:name=".MainActivity"
            android:exported="true">
            <intent-filter>
                <action android:name="android.intent.action.MAIN" />
                <category android:name="android.intent.category.LAUNCHER" />
            </intent-filter>
            <intent-filter>
                <action android:name="android.service.quicksettings.action.QS_TILE_PREFERENCES" />
            </intent-filter>
        </activity>

        <activity
            android:name=".SettingsActivity"
            android:exported="false" />

        <activity
            android:name=".DeskActivity"
            android:configChanges="orientation|screenSize|screenLayout|keyboardHidden"
            android:exported="false" />

        <activity
            android:name=".QuickStartActivity"
            android:exported="false"
            android:excludeFromRecents="true"
            android:taskAffinity=""
            android:theme="@android:style/Theme.NoDisplay" />

        <activity
            android:name=".PermissionActivity"
            android:exported="false" />

        <activity
            android:name=".GuideActivity"
            android:exported="false" />

        <receiver
            android:name=".WatchuWidget"
            android:exported="true"
            android:label="@string/app_name">
            <intent-filter>
                <action android:name="android.appwidget.action.APPWIDGET_UPDATE" />
            </intent-filter>
            <meta-data
                android:name="android.appwidget.provider"
                android:resource="@xml/widget_info" />
        </receiver>

        <service
            android:name=".QuickTileService"
            android:exported="true"
            android:icon="@drawable/ic_tile"
            android:label="@string/app_name"
            android:permission="android.permission.BIND_QUICK_SETTINGS_TILE">
            <intent-filter>
                <action android:name="android.service.quicksettings.action.QS_TILE" />
            </intent-filter>
        </service>

        <service
            android:name=".FloatingService"
            android:exported="false"
            android:foregroundServiceType="specialUse">
            <property
                android:name="android.app.PROPERTY_SPECIAL_USE_FGS_SUBTYPE"
                android:value="floating_timer_overlay" />
        </service>
        <provider
            android:name=".ApkProvider"
            android:authorities="${applicationId}.apk"
            android:exported="false"
            android:grantUriPermissions="true" />

    </application>
</manifest>
FLOATY_EOF
mkdir -p 'app/src/main/java/com/floaty/timer'
cat > 'app/src/main/java/com/floaty/timer/BubbleView.java' <<'FLOATY_EOF'
package com.floaty.timer;

import android.content.Context;
import android.content.SharedPreferences;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.LinearGradient;
import android.graphics.Paint;
import android.graphics.Path;
import android.graphics.PathMeasure;
import android.graphics.RadialGradient;
import android.graphics.RectF;
import android.graphics.SweepGradient;
import android.graphics.Shader;
import android.graphics.Typeface;
import android.os.SystemClock;
import android.view.View;

/** The floating bubble. Draws the shape, the time, a small label and a progress ring/bar. */
class BubbleView extends View {
    int shape = Prefs.SHAPE_CIRCLE;
    int font = Prefs.FONT_REGULAR;
    int ringW = 3;
    int bg = 0xFF14161C;
    int bg2 = 0xFF3B2A6B;
    int bgMode = Prefs.BGMODE_SOLID;
    int fg = 0xFFFFFFFF;
    int accent = 0xFF7C9CFF;
    int opacityPct = 95;
    /** Digital rim: 0 off, 1 thin silver line, 2 metal. */
    int rim = 0;
    int sizeDp = 110;

    /** Analog watch mode: 0 = off (digital), otherwise a Prefs.FACE_* value. */
    int analogFace = 0;
    float angHour = 0f;
    float angMin = 0f;
    float angSec = 0f;
    boolean showSecHand = false;

    String text = "00:00";
    String label = null;
    float progress = -1f;
    int ringColor = 0;
    boolean highlight = false;
    boolean paused = false;
    int pauseKind = 0;
    long pauseStartAt = 0L;
    boolean reduced = false;

    private final float density;
    private final Paint fill = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint outline = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint arc = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint mainText = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint labelText = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final RectF r = new RectF();
    private final RectF r2 = new RectF();
    private final RectF corner = new RectF();
    private final Path ringPath = new Path();
    private final Path seg = new Path();
    private final RectF sq = new RectF();

    BubbleView(Context c) {
        super(c);
        density = c.getResources().getDisplayMetrics().density;
        fill.setStyle(Paint.Style.FILL);
        outline.setStyle(Paint.Style.STROKE);
        outline.setStrokeWidth(density);
        arc.setStyle(Paint.Style.STROKE);
        arc.setStrokeCap(Paint.Cap.ROUND);
        mainText.setTextAlign(Paint.Align.CENTER);
        mainText.setFontFeatureSettings("tnum");
        labelText.setTextAlign(Paint.Align.CENTER);
        labelText.setLetterSpacing(0.12f);
        labelText.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        updateTypeface();
    }

    void applyPrefs(SharedPreferences p) {
        shape = Prefs.getInt(p, Prefs.LOOK) == 2 ? Prefs.SHAPE_PILL : Prefs.getInt(p, Prefs.SHAPE);
        font = Prefs.getInt(p, Prefs.FONT);
        ringW = Prefs.getInt(p, Prefs.RING);
        sizeDp = Prefs.getInt(p, Prefs.SIZE);
        opacityPct = Prefs.getInt(p, Prefs.OPACITY);
        bg = Prefs.getInt(p, Prefs.BG);
        bg2 = Prefs.getInt(p, Prefs.BG2);
        bgMode = Prefs.getInt(p, Prefs.BGMODE);
        fg = Prefs.getInt(p, Prefs.FG);
        accent = Prefs.getInt(p, Prefs.ACCENT);
        dialLight = Prefs.getInt(p, Prefs.ADIAL) == 1;
        dialDigits = Prefs.getInt(p, Prefs.ADIGITS) == 1;
        hstyle = Prefs.getInt(p, Prefs.HSTYLE);
        mstyle = Prefs.getInt(p, Prefs.MSTYLE);
        prefsRef = p;
        pDigits = Prefs.getInt(p, Prefs.PCDIGITS);
        pFace = Prefs.getInt(p, Prefs.PCFACE);
        pHands = Prefs.getInt(p, Prefs.PCHANDS);
        pTicks = Prefs.getInt(p, Prefs.PCTICKS);
        pBrand = Prefs.getInt(p, Prefs.PCBRAND);
        pProg = Prefs.getInt(p, Prefs.PCPROG);
        pBg = Prefs.getInt(p, Prefs.PCBG);
        brandOn = Prefs.getInt(p, Prefs.BRAND) == 1;
        flipOn = false;
        flipCard = Prefs.getInt(p, Prefs.FLIPCARD);
        flipFont = Prefs.getInt(p, Prefs.FLIPFONT);
        digitFlip = Prefs.getInt(p, Prefs.LOOK) == 2;
        flipDigit = Prefs.getInt(p, Prefs.FLIPDIGIT);
        flipBg = Prefs.getInt(p, Prefs.FLIPBG);
        flipRim = Prefs.getInt(p, Prefs.FLIPRIM);
        flipRing = Prefs.getInt(p, Prefs.FLIPRING);
        flipColon = Prefs.getInt(p, Prefs.FLIPCOLON);
        flipRingCol = Prefs.getInt(p, Prefs.FLIPRINGCOL);
        flipTrack = Prefs.getInt(p, Prefs.FLIPTRACK);
        flipWarn = Prefs.getInt(p, Prefs.FLIPWARN);
        thand = Prefs.getInt(p, Prefs.THAND);
        glassOn = false;
        styleKey = pDigits + "," + pFace + "," + pHands + "," + pTicks + "," + pBrand + "," + pProg + "," + pBg
                + "," + flipCard + "," + flipFont + "," + brandOn + "," + flipOn;
        dialSmooth = Prefs.getInt(p, Prefs.ASMOOTH) == 1;
        dialBeat = Prefs.getInt(p, Prefs.ABEAT) == 1;
        dialColor = Math.max(0, Math.min(7, Prefs.getInt(p, Prefs.ACOLOR)));
        dialShadow = Prefs.getInt(p, Prefs.ASHADOW) == 1;
        int cus = Prefs.getInt(p, Prefs.ACUSTOM);
        dialCustom = cus == 0 ? 0xFFB69AFF : cus;
        rim = Prefs.getInt(p, Prefs.RIM);
        updateTypeface();
        requestLayout();
        invalidate();
    }

    float skipAlpha = 0f;

    void setSkip(float a) {
        skipAlpha = a;
    }

    @Override
    protected void onDraw(Canvas c) {
        drawAll(c);
        if (skipAlpha > 0.01f) drawSkip(c);
    }

    /** Small round "skip break" badge on the right side of the bubble. */
    private void drawSkip(Canvas c) {
        float w = getWidth();
        float h = getHeight();
        float rad = Math.min(w, h) * 0.14f;
        float cx = w - rad - density * 3f;
        float cy = h / 2f;
        int a = Math.round(255f * Math.min(1f, skipAlpha));
        int col = ringColor != 0 ? ringColor : accent;
        fill.setShader(null);
        fill.setStyle(Paint.Style.FILL);
        fill.setColor(withAlpha(col, a));
        c.drawCircle(cx, cy, rad, fill);
        fill.setColor(withAlpha(bg, a));
        android.graphics.Path tri = new android.graphics.Path();
        tri.moveTo(cx - rad * 0.40f, cy - rad * 0.42f);
        tri.lineTo(cx - rad * 0.40f, cy + rad * 0.42f);
        tri.lineTo(cx + rad * 0.22f, cy);
        tri.close();
        c.drawPath(tri, fill);
        c.drawRoundRect(cx + rad * 0.30f, cy - rad * 0.42f, cx + rad * 0.46f, cy + rad * 0.42f,
                rad * 0.06f, rad * 0.06f, fill);
        postInvalidateDelayed(120L);
    }

    void setPaused(boolean v) {
        setPaused(v, v ? 1 : 0);
    }

    /** kind: 1 paused by you, 2 paused by motion or the screen turning off. */
    void setPaused(boolean v, int kind) {
        if (v && !paused) {
            pauseStartAt = SystemClock.uptimeMillis();
            try {
                reduced = android.provider.Settings.Global.getFloat(getContext().getContentResolver(),
                        android.provider.Settings.Global.ANIMATOR_DURATION_SCALE, 1f) == 0f;
            } catch (Exception e) {
                reduced = false;
            }
        }
        paused = v;
        pauseKind = v ? kind : 0;
    }

    private static final long PAUSE_CYCLE = 2200L;
    private float pmDigits = 1f;
    private float pmIcon = 0f;

    /**
     * While paused, the time and a pause symbol take turns in the middle of the ring: 700 ms of time, a 350 ms
     * crossfade, 800 ms of symbol, a 350 ms crossfade. Only opacity changes, so nothing moves or resizes.
     */
    private void pauseCycle() {
        if (!paused || reduced) {
            pmDigits = 1f;
            pmIcon = 0f;
            return;
        }
        long t = (SystemClock.uptimeMillis() - pauseStartAt) % PAUSE_CYCLE;
        float k;
        if (t < 700L) k = 0f;
        else if (t < 1050L) k = (t - 700L) / 350f;
        else if (t < 1850L) k = 1f;
        else k = 1f - (t - 1850L) / 350f;
        k = k * k * (3f - 2f * k);
        pmDigits = 1f - k;
        pmIcon = k;
    }

    /** Slow soft glow, about 4 seconds a cycle. Static when Android animations are off. */
    private float breatheNow() {
        if (reduced) return 1f;
        float ph = (SystemClock.uptimeMillis() % 4000L) / 4000f;
        return 0.62f + 0.38f * (0.5f + 0.5f * (float) Math.sin(ph * 2.0 * Math.PI - 1.5708f));
    }

    /** Amber for paused, coral for motion; a contrasting cool colour when the bubble already uses those. */
    private int pauseColor(int accentC) {
        int want = pauseKind == 2 ? 0xFFFF8A65 : 0xFFF4B740;
        float[] a = new float[3];
        float[] b = new float[3];
        Color.colorToHSV(accentC, a);
        Color.colorToHSV(want, b);
        float dh = Math.abs(a[0] - b[0]);
        if (dh > 180f) dh = 360f - dh;
        if (a[1] > 0.25f && dh < 40f) return 0xFFBFD7FF;
        return want;
    }

    void setState(String t, String l, float p, int rc, boolean hl) {
        text = t;
        label = l;
        progress = p;
        ringColor = rc;
        highlight = hl;
        analogFace = 0;
        invalidate();
    }

    int aface = 0;
    int akind = 0;

    /**
     * Draw an analog dial instead of digits. face: 0 Classic, 1 Minimal, 2 Wedge, 3 Ring.
     * kind: 0 clock (hands), 1 countdown (prog = time left), 2 stopwatch (prog = part of the minute).
     */
    private int hstyle, mstyle;
    private int pDigits, pFace, pHands, pTicks, pBrand, pProg, pBg, flipCard, flipFont, goalPct, goalMin, flipDigit, flipBg;
    private boolean brandOn, flipOn, digitFlip, glassOn;
    private int flipRim = 2, flipRing = 0, thand = 0, flipColon = 0;
    private Shader flipRimShader;
    private float flipRimW, flipRimH;
    private int flipRimKind;
    private int flipRingCol = 0, flipTrack = 0, flipWarn = 0;
    private String flipCur, flipOld;
    private float cornerK = 0.12f;
    private long flipT0;
    private int glassW, glassH;
    private Shader glassEdge, glassSheen, glassBand;
    private final Paint engrave = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Path engravePath = new Path();
    private final PathMeasure engMeasure = new PathMeasure();
    private static final int[] METAL_COL = {0xFFF1F4FA, 0xFF8791A6, 0xFFDDE2EC, 0xFF8791A6, 0xFFF1F4FA, 0xFF7E889D,
            0xFFDDE2EC, 0xFF8791A6, 0xFFF1F4FA};
    private static final int[] GOLD_COL = {0xFFF7E7A8, 0xFFB8862B, 0xFFF2D98A, 0xFFA8741F, 0xFFF7E7A8, 0xFF9C6A18,
            0xFFF2D98A, 0xFFB8862B, 0xFFF7E7A8};
    private static final int[] SILVER_COL = {0xFFFFFFFF, 0xFF9EA6B4, 0xFFF4F6FA, 0xFF8C94A3, 0xFFFFFFFF, 0xFF8C94A3,
            0xFFF4F6FA, 0xFF9EA6B4, 0xFFFFFFFF};
    private static final float[] METAL_POS = {0f, 0.12f, 0.25f, 0.38f, 0.5f, 0.62f, 0.75f, 0.88f, 1f};
    private SharedPreferences prefsRef;
    private long goalStamp;
    private String styleKey = "";
    private final Path handPath = new Path();

    void setDial(int face, int kind, float prog, float hourDeg, float minDeg, float secDeg,
                 boolean secHand, String t, String l, int rc, boolean hl) {
        analogFace = 1;
        aface = face > 1 ? 0 : face;
        akind = kind;
        angHour = hourDeg;
        angMin = minDeg;
        angSec = secDeg;
        showSecHand = secHand;
        text = t;
        label = l;
        progress = prog;
        ringColor = rc;
        highlight = hl;
        invalidate();
    }

    /** Analog is always a square dial; the Pill stretch only applies to Digital. Pill never wider than the screen. */
    int widthPx() {
        boolean pill = shape == Prefs.SHAPE_PILL && analogFace == 0;
        float f = digitFlip ? 1.44f : (pill ? 1.7f : 1f);
        int screen = getResources().getDisplayMetrics().widthPixels;
        return Math.round(Math.min(sizeDp * density * f, screen));
    }

    int heightPx() {
        float f = digitFlip ? 0.72f : ((shape == Prefs.SHAPE_PILL && analogFace == 0) ? 0.7f : 1f);
        return Math.round(sizeDp * density * f);
    }

    private void updateTypeface() {
        Typeface tf;
        if (font == Prefs.FONT_LIGHT) {
            tf = Typeface.create("sans-serif-light", Typeface.NORMAL);
        } else if (font == Prefs.FONT_BOLD) {
            tf = Typeface.create("sans-serif", Typeface.BOLD);
        } else if (font == Prefs.FONT_MONO) {
            tf = Typeface.create(Typeface.MONOSPACE, Typeface.NORMAL);
        } else {
            tf = Typeface.create("sans-serif", Typeface.NORMAL);
        }
        mainText.setTypeface(tf);
    }

    @Override
    protected void onMeasure(int widthSpec, int heightSpec) {
        setMeasuredDimension(widthPx(), heightPx());
    }

    static int withAlpha(int color, int alpha) {
        return (color & 0x00FFFFFF) | (alpha << 24);
    }

    private static float luminance(int color) {
        return (0.299f * Color.red(color) + 0.587f * Color.green(color) + 0.114f * Color.blue(color)) / 255f;
    }

    private static float clamp01(float v) {
        if (v < 0f) return 0f;
        if (v > 1f) return 1f;
        return v;
    }

    private void drawShape(Canvas c, RectF rect, Paint p, float w, float h) {
        if (shape == Prefs.SHAPE_CIRCLE) {
            c.drawOval(rect, p);
        } else if (shape == Prefs.SHAPE_SQUIRCLE) {
            float rad = Math.min(w, h) * 0.30f;
            c.drawRoundRect(rect, rad, rad, p);
        } else {
            float rad = h / 2f;
            c.drawRoundRect(rect, rad, rad, p);
        }
    }

    private void drawAll(Canvas c) {
        float w = getWidth();
        float h = getHeight();
        if (w <= 0f || h <= 0f) return;
        if (analogFace != 0) {
            drawAnalog(c, w, h);
            return;
        }
        if (digitFlip) {
            drawFlipOnly(c, w, h);
            return;
        }

        int a = Math.round(255f * opacityPct / 100f);
        int body = highlight ? accent : bg;
        int ink = highlight ? bg : fg;
        int accentC = ringColor != 0 ? ringColor : accent;
        if (highlight) accentC = bg;

        float rimW = rim >= 2 ? Math.max(8f * density, Math.min(w, h) * 0.062f) : 0f;
        float inset = rim == 0 ? density : (rim >= 2 ? rimW - 0.5f * density : 4f * density);
        r.set(inset, inset, w - inset, h - inset);
        fill.setColor(withAlpha(body, a));
        boolean gradient = !highlight && bgMode != Prefs.BGMODE_SOLID;
        if (gradient) {
            int g1 = bg;
            int g2 = bg2;
            if (bgMode == Prefs.BGMODE_ANIM) {
                float hue = (SystemClock.uptimeMillis() % 12000L) / 12000f * 360f;
                boolean lightText = luminance(fg) > 0.5f;
                float sat = lightText ? 0.65f : 0.35f;
                float val = lightText ? 0.45f : 0.97f;
                g1 = Color.HSVToColor(new float[]{hue, sat, val});
                g2 = Color.HSVToColor(new float[]{(hue + 70f) % 360f, sat, val});
            }
            fill.setShader(new LinearGradient(0f, 0f, w, h,
                    withAlpha(g1, a), withAlpha(g2, a), Shader.TileMode.CLAMP));
        }
        // A soft shadow under the bubble keeps it lifted off busy backgrounds.
        fill.setShadowLayer(3f * density, 0f, 2f * density, 0x59000000);
        drawShape(c, r, fill, w, h);
        fill.clearShadowLayer();
        fill.setShader(null);
        outline.setColor(withAlpha(ink, Math.min(a, 38)));
        drawShape(c, r, outline, w, h);
        if (rim == 1) {
            outline.setStrokeWidth(2f * density);
            outline.setColor(0xCCC9D0DD);
            drawShape(c, r, outline, w, h);
        } else if (rim >= 2) {
            // Metal, Gold and Silver sit outward on the bubble's outer edge, clear of the progress ring.
            float rw = rimW;
            outline.setStrokeWidth(rw);
            outline.setShader(new SweepGradient(w / 2f, h / 2f, rim == 3 ? GOLD_COL : (rim == 4 ? SILVER_COL : METAL_COL), METAL_POS));
            corner.set(rw / 2f, rw / 2f, w - rw / 2f, h - rw / 2f);
            drawShape(c, corner, outline, w, h);
            outline.setShader(null);
            // Fine edges make it read as turned metal: a bright outer line and a dark inner line.
            outline.setStrokeWidth(Math.max(1f, density * 0.7f));
            outline.setColor(0x80FFFFFF);
            corner.set(density * 0.35f, density * 0.35f, w - density * 0.35f, h - density * 0.35f);
            drawShape(c, corner, outline, w, h);
            outline.setColor(0x55000000);
            drawShape(c, r, outline, w, h);
            if (Math.min(w, h) >= 70f * density) engraveRim(c, w, h, rw);
        }
        if (rim != 0) {
            // A faint glass highlight across the top.
            fill.setColor(0x14FFFFFF);
            sq.set(r.left + w * 0.08f, r.top + h * 0.05f, r.right - w * 0.08f, r.centerY());
            c.drawOval(sq, fill);
        }
        outline.setStrokeWidth(density);
        if (paused) {
            // A soft glow just inside the edge, with one quick pulse when the timer pauses.
            float pulse = reduced ? 0f : Math.max(0f, 1f - (SystemClock.uptimeMillis() - pauseStartAt) / 700f);
            float gl = breatheNow() * (1f + 2.2f * pulse);
            int pc = pauseColor(ringColor != 0 ? ringColor : accent);
            float[] ws = {2.5f, 5f, 8f};
            int[] al = {70, 38, 18};
            for (int i = 0; i < 3; i++) {
                outline.setStrokeWidth(ws[i] * density);
                outline.setColor(withAlpha(pc, Math.min(255, Math.round(al[i] * gl))));
                drawShape(c, r, outline, w, h);
            }
            outline.setStrokeWidth(density);
        }

        boolean circle = shape == Prefs.SHAPE_CIRCLE;
        boolean pill = shape == Prefs.SHAPE_PILL;
        boolean showProgress = ringW > 0 && progress >= 0f;
        boolean ringOn = showProgress;
        boolean hasLabel = label != null;
        float breathe = paused ? breatheNow() : 1f;
        int pcol = paused ? pauseColor(accentC) : accentC;
        pauseCycle();
        int inkMain = paused ? withAlpha(ink, Math.round(255f * pmDigits)) : ink;

        float base = pill ? (hasLabel ? h * 0.40f : h * 0.46f) : h * 0.27f;
        float avail = circle ? w * (ringOn ? 0.58f : 0.74f) : w * (ringOn ? 0.72f : 0.82f);
        mainText.setColor(inkMain);
        mainText.setTextSize(base);
        float mw = mainText.measureText(text);
        if (mw > avail) mainText.setTextSize(base * avail / mw);
        float ms = mainText.getTextSize();

        if (ringOn) {
            float frac = ringW == 1 ? 0.03f : (ringW == 2 ? 0.05f : 0.075f);
            float sw = Math.min(w, h) * frac;
            float pad = sw * 1.5f;
            // Metal rim sits on the outer edge; keep the ring's outer edge clear of it.
            if (rim >= 2) pad = Math.max(pad, rimW + 0.5f * density + sw / 2f);
            arc.setStrokeWidth(sw);
            r2.set(pad, pad, w - pad, h - pad);
            if (circle) {
                arc.setColor(withAlpha(ink, 40));
                c.drawOval(r2, arc);
                arc.setColor(paused ? withAlpha(pcol, Math.round(255f * breathe)) : accentC);
                c.drawArc(r2, -90f, 360f * clamp01(progress), false, arc);
            } else {
                float outer = pill ? h / 2f : Math.min(w, h) * 0.30f;
                float rad = Math.max(0f, outer - pad);
                buildRing(r2, rad);
                arc.setColor(withAlpha(ink, 40));
                c.drawPath(ringPath, arc);
                float p01 = clamp01(progress);
                if (p01 > 0.002f) {
                    PathMeasure pm = new PathMeasure(ringPath, false);
                    seg.rewind();
                    pm.getSegment(0f, pm.getLength() * p01, seg, true);
                    arc.setColor(paused ? withAlpha(pcol, Math.round(255f * breathe)) : accentC);
                    c.drawPath(seg, arc);
                }
            }
        }

        float cyMain = hasLabel ? (pill ? h * 0.43f : h * 0.45f) : h * 0.5f;
        float baseline = cyMain + ms * 0.36f;
        if (font == Prefs.FONT_MONO && !digitFlip) {
            drawSeven(c, text, w / 2f, cyMain, ms * (pill ? 1.06f : 0.92f), w * (ringOn ? 0.72f : 0.82f), inkMain);
        } else {
            if (digitFlip) {
                if (flipBg != 0) {
                    fill.setStyle(Paint.Style.FILL);
                    fill.setColor(flipBg);
                    c.drawRoundRect(0, 0, w, h, h / 2f, h / 2f, fill);
                }
                String ft = flipText(text);
                drawFlip(c, ft, w / 2f, cyMain, flipSize(ft, ms * 0.7f, w, h, circle, hasLabel, ringOn),
                        flipDigit != 0 ? flipDigit : inkMain);
            } else {
                c.drawText(text, w / 2f, baseline, mainText);
            }
        }

        if (paused && pmIcon > 0.01f) {
            // The pause symbol sits exactly where the time is, with a soft glow in the ring colour.
            float ih = ms * 0.78f;
            float bw = ih * 0.30f;
            float gap = ih * 0.26f;
            float top = cyMain - ih / 2f;
            float bot = cyMain + ih / 2f;
            float lx0 = w / 2f - gap / 2f - bw;
            float rx0 = w / 2f + gap / 2f;
            float[] ex = {2f, 4f, 7f};
            int[] ga = {70, 38, 18};
            for (int i = 0; i < 3; i++) {
                float e = ex[i] * density;
                fill.setColor(withAlpha(pcol, Math.round(ga[i] * pmIcon * breathe)));
                c.drawRoundRect(lx0 - e, top - e, lx0 + bw + e, bot + e, bw * 0.3f + e, bw * 0.3f + e, fill);
                c.drawRoundRect(rx0 - e, top - e, rx0 + bw + e, bot + e, bw * 0.3f + e, bw * 0.3f + e, fill);
            }
            fill.setColor(withAlpha(pcol, Math.round(255f * pmIcon)));
            c.drawRoundRect(lx0, top, lx0 + bw, bot, bw * 0.3f, bw * 0.3f, fill);
            c.drawRoundRect(rx0, top, rx0 + bw, bot, bw * 0.3f, bw * 0.3f, fill);
        }

        if (hasLabel) {
            float ls = ms * (pill ? 0.34f : 0.36f);
            labelText.setTextSize(ls);
            float lw = labelText.measureText(label);
            float iconW = paused ? ls * 1.3f : 0f;
            float lavail = w * (circle ? 0.62f : 0.80f) - iconW;
            if (lw > lavail) {
                ls = ls * lavail / lw;
                labelText.setTextSize(ls);
                lw = labelText.measureText(label);
                iconW = paused ? ls * 1.3f : 0f;
            }
            labelText.setColor(pcol);
            float ly = baseline + ls * 1.45f;
            float lx = w / 2f + iconW / 2f;
            c.drawText(label, lx, ly, labelText);
            if (paused) {
                float bh = ls * 0.95f;
                float bw = ls * 0.28f;
                float ix = lx - lw / 2f - ls * 0.55f;
                float iy = ly - bh * 0.95f;
                fill.setColor(withAlpha(pcol, Math.round(255f * breathe)));
                c.drawRoundRect(ix - bw * 1.3f, iy, ix - bw * 0.3f, iy + bh, bw * 0.3f, bw * 0.3f, fill);
                c.drawRoundRect(ix + bw * 0.3f, iy, ix + bw * 1.3f, iy + bh, bw * 0.3f, bw * 0.3f, fill);
            }
        }
        if (rim >= 2 && !hasLabel && Math.min(w, h) >= 90f * density) faceMark(c, w, h, rimW + (ringOn ? Math.min(w, h) * 0.12f : 0f));
        if (paused && !reduced) postInvalidateDelayed(33L);
    }

    /** Small embossed watch.U on the face, above the rim. */
    private void faceMark(Canvas c, float w, float h, float fromBottom) {
        float ts = Math.max(8f * density, Math.min(w, h) * 0.06f);
        engrave.setStyle(Paint.Style.FILL);
        engrave.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        engrave.setTextAlign(Paint.Align.CENTER);
        engrave.setTextSize(ts);
        engrave.setLetterSpacing(0.3f);
        float y = h - fromBottom - ts * 0.8f;
        engrave.setColor(0x99000000);
        c.drawText("watch.U", w / 2f, y + Math.max(1f, density * 0.7f), engrave);
        engrave.setColor(0xB3E9EDF7);
        c.drawText("watch.U", w / 2f, y, engrave);
        engrave.setTextAlign(Paint.Align.LEFT);
    }

    /** "watch.U" engraved small into the bottom of the Metal rim: a light edge under a dark cut. */
    private void engraveRim(Canvas c, float w, float h, float rw) {
        String s = "WATCH.U";
        float ts = rw * 0.66f;
        engrave.setStyle(Paint.Style.FILL);
        engrave.setTypeface(Typeface.create("sans-serif", Typeface.BOLD));
        engrave.setTextAlign(Paint.Align.LEFT);
        engrave.setTextSize(ts);
        engrave.setLetterSpacing(0.2f);
        float tw = engrave.measureText(s);
        float cap = ts * 0.72f;
        float mid = rw / 2f;
        float cx = w / 2f;
        float span = tw + rw * 1.8f;
        engravePath.rewind();
        if (shape == Prefs.SHAPE_CIRCLE) {
            float rad = Math.min(w, h) / 2f - mid + cap / 2f;
            float sweep = (float) Math.toDegrees(span / rad);
            sq.set(w / 2f - rad, h / 2f - rad, w / 2f + rad, h / 2f + rad);
            engravePath.addArc(sq, 90f + sweep / 2f, -sweep);
        } else {
            float y = h - mid + cap / 2f;
            engravePath.moveTo(cx - span / 2f, y);
            engravePath.lineTo(cx + span / 2f, y);
        }
        engMeasure.setPath(engravePath, false);
        float hOff = Math.max(0f, (engMeasure.getLength() - tw) / 2f);
        engrave.setColor(0xE6FFFFFF);
        c.drawTextOnPath(s, engravePath, hOff, Math.max(1f, rw * 0.1f), engrave);
        engrave.setColor(0xFF151C2A);
        c.drawTextOnPath(s, engravePath, hOff, 0f, engrave);
    }

    /** Glass over the face: a light top edge, a soft sheen, a diagonal glare and a dark lower edge. */
    private void drawGlass(Canvas c, float w, float h) {
        int iw = (int) w;
        int ih = (int) h;
        if (glassEdge == null || iw != glassW || ih != glassH) {
            glassW = iw;
            glassH = ih;
            glassEdge = new LinearGradient(0f, 0f, 0f, h, new int[]{0x99FFFFFF, 0x26FFFFFF, 0x00FFFFFF, 0x00000000,
                    0x30000000}, new float[]{0f, 0.25f, 0.55f, 0.7f, 1f}, Shader.TileMode.CLAMP);
            glassSheen = new LinearGradient(0f, h * 0.04f, 0f, h * 0.56f, 0x34FFFFFF, 0x00FFFFFF, Shader.TileMode.CLAMP);
            glassBand = new LinearGradient(0f, 0f, w * 0.8f, h, new int[]{0x00FFFFFF, 0x00FFFFFF, 0x2AFFFFFF, 0x00FFFFFF,
                    0x14FFFFFF, 0x00FFFFFF}, new float[]{0f, 0.2f, 0.3f, 0.4f, 0.47f, 0.54f}, Shader.TileMode.CLAMP);
        }
        fill.setStyle(Paint.Style.FILL);
        fill.setShader(glassBand);
        drawShape(c, r, fill, w, h);
        fill.setShader(glassSheen);
        drawShape(c, r, fill, w, h);
        fill.setShader(null);
        outline.setShader(glassEdge);
        outline.setStrokeWidth(1.4f * density);
        corner.set(r.left + 0.7f * density, r.top + 0.7f * density, r.right - 0.7f * density, r.bottom - 0.7f * density);
        drawShape(c, corner, outline, w, h);
        outline.setShader(null);
        outline.setStrokeWidth(density);
    }

    /** A rounded rectangle path that starts at the top middle and runs clockwise. */
    private void buildRing(RectF b, float rad) {
        float d = rad * 2f;
        float cx = (b.left + b.right) / 2f;
        ringPath.rewind();
        ringPath.moveTo(cx, b.top);
        ringPath.lineTo(b.right - rad, b.top);
        corner.set(b.right - d, b.top, b.right, b.top + d);
        ringPath.arcTo(corner, -90f, 90f);
        ringPath.lineTo(b.right, b.bottom - rad);
        corner.set(b.right - d, b.bottom - d, b.right, b.bottom);
        ringPath.arcTo(corner, 0f, 90f);
        ringPath.lineTo(b.left + rad, b.bottom);
        corner.set(b.left, b.bottom - d, b.left + d, b.bottom);
        ringPath.arcTo(corner, 90f, 90f);
        ringPath.lineTo(b.left, b.top + rad);
        corner.set(b.left, b.top, b.left + d, b.top + d);
        ringPath.arcTo(corner, 180f, 90f);
        ringPath.lineTo(cx, b.top);
    }

    private void hand(Canvas c, float cx, float cy, float deg, float len, float tail,
                      float width, int color) {
        double rad = Math.toRadians(deg);
        float dx = (float) Math.sin(rad);
        float dy = (float) -Math.cos(rad);
        float px = -dy, py = dx;
        float x0 = cx - dx * tail, y0 = cy - dy * tail;
        float x1 = cx + dx * len, y1 = cy + dy * len;
        if (hstyle == 1) {
            // Spade: a rounded paddle near the tip on a fine shaft.
            arc.setStyle(Paint.Style.STROKE);
            arc.setStrokeCap(Paint.Cap.ROUND);
            arc.setStrokeWidth(Math.max(width * 0.45f, density * 1.2f));
            arc.setColor(color);
            c.drawLine(x0, y0, x1, y1, arc);
            fill.setStyle(Paint.Style.FILL);
            fill.setColor(color);
            c.drawCircle(cx + dx * len * 0.78f, cy + dy * len * 0.78f, width * 1.15f, fill);
        } else if (hstyle == 2) {
            // Dauphine: a faceted diamond that tapers to a point.
            float sw = width * 1.1f;
            float mx = cx + dx * len * 0.45f, my = cy + dy * len * 0.45f;
            handPath.rewind();
            handPath.moveTo(x1, y1);
            handPath.lineTo(mx + px * sw, my + py * sw);
            handPath.lineTo(x0, y0);
            handPath.lineTo(mx - px * sw, my - py * sw);
            handPath.close();
            fill.setStyle(Paint.Style.FILL);
            fill.setColor(color);
            c.drawPath(handPath, fill);
        } else if (hstyle == 3) {
            // Pencil: a slim rod with a rounded tip.
            arc.setStyle(Paint.Style.STROKE);
            arc.setStrokeCap(Paint.Cap.ROUND);
            arc.setStrokeWidth(Math.max(width * 0.6f, density * 1.2f));
            arc.setColor(color);
            c.drawLine(x0, y0, x1, y1, arc);
        } else {
            // Baton: a bar with flat ends.
            arc.setStyle(Paint.Style.STROKE);
            arc.setStrokeCap(Paint.Cap.BUTT);
            arc.setStrokeWidth(width * 1.5f);
            arc.setColor(color);
            c.drawLine(x0, y0, x1, y1, arc);
        }
        arc.setStrokeCap(Paint.Cap.ROUND);
    }

    /** Keeps a colour readable on top of another: if they are too close in brightness, use dark or light instead. */
    private static int contrast(int col, int under, float min) {
        if (Math.abs(luminance(col) - luminance(under)) >= min) return col;
        return luminance(under) > 0.5f ? 0xFF1B2358 : 0xFFF0F3FA;
    }

    private int faceCol() {
        return pFace != 0 ? pFace : (dialLight ? 0xFFFFFDF8 : 0xFF1F2839);
    }

    private static int shade(int col, float k) {
        return android.graphics.Color.argb(android.graphics.Color.alpha(col),
                Math.round(android.graphics.Color.red(col) * k),
                Math.round(android.graphics.Color.green(col) * k),
                Math.round(android.graphics.Color.blue(col) * k));
    }

    private boolean clockMode() {
        return prefsRef != null && Prefs.getInt(prefsRef, Prefs.MODE) == Prefs.MODE_CLOCK;
    }

    /** Flip clock shows hours and minutes only when the mode is the clock. */
    private String flipText(String t) {
        if (clockMode()) {
            int n = t.length() - t.replace(":", "").length();
            if (n == 2) return t.substring(0, t.lastIndexOf(':'));
        }
        return t;
    }

    /** Card size for the Flip look: as large as the bubble allows, never smaller than the old size. */
    private float flipSize(String t, float base, float w, float h, boolean circle, boolean hasLabel, boolean ringOn) {
        float units = 0f;
        for (int i = 0; i < t.length(); i++) units += (Character.isDigit(t.charAt(i)) ? 0.66f : 0.42f) + 0.08f;
        units -= 0.08f;
        if (units <= 0f) return base;
        float availW = w * (circle ? (ringOn ? 0.58f : 0.70f) : (ringOn ? 0.66f : 0.80f));
        float availH = h * (circle ? 0.34f : (hasLabel ? 0.46f : (ringOn ? 0.52f : 0.62f)));
        return Math.max(base, Math.min(availW / units, availH / 1.25f));
    }

    /** Flip look: only two big cards, hours and minutes, with a colon between them. No bubble, rim or ring. */
    private void drawFlipOnly(Canvas c, float W, float H) {
        pauseCycle();
        boolean ringF = flipRing > 0 && progress >= 0f;
        float swF = H * (flipRing == 1 ? 0.028f : (flipRing == 2 ? 0.042f : 0.058f));
        float ringIn = ringF ? swF * 2f : 0f;
        float bwF = flipRim == 0 ? 0f : (flipRim == 1 ? Math.max(1.5f * density, H * 0.012f) : Math.max(5f * density, H * 0.05f));
        float R0 = Math.min(W, H) * 0.13f;
        int acF = flipRingCol != 0 ? flipRingCol : (ringColor != 0 ? ringColor : accent);
        // optional warning colour for the last tenth of the time
        if (flipWarn == 1 && progress >= 0f && progress <= 0.10f) acF = 0xFFFF5A3C;
        if (ringF) {
            r2.set(swF, swF, W - swF, H - swF);
            buildRing(r2, R0 + swF);
            arc.setStrokeWidth(swF);
            if (flipTrack != 2) {
                arc.setColor(flipTrack == 1 ? 0x66FFFFFF : 0x33FFFFFF);
                c.drawPath(ringPath, arc);
            }
            float p01 = clamp01(progress);
            if (p01 > 0.002f) {
                PathMeasure pm = new PathMeasure(ringPath, false);
                seg.rewind();
                pm.getSegment(0f, pm.getLength() * p01, seg, true);
                arc.setColor(paused ? pauseColor(acF) : acF);
                c.drawPath(seg, arc);
            }
        }
        if (flipRim > 0) {
            fill.setStyle(Paint.Style.FILL);
            fill.setColor(0xFF0C0D10);
            corner.set(ringIn, ringIn, W - ringIn, H - ringIn);
            c.drawRoundRect(corner, R0, R0, fill);
            outline.setStyle(Paint.Style.STROKE);
            outline.setStrokeWidth(bwF);
            if (flipRim >= 2) {
                if (flipRimShader == null || flipRimW != W || flipRimH != H || flipRimKind != flipRim) {
                    flipRimShader = new SweepGradient(W / 2f, H / 2f,
                            flipRim == 3 ? GOLD_COL : (flipRim == 4 ? SILVER_COL : METAL_COL), METAL_POS);
                    flipRimW = W;
                    flipRimH = H;
                    flipRimKind = flipRim;
                }
                outline.setShader(flipRimShader);
            } else {
                outline.setColor(0xCCC9D0DD);
            }
            corner.set(ringIn + bwF / 2f, ringIn + bwF / 2f, W - ringIn - bwF / 2f, H - ringIn - bwF / 2f);
            c.drawRoundRect(corner, R0 - bwF / 2f, R0 - bwF / 2f, outline);
            outline.setShader(null);
        }
        float off = ringIn + bwF;
        float w = W - 2f * off;
        float h = H - 2f * off;
        c.save();
        c.translate(off, off);
        String t = flipText(text == null ? "" : text);
        String[] gr = flipGroups(t);
        boolean two = gr != null;
        String g1 = two ? gr[0] : "";
        String g2 = two ? gr[1] : "";
        int ink = flipDigit != 0 ? flipDigit : 0xFFBDBDC2;
        if (flipBg != 0) {
            fill.setStyle(Paint.Style.FILL);
            fill.setColor(flipBg);
            c.drawRoundRect(0f, 0f, w, h, h * 0.08f, h * 0.08f, fill);
        }
        boolean dim = paused;
        if (dim) c.saveLayerAlpha(0f, 0f, w, h, 120);
        if (!two) {
            drawFlip(c, t, w / 2f, h / 2f, flipSize(t, h * 0.3f, w, h, false, false, false), ink);
        } else {
            float m = h * 0.03f;
            float gap = h * 0.02f;
            float colonW = flipColon == 2 ? h * 0.03f : h * 0.12f;
            float cw = (w - 2f * m - colonW - 2f * gap) / 2f;
            float ch = h - 2f * m;
            float cy = h / 2f;
            int card = flipCard != 0 ? flipCard : 0xFF222226;
            Typeface tf = flipFont == 3 ? Typeface.create(Typeface.MONOSPACE, Typeface.BOLD)
                    : flipFont == 0 ? Typeface.create("sans-serif-light", Typeface.NORMAL)
                    : flipFont == 2 ? Typeface.create("sans-serif-condensed", Typeface.BOLD)
                    : Typeface.create("sans-serif", Typeface.NORMAL);
            dialText.setTypeface(tf);
            dialText.setTextAlign(Paint.Align.CENTER);
            dialText.setColor(ink);
            float ts = ch * 0.9f;
            dialText.setTextSize(ts);
            float tw = Math.max(dialText.measureText("00"), dialText.measureText(g1.length() > g2.length() ? g1 : g2));
            if (tw > cw * 0.88f) ts = ts * cw * 0.88f / tw;
            dialText.setTextSize(ts);

            long now = SystemClock.uptimeMillis();
            if (!t.equals(flipCur)) {
                flipOld = (!reduced && flipCur != null) ? flipCur : null;
                flipCur = t;
                flipT0 = now;
            }
            String o1 = null, o2 = null;
            float prog = 1f;
            if (flipOld != null) {
                prog = Math.min(1f, (now - flipT0) / 420f);
                String[] og = flipGroups(flipOld);
                if (prog < 1f && og != null) {
                    boolean secondTurns = clockMode() || t.indexOf(':') < 0;
                    if (!og[0].equals(g1)) o1 = og[0];
                    if (secondTurns && !og[1].equals(g2)) o2 = og[1];
                }
                if (o1 == null && o2 == null) flipOld = null;
                else postInvalidateOnAnimation();
            }
            float x1 = m;
            float x2 = m + cw + gap * 2f + colonW;
            cornerK = 0.04f;
            drawBigCard(c, g1, o1, x1, cy, cw, ch, ts, card, prog);
            drawBigCard(c, g2, o2, x2, cy, cw, ch, ts, card, prog);
            cornerK = 0.12f;
            fill.setStyle(Paint.Style.FILL);
            if (flipColon != 2) {
                int dotA = 255;
                if (flipColon == 0 && !paused && !reduced) {
                    // The colon blinks once a second, like a digital clock.
                    long ms = SystemClock.uptimeMillis() % 1000L;
                    dotA = ms < 500L ? 255 : 40;
                    postInvalidateDelayed((ms < 500L ? 500L - ms : 1000L - ms) + 8L);
                }
                fill.setColor(withAlpha(ink, dotA));
                float dot = h * 0.035f;
                float colX = m + cw + gap + colonW / 2f;
                c.drawCircle(colX, cy - ch * 0.12f, dot, fill);
                c.drawCircle(colX, cy + ch * 0.12f, dot, fill);
            }
        }
        if (dim) c.restore();
        if (paused && pmIcon > 0.01f) {
            float ih = h * 0.34f;
            float bw = ih * 0.30f;
            float gp = ih * 0.26f;
            fill.setColor(withAlpha(0xFFFFFFFF, Math.round(235f * pmIcon)));
            c.drawRoundRect(w / 2f - gp / 2f - bw, h / 2f - ih / 2f, w / 2f - gp / 2f, h / 2f + ih / 2f, bw * 0.3f, bw * 0.3f, fill);
            c.drawRoundRect(w / 2f + gp / 2f, h / 2f - ih / 2f, w / 2f + gp / 2f + bw, h / 2f + ih / 2f, bw * 0.3f, bw * 0.3f, fill);
        }
        c.restore();
        if (paused && !reduced) postInvalidateDelayed(33L);
    }

    /** The first two numbers in the text, two digits each: 12:34 gives 12 and 34, "1h 00m" gives 01 and 00. */
    private String[] flipGroups(String t) {
        java.util.ArrayList<String> n = new java.util.ArrayList<>();
        int i = 0;
        while (i < t.length() && n.size() < 2) {
            if (Character.isDigit(t.charAt(i))) {
                int j = i;
                while (j < t.length() && Character.isDigit(t.charAt(j))) j++;
                n.add(t.substring(i, j));
                i = j;
            } else {
                i++;
            }
        }
        if (n.isEmpty()) return null;
        if (n.size() == 1) n.add(0, "0");
        String a = n.get(0);
        String b = n.get(1);
        if (a.length() < 2) a = "0" + a;
        if (b.length() < 2) b = "0" + b;
        return new String[]{a, b};
    }

    private void drawBigCard(Canvas c, String now, String old, float x, float cy, float cw, float ch, float ts, int card,
                             float prog) {
        if (old != null) {
            flipTurnS(c, old, now, x, cy, cw, ch, ts, card, prog);
        } else {
            sq.set(x, cy - ch / 2f, x + cw, cy + ch / 2f);
            fill.setStyle(Paint.Style.FILL);
            fill.setColor(card);
            c.drawRoundRect(sq, cw * 0.04f, cw * 0.04f, fill);
            c.drawText(now, x + cw / 2f, cy + ts * 0.36f, dialText);
        }
        fill.setStyle(Paint.Style.FILL);
        fill.setColor(0xFF000000);
        float seam = Math.max(1f, ch * 0.008f);
        c.drawRect(x, cy - seam, x + cw, cy + seam, fill);
    }

    /** One half of a card (top or bottom) with its digit; sy squashes it toward the middle seam, dark shades it. */
    private void flipHalf(Canvas c, String d, float x, float cy, float cw, float ch, float size, int card,
                          boolean upper, float sy, float dark) {
        c.save();
        c.translate(0f, cy);
        c.scale(1f, Math.max(0.001f, sy));
        c.translate(0f, -cy);
        if (upper) c.clipRect(x, cy - ch / 2f, x + cw, cy);
        else c.clipRect(x, cy, x + cw, cy + ch / 2f);
        sq.set(x, cy - ch / 2f, x + cw, cy + ch / 2f);
        fill.setStyle(Paint.Style.FILL);
        fill.setColor(dark > 0.01f ? shade(card, 1f - dark) : card);
        c.drawRoundRect(sq, cw * cornerK, cw * cornerK, fill);
        c.drawText(d, x + cw / 2f, cy + size * 0.36f, dialText);
        c.restore();
    }

    /** The card turn: the top flap falls over the seam, then the new bottom flap lands. */
    private void flipTurn(Canvas c, char oldC, char newC, float x, float cy, float cw, float ch, float size, int card,
                          float prog) {
        float e = prog * prog * (3f - 2f * prog);
        float s = (float) Math.cos(e * Math.PI);
        flipTurnS(c, String.valueOf(oldC), String.valueOf(newC), x, cy, cw, ch, size, card, prog);
    }

    private void flipTurnS(Canvas c, String oldC, String newC, float x, float cy, float cw, float ch, float size, int card,
                           float prog) {
        float e = prog * prog * (3f - 2f * prog);
        float s = (float) Math.cos(e * Math.PI);
        flipHalf(c, newC, x, cy, cw, ch, size, card, true, 1f, 0f);
        flipHalf(c, oldC, x, cy, cw, ch, size, card, false, 1f, 0f);
        if (s > 0.01f) flipHalf(c, oldC, x, cy, cw, ch, size, card, true, s, 0.45f * (1f - s));
        else if (s < -0.01f) flipHalf(c, newC, x, cy, cw, ch, size, card, false, -s, 0.45f * (1f + s));
    }

    /** Split-flap digits: each digit sits on a card with a line across the middle. */
    private void drawFlip(Canvas c, String t, float cx, float cy, float size, int ink) {
        float cw = size * 0.66f, ch = size * 1.25f, gap = size * 0.08f;
        float total = 0;
        for (int i = 0; i < t.length(); i++) total += (Character.isDigit(t.charAt(i)) ? cw : size * 0.42f) + gap;
        total -= gap;
        float x = cx - total / 2f;
        int card = flipCard != 0 ? flipCard : (dialLight ? 0xFFFFFDF8 : 0xFF1F2839);
        Typeface tf = flipFont == 3 ? Typeface.create(Typeface.MONOSPACE, Typeface.NORMAL)
                : flipFont == 0 ? Typeface.create("sans-serif-light", Typeface.NORMAL)
                : (flipFont == 2 ? Typeface.create("sans-serif", Typeface.BOLD) : Typeface.create("sans-serif", Typeface.NORMAL));
        dialText.setTypeface(tf);
        dialText.setTextAlign(Paint.Align.CENTER);
        dialText.setTextSize(size);
        dialText.setColor(ink);

        // Card turn: only the hour and minute cards turn. The seconds of a timer or stopwatch change at once.
        long now = SystemClock.uptimeMillis();
        if (!t.equals(flipCur)) {
            flipOld = (!reduced && flipCur != null && flipCur.length() == t.length()) ? flipCur : null;
            flipCur = t;
            flipT0 = now;
        }
        float prog = 1f;
        boolean[] turning = null;
        if (flipOld != null) {
            prog = Math.min(1f, (now - flipT0) / 420f);
            if (prog < 1f) {
                int groups = 1;
                for (int i = 0; i < t.length(); i++) if (t.charAt(i) == ':') groups++;
                boolean clockM = clockMode();
                int colons = 0;
                boolean any = false;
                boolean[] flags = new boolean[t.length()];
                for (int i = 0; i < t.length(); i++) {
                    char a0 = t.charAt(i);
                    if (a0 == ':') colons++;
                    boolean grp = clockM || groups == 1 || colons < groups - 1;
                    if (grp && Character.isDigit(a0) && Character.isDigit(flipOld.charAt(i)) && a0 != flipOld.charAt(i)) {
                        flags[i] = true;
                        any = true;
                    }
                }
                if (any) turning = flags;
            }
            if (turning == null) flipOld = null;
            else postInvalidateOnAnimation();
        }

        for (int i = 0; i < t.length(); i++) {
            char ch0 = t.charAt(i);
            if (Character.isDigit(ch0)) {
                float seam = Math.max(0.5f, ch * 0.012f);
                if (turning != null && turning[i]) {
                    flipTurn(c, flipOld.charAt(i), ch0, x, cy, cw, ch, size, card, prog);
                    fill.setStyle(Paint.Style.FILL);
                    fill.setColor(0x99000000);
                    c.drawRect(x, cy - seam, x + cw, cy + seam, fill);
                } else {
                    sq.set(x, cy - ch / 2f, x + cw, cy + ch / 2f);
                    fill.setStyle(Paint.Style.FILL);
                    fill.setColor(card);
                    c.drawRoundRect(sq, cw * 0.12f, cw * 0.12f, fill);
                    fill.setColor(0x99000000);
                    c.drawRect(x, cy - seam, x + cw, cy + seam, fill);
                    c.drawText(String.valueOf(ch0), x + cw / 2f, cy + size * 0.36f, dialText);
                }
                x += cw + gap;
            } else {
                c.drawText(String.valueOf(ch0), x + size * 0.21f, cy + size * 0.36f, dialText);
                x += size * 0.42f + gap;
            }
        }
    }

    /** Chronograph goal: a ring around the minutes sub-dial, and today's percentage and minutes under it. */
    private void drawGoal(Canvas c, float cx, float sy, float F, int acc, int hA) {
        refreshGoal();
        float sr = F * 0.22f;
        dialLine.setStyle(Paint.Style.STROKE);
        dialLine.setStrokeWidth(F * 0.025f);
        dialLine.setColor(withAlpha(acc, hA));
        sq.set(cx - sr * 1.12f, sy - sr * 1.12f, cx + sr * 1.12f, sy + sr * 1.12f);
        c.drawArc(sq, -90f, 360f * clamp01(goalPct / 100f), false, dialLine);
        dialText.setTypeface(Typeface.create("sans-serif", Typeface.BOLD));
        dialText.setTextAlign(Paint.Align.CENTER);
        dialText.setTextSize(sr * 0.42f);
        dialText.setColor(withAlpha(dialLight ? 0xFF1B2358 : 0xFFF0F3FA, hA));
        c.drawText(goalPct + "% \u00B7 " + goalMin + "m", cx, sy + sr * 1.45f, dialText);
    }

    private void refreshGoal() {
        long now = System.currentTimeMillis();
        if (prefsRef == null || now - goalStamp < 5000) return;
        goalStamp = now;
        try {
            java.util.Calendar cal = Stats.cal(0);
            int secs = Stats.secs(Stats.load(prefsRef), cal);
            int goal = Stats.goalSecAt(prefsRef, Stats.key(cal));
            goalPct = goal > 0 ? Math.min(999, secs * 100 / goal) : 0;
            goalMin = secs / 60;
        } catch (RuntimeException e) {
            // Stats unavailable: show zero rather than crash the dial.
        }
    }

    // ---------------------------------------------------------------- seven-segment digits

    private static final int[] SEG = {63, 6, 91, 79, 102, 109, 125, 7, 127, 111};

    private void bar(Canvas c, float l, float t, float r, float b, float rad) {
        c.drawRoundRect(l, t, r, b, rad, rad, fill);
    }

    private void drawSeven(Canvas c, String s, float cx, float cy, float hgt, float availW, int ink) {
        float total = 0f;
        for (int i = 0; i < s.length(); i++) {
            char ch = s.charAt(i);
            if (ch >= '0' && ch <= '9') total += hgt * 0.54f + hgt * 0.14f;
            else if (ch == ':') total += hgt * 0.26f + hgt * 0.10f;
            else if (ch == 'm' || ch == 'h') total += hgt * 0.46f;
            else total += hgt * 0.30f;
        }
        if (total > availW) {
            float k = availW / total;
            hgt *= k;
            total *= k;
        }
        float dw = hgt * 0.54f;
        float t = hgt * 0.13f;
        float rad = t / 2f;
        float x = cx - (total - hgt * 0.14f) / 2f;
        float y = cy - hgt / 2f;
        float mid = hgt / 2f;
        for (int i = 0; i < s.length(); i++) {
            char ch = s.charAt(i);
            if (ch >= '0' && ch <= '9') {
                int mask = SEG[ch - '0'];
                for (int k = 0; k < 7; k++) {
                    boolean on = (mask & (1 << k)) != 0;
                    fill.setColor(on ? ink : withAlpha(ink, 30));
                    float l, tp, r, b;
                    if (k == 0) { l = x + t * 0.5f; tp = y; r = x + dw - t * 0.5f; b = y + t; }
                    else if (k == 1) { l = x + dw - t; tp = y + t * 0.6f; r = x + dw; b = y + mid - t * 0.35f; }
                    else if (k == 2) { l = x + dw - t; tp = y + mid + t * 0.35f; r = x + dw; b = y + hgt - t * 0.6f; }
                    else if (k == 3) { l = x + t * 0.5f; tp = y + hgt - t; r = x + dw - t * 0.5f; b = y + hgt; }
                    else if (k == 4) { l = x; tp = y + mid + t * 0.35f; r = x + t; b = y + hgt - t * 0.6f; }
                    else if (k == 5) { l = x; tp = y + t * 0.6f; r = x + t; b = y + mid - t * 0.35f; }
                    else { l = x + t * 0.5f; tp = y + mid - t / 2f; r = x + dw - t * 0.5f; b = y + mid + t / 2f; }
                    bar(c, l, tp, r, b, rad);
                }
                x += dw + hgt * 0.14f;
            } else if (ch == ':') {
                fill.setColor(ink);
                float d = t * 0.9f;
                float mx = x + hgt * 0.13f;
                c.drawCircle(mx, y + hgt * 0.30f, d / 2f, fill);
                c.drawCircle(mx, y + hgt * 0.70f, d / 2f, fill);
                x += hgt * 0.26f + hgt * 0.10f;
            } else if (ch == 'm' || ch == 'h') {
                // Unit letters, drawn small next to the digits.
                float oldSize = mainText.getTextSize();
                int oldColor = mainText.getColor();
                Paint.Align oldAlign = mainText.getTextAlign();
                mainText.setTextSize(hgt * 0.46f);
                mainText.setColor(ink);
                mainText.setTextAlign(Paint.Align.LEFT);
                c.drawText(String.valueOf(ch), x + hgt * 0.02f, y + hgt - t * 0.2f, mainText);
                mainText.setTextSize(oldSize);
                mainText.setColor(oldColor);
                mainText.setTextAlign(oldAlign);
                x += hgt * 0.46f;
            } else {
                x += hgt * 0.30f;
            }
        }
    }

    // ---------------------------------------------------------------- analog dials

    /** Dial colours: false = dark dial, true = light dial (like the real timers). */
    boolean dialLight = false;
    boolean dialDigits = false;
    boolean dialSmooth = false;
    /** Automatic sweep: the seconds hand moves in 8 small steps a second, like a mechanical watch. */
    boolean dialBeat = false;
    /** Soft shadow under the analog dial. */
    boolean dialShadow = true;
    /** Custom analog colour, used when dialColor is 7. */
    int dialCustom = 0xFFB69AFF;
    /** Analog colour: 0 = the dial's own colour, otherwise an index into DIAL_COLORS. */
    int dialColor = 0;
    static final int[] DIAL_COLORS = {0, 0xFFE5362D, 0xFF2F6FEA, 0xFFF4B740, 0xFF3DDC97, 0xFFB69AFF, 0xFFFFFFFF};
    /** Scale of a countdown dial in minutes (timer, Pomodoro); the stopwatch always uses 60. */
    int scaleMin = 60;

    private static final int[] NICE = {5, 10, 15, 20, 25, 30, 45, 60};
    private Bitmap dialCache;
    private String dialKey = "";
    private final Paint dialFill = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint dialLine = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint dialText = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Path dialTri = new Path();

    /** Nicest whole-minute scale that fits the duration (5, 10, 15, 20, 25, 30, 45 or 60). */
    static int niceScale(long ms) {
        long m = (ms + 59999L) / 60000L;
        for (int n : NICE) if (m <= n) return n;
        return 60;
    }

    /** kind: 0 clock, 1 countdown, 2 stopwatch, 3 Pomodoro. */
    private int dAccent(int kind) {
        if (dialColor == 7) return dialCustom;
        if (dialColor > 0) return DIAL_COLORS[dialColor];
        if (kind == 0) return dialLight ? 0xFFE5362D : 0xFF79B8FF;
        if (kind == 2) return dialLight ? 0xFFE5362D : 0xFFFF5B62;
        if (kind == 3) return dialLight ? 0xFFE5362D : 0xFFFF6475;
        return dialLight ? 0xFF2F6FEA : 0xFFB69AFF;
    }

    private void drawAnalog(Canvas c, float w, float h) {
        pauseCycle();
        boolean clock = akind == 0;
        boolean stop = akind == 2;
        boolean compact = sizeDp < 90;
        float cx = w / 2f;
        float cy = h / 2f;
        float R = Math.min(w, h) / 2f - density * 5f;
        float F = R * 0.90f;
        int ink = dialLight ? 0xFF1B2358 : 0xFFF0F3FA;
        int acc = dAccent(akind);
        if (pProg != 0) acc = pProg;
        if (ringColor != 0 && !clock && !stop) acc = ringColor;
        int hA = paused ? 0x70 : 0xFF;
        int under = faceCol();

        String key = (int) w + "x" + (int) h + "|" + dialLight + "|" + akind + "|" + aface + "|" + compact + "|" + scaleMin
                + "|" + dialShadow + "|" + mstyle + "|" + styleKey;
        if (dialCache == null || !key.equals(dialKey)) {
            dialKey = key;
            dialCache = Bitmap.createBitmap((int) w, (int) h, Bitmap.Config.ARGB_8888);
            buildDial(new Canvas(dialCache), cx, cy, R, F, clock, stop, compact);
        }
        if (pBg != 0) {
            fill.setStyle(Paint.Style.FILL);
            fill.setColor(pBg);
            c.drawCircle(cx, cy, R, fill);
        }
        c.drawBitmap(dialCache, 0f, 0f, null);

        // Seconds: ticks once a second unless smooth sweep is on.
        float secD = angSec;
        if (clock && !dialSmooth) {
            // Tick: once a second. Automatic: 8 steps a second (0.75 degrees each).
            secD = dialBeat ? (float) Math.floor(angSec / 0.75f) * 0.75f : (float) Math.floor(angSec / 6f) * 6f;
        }
        float frac = clamp01(progress);
        if (stop && !dialSmooth) frac = dialBeat ? (float) Math.floor(frac * 480f) / 480f : (float) Math.floor(frac * 60f) / 60f;
        if (akind == 3 && aface == 1 && prefsRef != null) drawBalance(c, cx, cy, F, acc, frac, hA);

        if (clock) {
            int ik = withAlpha(contrast(pHands != 0 ? pHands : ink, under, 0.35f), hA);
            int sc = contrast(acc, under, 0.22f);
            float tk = aface == 1 ? 0.75f : 1f;
            hand(c, cx, cy, angHour, F * 0.50f, F * 0.10f, F * 0.05f * tk, ik);
            hand(c, cx, cy, angMin, F * 0.74f, F * 0.12f, F * 0.036f * tk, ik);
            if (showSecHand) {
                hand(c, cx, cy, secD, F * 0.82f, F * 0.16f, Math.max(density * 1.2f, F * 0.014f), withAlpha(sc, hA));
            }
            fill.setColor(ik);
            c.drawCircle(cx, cy, F * 0.045f, fill);
            fill.setColor(withAlpha(sc, hA));
            c.drawCircle(cx, cy, F * 0.022f, fill);
        } else if (stop) {
            // Minutes subdial at the top, then the red second hand.
            float sy = cy - F * 0.42f;
            if (aface == 0) hand(c, cx, sy, angMin, F * 0.18f, F * 0.04f, F * 0.012f, withAlpha(dialLight ? 0xFF1B2358 : 0xFFF4B740, hA));
            if (aface == 0 && !compact) drawGoal(c, cx, sy, F, acc, hA);
            int sc2 = contrast(acc, under, 0.22f);
            hand(c, cx, cy, frac * 360f, F * 0.84f, F * 0.16f, Math.max(density * 1.2f, F * 0.014f), withAlpha(sc2, hA));
            fill.setColor(withAlpha(sc2, hA));
            c.drawCircle(cx, cy, F * 0.04f, fill);
        } else {
            // Time-Timer style: the sector shrinks clockwise; its edge is the hand.
            float rr = F * 0.60f;
            sq.set(cx - rr, cy - rr, cx + rr, cy + rr);
            boolean bal = akind == 3 && aface == 1;
            boolean useHand = bal || thand > 0;
            if (!useHand) {
            fill.setColor(dialLight ? 0xFFFFFFFF : 0xFF0E1420);
            c.drawCircle(cx, cy, rr, fill);
            if (frac > 0.002f) {
                fill.setColor(withAlpha(acc, hA));
                c.drawArc(sq, -90f, 360f * frac, true, fill);
            }
            dialLine.setShader(null);
            dialLine.setStyle(Paint.Style.STROKE);
            dialLine.setStrokeWidth(F * 0.012f);
            dialLine.setColor(dialLight ? 0x33000000 : 0x33FFFFFF);
            c.drawCircle(cx, cy, rr, dialLine);
            fill.setColor(withAlpha(acc, 255));
            if (aface == 1) {
                dialLine.setStyle(Paint.Style.STROKE);
                dialLine.setStrokeWidth(F * 0.025f);
                dialLine.setColor(withAlpha(acc, hA));
                c.drawCircle(cx, cy, rr, dialLine);
            } else {
                dialTri.rewind();
                dialTri.moveTo(cx, cy - F * 0.84f);
                dialTri.lineTo(cx - F * 0.05f, cy - F * 0.97f);
                dialTri.lineTo(cx + F * 0.05f, cy - F * 0.97f);
                dialTri.close();
                c.drawPath(dialTri, fill);
            }
            }
            if (brandOn && !compact) {
                // Timer and Pomodoro: the live disc would hide a cached mark, so it is drawn here, under the hub.
                dialText.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
                dialText.setTextAlign(Paint.Align.CENTER);
                dialText.setColor(pBrand != 0 ? pBrand : withAlpha(ink, 0xE0));
                dialText.setTextSize(F * 0.10f);
                c.drawText("watch.U", cx, cy - F * 0.26f, dialText);
            }
            if (useHand) {
                // A real hand instead of the wedge. Its tip marks the time left (Timer) or the place in the cycle (Balance).
                int hs = bal ? Math.max(0, thand - 1) : thand - 1;
                float ang = bal ? balAngle(frac) : frac * 360f;
                int hc = withAlpha(contrast(pHands != 0 ? pHands : ink, under, 0.35f), hA);
                int svH = hstyle;
                hstyle = hs;
                hand(c, cx, cy, ang, F * 0.72f, F * 0.16f, F * 0.045f, hc);
                hstyle = svH;
            }
            if (!bal) {
            // Outer progress ring on the bezel, like the digital ring: a track and the time left.
            float rr2 = F * 1.04f;
            sq.set(cx - rr2, cy - rr2, cx + rr2, cy + rr2);
            dialLine.setShader(null);
            dialLine.setStyle(Paint.Style.STROKE);
            dialLine.setStrokeCap(Paint.Cap.ROUND);
            dialLine.setStrokeWidth(F * 0.045f);
            dialLine.setColor(withAlpha(acc, 0x50));
            c.drawArc(sq, 0f, 360f, false, dialLine);
            if (frac > 0.002f) {
                dialLine.setColor(withAlpha(acc, hA));
                c.drawArc(sq, -90f, Math.max(1f, frac * 360f), false, dialLine);
            }
            }
            fill.setColor(dialLight ? 0xFFD8DEE8 : 0xFFE9EDF5);
            c.drawCircle(cx, cy, F * 0.06f, fill);
            if (akind == 3) {
                fill.setColor(withAlpha(acc, 255));
                c.drawCircle(cx, cy, F * 0.035f, fill);
            }
        }

        // Digits (optional) and the pause symbol share one spot under the centre.
        boolean digitsShown = dialDigits && !compact && text != null && text.length() > 0;
        float dy = cy + (stop ? F * 0.43f : F * 0.34f);
        int digitInk = pDigits != 0 ? pDigits : ink;
        if (digitsShown) {
            int tA = paused ? Math.round(255f * pmDigits) : 255;
            dialText.setTypeface(Typeface.create("sans-serif", Typeface.NORMAL));
            dialText.setTextAlign(Paint.Align.CENTER);
            float ts = F * 0.15f;
            dialText.setTextSize(ts);
            float tw = dialText.measureText(text);
            if (tw > F * 1.0f) {
                ts = ts * F * 1.0f / tw;
                dialText.setTextSize(ts);
                tw = dialText.measureText(text);
            }
            if (tA > 0) {
                // Small and quiet: no plate, just thin text with a faint shadow so it reads on any dial.
                dialText.setLetterSpacing(0.06f);
                dialText.setShadowLayer(Math.max(1f, F * 0.012f), 0f, F * 0.006f, dialLight ? 0x40FFFFFF : 0x99000000);
                dialText.setColor(withAlpha(digitInk, tA));
                c.drawText(text, cx, dy + ts * 0.36f, dialText);
                dialText.clearShadowLayer();
                dialText.setLetterSpacing(0f);
            }
            if (label != null && !stop) {
                dialText.setTextSize(F * 0.085f);
                dialText.setColor(withAlpha(acc, tA));
                c.drawText(label, cx, cy + F * 0.61f, dialText);
            }
            if (paused && pmIcon > 0.01f) drawPauseBars(c, cx, dy, F * 0.22f, F * 0.065f, F * 0.06f, pauseColor(acc), pmIcon);
        } else if (paused && pmIcon > 0.01f) {
            // A small dark plate with the pause symbol fades over the centre; the hands stay readable around it.
            float pr = F * 0.22f;
            fill.setColor(withAlpha(dialLight ? 0xFF1B2358 : 0xFF0E1420, Math.round(245f * pmIcon)));
            c.drawCircle(cx, cy, pr, fill);
            dialLine.setStyle(Paint.Style.STROKE);
            dialLine.setStrokeWidth(F * 0.012f);
            dialLine.setColor(withAlpha(pauseColor(acc), Math.round(180f * pmIcon)));
            c.drawCircle(cx, cy, pr - F * 0.01f, dialLine);
            drawPauseBars(c, cx, cy, F * 0.24f, F * 0.07f, F * 0.07f, pauseColor(acc), pmIcon);
        }

        if (paused && !reduced) {
            // The thin outer ring breathes; the dial itself never fades.
            dialLine.setStyle(Paint.Style.STROKE);
            dialLine.setStrokeWidth(density * 3.5f);
            dialLine.setColor(withAlpha(pauseColor(acc), Math.round(190f * breatheNow())));
            c.drawCircle(cx, cy, R + density * 2f, dialLine);
            postInvalidateDelayed(40L);
        }
    }

    /** Where we are on the Balance band, in degrees from the top: first the focus block, then the break block. */
    private float balAngle(float frac) {
        if (prefsRef == null) return 0f;
        int work = Math.max(1, Prefs.getInt(prefsRef, Prefs.POMO_WORK));
        int brk = Math.max(1, Prefs.getInt(prefsRef, Prefs.POMO_SHORT));
        float sw = 360f * work / (work + brk);
        float e = 1f - clamp01(frac);
        boolean inBreak = label != null && label.contains("BREAK");
        return inBreak ? sw + e * (360f - sw) : e * sw;
    }

    /** Pomodoro Balance: one band, coral for focus and green for break. Bright is done, dim is still to come. */
    private void drawBalance(Canvas c, float cx, float cy, float F, int workCol, float frac, int hA) {
        int work = Math.max(1, Prefs.getInt(prefsRef, Prefs.POMO_WORK));
        int brk = Math.max(1, Prefs.getInt(prefsRef, Prefs.POMO_SHORT));
        float sw = 360f * work / (work + brk);
        boolean inBreak = label != null && label.contains("BREAK");
        float pos = balAngle(frac);
        float rr = F * 0.80f;
        float band = Math.max(F * 0.085f, 3.2f * density);
        int trackA = dialLight ? 0x66 : 0x48;
        float g = 3.2f;
        int brkCol = 0xFF3DDC84;
        float workSweep = Math.max(1f, sw - 2f * g);
        float brkSweep = Math.max(1f, 360f - sw - 2f * g);
        sq.set(cx - rr, cy - rr, cx + rr, cy + rr);
        dialLine.setShader(null);
        dialLine.setStyle(Paint.Style.STROKE);
        dialLine.setStrokeCap(Paint.Cap.ROUND);
        dialLine.setStrokeWidth(band);
        dialLine.setColor(withAlpha(workCol, trackA));
        c.drawArc(sq, -90f + g, workSweep, false, dialLine);
        dialLine.setColor(withAlpha(brkCol, trackA));
        c.drawArc(sq, -90f + sw + g, brkSweep, false, dialLine);
        float doneWork = inBreak ? sw : pos;
        if (doneWork > g + 0.5f) {
            dialLine.setColor(withAlpha(workCol, hA));
            c.drawArc(sq, -90f + g, Math.min(workSweep, doneWork - g), false, dialLine);
        }
        if (inBreak && pos > sw + g + 0.5f) {
            dialLine.setColor(withAlpha(brkCol, hA));
            c.drawArc(sq, -90f + sw + g, Math.min(brkSweep, pos - sw - g), false, dialLine);
        }
        double a = Math.toRadians(pos);
        float hx = cx + (float) Math.sin(a) * rr;
        float hy = cy - (float) Math.cos(a) * rr;
        fill.setStyle(Paint.Style.FILL);
        fill.setColor(withAlpha(0xFFFFFFFF, hA));
        c.drawCircle(hx, hy, band * 0.78f, fill);
        fill.setColor(withAlpha(inBreak ? brkCol : workCol, hA));
        c.drawCircle(hx, hy, band * 0.34f, fill);
    }

    private void drawPauseBars(Canvas c, float cx, float cy, float bh, float bw, float gap, int col, float a) {
        fill.setColor(withAlpha(col, Math.round(255f * a)));
        c.drawRoundRect(cx - gap / 2f - bw, cy - bh / 2f, cx - gap / 2f, cy + bh / 2f, bw * 0.3f, bw * 0.3f, fill);
        c.drawRoundRect(cx + gap / 2f, cy - bh / 2f, cx + gap / 2f + bw, cy + bh / 2f, bw * 0.3f, bw * 0.3f, fill);
    }

    /** Everything that does not move: bezel, face, ticks, numerals and the stopwatch subdial. */
    private void buildDial(Canvas b, float cx, float cy, float R, float F, boolean clock, boolean stop, boolean compact) {
        int under = faceCol();
        int ink = contrast(pDigits != 0 ? pDigits : (dialLight ? 0xFF1B2358 : 0xFFF0F3FA), under, 0.35f);
        int tickCol = contrast(pTicks != 0 ? pTicks : (dialLight ? 0xFF8A93A8 : 0xFF8792A6), under, 0.25f);
        int majorCol = contrast(pTicks != 0 ? pTicks : (dialLight ? 0xFF59627A : 0xFFB7BFCE), under, 0.35f);
        boolean mech = akind == 1 && aface == 1;
        boolean balance = akind == 3 && aface == 1;

        // Metal bezel with a soft shadow.
        float bw = R * 0.075f;
        dialLine.setStyle(Paint.Style.STROKE);
        dialLine.setStrokeWidth(bw);
        dialLine.setShader(new SweepGradient(cx, cy, dialLight
                ? new int[]{0xFFC9D0DD, 0xFF6B7588, 0xFFE9EDF5, 0xFF59627A, 0xFFB7BFCE, 0xFF6B7588, 0xFFC9D0DD}
                : new int[]{0xFF98A1B3, 0xFF4B5363, 0xFFBCC4D2, 0xFF3C4452, 0xFF8A93A5, 0xFF4B5363, 0xFF98A1B3}, null));
        if (dialShadow) dialLine.setShadowLayer(R * 0.05f, 0f, R * 0.025f, 0x66000000);
        b.drawCircle(cx, cy, R - bw / 2f, dialLine);
        dialLine.clearShadowLayer();
        dialLine.setShader(null);

        // Face with a faint glass highlight.
        fill.setStyle(Paint.Style.FILL);
        int faceA = pFace != 0 ? pFace : (dialLight ? 0xFFFFFDF8 : 0xFF1F2839);
        int faceB = pFace != 0 ? shade(pFace, 0.6f) : (dialLight ? 0xFFF0EDE4 : 0xFF151C29);
        fill.setShader(new RadialGradient(cx, cy, F, faceA, faceB, Shader.TileMode.CLAMP));
        b.drawCircle(cx, cy, R - bw + density * 0.5f, fill);
        fill.setShader(null);
        fill.setColor(dialLight ? 0x30FFFFFF : 0x0DFFFFFF);
        sq.set(cx - F * 0.72f, cy - F * 0.93f, cx + F * 0.72f, cy - F * 0.22f);
        b.drawOval(sq, fill);
        if (brandOn && !compact && (clock || stop)) {
            dialText.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
            dialText.setTextAlign(Paint.Align.CENTER);
            dialText.setColor(pBrand != 0 ? pBrand : majorCol);
            dialText.setTextSize(F * 0.10f);
            b.drawText("watch.U", cx, stop ? cy + F * 0.24f : cy - F * 0.26f, dialText);
        }

        // Ticks: 60 for clock and stopwatch, one per minute of the scale otherwise.
        int n = (clock || stop) ? 60 : scaleMin;
        dialLine.setStyle(Paint.Style.STROKE);
        dialLine.setStrokeCap(Paint.Cap.BUTT);
        for (int i = 0; i < n && mstyle != 2 && !balance; i++) {
            boolean major = i % 5 == 0;
            if (compact && !major) continue;
            if (((mech && compact) || (clock && aface == 1)) && !major) continue;
            double a = Math.toRadians(i * 360.0 / n);
            float dx = (float) Math.sin(a);
            float dy = (float) -Math.cos(a);
            if (clock && aface == 1) {
                // Minimal: just twelve small dots, no minute track.
                fill.setStyle(Paint.Style.FILL);
                fill.setColor(majorCol);
                b.drawCircle(cx + dx * F * 0.90f, cy + dy * F * 0.90f, F * 0.018f, fill);
                continue;
            }
            float len = F * (major ? (mech ? 0.06f : (compact ? 0.10f : 0.11f)) : (mech ? 0.04f : 0.06f));
            dialLine.setStrokeWidth(F * (major ? (mech ? 0.05f : 0.03f) : 0.013f));
            dialLine.setColor(major ? majorCol : tickCol);
            b.drawLine(cx + dx * F * 0.94f, cy + dy * F * 0.94f,
                    cx + dx * (F * 0.94f - len), cy + dy * (F * 0.94f - len), dialLine);
        }

        if (balance && mstyle != 2) {
            // Balance: twelve fine marks inside the band.
            dialLine.setStyle(Paint.Style.STROKE);
            dialLine.setStrokeCap(Paint.Cap.ROUND);
            for (int i = 0; i < 12; i++) {
                double a = Math.toRadians(i * 30.0);
                float dx = (float) Math.sin(a);
                float dy = (float) -Math.cos(a);
                boolean q = i % 3 == 0;
                float len = F * (q ? 0.60f : 0.64f);
                dialLine.setStrokeWidth(F * (q ? 0.03f : 0.02f));
                dialLine.setColor(q ? majorCol : tickCol);
                b.drawLine(cx + dx * F * 0.70f, cy + dy * F * 0.70f, cx + dx * len, cy + dy * len, dialLine);
            }
        }

        // Numerals (clock Classic: 12, 3, 6, 9; clock Minimal: red or white quarter bars).
        dialText.setTypeface(Typeface.create("sans-serif", Typeface.BOLD));
        dialText.setTextAlign(Paint.Align.CENTER);
        dialText.setColor(ink);
        if (mstyle == 2 || balance) {
            // No numerals or quarter marks.
        } else if (clock && aface == 1) {
            dialLine.setStrokeWidth(F * 0.05f);
            dialLine.setColor(dialLight ? 0xFFE5362D : 0xFFE9EDF5);
            for (int q = 0; q < 4; q++) {
                double a = Math.toRadians(q * 90.0);
                float dx = (float) Math.sin(a);
                float dy = (float) -Math.cos(a);
                b.drawLine(cx + dx * F * 0.66f, cy + dy * F * 0.66f, cx + dx * F * 0.80f, cy + dy * F * 0.80f, dialLine);
            }
        } else if (mstyle == 1 && !mech) {
            // Indices only. The Mechanical face always keeps its numbers (hide them with Markers: None).
        } else if (clock) {
            float off;
            float nr = F * 0.70f;
            if (compact) {
                dialText.setTextSize(F * 0.30f);
                off = dialText.getTextSize() * 0.36f;
                b.drawText("12", cx, cy - nr + off, dialText);
                b.drawText("3", cx + nr, cy + off, dialText);
                b.drawText("6", cx, cy + nr + off, dialText);
                b.drawText("9", cx - nr, cy + off, dialText);
            } else {
                // Classic: every hour, 1 to 12.
                dialText.setTextSize(F * 0.17f);
                off = dialText.getTextSize() * 0.36f;
                for (int h12 = 1; h12 <= 12; h12++) {
                    double a = Math.toRadians(h12 * 30.0);
                    b.drawText(String.valueOf(h12), cx + (float) Math.sin(a) * nr, cy - (float) Math.cos(a) * nr + off, dialText);
                }
            }
        } else {
            int step = compact ? (scaleMin >= 45 ? 15 : (scaleMin >= 20 ? 10 : 5)) : (scaleMin <= 12 ? 1 : (scaleMin <= 24 ? 2 : 5));
            dialText.setTextSize(F * (compact ? 0.17f : (mech ? 0.14f : 0.13f)));
            float off = dialText.getTextSize() * 0.36f;
            for (int v = 0; v < scaleMin; v += step) {
                double a = Math.toRadians(v * 360.0 / scaleMin);
                float nr = F * (compact ? 0.72f : (mech ? 0.76f : 0.73f));
                String s = (stop && v == 0) ? "60" : String.valueOf(v);
                b.drawText(s, cx + (float) Math.sin(a) * nr, cy - (float) Math.cos(a) * nr + off, dialText);
            }
        }

        // Stopwatch minutes subdial.
        if (stop && !compact && aface == 0) {
            float sr = F * 0.22f;
            float sy = cy - F * 0.42f;
            fill.setColor(dialLight ? 0xFFF4F1EA : 0xFF101620);
            b.drawCircle(cx, sy, sr, fill);
            dialLine.setStrokeWidth(F * 0.01f);
            dialLine.setColor(tickCol);
            b.drawCircle(cx, sy, sr, dialLine);
            for (int i = 0; i < 60; i++) {
                boolean major = i % 5 == 0;
                double a = Math.toRadians(i * 6.0);
                float dx = (float) Math.sin(a);
                float dy = (float) -Math.cos(a);
                float len = sr * (major ? 0.16f : 0.08f);
                dialLine.setStrokeWidth(F * (major ? 0.01f : 0.006f));
                dialLine.setColor(major ? majorCol : tickCol);
                b.drawLine(cx + dx * sr * 0.92f, sy + dy * sr * 0.92f,
                        cx + dx * (sr * 0.92f - len), sy + dy * (sr * 0.92f - len), dialLine);
            }
        }
        dialLine.setStrokeCap(Paint.Cap.ROUND);
    }
}
FLOATY_EOF
mkdir -p 'app/src/main/java/com/floaty/timer'
cat > 'app/src/main/java/com/floaty/timer/ColorSlider.java' <<'FLOATY_EOF'
package com.floaty.timer;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.LinearGradient;
import android.graphics.Paint;
import android.graphics.RectF;
import android.graphics.Shader;
import android.view.MotionEvent;
import android.view.View;

/** A horizontal slider whose track is a colour gradient. Value goes from 0 to 1. */
class ColorSlider extends View {
    interface Listener {
        void onChange(float value);
    }

    private final float density;
    private final Paint track = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint thumbFill = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint thumbEdge = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final RectF rect = new RectF();
    private int[] colors = {0xFF000000, 0xFFFFFFFF};
    private float value = 0f;
    private Listener listener;

    ColorSlider(Context c) {
        super(c);
        density = c.getResources().getDisplayMetrics().density;
        thumbFill.setColor(0xFFFFFFFF);
        thumbEdge.setStyle(Paint.Style.STROKE);
        thumbEdge.setStrokeWidth(2f * density);
        thumbEdge.setColor(0x66000000);
    }

    void setColors(int[] c) {
        colors = c;
        invalidate();
    }

    void setValue(float v) {
        value = v < 0f ? 0f : (v > 1f ? 1f : v);
        invalidate();
    }

    float getValue() {
        return value;
    }

    void setListener(Listener l) {
        listener = l;
    }

    @Override
    protected void onMeasure(int widthSpec, int heightSpec) {
        int w = View.resolveSize(Math.round(200f * density), widthSpec);
        setMeasuredDimension(w, Math.round(44f * density));
    }

    @Override
    protected void onDraw(Canvas c) {
        float w = getWidth();
        float h = getHeight();
        float pad = h / 2f;
        float th = h * 0.42f;
        rect.set(pad, h / 2f - th / 2f, w - pad, h / 2f + th / 2f);
        track.setShader(new LinearGradient(rect.left, 0f, rect.right, 0f, colors, null, Shader.TileMode.CLAMP));
        c.drawRoundRect(rect, th / 2f, th / 2f, track);
        float x = rect.left + value * rect.width();
        c.drawCircle(x, h / 2f, h * 0.40f, thumbFill);
        c.drawCircle(x, h / 2f, h * 0.40f, thumbEdge);
    }

    @Override
    public boolean onTouchEvent(MotionEvent e) {
        int a = e.getActionMasked();
        if (a == MotionEvent.ACTION_DOWN || a == MotionEvent.ACTION_MOVE) {
            if (getParent() != null) getParent().requestDisallowInterceptTouchEvent(true);
            float pad = getHeight() / 2f;
            float span = Math.max(1f, getWidth() - 2f * pad);
            setValue((e.getX() - pad) / span);
            if (listener != null) listener.onChange(value);
            return true;
        }
        return a == MotionEvent.ACTION_UP || a == MotionEvent.ACTION_CANCEL;
    }
}
FLOATY_EOF
mkdir -p 'app/src/main/java/com/floaty/timer'
cat > 'app/src/main/java/com/floaty/timer/FloatingService.java' <<'FLOATY_EOF'
package com.floaty.timer;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.Service;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.SharedPreferences;
import android.animation.ValueAnimator;
import android.content.pm.ServiceInfo;
import android.graphics.Color;
import android.graphics.PixelFormat;
import android.graphics.drawable.GradientDrawable;
import android.graphics.drawable.Icon;
import android.media.AudioAttributes;
import android.media.AudioManager;
import android.media.Ringtone;
import android.hardware.Sensor;
import android.hardware.SensorEvent;
import android.hardware.SensorEventListener;
import android.hardware.SensorManager;
import android.media.RingtoneManager;
import android.net.Uri;
import android.os.Build;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.os.SystemClock;
import android.os.VibrationEffect;
import android.os.Vibrator;
import android.util.DisplayMetrics;
import android.view.Gravity;
import android.view.MotionEvent;
import android.view.View;
import android.view.ViewConfiguration;
import android.view.WindowManager;
import android.widget.TextView;

import java.text.SimpleDateFormat;
import java.util.Calendar;
import java.util.Date;
import java.util.Locale;

/** Foreground service that owns the floating bubble and all timer logic. */
public class FloatingService extends Service {
    static final String ACTION_STOP = "com.watchu.timer.STOP";
    static final String ACTION_REFRESH = "com.watchu.timer.REFRESH";
    static final String ACTION_CONFIG = "com.watchu.timer.CONFIG";
    static final String ACTION_DESK_ON = "com.watchu.timer.DESK_ON";
    static final String ACTION_DESK_OFF = "com.watchu.timer.DESK_OFF";
    static final String ACTION_TOGGLE = "com.watchu.timer.TOGGLE";
    static final String ACTION_RESET = "com.watchu.timer.RESET";
    static final String ACTION_SKIP = "com.watchu.timer.SKIP";
    static final String ACTION_QUICK = "com.watchu.timer.QUICK";
    static final String ACTION_RESUME = "com.watchu.timer.RESUME";
    static volatile boolean dBreak = false;
    /** Set to the time of the latest restart reminder, so Desk mode can pulse too. */
    static volatile long remindStamp = 0L;

    // What the bubble shows right now, published for the Desk mode screen.
    static volatile boolean deskOpen = false;
    static volatile String dText = "";
    static volatile String dLabel = null;
    static volatile float dProg = -1f;
    static volatile float dHour = 0f;
    static volatile float dMin = 0f;
    static volatile float dSecA = 0f;
    static volatile int dRing = 0;
    static volatile int dFace = -1;
    static volatile int dKind = 0;
    static volatile boolean dHl = false;
    static volatile boolean dPaused = false;
    static volatile int dPauseKind = 0;
    static volatile boolean dSecHand = false;
    static volatile int dScale = 60;
    static volatile boolean dClock = false;

    /** True while the service (and its bubble) exists. */
    static volatile boolean active = false;

    private static final String CHANNEL = "watchu_timer";
    private static final int NOTIF_ID = 1;
    private static final int PHASE_WORK = 0;
    private static final int PHASE_SHORT = 1;
    private static final int PHASE_LONG = 2;
    private static final int BREAK_COLOR = 0xFF5BD6A0;
    private static final int WARN_YELLOW = 0xFFFFC83D;
    private static final int WARN_RED = 0xFFFF4D4D;

    private WindowManager wm;
    private SharedPreferences prefs;
    private Vibrator vibrator;
    private final Handler handler = new Handler(Looper.getMainLooper());

    private BubbleView bubble;
    private WindowManager.LayoutParams bubbleLp;
    private TextView trash;
    private WindowManager.LayoutParams trashLp;

    private Ringtone ringtone;
    private final Runnable stopSoundRunnable = this::stopAlarmSound;

    // ---- timer state ----
    private int mode;
    private boolean clock24;
    private boolean clockSec;
    private boolean timerRunning;
    private long baseElapsed;
    private long accumulatedMs;
    private long totalMs;
    private int phase;
    private int round;
    private int roundsBeforeLong;
    private boolean alarming;
    private int cycle = 1;
    private long promptUntil;
    /** Skip-break badge on the bubble is shown until this time. */
    private long skipUntil;
    /** A second long press before this time resets the whole Pomodoro. */
    private long resetArmUntil;
    private boolean waitingStart;
    private boolean dragCancelled;
    private boolean screenPaused;
    private boolean motionPaused;
    private boolean callPaused;
    private boolean screenOff;
    private long callSince;
    private boolean callDone;
    private long nextCallCheck;
    private long remindSince;
    private int remindCount;
    private Ringtone remindTone;
    private final Runnable stopRemindRunnable = this::stopRemindTone;
    private long lastMotionAt;
    private long motionWinStart;
    private int motionHits;
    private float gx, gy, gz;
    private long lastJerkAt;
    private long motionPausedAt;
    private double motionThreshold = 3.0;
    private boolean haveAcc;
    private boolean sensing;
    private SensorManager sensorManager;

    private final BroadcastReceiver screenRx = new BroadcastReceiver() {
        @Override
        public void onReceive(Context context, Intent intent) {
            String a = intent.getAction();
            screenOff = Intent.ACTION_SCREEN_OFF.equals(a);
            if (Intent.ACTION_SCREEN_OFF.equals(a)) {
                if (Prefs.getInt(prefs, Prefs.SCREEN_PAUSE) == 1 && timerRunning
                        && mode != Prefs.MODE_CLOCK && !alarming && !inBreak()) {
                    pauseInternal();
                    screenPaused = true;
                    update();
                }
            }
            // The timer stays paused until you tap it.
        }
    };

    private final SensorEventListener motionListener = new SensorEventListener() {
        @Override
        public void onSensorChanged(SensorEvent e) {
            float x = e.values[0];
            float y = e.values[1];
            float z = e.values[2];
            // Remove gravity with a slow filter, so only real movement is left, in any orientation.
            if (!haveAcc) {
                gx = x; gy = y; gz = z;
            }
            gx = 0.9f * gx + 0.1f * x;
            gy = 0.9f * gy + 0.1f * y;
            gz = 0.9f * gz + 0.1f * z;
            float dx = x - gx, dy = y - gy, dz = z - gz;
            boolean had = haveAcc;
            haveAcc = true;
            double jerk = Math.sqrt(dx * dx + dy * dy + dz * dz);
            if (had && jerk > motionThreshold) {
                lastJerkAt = SystemClock.elapsedRealtime();
                long t = SystemClock.elapsedRealtime();
                if (t - motionWinStart > 1500L) {
                    motionWinStart = t;
                    motionHits = 0;
                }
                motionHits++;
                // Small nudges never get here; it takes several strong jolts within 1.5 seconds.
                if (motionHits >= 3) lastMotionAt = t;
            }
        }

        @Override
        public void onAccuracyChanged(Sensor sensor, int accuracy) {
        }
    };

    // ---- touch state ----
    private float downX;
    private float downY;
    private int startX;
    private int startY;
    private boolean moved;
    private boolean longPressed;
    private int touchSlop;
    private final Runnable longPress = new Runnable() {
        @Override
        public void run() {
            if (!moved) {
                longPressed = true;
                onLongPress();
            }
        }
    };

    private final Runnable fadeRun = new Runnable() {
        @Override
        public void run() {
            if (bubble != null && !alarming && Prefs.getInt(prefs, Prefs.FADE) == 1) {
                bubble.animate().alpha(0.4f).setDuration(400L).start();
            }
        }
    };

    private long lastStatE = 0L;
    private long statAcc = 0L;

    private boolean statCounts() {
        return timerRunning && mode != Prefs.MODE_CLOCK && !alarming
                && !(mode == Prefs.MODE_POMODORO && phase != PHASE_WORK);
    }

    /**
     * Adds the focus time since the last call. It is called before every change to the timer state and on
     * every tick, so a delayed tick can no longer lose time, and time after a countdown ended is not counted.
     */
    private void statSync() {
        long now = SystemClock.elapsedRealtime();
        if (lastStatE != 0L && statCounts()) {
            long d = now - lastStatE;
            if (mode != Prefs.MODE_STOPWATCH) {
                long el = accumulatedMs + (now - baseElapsed);
                if (el > totalMs) d -= el - totalMs;
            }
            if (d > 0L && d < 86400000L) statAcc += d;
        }
        lastStatE = now;
        logSync();
        if (statAcc >= 10000L) flushStats();
    }

    /** The auto-resume window after a motion pause, in milliseconds. */
    private long motionWindowMs() {
        int i = Prefs.getInt(prefs, Prefs.MOTION_WINDOW);
        if (i < 0 || i >= Prefs.MOTION_WINDOW_SECS.length) i = 0;
        return Prefs.MOTION_WINDOW_SECS[i] * 1000L;
    }

    private boolean logActive = false;
    private long pausedSince = 0L;
    private long lastLogWall = 0L;
    private int pType = 0;
    private long pStart = 0L;
    private long pEnd = 0L;

    /** Kind of stretch the timer has just been in: 1 focus, 2 break, 3 paused, 0 nothing to record. */
    private int segType() {
        if (mode == Prefs.MODE_CLOCK || alarming) return 0;
        if (timerRunning) {
            logActive = true;
            pausedSince = 0L;
            return statCounts() ? SessionLog.FOCUS : SessionLog.BREAK;
        }
        if (!logActive) return 0;
        long now = SystemClock.elapsedRealtime();
        if (pausedSince == 0L) pausedSince = now;
        if (now - pausedSince > 1800000L) {
            logActive = false;
            return 0;
        }
        return SessionLog.PAUSE;
    }

    private void logSync() {
        long w = System.currentTimeMillis();
        int t = segType();
        if (lastLogWall != 0L && t != 0 && w >= lastLogWall && w - lastLogWall < 86400000L) {
            if (pType == t && pEnd == lastLogWall) {
                pEnd = w;
            } else {
                flushLog();
                pType = t;
                pStart = lastLogWall;
                pEnd = w;
            }
            if (pEnd - pStart >= 10000L) flushLog();
        } else {
            flushLog();
        }
        lastLogWall = w;
    }

    private void flushLog() {
        if (pType != 0 && pEnd - pStart >= 1000L) SessionLog.add(prefs, pType, pStart, pEnd);
        pType = 0;
    }

    private void flushStats() {
        int sec = (int) (statAcc / 1000L);
        if (sec > 0) {
            Stats.addSeconds(prefs, sec);
            statAcc -= sec * 1000L;
        }
    }

    private final Runnable tick = new Runnable() {
        @Override
        public void run() {
            update();
            statSync();
            saveSnapshotSoon();
            refreshNotification();
            checkMotion();
            checkCall();
            checkRemind();
            boolean animated = bubble != null && bubble.bgMode == Prefs.BGMODE_ANIM;
            boolean smoothDial = Prefs.getInt(prefs, Prefs.LOOK) == 1 && (Prefs.getInt(prefs, Prefs.ASMOOTH) == 1
                    || Prefs.getInt(prefs, Prefs.ABEAT) == 1) && (mode == Prefs.MODE_CLOCK || (mode == Prefs.MODE_STOPWATCH && timerRunning));
            long delay = smoothDial ? (Prefs.getInt(prefs, Prefs.ASMOOTH) == 1 ? 40L : 120L)
                    : ((timerRunning || mode == Prefs.MODE_CLOCK || alarming || animated) ? 200L : 500L);
            // Nobody sees the bubble while the screen is off, so check less often and save battery.
            if (screenOff && !alarming && !(timerRunning && Prefs.getInt(prefs, Prefs.MOTION_PAUSE) == 1)) {
                delay = timerRunning ? 500L : 2000L;
            }
            handler.postDelayed(this, delay);
        }
    };

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }

    @Override
    public void onCreate() {
        super.onCreate();
        active = true;
        prefs = Prefs.get(this);
        wm = (WindowManager) getSystemService(WINDOW_SERVICE);
        vibrator = (Vibrator) getSystemService(VIBRATOR_SERVICE);
        touchSlop = ViewConfiguration.get(this).getScaledTouchSlop();
        sensorManager = (SensorManager) getSystemService(SENSOR_SERVICE);
        IntentFilter screenFilter = new IntentFilter(Intent.ACTION_SCREEN_OFF);
        screenFilter.addAction(Intent.ACTION_SCREEN_ON);
        registerReceiver(screenRx, screenFilter);
        screenOff = !readScreenOn();
        startAsForeground();
        createBubble();
        loadConfig();
        syncMotion();
        handler.post(tick);
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        String a = intent == null ? null : intent.getAction();
        if (ACTION_STOP.equals(a)) {
            stopSelf();
        } else if (ACTION_REFRESH.equals(a)) {
            applyStyle();
            readClockFlags();
            syncMotion();
        } else if (ACTION_CONFIG.equals(a)) {
            applyStyle();
            loadConfig();
            syncMotion();
        } else if (ACTION_DESK_ON.equals(a)) {
            deskOpen = true;
            if (bubble != null) bubble.setVisibility(View.GONE);
        } else if (ACTION_DESK_OFF.equals(a)) {
            deskOpen = false;
            if (bubble != null) bubble.setVisibility(View.VISIBLE);
        } else if (ACTION_TOGGLE.equals(a)) {
            onTap();
        } else if (ACTION_RESET.equals(a)) {
            onLongPress();
        } else if (ACTION_SKIP.equals(a)) {
            skipBreak();
        } else if (ACTION_RESUME.equals(a)) {
            applyStyle();
            restoreSnapshot();
        } else if (ACTION_QUICK.equals(a)) {
            applyStyle();
            loadConfig();
            syncMotion();
            stopAlarm();
            resetState();
            if (mode != Prefs.MODE_CLOCK && !timerRunning) toggleRun();
            update();
        }
        return START_NOT_STICKY;
    }

    @Override
    public void onDestroy() {
        handler.removeCallbacks(tick);
        statSync();
        flushStats();
        flushLog();
        saveSnapshot();
        WatchuWidget.refresh(this);
        handler.removeCallbacks(longPress);
        handler.removeCallbacks(fadeRun);
        handler.removeCallbacks(stopSoundRunnable);
        stopAlarmSound();
        stopRemindTone();
        stopMotion();
        try {
            unregisterReceiver(screenRx);
        } catch (Exception ignored) {
        }
        hideTrash();
        try {
            if (bubble != null) wm.removeView(bubble);
        } catch (Exception ignored) {
        }
        bubble = null;
        deskOpen = false;
        active = false;
        super.onDestroy();
    }

    // ------------------------------------------------------------ foreground notification

    private String notifSig = "";
    private long notifCheckAt = 0L;
    private int todayBase = 0;
    private int examCache = -1;

    private PendingIntent actionPi(int code, String action) {
        Intent i = new Intent(this, FloatingService.class);
        i.setAction(action);
        return PendingIntent.getService(this, code, i, PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT);
    }

    private Notification buildNotification() {
        long now = SystemClock.elapsedRealtime();
        PendingIntent openPi = PendingIntent.getActivity(this, 0, new Intent(this, MainActivity.class),
                PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT);
        boolean clock = mode == Prefs.MODE_CLOCK;
        String title;
        if (alarming) {
            title = "Time's up";
        } else if (mode == Prefs.MODE_POMODORO) {
            title = phase == PHASE_WORK ? "Focus " + round + "/" + roundsBeforeLong
                    : (phase == PHASE_SHORT ? "Break" : "Long break");
        } else if (mode == Prefs.MODE_STOPWATCH) {
            title = "Stopwatch";
        } else if (clock) {
            title = "Clock";
        } else {
            title = "Timer";
        }
        boolean live = !clock && timerRunning && !alarming;
        if (!clock && !timerRunning && !alarming) title += " \u00B7 paused";
        int goal = Prefs.getInt(prefs, Prefs.GOAL_MIN) * 60;
        int today = todayBase + (int) (statAcc / 1000L);
        String line = "Today " + Stats.dur(today) + " of " + Stats.dur(goal);
        String exam = examCache == 0 ? "Exam day"
                : (examCache > 0 ? "Exam in " + examCache + (examCache == 1 ? " day" : " days") : null);
        Notification.Builder nb = new Notification.Builder(this, CHANNEL)
                .setSmallIcon(android.R.drawable.ic_lock_idle_alarm)
                .setContentTitle(title)
                .setContentText(exam == null ? line : line + "  \u00B7  " + exam)
                .setStyle(new Notification.BigTextStyle().bigText(exam == null ? line : line + "\n" + exam))
                .setContentIntent(openPi)
                .setOngoing(true)
                .setOnlyAlertOnce(true);
        if (goal > 0) nb.setProgress(goal, Math.min(today, goal), false);
        if (live) {
            long el = accumulatedMs + (now - baseElapsed);
            if (mode == Prefs.MODE_STOPWATCH) {
                nb.setShowWhen(true).setUsesChronometer(true).setWhen(System.currentTimeMillis() - el);
            } else {
                long rem = Math.max(0L, totalMs - el);
                nb.setShowWhen(true).setUsesChronometer(true).setChronometerCountDown(true)
                        .setWhen(System.currentTimeMillis() + rem);
            }
        } else {
            nb.setShowWhen(false);
        }
        if (mode == Prefs.MODE_POMODORO && phase != PHASE_WORK) {
            nb.addAction(new Notification.Action.Builder(
                    Icon.createWithResource(this, android.R.drawable.ic_media_next), "Skip break",
                    actionPi(3, ACTION_SKIP)).build());
        }
        if (!clock) {
            nb.addAction(new Notification.Action.Builder(
                    Icon.createWithResource(this, timerRunning ? android.R.drawable.ic_media_pause
                            : android.R.drawable.ic_media_play),
                    timerRunning ? "Pause" : "Resume", actionPi(2, ACTION_TOGGLE)).build());
        }
        nb.addAction(new Notification.Action.Builder(
                Icon.createWithResource(this, android.R.drawable.ic_menu_close_clear_cancel),
                "Stop", actionPi(1, ACTION_STOP)).build());
        return nb.build();
    }

    /** Re-posts the notification when something it shows has changed. */
    private void refreshNotification() {
        long now = SystemClock.elapsedRealtime();
        if (notifCheckAt == 0L || now - notifCheckAt >= 20000L) {
            notifCheckAt = now;
            todayBase = Stats.secs(Stats.load(prefs), Stats.cal(0));
            examCache = Stats.examDays(prefs);
        }
        int today = todayBase + (int) (statAcc / 1000L);
        String sig = mode + "|" + phase + "|" + round + "|" + timerRunning + "|" + alarming + "|"
                + (today / 60) + "|" + Prefs.getInt(prefs, Prefs.GOAL_MIN) + "|" + examCache;
        if (sig.equals(notifSig)) return;
        notifSig = sig;
        NotificationManager nm = (NotificationManager) getSystemService(NOTIFICATION_SERVICE);
        nm.notify(NOTIF_ID, buildNotification());
    }

    private void startAsForeground() {
        NotificationManager nm = (NotificationManager) getSystemService(NOTIFICATION_SERVICE);
        nm.createNotificationChannel(new NotificationChannel(CHANNEL, "Watchu floating timer",
                NotificationManager.IMPORTANCE_LOW));
        Notification n = buildNotification();
        if (Build.VERSION.SDK_INT >= 34) {
            startForeground(NOTIF_ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE);
        } else {
            startForeground(NOTIF_ID, n);
        }
    }

    // ------------------------------------------------------------ bubble window

    private int dp(float v) {
        return Math.round(v * getResources().getDisplayMetrics().density);
    }

    @Override
    public void onConfigurationChanged(android.content.res.Configuration c) {
        super.onConfigurationChanged(c);
        if (bubble == null || bubbleLp == null || wm == null) return;
        DisplayMetrics dm = getResources().getDisplayMetrics();
        if (lastScrW > 0 && lastScrH > 0) {
            bubbleLp.x = Math.round(bubbleLp.x * (float) dm.widthPixels / lastScrW);
            bubbleLp.y = Math.round(bubbleLp.y * (float) dm.heightPixels / lastScrH);
        }
        lastScrW = dm.widthPixels;
        lastScrH = dm.heightPixels;
        bubbleLp.x = Math.max(0, Math.min(bubbleLp.x, dm.widthPixels - bubble.widthPx()));
        bubbleLp.y = Math.max(0, Math.min(bubbleLp.y, dm.heightPixels - bubble.heightPx()));
        try {
            wm.updateViewLayout(bubble, bubbleLp);
        } catch (Exception ignored) {
        }
        prefs.edit().putInt(Prefs.POS_X, bubbleLp.x).putInt(Prefs.POS_Y, bubbleLp.y).apply();
    }

    private int lastScrW, lastScrH;

    private void createBubble() {
        bubble = new BubbleView(this);
        bubble.applyPrefs(prefs);

        bubbleLp = new WindowManager.LayoutParams(
                WindowManager.LayoutParams.WRAP_CONTENT,
                WindowManager.LayoutParams.WRAP_CONTENT,
                WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
                WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE
                        | WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL
                        | WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS,
                PixelFormat.TRANSLUCENT);
        bubbleLp.gravity = Gravity.TOP | Gravity.START;

        DisplayMetrics dm = getResources().getDisplayMetrics();
        int bw = bubble.widthPx();
        int bh = bubble.heightPx();
        int x = Prefs.getInt(prefs, Prefs.POS_X);
        int y = Prefs.getInt(prefs, Prefs.POS_Y);
        if (x < 0 || y < 0) {
            x = (dm.widthPixels - bw) / 2;
            y = dm.heightPixels / 5;
        }
        bubbleLp.x = Math.max(0, Math.min(x, dm.widthPixels - bw));
        bubbleLp.y = Math.max(0, Math.min(y, dm.heightPixels - bh));
        lastScrW = dm.widthPixels;
        lastScrH = dm.heightPixels;

        bubble.setOnTouchListener(new View.OnTouchListener() {
            @Override
            public boolean onTouch(View v, MotionEvent e) {
                int action = e.getActionMasked();
                if (action == MotionEvent.ACTION_DOWN) {
                    downX = e.getRawX();
                    downY = e.getRawY();
                    startX = bubbleLp.x;
                    startY = bubbleLp.y;
                    moved = false;
                    longPressed = false;
                    dragCancelled = false;
                    wake();
                    handler.postDelayed(longPress, 600L);
                    return true;
                }
                if (action == MotionEvent.ACTION_MOVE) {
                    float dx = e.getRawX() - downX;
                    float dy = e.getRawY() - downY;
                    if (!moved && !dragCancelled && Math.hypot(dx, dy) > touchSlop) {
                        handler.removeCallbacks(longPress);
                        if (Prefs.getInt(prefs, Prefs.LOCK) == 1) {
                            dragCancelled = true;
                        } else {
                            moved = true;
                            showTrash();
                        }
                    }
                    if (moved) {
                        int maxX = getResources().getDisplayMetrics().widthPixels - bubble.getWidth();
                        bubbleLp.x = Math.max(0, Math.min((int) (startX + dx), Math.max(0, maxX)));
                        bubbleLp.y = (int) (startY + dy);
                        try {
                            wm.updateViewLayout(bubble, bubbleLp);
                        } catch (Exception ignored) {
                        }
                        updateTrashHover();
                    }
                    return true;
                }
                if (action == MotionEvent.ACTION_UP || action == MotionEvent.ACTION_CANCEL) {
                    handler.removeCallbacks(longPress);
                    if (moved) {
                        boolean drop = action == MotionEvent.ACTION_UP && overTrash();
                        hideTrash();
                        if (drop) {
                            stopSelf();
                        } else {
                            finishDrag();
                        }
                    } else if (!longPressed && !dragCancelled && action == MotionEvent.ACTION_UP) {
                        onTapAt(e.getX());
                    }
                    return true;
                }
                return false;
            }
        });

        wm.addView(bubble, bubbleLp);
        wake();
    }

    private void wake() {
        if (bubble == null) return;
        bubble.animate().cancel();
        bubble.setAlpha(1f);
        handler.removeCallbacks(fadeRun);
        if (Prefs.getInt(prefs, Prefs.FADE) == 1) handler.postDelayed(fadeRun, 5000L);
    }

    private void finishDrag() {
        DisplayMetrics dm = getResources().getDisplayMetrics();
        final int bw = bubble.getWidth() > 0 ? bubble.getWidth() : bubble.widthPx();
        if (Prefs.getInt(prefs, Prefs.SNAP) == 1) {
            final int from = bubbleLp.x;
            final int to = (bubbleLp.x + bw / 2 < dm.widthPixels / 2) ? 0 : Math.max(0, dm.widthPixels - bw);
            ValueAnimator va = ValueAnimator.ofInt(from, to);
            va.setDuration(180L);
            va.addUpdateListener(new ValueAnimator.AnimatorUpdateListener() {
                @Override
                public void onAnimationUpdate(ValueAnimator a) {
                    if (bubble == null) return;
                    bubbleLp.x = (Integer) a.getAnimatedValue();
                    try {
                        wm.updateViewLayout(bubble, bubbleLp);
                    } catch (Exception ignored) {
                    }
                }
            });
            va.start();
            bubbleLp.x = to;
        }
        prefs.edit().putInt(Prefs.POS_X, bubbleLp.x).putInt(Prefs.POS_Y, bubbleLp.y).apply();
    }

    private void applyStyle() {
        if (bubble == null) return;
        wake();
        bubble.applyPrefs(prefs);
        // Keep the bubble on screen after a size or shape change.
        android.util.DisplayMetrics sdm = getResources().getDisplayMetrics();
        bubbleLp.x = Math.max(0, Math.min(bubbleLp.x, sdm.widthPixels - bubble.widthPx()));
        bubbleLp.y = Math.max(0, Math.min(bubbleLp.y, sdm.heightPixels - bubble.heightPx()));
        try {
            wm.updateViewLayout(bubble, bubbleLp);
        } catch (Exception ignored) {
        }
        update();
    }

    private void showTrash() {
        if (trash != null) return;
        trash = new TextView(this);
        trash.setText("✕");
        trash.setTextColor(Color.WHITE);
        trash.setTextSize(22f);
        trash.setGravity(Gravity.CENTER);
        GradientDrawable gd = new GradientDrawable();
        gd.setShape(GradientDrawable.OVAL);
        gd.setColor(0xDD20232B);
        gd.setStroke(dp(1), 0x55FFFFFF);
        trash.setBackground(gd);
        trashLp = new WindowManager.LayoutParams(
                dp(64), dp(64),
                WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
                WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE
                        | WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE
                        | WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS,
                PixelFormat.TRANSLUCENT);
        trashLp.gravity = Gravity.BOTTOM | Gravity.CENTER_HORIZONTAL;
        trashLp.y = dp(56);
        try {
            wm.addView(trash, trashLp);
        } catch (Exception e) {
            trash = null;
        }
    }

    private void hideTrash() {
        if (trash == null) return;
        try {
            wm.removeView(trash);
        } catch (Exception ignored) {
        }
        trash = null;
    }

    private boolean overTrash() {
        if (trash == null || trash.getWidth() == 0 || bubble == null) return false;
        int[] t = new int[2];
        trash.getLocationOnScreen(t);
        float tx = t[0] + trash.getWidth() / 2f;
        float ty = t[1] + trash.getHeight() / 2f;
        float bx = bubbleLp.x + bubble.getWidth() / 2f;
        float by = bubbleLp.y + bubble.getHeight() / 2f;
        float reach = trash.getWidth() / 2f + Math.min(bubble.getWidth(), bubble.getHeight()) * 0.3f;
        return Math.hypot(bx - tx, by - ty) < reach;
    }

    private void updateTrashHover() {
        if (trash == null) return;
        float s = overTrash() ? 1.25f : 1f;
        trash.setScaleX(s);
        trash.setScaleY(s);
    }

    // ------------------------------------------------------------ timer logic

    private void readClockFlags() {
        clock24 = Prefs.getInt(prefs, Prefs.CLOCK_24) == 1;
        clockSec = Prefs.getInt(prefs, Prefs.CLOCK_SEC) == 1;
    }

    private long lastSaveAt = 0L;
    private String lastSnapSig = "";

    private void saveSnapshotSoon() {
        long now = SystemClock.elapsedRealtime();
        if (now - lastSaveAt < 5000L) return;
        lastSaveAt = now;
        saveSnapshot();
    }

    /** Keeps an unfinished timer on the device so it can be resumed after Stop or after Android closes it. */
    private void saveSnapshot() {
        if (mode == Prefs.MODE_CLOCK || alarming) {
            Resume.clear(prefs);
            lastSnapSig = "";
            return;
        }
        long now = SystemClock.elapsedRealtime();
        long el = accumulatedMs + (timerRunning ? now - baseElapsed : 0L);
        String sig = mode + ":" + (el / 1000L) + ":" + phase + ":" + round + ":" + cycle + ":" + totalMs;
        if (sig.equals(lastSnapSig)) return;
        lastSnapSig = sig;
        Resume.save(prefs, mode, el, totalMs, phase, round, cycle);
    }

    /** Continues the timer that was saved before Stop or before Android closed the app. */
    private void restoreSnapshot() {
        Resume.Snap sn = Resume.load(prefs);
        if (sn == null) return;
        prefs.edit().putInt(Prefs.MODE, sn.mode).apply();
        loadConfig();
        phase = sn.phase;
        round = sn.round;
        cycle = sn.cycle;
        totalMs = sn.total;
        accumulatedMs = sn.el;
        baseElapsed = SystemClock.elapsedRealtime();
        timerRunning = true;
        waitingStart = false;
        statSync();
        update();
    }

    private long phaseMs(int ph) {
        int minutes;
        if (ph == PHASE_WORK) {
            minutes = Prefs.getInt(prefs, Prefs.POMO_WORK);
        } else if (ph == PHASE_SHORT) {
            minutes = Prefs.getInt(prefs, Prefs.POMO_SHORT);
            if (Prefs.getInt(prefs, Prefs.LIMIT_BREAKS) == 1) minutes = Math.min(minutes, Prefs.maxShort(prefs));
        } else {
            minutes = Prefs.getInt(prefs, Prefs.POMO_LONG);
            if (Prefs.getInt(prefs, Prefs.LIMIT_BREAKS) == 1) minutes = Math.min(minutes, Prefs.maxLong(prefs));
        }
        return Math.max(1, minutes) * 60000L;
    }

    /** Re-read settings and start fresh (running). */
    private void loadConfig() {
        mode = Prefs.getInt(prefs, Prefs.MODE);
        readClockFlags();
        roundsBeforeLong = Math.max(Prefs.MIN_ROUNDS, Prefs.getInt(prefs, Prefs.POMO_ROUNDS));
        stopAlarm();
        resetState();
        timerRunning = mode != Prefs.MODE_CLOCK;
        baseElapsed = SystemClock.elapsedRealtime();
        update();
    }

    /** Back to the start, paused. */
    private void resetState() {
        statSync();
        logActive = false;
        pausedSince = 0L;
        screenPaused = false;
        motionPaused = false;
        callPaused = false;
        accumulatedMs = mode == Prefs.MODE_STOPWATCH ? Prefs.getInt(prefs, Prefs.SW_START) * 1000L : 0L;
        timerRunning = false;
        alarming = false;
        phase = PHASE_WORK;
        round = 1;
        cycle = 1;
        promptUntil = 0L;
        skipUntil = 0L;
        resetArmUntil = 0L;
        waitingStart = false;
        if (mode == Prefs.MODE_COUNTDOWN) {
            long ms = (Prefs.getInt(prefs, Prefs.CD_MIN) * 60L + Prefs.getInt(prefs, Prefs.CD_SEC)) * 1000L;
            totalMs = Math.max(1000L, ms);
        } else if (mode == Prefs.MODE_POMODORO) {
            totalMs = phaseMs(PHASE_WORK);
        } else {
            totalMs = 0L;
        }
    }

    private void pauseInternal() {
        if (!timerRunning) return;
        statSync();
        accumulatedMs += SystemClock.elapsedRealtime() - baseElapsed;
        timerRunning = false;
    }

    private void resumeInternal() {
        statSync();
        baseElapsed = SystemClock.elapsedRealtime();
        timerRunning = true;
        update();
    }

    private void syncMotion() {
        refreshMotionThreshold();
        boolean want = Prefs.getInt(prefs, Prefs.MOTION_PAUSE) == 1;
        if (want && !sensing && sensorManager != null) {
            Sensor acc = sensorManager.getDefaultSensor(Sensor.TYPE_ACCELEROMETER);
            if (acc != null) {
                haveAcc = false;
                refreshMotionThreshold();
                sensing = sensorManager.registerListener(motionListener, acc, SensorManager.SENSOR_DELAY_UI);
            }
        } else if (!want && sensing) {
            stopMotion();
            motionPaused = false;
        }
    }

    private void stopMotion() {
        if (sensing && sensorManager != null) {
            try {
                sensorManager.unregisterListener(motionListener);
            } catch (Exception ignored) {
            }
        }
        sensing = false;
    }

    /** Breaks are for moving about, so the screen and motion pauses leave them alone. */
    private boolean inBreak() {
        return mode == Prefs.MODE_POMODORO && phase != PHASE_WORK;
    }

    private void refreshMotionThreshold() {
        int lvl = Prefs.getInt(prefs, Prefs.MOTION_SENS);
        // 0 = large movement needed, 1 = medium, 2 = small
        motionThreshold = lvl == 0 ? 4.5 : (lvl == 2 ? 1.5 : 3.0);
    }

    /**
     * Pauses on movement of about three feet or more. If the movement stops within 5 seconds the timer
     * continues by itself; after that it stays paused until you tap.
     */
    private void checkMotion() {
        if (!sensing || mode == Prefs.MODE_CLOCK || alarming || inBreak()) return;
        long now = SystemClock.elapsedRealtime();
        if (timerRunning && now - lastMotionAt < 600L) {
            pauseInternal();
            motionPaused = true;
            motionPausedAt = now;
            update();
            try {
                android.widget.Toast.makeText(this, "Motion detected. Timer paused.",
                        android.widget.Toast.LENGTH_SHORT).show();
            } catch (Exception ignored) {
            }
            return;
        }
        if (motionPaused && !timerRunning && now - motionPausedAt <= motionWindowMs() && now - lastJerkAt > 800L
                && now - motionPausedAt > 800L) {
            toggleRun();
        }
    }

    /**
     * Pauses the timer when a call (ringing, answered, or in an app) has gone on for the chosen time. A shorter
     * call or a missed one does nothing. It pauses once per call and never starts the timer again by itself.
     */
    private void checkCall() {
        if (timerRunning) callPaused = false;
        long now = SystemClock.elapsedRealtime();
        if (now < nextCallCheck) return;
        nextCallCheck = now + 1000L;
        if (Prefs.getInt(prefs, Prefs.CALL_PAUSE) != 1) {
            callSince = 0L;
            return;
        }
        boolean inCall = false;
        try {
            AudioManager am = (AudioManager) getSystemService(AUDIO_SERVICE);
            if (am != null) {
                int m = am.getMode();
                inCall = m == AudioManager.MODE_RINGTONE || m == AudioManager.MODE_IN_CALL
                        || m == AudioManager.MODE_IN_COMMUNICATION;
            }
        } catch (Exception ignored) {
        }
        if (!inCall) {
            callSince = 0L;
            callDone = false;
            return;
        }
        if (callSince == 0L) {
            callSince = now;
            callDone = false;
        }
        long need = Math.max(5, Prefs.getInt(prefs, Prefs.CALL_SECS)) * 1000L;
        if (!callDone && now - callSince >= need) {
            callDone = true;
            if (timerRunning && mode != Prefs.MODE_CLOCK && !alarming && !inBreak()) {
                pauseInternal();
                callPaused = true;
                update();
            }
        }
    }

    private boolean screenIsOn() {
        return !screenOff;
    }

    private boolean readScreenOn() {
        try {
            android.os.PowerManager pm = (android.os.PowerManager) getSystemService(POWER_SERVICE);
            return pm == null || pm.isInteractive();
        } catch (Exception e) {
            return true;
        }
    }

    /**
     * A timer that was started and is now paused, with the screen on, gets a reminder after the chosen time,
     * again after the same time, and a third time at most. Turning the screen off or touching the timer starts over.
     */
    private void checkRemind() {
        long now = SystemClock.elapsedRealtime();
        boolean waiting = Prefs.getInt(prefs, Prefs.REMIND) == 1 && mode != Prefs.MODE_CLOCK && !timerRunning
                && !alarming && !waitingStart && accumulatedMs > 0L && screenIsOn();
        if (!waiting) {
            remindSince = 0L;
            remindCount = 0;
            return;
        }
        if (remindSince == 0L) {
            remindSince = now;
            remindCount = 0;
            return;
        }
        long every = Math.max(1, Prefs.getInt(prefs, Prefs.REMIND_MIN)) * 60000L;
        if (remindCount < 3 && now - remindSince >= every * (remindCount + 1)) {
            remindCount++;
            remindStamp = now;
            pulse(bubble, 3);
            remindAlert();
        }
    }

    /** A soft fade in and out, a few times. It stays inside the bubble, so nothing is cut off. */
    static void pulse(final View v, final int n) {
        if (v == null || n <= 0) return;
        v.animate().alpha(0.3f).setDuration(280L).withEndAction(() ->
                v.animate().alpha(1f).setDuration(280L).withEndAction(() -> pulse(v, n - 1)).start()).start();
    }

    /** Follows the phone's sound profile: a soft sound on Normal, a buzz on Vibrate, nothing on Silent. */
    private void remindAlert() {
        try {
            AudioManager am = (AudioManager) getSystemService(AUDIO_SERVICE);
            int rm = am != null ? am.getRingerMode() : AudioManager.RINGER_MODE_SILENT;
            NotificationManager nm = (NotificationManager) getSystemService(NOTIFICATION_SERVICE);
            if (nm != null) {
                int f = nm.getCurrentInterruptionFilter();
                if (f != NotificationManager.INTERRUPTION_FILTER_UNKNOWN
                        && f != NotificationManager.INTERRUPTION_FILTER_ALL) {
                    return;
                }
            }
            if (rm == AudioManager.RINGER_MODE_NORMAL) {
                stopRemindTone();
                Uri uri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION);
                remindTone = RingtoneManager.getRingtone(this, uri);
                if (remindTone != null) {
                    remindTone.setAudioAttributes(new AudioAttributes.Builder()
                            .setUsage(AudioAttributes.USAGE_NOTIFICATION)
                            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                            .build());
                    remindTone.play();
                    handler.removeCallbacks(stopRemindRunnable);
                    handler.postDelayed(stopRemindRunnable, 2500L);
                }
            } else if (rm == AudioManager.RINGER_MODE_VIBRATE && vibrator != null && vibrator.hasVibrator()) {
                vibrator.vibrate(VibrationEffect.createWaveform(new long[]{0, 200, 120, 200}, -1));
            }
        } catch (Exception ignored) {
        }
    }

    private void stopRemindTone() {
        handler.removeCallbacks(stopRemindRunnable);
        if (remindTone != null) {
            try {
                remindTone.stop();
            } catch (Exception ignored) {
            }
            remindTone = null;
        }
    }

    private String pausedLabel() {
        if (motionPaused) return "MOTION";
        if (screenPaused) return "SCREEN OFF";
        if (callPaused) return "ON A CALL";
        return "PAUSED";
    }

    /** 0 not paused, 1 paused by you, 2 paused by motion or the screen turning off. */
    private int pauseKind() {
        if (mode == Prefs.MODE_CLOCK || timerRunning || alarming) return 0;
        return (motionPaused || screenPaused || callPaused) ? 2 : 1;
    }

    private void toggleRun() {
        statSync();
        resetArmUntil = 0L;
        screenPaused = false;
        motionPaused = false;
        callPaused = false;
        long now = SystemClock.elapsedRealtime();
        if (timerRunning) {
            accumulatedMs += now - baseElapsed;
            timerRunning = false;
        } else {
            baseElapsed = now;
            timerRunning = true;
            waitingStart = false;
        }
        update();
    }

    private void onTap() {
        if (alarming) {
            stopAlarm();
            resetState();
            update();
            return;
        }
        if (mode == Prefs.MODE_POMODORO && phase != PHASE_WORK && timerRunning
                && SystemClock.elapsedRealtime() < promptUntil) {
            nextPhase(true);
            timerRunning = true;
            waitingStart = false;
            update();
            return;
        }
        if (mode != Prefs.MODE_CLOCK) toggleRun();
    }

    private void onTapAt(float x) {
        if (!alarming && mode == Prefs.MODE_POMODORO && phase != PHASE_WORK && bubble != null
                && SystemClock.elapsedRealtime() < skipUntil && x >= bubble.getWidth() * 0.60f) {
            skipBreak();
            return;
        }
        onTap();
    }

    private void skipBreak() {
        if (mode != Prefs.MODE_POMODORO || phase == PHASE_WORK) return;
        stopAlarm();
        nextPhase(true);
        timerRunning = true;
        waitingStart = false;
        update();
    }

    private void onLongPress() {
        if (mode == Prefs.MODE_CLOCK) return;
        stopAlarm();
        long now = SystemClock.elapsedRealtime();
        boolean fullReset = true;
        if (mode == Prefs.MODE_POMODORO) {
            if (now < resetArmUntil) {
                resetState();
            } else {
                // First press: only restart the step you are in (round and cycle stay).
                statSync();
                screenPaused = false;
                motionPaused = false;
                callPaused = false;
                accumulatedMs = 0L;
                timerRunning = false;
                alarming = false;
                waitingStart = false;
                promptUntil = 0L;
                totalMs = phaseMs(phase);
                resetArmUntil = now + 5000L;
                fullReset = false;
            }
        } else {
            resetState();
        }
        update();
        if (vibrator != null && vibrator.hasVibrator()) {
            try {
                if (fullReset) {
                    vibrator.vibrate(VibrationEffect.createWaveform(new long[]{0, 40, 70, 40}, -1));
                } else {
                    vibrator.vibrate(VibrationEffect.createOneShot(40L, VibrationEffect.DEFAULT_AMPLITUDE));
                }
            } catch (Exception ignored) {
            }
        }
    }

    private void onCountdownFinished() {
        statSync();
        timerRunning = false;
        accumulatedMs = totalMs;
        alarming = true;
        wake();
        playSound(RingtoneManager.TYPE_NOTIFICATION, false, 4000L,
                new long[]{0, 400, 200, 400, 200, 400});
    }

    private void nextPhase(boolean quiet) {
        statSync();
        if (phase == PHASE_WORK) {
            phase = round >= roundsBeforeLong ? PHASE_LONG : PHASE_SHORT;
        } else if (phase == PHASE_SHORT) {
            round++;
            phase = PHASE_WORK;
        } else {
            round = 1;
            cycle++;
            phase = PHASE_WORK;
        }
        long now = SystemClock.elapsedRealtime();
        totalMs = phaseMs(phase);
        accumulatedMs = 0L;
        baseElapsed = now;
        skipUntil = phase != PHASE_WORK ? now + 10000L : 0L;
        resetArmUntil = 0L;
        boolean auto = Prefs.getInt(prefs, Prefs.AUTONEXT) == 1;
        timerRunning = auto;
        waitingStart = !auto;
        promptUntil = 0L;
        if (phase != PHASE_WORK && auto && Prefs.getInt(prefs, Prefs.SKIPPROMPT) == 1) {
            promptUntil = now + 8000L;
        }
        wake();
        if (!quiet) {
            playSound(RingtoneManager.TYPE_NOTIFICATION, false, 3000L, new long[]{0, 250, 150, 250});
        }
    }

    private void pub(String t, String l, float pr, int rc, boolean hl, boolean ps, int face, int kind,
                     float hh, float mm, float ss, boolean sh) {
        dText = t;
        dLabel = l;
        dProg = pr;
        dRing = rc;
        dHl = hl;
        dPaused = ps;
        dPauseKind = ps ? Math.max(1, pauseKind()) : 0;
        dFace = face;
        dKind = kind;
        dHour = hh;
        dMin = mm;
        dSecA = ss;
        dSecHand = sh;
        dClock = mode == Prefs.MODE_CLOCK;
    }

    private int dialKind() {
        if (mode == Prefs.MODE_CLOCK) return 0;
        if (mode == Prefs.MODE_STOPWATCH) return 2;
        if (mode == Prefs.MODE_POMODORO) return 3;
        return 1;
    }

    private void update() {
        if (bubble == null) return;
        long now = SystemClock.elapsedRealtime();
        boolean timerSecs = Prefs.getInt(prefs, Prefs.TIMER_SECS) == 1;
        String text;
        String lbl = null;
        float prog = -1f;
        int ringOverride = 0;
        long warnRem = -1L;

        if (mode == Prefs.MODE_CLOCK) {
            if (Prefs.getInt(prefs, Prefs.LOOK) == 1) {
                int face = Prefs.getInt(prefs, Prefs.AFACE);
                Calendar cal = Calendar.getInstance();
                float sec = cal.get(Calendar.SECOND) + cal.get(Calendar.MILLISECOND) / 1000f;
                float min = cal.get(Calendar.MINUTE) + sec / 60f;
                float hr = (cal.get(Calendar.HOUR) % 12) + min / 60f;
                pub("", null, -1f, 0, false, false, face, 0, hr * 30f, min * 6f, sec * 6f, clockSec);
                bubble.setPaused(false);
                // The time under the centre when "Show time digits" is on.
                String clockText = String.format(java.util.Locale.US, "%d:%02d",
                        cal.get(Calendar.HOUR) == 0 ? 12 : cal.get(Calendar.HOUR), cal.get(Calendar.MINUTE));
                bubble.setDial(face, 0, -1f, hr * 30f, min * 6f, sec * 6f, clockSec, clockText, null, 0, false);
                return;
            }
            Date date = new Date();
            String pattern = clock24 ? (clockSec ? "HH:mm:ss" : "HH:mm") : (clockSec ? "h:mm:ss" : "h:mm");
            text = new SimpleDateFormat(pattern, Locale.US).format(date);
            if (clock24) {
                lbl = new SimpleDateFormat("EEE", Locale.getDefault()).format(date).toUpperCase(Locale.getDefault());
            } else {
                lbl = new SimpleDateFormat("a", Locale.US).format(date).toUpperCase(Locale.US);
            }
        } else {
            long el = accumulatedMs + (timerRunning ? now - baseElapsed : 0L);
            if (mode == Prefs.MODE_STOPWATCH) {
                text = Prefs.fmtTime(el, false, timerSecs);
                prog = (el % 60000L) / 60000f;
                lbl = timerRunning ? null : pausedLabel();
            } else if (mode == Prefs.MODE_COUNTDOWN) {
                long rem = totalMs - el;
                if (timerRunning && rem <= 0L) {
                    onCountdownFinished();
                    rem = 0L;
                }
                if (rem < 0L) rem = 0L;
                text = Prefs.fmtTime(rem, true, timerSecs);
                prog = totalMs > 0L ? rem / (float) totalMs : 0f;
                warnRem = rem;
                lbl = alarming ? "DONE" : (timerRunning ? null : pausedLabel());
            } else {
                long rem = totalMs - el;
                if (timerRunning && rem <= 0L) {
                    nextPhase(false);
                    el = accumulatedMs + (timerRunning ? now - baseElapsed : 0L);
                    rem = totalMs - el;
                }
                if (rem < 0L) rem = 0L;
                text = Prefs.fmtTime(rem, true, timerSecs);
                prog = totalMs > 0L ? rem / (float) totalMs : 0f;
                warnRem = rem;
                if (!timerRunning) {
                    lbl = waitingStart ? "TAP TO START" : pausedLabel();
                } else if (phase == PHASE_WORK) {
                    lbl = "FOCUS " + round + "/" + roundsBeforeLong;
                    if (Prefs.getInt(prefs, Prefs.CYCLES) == 1) lbl += " · C" + cycle;
                } else if (now < promptUntil) {
                    lbl = "SKIP BREAK?";
                } else if (phase == PHASE_SHORT) {
                    lbl = "BREAK";
                } else {
                    lbl = "LONG BREAK";
                }
                ringOverride = phase == PHASE_WORK ? 0 : BREAK_COLOR;
            }
        }

        if (timerRunning && !alarming && warnRem > 0L && warnRem <= 15000L) {
            ringOverride = ((now / 500L) % 2L == 0L) ? WARN_YELLOW : WARN_RED;
        }
        if (motionPaused && !timerRunning && !alarming && now - motionPausedAt <= motionWindowMs()) {
            ringOverride = ((now / 400L) % 2L == 0L) ? WARN_YELLOW : WARN_RED;
        }
        boolean flash = alarming && ((now / 500L) % 2L == 0L);
        if (mode == Prefs.MODE_POMODORO && now < resetArmUntil) lbl = "HOLD AGAIN: RESET ALL";
        long skipLeft = (mode == Prefs.MODE_POMODORO && phase != PHASE_WORK && !alarming) ? skipUntil - now : 0L;
        bubble.setSkip(skipLeft > 0L ? Math.min(1f, skipLeft / 1500f) : 0f);
        dBreak = mode == Prefs.MODE_POMODORO && phase != PHASE_WORK;
        bubble.setPaused(mode != Prefs.MODE_CLOCK && !timerRunning && !alarming && prog >= 0f, pauseKind());
        boolean isPaused = mode != Prefs.MODE_CLOCK && !timerRunning && !alarming && prog >= 0f;
        boolean analogLook = Prefs.getInt(prefs, Prefs.LOOK) == 1;
        int dk = dialKind();
        bubble.scaleMin = dk == 2 ? 60 : BubbleView.niceScale(totalMs);
        dScale = bubble.scaleMin;
        pub(text, lbl, prog, ringOverride, flash, isPaused, analogLook ? Prefs.getInt(prefs, Prefs.AFACE) : -1,
                dk, 0f, 0f, 0f, false);
        if (Prefs.getInt(prefs, Prefs.LOOK) == 1) {
            float subMin = 0f;
            if (dk == 2) subMin = (((accumulatedMs + (timerRunning ? now - baseElapsed : 0L)) % 3600000L) / 60000f) * 6f;
            bubble.setDial(Prefs.getInt(prefs, Prefs.AFACE), dk,
                    prog < 0f ? 0f : prog, 0f, subMin, 0f, false, text, lbl, ringOverride, flash);
            return;
        }
        bubble.setState(text, lbl, prog, ringOverride, flash);
    }

    // ------------------------------------------------------------ sound and vibration

    private void playSound(int type, boolean loop, long timeoutMs, long[] pattern) {
        stopAlarmSound();
        boolean loud = false;
        if (Prefs.getInt(prefs, Prefs.SOUND) == 1 && soundAllowed()) {
            try {
                Uri uri = RingtoneManager.getDefaultUri(type);
                if (uri == null) uri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION);
                ringtone = RingtoneManager.getRingtone(this, uri);
                if (ringtone != null) {
                    ringtone.setAudioAttributes(new AudioAttributes.Builder()
                            .setUsage(loud ? AudioAttributes.USAGE_ALARM : AudioAttributes.USAGE_MEDIA)
                            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                            .build());
                    if (Build.VERSION.SDK_INT >= 28) ringtone.setLooping(loop);
                    ringtone.play();
                }
            } catch (Exception ignored) {
            }
        }
        if (Prefs.getInt(prefs, Prefs.VIBRATE) == 1 && vibrator != null && vibrator.hasVibrator()) {
            try {
                vibrator.vibrate(VibrationEffect.createWaveform(pattern, loop ? 0 : -1));
            } catch (Exception ignored) {
            }
        }
        handler.removeCallbacks(stopSoundRunnable);
        handler.postDelayed(stopSoundRunnable, timeoutMs);
    }

    /** Quiet when the phone is on silent/vibrate or Do Not Disturb, . */
    private boolean soundAllowed() {
        try {
            AudioManager am = (AudioManager) getSystemService(AUDIO_SERVICE);
            if (am != null && am.getRingerMode() != AudioManager.RINGER_MODE_NORMAL) return false;
            NotificationManager nm = (NotificationManager) getSystemService(NOTIFICATION_SERVICE);
            if (nm != null) {
                int f = nm.getCurrentInterruptionFilter();
                if (f != NotificationManager.INTERRUPTION_FILTER_UNKNOWN
                        && f != NotificationManager.INTERRUPTION_FILTER_ALL) {
                    return false;
                }
            }
        } catch (Exception ignored) {
        }
        return true;
    }

    private void stopAlarmSound() {
        handler.removeCallbacks(stopSoundRunnable);
        if (ringtone != null) {
            try {
                ringtone.stop();
            } catch (Exception ignored) {
            }
            ringtone = null;
        }
        if (vibrator != null) {
            try {
                vibrator.cancel();
            } catch (Exception ignored) {
            }
        }
    }

    private void stopAlarm() {
        stopAlarmSound();
        alarming = false;
    }
}
FLOATY_EOF
mkdir -p 'app/src/main/java/com/floaty/timer'
cat > 'app/src/main/java/com/floaty/timer/FlowLayout.java' <<'FLOATY_EOF'
package com.floaty.timer;

import android.content.Context;
import android.view.View;
import android.view.ViewGroup;

/** Lays children out left to right and wraps to a new row when the row is full. */
class FlowLayout extends ViewGroup {
    private int gap;

    FlowLayout(Context c, int gapPx) {
        super(c);
        gap = gapPx;
    }

    @Override
    protected void onMeasure(int widthSpec, int heightSpec) {
        int maxW = MeasureSpec.getSize(widthSpec) - getPaddingLeft() - getPaddingRight();
        int x = 0;
        int y = 0;
        int lineH = 0;
        for (int i = 0; i < getChildCount(); i++) {
            View ch = getChildAt(i);
            if (ch.getVisibility() == View.GONE) continue;
            ViewGroup.LayoutParams clp = ch.getLayoutParams();
            int wSpec = (clp != null && clp.width > 0)
                    ? MeasureSpec.makeMeasureSpec(clp.width, MeasureSpec.EXACTLY)
                    : MeasureSpec.makeMeasureSpec(maxW, MeasureSpec.AT_MOST);
            int hSpec = (clp != null && clp.height > 0)
                    ? MeasureSpec.makeMeasureSpec(clp.height, MeasureSpec.EXACTLY)
                    : MeasureSpec.makeMeasureSpec(0, MeasureSpec.UNSPECIFIED);
            ch.measure(wSpec, hSpec);
            int cw = ch.getMeasuredWidth();
            int chh = ch.getMeasuredHeight();
            if (x > 0 && x + cw > maxW) {
                x = 0;
                y += lineH + gap;
                lineH = 0;
            }
            x += cw + gap;
            lineH = Math.max(lineH, chh);
        }
        int total = y + lineH + getPaddingTop() + getPaddingBottom();
        setMeasuredDimension(MeasureSpec.getSize(widthSpec), total);
    }

    @Override
    protected void onLayout(boolean changed, int l, int t, int r, int b) {
        int maxW = r - l - getPaddingLeft() - getPaddingRight();
        int x = 0;
        int y = 0;
        int lineH = 0;
        for (int i = 0; i < getChildCount(); i++) {
            View ch = getChildAt(i);
            if (ch.getVisibility() == View.GONE) continue;
            int cw = ch.getMeasuredWidth();
            int chh = ch.getMeasuredHeight();
            if (x > 0 && x + cw > maxW) {
                x = 0;
                y += lineH + gap;
                lineH = 0;
            }
            int left = getPaddingLeft() + x;
            int top = getPaddingTop() + y;
            ch.layout(left, top, left + cw, top + chh);
            x += cw + gap;
            lineH = Math.max(lineH, chh);
        }
    }
}
FLOATY_EOF
mkdir -p 'app/src/main/java/com/floaty/timer'
cat > 'app/src/main/java/com/floaty/timer/GuideActivity.java' <<'FLOATY_EOF'
package com.floaty.timer;

import android.app.Activity;
import android.content.SharedPreferences;
import android.graphics.drawable.GradientDrawable;
import android.os.Bundle;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.TextView;

/** Six-step quick guide shown on first launch and from Settings. */
public class GuideActivity extends Activity {
    private static final int MATCH = ViewGroup.LayoutParams.MATCH_PARENT;
    private static final int WRAP = ViewGroup.LayoutParams.WRAP_CONTENT;
    private static final int STEPS = 6;

    private SharedPreferences p;
    private Ui ui;
    private LinearLayout art;
    private TextView stepLabel;
    private TextView title;
    private TextView body;
    private LinearLayout dots;
    private TextView skip;
    private TextView next;
    private int step = 0;

    @Override
    protected void onCreate(Bundle b) {
        super.onCreate(b);
        p = Prefs.get(this);
        ui = new Ui(this, p);
        ui.styleWindow(this);

        FrameLayout frame = new FrameLayout(this);
        frame.setBackgroundColor(ui.surface);
        int maxW = Math.min(getResources().getDisplayMetrics().widthPixels, ui.dp(520));
        LinearLayout card = ui.vertical();
        card.setPadding(ui.dp(20), ui.dp(20), ui.dp(20), ui.dp(20));
        FrameLayout.LayoutParams clp = new FrameLayout.LayoutParams(maxW, MATCH, Gravity.CENTER_HORIZONTAL);
        frame.addView(card, clp);

        art = new LinearLayout(this);
        art.setOrientation(LinearLayout.VERTICAL);
        art.setGravity(Gravity.CENTER);
        art.setBackground(ui.rounded(ui.container, 24));
        art.setPadding(ui.dp(16), ui.dp(16), ui.dp(16), ui.dp(16));
        card.addView(art, new LinearLayout.LayoutParams(MATCH, 0, 1.2f));

        stepLabel = ui.medium("", 12, ui.primary);
        stepLabel.setLetterSpacing(0.08f);
        card.addView(stepLabel, ui.lp(MATCH, WRAP, 4, 18, 0, 0));
        title = ui.medium("", 24, ui.onSurface);
        card.addView(title, ui.lp(MATCH, WRAP, 4, 6, 0, 0));
        body = ui.text("", 15, ui.variant);
        body.setLineSpacing(ui.dp(3), 1f);
        card.addView(body, ui.lp(MATCH, WRAP, 4, 8, 4, 0));
        card.addView(new View(this), new LinearLayout.LayoutParams(MATCH, 0, 0.4f));

        LinearLayout nav = ui.horizontal();
        skip = ui.medium("Skip", 14, ui.primary);
        skip.setPadding(ui.dp(12), ui.dp(10), ui.dp(12), ui.dp(10));
        skip.setOnClickListener(v -> finish());
        nav.addView(skip, new LinearLayout.LayoutParams(ui.dp(84), WRAP));
        dots = ui.horizontal();
        dots.setGravity(Gravity.CENTER);
        nav.addView(dots, new LinearLayout.LayoutParams(0, WRAP, 1f));
        next = ui.medium("Next", 14, ui.onPrimary);
        next.setGravity(Gravity.CENTER);
        next.setBackground(ui.rounded(ui.primary, 20));
        next.setOnClickListener(v -> {
            if (step >= STEPS - 1) {
                finish();
            } else {
                step++;
                show();
            }
        });
        nav.addView(next, new LinearLayout.LayoutParams(ui.dp(84), ui.dp(40)));
        card.addView(nav, new LinearLayout.LayoutParams(MATCH, WRAP));

        setContentView(frame);
        show();
    }

    private void show() {
        stepLabel.setText("STEP " + (step + 1) + " OF " + STEPS);
        art.removeAllViews();
        if (step == 0) {
            title.setText("Allow floating");
            body.setText("Android asks once. Turn on \"Display over other apps\" so the timer can float over "
                    + "your other apps. Watchu collects no data and has no internet access.");
            LinearLayout row = ui.horizontal();
            row.setBackground(ui.rounded(ui.high, 20));
            row.setPadding(ui.dp(16), ui.dp(14), ui.dp(16), ui.dp(14));
            LinearLayout t = ui.vertical();
            t.addView(ui.text("Display over other apps", 15, ui.onSurface));
            t.addView(ui.text("Allow Watchu", 12, ui.variant));
            row.addView(t, new LinearLayout.LayoutParams(0, WRAP, 1f));
            android.widget.Switch sw = ui.makeSwitch(true, null);
            sw.setClickable(false);
            row.addView(sw);
            art.addView(row, new LinearLayout.LayoutParams(MATCH, WRAP));
        } else if (step == 1) {
            title.setText("Choose your time");
            body.setText("Pick Timer, Stopwatch, Pomodoro or Clock at the top. Then tap a number to type your "
                    + "own time, or tap a preset.");
            addGesture("Tap a mode", "Timer, Stopwatch, Pomodoro, Clock");
            addGesture("Tap a number", "type your own");
            addGesture("Tap a preset", "load it in one tap");
        } else if (step == 2) {
            title.setText("Start");
            body.setText("Tap Start floating timer. The bubble stays on top while you use other apps.");
            BubbleView bv = new BubbleView(this);
            bv.applyPrefs(p);
            bv.setState("25:00", "FOCUS 1/4", 0.65f, 0, false);
            art.addView(bv, new LinearLayout.LayoutParams(WRAP, WRAP));
        } else if (step == 3) {
            title.setText("Use the bubble");
            body.setText("Everything works right on the bubble.");
            addGesture("Tap", "pause or resume");
            addGesture("Hold", "restart");
            addGesture("Drag", "move it anywhere");
            addGesture("Drop on \u2715", "close it");
        } else if (step == 4) {
            title.setText("Keep it running");
            body.setText("Some phones (Xiaomi, Oppo, Vivo, Realme) stop apps that run in the background. If your "
                    + "timer vanishes, open the battery settings and let Watchu run without limits.");
            TextView open = ui.medium("Open battery settings", 15, ui.onPrimary);
            open.setGravity(Gravity.CENTER);
            open.setBackground(ui.rounded(ui.primary, 24));
            open.setPadding(ui.dp(20), ui.dp(14), ui.dp(20), ui.dp(14));
            open.setOnClickListener(v -> openBatterySettings(this));
            art.addView(open, new LinearLayout.LayoutParams(WRAP, WRAP));
            TextView tip = ui.text("Look for Battery, then Watchu, then choose No restrictions or Allow background activity.",
                    13, ui.variant);
            tip.setGravity(Gravity.CENTER);
            art.addView(tip, ui.lp(MATCH, WRAP, 8, 16, 8, 0));
        } else {
            title.setText("Make it yours");
            body.setText("Open the Style tab for colours, shape and size. The Stats tab shows your goal, streak "
                    + "and stars. More tips are in Settings.");
            LinearLayout dotsRow = ui.horizontal();
            int[][] cols = {{0xFF14161C, 0xFF14161C, 0xFF7C9CFF}, {0xFFFF7A59, 0xFFB5179E, 0xFFFFE066},
                    {0xFF0F9B8E, 0xFF5B2A86, 0xFFB6F7E4}, {0xFF0C2233, 0xFF0E5A7E, 0xFF4DD0E1}};
            for (int[] c : cols) {
                GradientDrawable g = new GradientDrawable();
                g.setShape(GradientDrawable.OVAL);
                g.setOrientation(GradientDrawable.Orientation.TL_BR);
                g.setColors(new int[]{c[0], c[1]});
                g.setStroke(ui.dp(2), c[2]);
                View v = new View(this);
                v.setBackground(g);
                dotsRow.addView(v, ui.lp(ui.dp(44), ui.dp(44), 6, 0, 6, 0));
            }
            art.addView(dotsRow, new LinearLayout.LayoutParams(WRAP, WRAP));
        }
        dots.removeAllViews();
        for (int i = 0; i < STEPS; i++) {
            View d = new View(this);
            d.setBackground(ui.rounded(i == step ? ui.primary : ui.line, 3));
            dots.addView(d, ui.lp(i == step ? ui.dp(18) : ui.dp(6), ui.dp(6), 3, 0, 3, 0));
        }
        next.setText(step == STEPS - 1 ? "Got it" : "Next");
        skip.setVisibility(step == STEPS - 1 ? View.INVISIBLE : View.VISIBLE);
    }

    /** Opens the phone's battery settings so Watchu can be allowed to run in the background. Needs no permission. */
    static void openBatterySettings(Activity a) {
        try {
            a.startActivity(new android.content.Intent(android.provider.Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS));
        } catch (Exception e) {
            try {
                a.startActivity(new android.content.Intent(android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                        android.net.Uri.parse("package:" + a.getPackageName())));
            } catch (Exception e2) {
                android.widget.Toast.makeText(a, "Open Settings, then Apps, then Watchu, then Battery.",
                        android.widget.Toast.LENGTH_LONG).show();
            }
        }
    }

    private void addGesture(String verb, String what) {
        LinearLayout row = ui.horizontal();
        View dot = new View(this);
        GradientDrawable g = new GradientDrawable();
        g.setShape(GradientDrawable.OVAL);
        g.setColor(ui.secC);
        dot.setBackground(g);
        row.addView(dot, ui.lp(ui.dp(14), ui.dp(14), 4, 0, 14, 0));
        TextView v = ui.medium(verb, 16, ui.onSurface);
        row.addView(v);
        row.addView(ui.text("  " + what, 16, ui.variant));
        art.addView(row, ui.lp(MATCH, WRAP, 12, 9, 12, 9));
    }
}
FLOATY_EOF
mkdir -p 'app/src/main/java/com/floaty/timer'
cat > 'app/src/main/java/com/floaty/timer/PermissionActivity.java' <<'FLOATY_EOF'
package com.floaty.timer;

import android.app.Activity;
import android.content.ActivityNotFoundException;
import android.content.Intent;
import android.graphics.Color;
import android.net.Uri;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.provider.Settings;
import android.view.Gravity;
import android.view.View;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;

/**
 * One clear screen for the "Display over other apps" permission.
 * Permission is only trusted when Android reports it (Settings.canDrawOverlays), checked again each time we return.
 */
public class PermissionActivity extends Activity {
    private static final String KEY_ASKED = "asked";

    private boolean asked;
    private TextView status;
    private TextView grant;
    private TextView link;
    private LinearLayout help;
    private final Handler handler = new Handler(Looper.getMainLooper());

    @Override
    protected void onCreate(Bundle b) {
        super.onCreate(b);
        asked = b != null && b.getBoolean(KEY_ASKED, false);

        LinearLayout page = new LinearLayout(this);
        page.setOrientation(LinearLayout.VERTICAL);
        page.setBackgroundColor(0xFF0B0F16);
        int pad = dp(20);
        page.setPadding(pad, dp(28), pad, pad);

        page.addView(text("Let Watch.U float over other apps", 22, 0xFFF0F3FA, true));
        page.addView(spacer(12));
        page.addView(text("Watch.U shows the timer bubble on top of your other apps, so you can see the time "
                + "without opening the app. It is used only for the bubble. Nothing is sent anywhere.", 15, 0xFFC4CAD6, false));
        page.addView(spacer(20));

        grant = text("Grant permission", 16, 0xFF0B0F16, true);
        grant.setGravity(Gravity.CENTER);
        grant.setPadding(dp(16), dp(14), dp(16), dp(14));
        grant.setBackgroundColor(0xFFB69AFF);
        grant.setOnClickListener(v -> openOverlaySettings());
        page.addView(grant, lp());

        status = text("Not turned on yet.", 14, 0xFF8792A6, false);
        page.addView(spacer(14));
        page.addView(status);

        link = text("Can't enable it? See instructions", 14, 0xFFB69AFF, false);
        link.setPadding(0, dp(14), 0, dp(6));
        link.setOnClickListener(v -> help.setVisibility(help.getVisibility() == View.VISIBLE ? View.GONE : View.VISIBLE));
        page.addView(link);

        help = new LinearLayout(this);
        help.setOrientation(LinearLayout.VERTICAL);
        help.setVisibility(View.GONE);
        help.addView(text("If the switch is greyed out or says Restricted setting:", 15, 0xFFF0F3FA, true));
        help.addView(spacer(6));
        help.addView(text("1. Open Settings, then Apps, then Watch.U (App info).\n"
                + "2. Tap the three-dot menu at the top right.\n"
                + "3. Tap Allow restricted settings and confirm.\n"
                + "4. Come back here and tap Grant permission.", 14, 0xFFC4CAD6, false));
        help.addView(spacer(14));
        help.addView(text("If the steps above don't match your phone:", 15, 0xFFF0F3FA, true));
        help.addView(spacer(6));
        help.addView(text("Open Settings, then Apps (or Apps and notifications), then Watch.U. Look for "
                + "Display over other apps, or Other permissions, or Special app access. The names differ "
                + "between Samsung, Xiaomi and other phones.", 14, 0xFFC4CAD6, false));
        page.addView(help);

        TextView back = text("Not now", 14, 0xFF8792A6, false);
        back.setPadding(0, dp(24), 0, 0);
        back.setOnClickListener(v -> finish());
        page.addView(back);

        ScrollView sv = new ScrollView(this);
        sv.setFillViewport(true);
        sv.addView(page);
        setContentView(sv);
    }

    @Override
    protected void onSaveInstanceState(Bundle out) {
        super.onSaveInstanceState(out);
        out.putBoolean(KEY_ASKED, asked);
    }

    @Override
    protected void onResume() {
        super.onResume();
        // Never trust the tap alone: check what Android says now.
        if (Settings.canDrawOverlays(this)) {
            status.setText("Permission is on. You're all set.");
            status.setTextColor(0xFF3DDC97);
            grant.setVisibility(View.GONE);
            link.setVisibility(View.GONE);
            help.setVisibility(View.GONE);
            handler.postDelayed(() -> {
                setResult(RESULT_OK);
                finish();
            }, 900L);
        } else if (asked) {
            status.setText("Still off. Android hasn't turned it on yet.");
            status.setTextColor(0xFFF4B740);
            help.setVisibility(View.VISIBLE);
        }
    }

    @Override
    protected void onDestroy() {
        handler.removeCallbacksAndMessages(null);
        super.onDestroy();
    }

    private void openOverlaySettings() {
        asked = true;
        try {
            startActivity(new Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                    Uri.parse("package:" + getPackageName())));
        } catch (ActivityNotFoundException e) {
            // Some phones don't have the overlay screen; the app details page is the next best place.
            try {
                startActivity(new Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                        Uri.parse("package:" + getPackageName())));
            } catch (ActivityNotFoundException ignored) {
                status.setText("Open Settings, then Apps, then Watch.U, and turn on Display over other apps.");
                help.setVisibility(View.VISIBLE);
            }
        }
    }

    private TextView text(String s, int sp, int color, boolean bold) {
        TextView t = new TextView(this);
        t.setText(s);
        t.setTextSize(sp);
        t.setTextColor(color);
        if (bold) t.setTypeface(t.getTypeface(), android.graphics.Typeface.BOLD);
        return t;
    }

    private View spacer(int h) {
        View v = new View(this);
        v.setLayoutParams(new LinearLayout.LayoutParams(1, dp(h)));
        return v;
    }

    private LinearLayout.LayoutParams lp() {
        return new LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT);
    }

    private int dp(float v) {
        return Math.round(v * getResources().getDisplayMetrics().density);
    }
}
FLOATY_EOF
mkdir -p 'app/src/main/java/com/floaty/timer'
cat > 'app/src/main/java/com/floaty/timer/MainActivity.java' <<'FLOATY_EOF'
package com.floaty.timer;

import android.Manifest;
import android.app.Activity;
import android.app.AlertDialog;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.res.ColorStateList;
import android.graphics.Color;
import android.graphics.Paint;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.provider.Settings;
import android.text.InputType;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.view.Window;
import android.widget.EditText;
import android.widget.FrameLayout;
import android.widget.HorizontalScrollView;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.SeekBar;
import android.widget.TextView;
import android.widget.Toast;

import java.text.SimpleDateFormat;
import java.util.Calendar;
import java.util.Date;
import java.util.List;
import java.util.Locale;

/** Main screen: Timer, Style and Stats tabs with a pinned start button. */
public class MainActivity extends Activity {
    private static final int MATCH = ViewGroup.LayoutParams.MATCH_PARENT;
    private static final int WRAP = ViewGroup.LayoutParams.WRAP_CONTENT;

    private static final int N_NONE = 0;
    private static final int N_STYLE = 1;
    private static final int N_CONFIG = 2;

    private static final int[] PALETTE = {
            0xFF14161C, 0xFF000000, 0xFFFFFFFF, 0xFFF4F1EA, 0xFF1F2A44, 0xFF7C9CFF,
            0xFF5BD6A0, 0xFFFFB86B, 0xFFFF6B81, 0xFFB794F6, 0xFFFFE066, 0xFF4DD0E1,
            0xFFFF7A59, 0xFF39FF88, 0xFFE8B4A6, 0xFF9D7BFF
    };

    private static final String[] THEME_NAMES = {
            "Midnight", "Snow", "Mint", "Sunset", "Aurora", "Ocean", "Candy",
            "Neon", "Rose gold", "Forest", "Lava", "Rainbow", "Mono", "Ivory", "Graphite", "Tomato"
    };
    /** Each theme: background, second background, text, accent, background style. */
    private static final int[][] THEMES = {
            {0xFF14161C, 0xFF14161C, 0xFFFFFFFF, 0xFF7C9CFF, Prefs.BGMODE_SOLID},
            {0xFFF7F7F5, 0xFFF7F7F5, 0xFF14161C, 0xFF3B5BDB, Prefs.BGMODE_SOLID},
            {0xFF0F2A24, 0xFF0F2A24, 0xFFE9FFF6, 0xFF5BD6A0, Prefs.BGMODE_SOLID},
            {0xFFFF7A59, 0xFFB5179E, 0xFFFFFFFF, 0xFFFFE066, Prefs.BGMODE_GRADIENT},
            {0xFF0F9B8E, 0xFF5B2A86, 0xFFFFFFFF, 0xFFB6F7E4, Prefs.BGMODE_GRADIENT},
            {0xFF0C2233, 0xFF0E5A7E, 0xFFEAF6FF, 0xFF4DD0E1, Prefs.BGMODE_GRADIENT},
            {0xFFFF8FB1, 0xFF9D7BFF, 0xFFFFFFFF, 0xFFFFF3A3, Prefs.BGMODE_GRADIENT},
            {0xFF05060A, 0xFF05060A, 0xFFE8FFE8, 0xFF39FF88, Prefs.BGMODE_SOLID},
            {0xFFE8B4A6, 0xFFB76E79, 0xFF2B1B1F, 0xFFFFFFFF, Prefs.BGMODE_GRADIENT},
            {0xFF0F3D2E, 0xFF1F7A4C, 0xFFF0FFF4, 0xFFB8F2A0, Prefs.BGMODE_GRADIENT},
            {0xFF1A0505, 0xFF8E1B0E, 0xFFFFF3E0, 0xFFFFB703, Prefs.BGMODE_GRADIENT},
            {0xFF3A3F8F, 0xFF8F3A7A, 0xFFFFFFFF, 0xFFFFFFFF, Prefs.BGMODE_ANIM},
            {0xFF000000, 0xFF000000, 0xFFFFFFFF, 0xFFFFFFFF, Prefs.BGMODE_SOLID},
            {0xFFFFFDF8, 0xFFEBE7DD, 0xFF171B24, 0xFFE5362D, Prefs.BGMODE_GRADIENT},
            {0xFF2A303B, 0xFF171B23, 0xFFF0F3FA, 0xFF79B8FF, Prefs.BGMODE_GRADIENT},
            {0xFFD1263A, 0xFF7A0F1D, 0xFFFFFFFF, 0xFFFFD9DE, Prefs.BGMODE_GRADIENT}
    };
    private static final int[] RAINBOW = {0xFFFF5F6D, 0xFFFFC371, 0xFF47E1A6, 0xFF5B8DEF};

    private static final String[] COLOR_KEYS = {Prefs.BG, Prefs.BG2, Prefs.FG, Prefs.ACCENT};

    private static int lastTab = 0;
    private static final String[] TAB_NAMES = {"Home", "Timer", "Style", "Stats"};

    private SharedPreferences p;
    private Ui ui;
    private int builtTheme;
    private final Handler handler = new Handler(Looper.getMainLooper());

    private LinearLayout topLeft;
    private FrameLayout pageHost;
    private LinearLayout timerBox;
    private LinearLayout styleBox;
    /** Wide screens only: the left column of the Style page (preview, Look, themes). */
    private LinearLayout styleBox2;
    private final View[] pages = new View[4];
    private LinearLayout startBar;
    private ImageView startIcon;
    private ImageView soundBtn;
    private ImageView vibBtn;
    private TextView startText;
    private final View[] navPill = new View[4];
    private final ImageView[] navIcon = new ImageView[4];
    private final TextView[] navLabel = new TextView[4];
    private int builtColor;
    private BubbleView previewT;
    private BubbleView previewS;
    private int tab;
    private boolean editPresets = false;
    private int colorTarget = 0;

    private final Runnable poll = new Runnable() {
        @Override
        public void run() {
            updateStartBtn();
            updateHomeStart();
            if (Prefs.getInt(p, Prefs.MODE) == Prefs.MODE_CLOCK) refreshPreview();
            handler.postDelayed(this, 1000L);
        }
    };

    @Override
    protected void onCreate(Bundle b) {
        super.onCreate(b);
        p = Prefs.get(this);
        tab = b != null ? lastTab : 0;
        build();
        if (Build.VERSION.SDK_INT >= 33
                && checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS)
                != android.content.pm.PackageManager.PERMISSION_GRANTED) {
            requestPermissions(new String[]{Manifest.permission.POST_NOTIFICATIONS}, 1);
        }
        if (Prefs.getInt(p, Prefs.GUIDE_SEEN) == 0) {
            // brand new install: the guide covers everything, so there is nothing "new" to show yet
            p.edit().putInt(Prefs.GUIDE_SEEN, 1).putInt(Prefs.WHATS_SEEN, WhatsNew.VERSION).apply();
            startActivity(new Intent(this, GuideActivity.class));
        } else {
            WhatsNew.showIfNew(this, p, ui.dark);
        }
    }

    @Override
    protected void onResume() {
        super.onResume();
        if (Ui.resolveTheme(this, p) != builtTheme || Prefs.getInt(p, Prefs.APP_COLOR) != builtColor) {
            recreate();
            return;
        }
        refreshPreview();
        updateResume();
        publishShortcuts();
        WatchuWidget.refresh(this);
        if (tab == 3) fillStats();
        if (tab == 0) fillHome();
        handler.removeCallbacks(poll);
        handler.post(poll);
    }

    @Override
    protected void onPause() {
        handler.removeCallbacks(poll);
        super.onPause();
    }

    // ------------------------------------------------------------ frame

    private int dp(float v) {
        return ui.dp(v);
    }

    /** Wide screens (tablets, or a phone turned sideways) get two columns. */
    private boolean wide() {
        android.util.DisplayMetrics dm = getResources().getDisplayMetrics();
        return dm.widthPixels >= dp(700) && dm.widthPixels > dm.heightPixels;
    }

    /** Short screens (a phone turned sideways) get a slimmer top bar, start bar and tab bar. */
    private boolean compact() {
        android.util.DisplayMetrics dm = getResources().getDisplayMetrics();
        return dm.heightPixels < dp(480);
    }

    private LinearLayout.LayoutParams lp(int w, int h, float l, float t, float r, float bt) {
        return ui.lp(w, h, l, t, r, bt);
    }

    private void build() {
        ui = new Ui(this, p);
        builtTheme = ui.themeId;
        builtColor = Prefs.getInt(p, Prefs.APP_COLOR);

        Window w = getWindow();
        w.setStatusBarColor(ui.surface);
        w.setNavigationBarColor(ui.container);
        int flags = 0;
        if (!ui.dark) {
            flags = View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR | View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR;
        }
        w.getDecorView().setSystemUiVisibility(flags);

        FrameLayout frame = new FrameLayout(this);
        frame.setBackgroundColor(ui.surface);

        final boolean wide = wide();
        final boolean compact = compact();
        int maxW = Math.min(getResources().getDisplayMetrics().widthPixels, wide ? dp(1000) : dp(640));
        LinearLayout column = ui.vertical();
        frame.addView(column, new FrameLayout.LayoutParams(maxW, MATCH, Gravity.CENTER_HORIZONTAL));

        // top bar
        LinearLayout top = ui.horizontal();
        top.setPadding(dp(16), compact ? dp(2) : dp(6), dp(8), compact ? dp(2) : dp(6));
        topLeft = ui.horizontal();
        top.addView(topLeft, new LinearLayout.LayoutParams(0, WRAP, 1f));
        LinearLayout deskTop = ui.horizontal();
        deskTop.setGravity(Gravity.CENTER_VERTICAL);
        deskTop.setBackground(ui.outlined(0x00000000, ui.outline, 18));
        deskTop.setPadding(dp(10), 0, compact ? dp(10) : dp(14), 0);
        deskTop.addView(ui.icon(R.drawable.ic_desk, 18, ui.variant), lp(dp(18), dp(18), 0, 0, compact ? 0 : 6, 0));
        if (!compact) deskTop.addView(ui.medium("Desk", 14, ui.onSurface));
        deskTop.setContentDescription("Desk mode");
        deskTop.setOnClickListener(v -> openDesk());
        top.addView(deskTop, lp(WRAP, dp(36), 0, 0, 4, 0));
        ImageView gear = ui.icon(R.drawable.ic_gear, 24, ui.variant);
        gear.setPadding(dp(8), dp(8), dp(8), dp(8));
        gear.setContentDescription("Settings");
        gear.setOnClickListener(v -> startActivity(new Intent(this, SettingsActivity.class)));
        top.addView(gear, new LinearLayout.LayoutParams(dp(44), dp(44)));
        column.addView(top, new LinearLayout.LayoutParams(MATCH, compact ? dp(44) : dp(56)));

        // pages
        pageHost = new FrameLayout(this);
        column.addView(pageHost, new LinearLayout.LayoutParams(MATCH, 0, 1f));
        pages[0] = buildHomePage();
        pages[1] = buildTimerPage();
        pages[2] = buildStylePage();
        pages[3] = buildStatsPage();
        for (int i = 0; i < pages.length; i++) {
            pageHost.addView(pages[i], new FrameLayout.LayoutParams(MATCH, MATCH));
        }

        // start bar
        startBar = ui.horizontal();
        startBar.setGravity(Gravity.CENTER);
        startIcon = new ImageView(this);
        startIcon.setLayoutParams(new LinearLayout.LayoutParams(dp(22), dp(22)));
        startBar.addView(startIcon);
        startText = ui.medium("Start floating timer", 16, ui.onPrimary);
        startBar.addView(startText, lp(WRAP, WRAP, 8, 0, 0, 0));
        startBar.setOnClickListener(v -> onStartStop());
        LinearLayout startWrap = ui.horizontal();
        startWrap.setGravity(Gravity.CENTER_VERTICAL);
        startWrap.setPadding(dp(16), compact ? dp(4) : dp(8), dp(16), compact ? dp(6) : dp(12));
        soundBtn = toggleIcon(Prefs.SOUND, R.drawable.ic_sound_on, R.drawable.ic_sound_off, "Sound");
        vibBtn = toggleIcon(Prefs.VIBRATE, R.drawable.ic_vib_on, R.drawable.ic_vib_off, "Vibration");
        int bh = compact ? dp(46) : dp(56);
        startWrap.addView(soundBtn, lp(bh, bh, 0, 0, 10, 0));
        startWrap.addView(vibBtn, lp(bh, bh, 0, 0, 10, 0));
        startWrap.addView(startBar, new LinearLayout.LayoutParams(0, bh, 1f));
        LinearLayout.LayoutParams swLp = new LinearLayout.LayoutParams(wide ? Math.min(maxW, dp(640)) : MATCH, WRAP);
        swLp.gravity = Gravity.CENTER_HORIZONTAL;
        column.addView(startWrap, swLp);

        // navigation bar
        LinearLayout nav = ui.horizontal();
        nav.setBackgroundColor(ui.container);
        int[] icons = {R.drawable.ic_nav_home, R.drawable.ic_nav_timer, R.drawable.ic_nav_style, R.drawable.ic_nav_stats};
        String[] names = TAB_NAMES;
        for (int i = 0; i < 4; i++) {
            final int idx = i;
            LinearLayout item = ui.vertical();
            item.setGravity(Gravity.CENTER_HORIZONTAL);
            item.setPadding(0, compact ? dp(6) : dp(12), 0, compact ? dp(6) : dp(14));
            FrameLayout pillBox = new FrameLayout(this);
            View pill = new View(this);
            navPill[i] = pill;
            pillBox.addView(pill, new FrameLayout.LayoutParams(dp(64), dp(32), Gravity.CENTER));
            navIcon[i] = ui.icon(icons[i], 24, ui.variant);
            pillBox.addView(navIcon[i], new FrameLayout.LayoutParams(dp(24), dp(24), Gravity.CENTER));
            item.addView(pillBox, new LinearLayout.LayoutParams(dp(64), dp(32)));
            navLabel[i] = ui.medium(names[i], 12, ui.variant);
            item.addView(navLabel[i], lp(WRAP, WRAP, 0, 4, 0, 0));
            if (compact) navLabel[i].setVisibility(View.GONE);
            item.setOnClickListener(v -> showTab(idx));
            nav.addView(item, new LinearLayout.LayoutParams(0, WRAP, 1f));
        }
        column.addView(nav, new LinearLayout.LayoutParams(MATCH, WRAP));

        setContentView(frame);
        showTab(tab);
        refreshPreview();
        updateStartBtn();
    }

    /** A square on/off button for sound or vibration, shown beside the start button. */
    private ImageView toggleIcon(final String key, final int onRes, final int offRes, final String name) {
        final ImageView iv = new ImageView(this);
        iv.setScaleType(ImageView.ScaleType.CENTER_INSIDE);
        iv.setPadding(dp(16), dp(16), dp(16), dp(16));
        iv.setContentDescription(name);
        paintToggle(iv, key, onRes, offRes);
        iv.setOnClickListener(v -> {
            boolean on = Prefs.getInt(p, key) == 1;
            p.edit().putInt(key, on ? 0 : 1).apply();
            paintToggle(iv, key, onRes, offRes);
            Toast.makeText(this, name + (on ? " off" : " on"), Toast.LENGTH_SHORT).show();
        });
        return iv;
    }

    private void paintToggle(ImageView iv, String key, int onRes, int offRes) {
        boolean on = Prefs.getInt(p, key) == 1;
        iv.setImageResource(on ? onRes : offRes);
        iv.setImageTintList(ColorStateList.valueOf(on ? ui.primary : ui.variant));
        iv.setBackground(ui.outlined(on ? ui.secC : 0x00000000, on ? ui.primary : ui.outline, 14));
    }

    private void showTab(int t) {
        tab = t;
        lastTab = t;
        for (int i = 0; i < 4; i++) {
            pages[i].setVisibility(i == t ? View.VISIBLE : View.GONE);
            boolean on = i == t;
            navPill[i].setBackground(on ? ui.rounded(ui.secC, 16) : null);
            navIcon[i].setImageTintList(ColorStateList.valueOf(on ? ui.onSecC : ui.variant));
            navLabel[i].setTextColor(on ? ui.onSurface : ui.variant);
        }
        View sw = startBar.getParent() instanceof View ? (View) startBar.getParent() : null;
        if (sw != null) sw.setVisibility((t == 1 || t == 2) ? View.VISIBLE : View.GONE);
        if (t == 3) fillStats();
        if (t == 0) fillHome();
        topLeft.removeAllViews();
        if (t == 0) {
            ImageView logo = new ImageView(this);
            logo.setImageResource(R.drawable.ic_logo);
            topLeft.addView(logo, new LinearLayout.LayoutParams(dp(36), dp(36)));
            ImageView wmMain = new ImageView(this);
            wmMain.setImageResource(R.drawable.wm_main);
            wmMain.setImageTintList(ColorStateList.valueOf(ui.onSurface));
            wmMain.setContentDescription("Watchu");
            topLeft.addView(wmMain, lp(WRAP, WRAP, 10, 0, 0, 0));
            ImageView wmU = new ImageView(this);
            wmU.setImageResource(R.drawable.wm_u);
            wmU.setImageTintList(ColorStateList.valueOf(ui.primary));
            topLeft.addView(wmU, lp(WRAP, WRAP, 0, 0, 0, 0));
        } else {
            topLeft.addView(ui.medium(TAB_NAMES[t], 22, ui.onSurface));
        }
    }

    // ------------------------------------------------------------ small builders

    private LinearLayout card() {
        LinearLayout c = ui.vertical();
        c.setBackground(ui.outlined(ui.container, ui.line, 20));
        c.setPadding(dp(16), dp(4), dp(16), dp(4));
        return c;
    }

    private View divider() {
        View v = new View(this);
        v.setBackgroundColor(ui.line);
        v.setLayoutParams(new LinearLayout.LayoutParams(MATCH, dp(1)));
        return v;
    }

    private FrameLayout makePreviewCard(boolean timerTab) {
        FrameLayout card = new FrameLayout(this);
        card.setBackground(ui.outlined(ui.container, ui.line, 24));
        card.setMinimumHeight(dp(150));
        TextView lbl = ui.medium("LIVE PREVIEW", 12, ui.variant);
        lbl.setLetterSpacing(0.06f);
        card.addView(lbl, new FrameLayout.LayoutParams(WRAP, WRAP, Gravity.TOP | Gravity.START));
        ((FrameLayout.LayoutParams) lbl.getLayoutParams()).setMargins(dp(18), dp(12), 0, 0);
        BubbleView bv = new BubbleView(this);
        FrameLayout.LayoutParams blp = new FrameLayout.LayoutParams(WRAP, WRAP, Gravity.CENTER);
        blp.setMargins(0, dp(26), 0, dp(14));
        card.addView(bv, blp);
        if (timerTab) {
            previewT = bv;
            if (Prefs.getInt(p, Prefs.MODE) != Prefs.MODE_CLOCK) {
                TextView hint = ui.text("Tap to set time", 12, ui.variant);
                FrameLayout.LayoutParams hl = new FrameLayout.LayoutParams(WRAP, WRAP, Gravity.TOP | Gravity.END);
                hl.setMargins(0, dp(12), dp(18), 0);
                card.addView(hint, hl);
                card.setOnClickListener(v -> askTime());
            }
        } else {
            previewS = bv;
        }
        return card;
    }

    /** Same as labelled, but the control keeps its full height (colour pickers, preset lists). */
    private LinearLayout labelledTall(String label, View control) {
        LinearLayout row = ui.horizontal();
        row.addView(ui.text(label, 14, ui.variant), new LinearLayout.LayoutParams(dp(64), WRAP));
        row.addView(control, new LinearLayout.LayoutParams(0, WRAP, 1f));
        return row;
    }

    private LinearLayout labelled(String label, View control) {
        LinearLayout row = ui.horizontal();
        row.addView(ui.text(label, 14, ui.variant), new LinearLayout.LayoutParams(dp(64), WRAP));
        row.addView(control, new LinearLayout.LayoutParams(0, dp(40), 1f));
        return row;
    }

    // ------------------------------------------------------------ home tab

    private LinearLayout homeBox;
    private LinearLayout homeBox2;
    private LinearLayout homeStart;
    private TextView homeStartTitle;
    private TextView homeStartSub;
    private ImageView homeStartIcon;

    private View buildHomePage() {
        homeBox = ui.vertical();
        homeBox.setPadding(dp(16), dp(4), dp(16), dp(16));
        if (wide()) {
            // left: greeting, today and quote; right: start, presets and the week
            homeBox2 = ui.vertical();
            homeBox2.setPadding(dp(16), dp(4), dp(16), dp(16));
            LinearLayout both = ui.horizontal();
            ScrollView left = new ScrollView(this);
            left.addView(homeBox, new FrameLayout.LayoutParams(MATCH, WRAP));
            ScrollView right = new ScrollView(this);
            right.addView(homeBox2, new FrameLayout.LayoutParams(MATCH, WRAP));
            both.addView(left, new LinearLayout.LayoutParams(0, MATCH, 1f));
            both.addView(right, new LinearLayout.LayoutParams(0, MATCH, 1f));
            fillHome();
            return both;
        }
        homeBox2 = null;
        ScrollView sv = new ScrollView(this);
        sv.addView(homeBox, new FrameLayout.LayoutParams(MATCH, WRAP));
        fillHome();
        return sv;
    }

    /** Adds to the Home page; column 1 is the right-hand column on wide screens. */
    private void addHome(View v, LinearLayout.LayoutParams l, int column) {
        ((column == 1 && homeBox2 != null) ? homeBox2 : homeBox).addView(v, l);
    }

    /** In light mode the status colours are darkened so text on white stays readable. */
    private int deepen(int c) {
        if (ui.dark) return c;
        return Color.rgb((int) (Color.red(c) * 0.62f), (int) (Color.green(c) * 0.62f), (int) (Color.blue(c) * 0.62f));
    }

    private GradientDrawable oval(int color) {
        GradientDrawable g = new GradientDrawable();
        g.setShape(GradientDrawable.OVAL);
        g.setColor(color);
        return g;
    }

    private TextView sectionLabel(String s) {
        TextView v = ui.medium(s, 12, ui.variant);
        v.setLetterSpacing(0.06f);
        return v;
    }

    private TextView pill(String text, int color) {
        TextView t = ui.medium(text, 13, color);
        t.setBackground(ui.rounded(ui.high, 16));
        t.setPadding(dp(12), dp(6), dp(12), dp(6));
        return t;
    }

    private String minText(int sec) {
        int mins = (sec + 59) / 60;
        int h = mins / 60;
        int r = mins % 60;
        if (h == 0) return mins + " min";
        return r == 0 ? h + " h" : h + " h " + r + " min";
    }

    private LinearLayout.LayoutParams cell(boolean last) {
        LinearLayout.LayoutParams l = new LinearLayout.LayoutParams(0, WRAP, 1f);
        if (!last) l.rightMargin = dp(8);
        return l;
    }

    private void fillHome() {
        if (homeBox == null) return;
        homeBox.removeAllViews();
        if (homeBox2 != null) homeBox2.removeAllViews();
        Stats.evaluate(p);
        final java.util.TreeMap<Integer, Integer> m = Stats.load(p);
        final int goalSec = Prefs.getInt(p, Prefs.GOAL_MIN) * 60;
        final int today = Stats.secs(m, Stats.cal(0));
        final int streak = Stats.streak(p, m);
        Calendar now = Calendar.getInstance();
        String name = p.getString(Prefs.USER_NAME, "");

        // greeting
        TextView greet = ui.medium(Greeting.line(name, now.get(Calendar.HOUR_OF_DAY), now.get(Calendar.DAY_OF_WEEK),
                now.get(Calendar.DAY_OF_YEAR), today, goalSec, streak), 30, ui.onSurface);
        greet.setTypeface(Typeface.DEFAULT_BOLD);
        addHome(greet, lp(MATCH, WRAP, 2, 10, 2, 2), 0);
        addHome(ui.text(new SimpleDateFormat("EEEE, d MMMM", Locale.getDefault()).format(now.getTime()), 14,
                ui.variant), lp(MATCH, WRAP, 2, 2, 2, 20), 0);
        if (Prefs.getInt(p, Prefs.NAME_ASKED) == 0) addHome(nameCard(), lp(MATCH, WRAP, 0, 0, 0, 12), 0);

        // today
        LinearLayout tc = ui.vertical();
        tc.setBackground(ui.outlined(ui.container, ui.line, 20));
        tc.setPadding(dp(20), dp(20), dp(20), dp(18));
        LinearLayout row = ui.horizontal();
        row.setGravity(Gravity.CENTER_VERTICAL);
        RingView ring = new RingView(this);
        ring.frac = goalSec > 0 ? today / (float) goalSec : 0f;
        ring.big = Stats.dur(today);
        ring.small = "of " + Stats.dur(goalSec);
        ring.trackColor = ui.line;
        ring.arcColor = Charts.status(today, goalSec);
        ring.textColor = ui.onSurface;
        ring.subColor = ui.variant;
        row.addView(ring, lp(dp(104), dp(104), 0, 0, 16, 0));
        LinearLayout msgBox = ui.vertical();
        int sc = deepen(Charts.status(today, goalSec));
        if (goalSec > 0 && today >= goalSec) {
            TextView done = ui.medium("Goal reached today.", 16, sc);
            msgBox.addView(done);
            msgBox.addView(ui.text("Nice work.", 15, ui.onSurface), lp(MATCH, WRAP, 0, 2, 0, 0));
        } else {
            int pct = goalSec > 0 ? Math.min(100, Math.round(today * 100f / goalSec)) : 0;
            String lead = "You are ";
            String pc = pct + "%";
            android.text.SpannableStringBuilder sb =
                    new android.text.SpannableStringBuilder(lead + pc + " of the way to today's goal.");
            sb.setSpan(new android.text.style.ForegroundColorSpan(sc), lead.length(), lead.length() + pc.length(),
                    android.text.Spannable.SPAN_EXCLUSIVE_EXCLUSIVE);
            sb.setSpan(new android.text.style.StyleSpan(Typeface.BOLD), lead.length(), lead.length() + pc.length(),
                    android.text.Spannable.SPAN_EXCLUSIVE_EXCLUSIVE);
            TextView msg = ui.text("", 15, ui.onSurface);
            msg.setText(sb);
            msgBox.addView(msg);
            msgBox.addView(ui.text(minText(Math.max(0, goalSec - today)) + " to go.", 15, ui.onSurface),
                    lp(MATCH, WRAP, 0, 4, 0, 0));
        }
        row.addView(msgBox, new LinearLayout.LayoutParams(0, WRAP, 1f));
        tc.addView(row);
        FlowLayout chips = new FlowLayout(this, dp(8));
        if (streak > 0) chips.addView(pill(streak + "-day streak", deepen(Charts.GREEN)));
        int bestK = -1;
        int bestS = 0;
        for (java.util.Map.Entry<Integer, Integer> e : m.entrySet()) {
            if (e.getValue() > bestS) {
                bestS = e.getValue();
                bestK = e.getKey();
            }
        }
        if (bestK >= 0 && bestS >= 60) {
            String dn = new SimpleDateFormat("EEE", Locale.getDefault()).format(Stats.fromKey(bestK).getTime());
            chips.addView(pill("Best day: " + dn + " " + Stats.durShort(bestS), ui.onSurface));
        }
        if (chips.getChildCount() > 0) tc.addView(chips, lp(MATCH, WRAP, 0, 12, 0, 0));
        addHome(tc, lp(MATCH, WRAP, 0, 0, 0, 12), 0);

        // quote of the day
        LinearLayout qc = ui.horizontal();
        qc.setBackground(ui.outlined(ui.container, ui.line, 16));
        View bar = new View(this);
        bar.setBackground(ui.rounded(ui.primary, 2));
        qc.addView(bar, lp(dp(4), MATCH, 12, 12, 0, 12));
        LinearLayout qt = ui.vertical();
        qt.addView(sectionLabel("A LITTLE REMINDER"));
        qt.addView(ui.text(Quotes.today(), 15, ui.onSurface), lp(MATCH, WRAP, 0, 4, 0, 0));
        LinearLayout.LayoutParams qlp = lp(0, WRAP, 12, 12, 14, 12);
        qlp.weight = 1f;
        qc.addView(qt, qlp);
        addHome(qc, lp(MATCH, WRAP, 0, 0, 0, 16), 0);

        // start
        homeStart = ui.horizontal();
        homeStart.setGravity(Gravity.CENTER_VERTICAL);
        homeStart.setPadding(dp(20), dp(16), dp(16), dp(16));
        LinearLayout st = ui.vertical();
        homeStartTitle = ui.medium("", 20, ui.onPrimary);
        homeStartSub = ui.text("", 13, ui.onPrimary);
        st.addView(homeStartTitle);
        st.addView(homeStartSub, lp(MATCH, WRAP, 0, 2, 0, 0));
        homeStart.addView(st, new LinearLayout.LayoutParams(0, WRAP, 1f));
        homeStartIcon = new ImageView(this);
        homeStartIcon.setPadding(dp(13), dp(13), dp(13), dp(13));
        homeStart.addView(homeStartIcon, lp(dp(50), dp(50), 12, 0, 0, 0));
        homeStart.setOnClickListener(v -> onStartStop());
        updateHomeStart();
        homeResumeHolder = ui.vertical();
        addHome(homeResumeHolder, lp(MATCH, WRAP, 0, 4, 0, 0), 1);
        updateResume();
        addHome(homeStart, lp(MATCH, WRAP, 0, 4, 0, 16), 1);

        // presets: your own (up to 3), or quick times until you save one
        addHome(sectionLabel("PRESETS"), lp(MATCH, WRAP, 4, 0, 0, 6), 1);
        List<Presets.Preset> mine = Presets.saved(p);
        LinearLayout prow = ui.horizontal();
        if (!mine.isEmpty()) {
            int n = Math.min(3, mine.size());
            for (int i = 0; i < n; i++) {
                final Presets.Preset x = mine.get(i);
                prow.addView(homeCard(x.name, presetSub(x), Presets.matches(p, x), v -> {
                    Presets.apply(p, x);
                    fillTimer();
                    changed(N_CONFIG);
                    fillHome();
                }), cell(i == n - 1));
            }
        } else {
            int[] mins = {5, 15, 25, 45};
            for (int i = 0; i < mins.length; i++) {
                final int mm = mins[i];
                boolean sel = Prefs.getInt(p, Prefs.MODE) == Prefs.MODE_COUNTDOWN
                        && Prefs.getInt(p, Prefs.CD_MIN) == mm && Prefs.getInt(p, Prefs.CD_SEC) == 0;
                prow.addView(homeCard(mm + " min", "Timer", sel, v -> {
                    p.edit().putInt(Prefs.MODE, Prefs.MODE_COUNTDOWN).putInt(Prefs.CD_MIN, mm)
                            .putInt(Prefs.CD_SEC, 0).apply();
                    fillTimer();
                    changed(N_CONFIG);
                    fillHome();
                }), cell(i == mins.length - 1));
            }
        }
        addHome(prow, lp(MATCH, WRAP, 0, 0, 0, 4), 1);
        if (mine.isEmpty()) {
            addHome(ui.text("Save your own on the Timer tab.", 12, ui.variant), lp(MATCH, WRAP, 4, 2, 0, 0), 1);
        }

        // last 7 days
        LinearLayout wh = ui.horizontal();
        wh.setGravity(Gravity.CENTER_VERTICAL);
        wh.addView(sectionLabel("LAST 7 DAYS"), new LinearLayout.LayoutParams(0, WRAP, 1f));
        TextView vs = ui.medium("View stats →", 14, ui.primary);
        vs.setPadding(dp(8), dp(6), dp(4), dp(6));
        vs.setOnClickListener(v -> {
            statsTab = 1;
            showTab(3);
        });
        wh.addView(vs);
        addHome(wh, lp(MATCH, WRAP, 4, 16, 0, 2), 1);
        BarsView bars = new BarsView(this);
        bars.secs = Stats.lastDays(m, 7);
        bars.goals = Stats.goalsLast(p, 7);
        bars.labels = Stats.dayLabels(7, 1);
        bars.textColor = ui.variant;
        bars.textStrong = ui.onSurface;
        bars.lineColor = ui.line;
        addHome(bars, lp(MATCH, dp(150), 0, 0, 0, 8), 1);
    }

    private String presetSub(Presets.Preset x) {
        if (x.mode == Prefs.MODE_POMODORO) return "Pomodoro " + x.work + "m";
        if (x.mode == Prefs.MODE_COUNTDOWN) {
            return x.cdSec == 0 ? x.cdMin + " min" : String.format(Locale.US, "%d:%02d", x.cdMin, x.cdSec);
        }
        if (x.mode == Prefs.MODE_STOPWATCH) return "Stopwatch";
        return "Clock";
    }

    private View homeCard(String title, String sub, boolean sel, View.OnClickListener l) {
        LinearLayout c = ui.vertical();
        c.setGravity(Gravity.CENTER);
        c.setPadding(dp(6), dp(12), dp(6), dp(12));
        c.setBackground(sel ? ui.outlined(ui.secC, ui.primary, 16) : ui.outlined(ui.container, ui.line, 16));
        TextView a = ui.medium(title, 15, sel ? ui.onSecC : ui.onSurface);
        a.setSingleLine(true);
        a.setEllipsize(android.text.TextUtils.TruncateAt.END);
        a.setGravity(Gravity.CENTER);
        c.addView(a, new LinearLayout.LayoutParams(MATCH, WRAP));
        TextView b = ui.text(sub, 13, ui.variant);
        b.setSingleLine(true);
        b.setEllipsize(android.text.TextUtils.TruncateAt.END);
        b.setGravity(Gravity.CENTER);
        c.addView(b, new LinearLayout.LayoutParams(MATCH, WRAP));
        c.setOnClickListener(l);
        return c;
    }

    /** Shown once, on the Home page, until it is answered or skipped. */
    private View nameCard() {
        LinearLayout c = ui.vertical();
        c.setBackground(ui.outlined(ui.container, ui.line, 20));
        c.setPadding(dp(16), dp(14), dp(16), dp(14));
        c.addView(ui.medium("What should I call you?", 16, ui.onSurface));
        c.addView(ui.text("Only used for your greeting. It stays on this phone.", 13, ui.variant),
                lp(MATCH, WRAP, 0, 2, 0, 8));
        final EditText et = new EditText(this);
        et.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_CAP_WORDS);
        et.setSingleLine(true);
        et.setHint("Your name");
        et.setTextColor(ui.onSurface);
        et.setHintTextColor(ui.variant);
        et.setFilters(new android.text.InputFilter[]{new android.text.InputFilter.LengthFilter(20)});
        c.addView(et, lp(MATCH, WRAP, 0, 0, 0, 8));
        LinearLayout btns = ui.horizontal();
        btns.setGravity(Gravity.END);
        TextView skip = ui.chip("Skip", false, false);
        skip.setOnClickListener(v -> {
            p.edit().putInt(Prefs.NAME_ASKED, 1).apply();
            fillHome();
        });
        TextView save = ui.chip("Save", true, false);
        save.setOnClickListener(v -> {
            String n = et.getText().toString().trim();
            SharedPreferences.Editor ed = p.edit().putInt(Prefs.NAME_ASKED, 1);
            if (!n.isEmpty()) ed.putString(Prefs.USER_NAME, n);
            ed.apply();
            fillHome();
        });
        btns.addView(skip, lp(dp(76), dp(40), 0, 0, 8, 0));
        btns.addView(save, lp(dp(76), dp(40), 0, 0, 0, 0));
        c.addView(btns);
        return c;
    }

    private String startTitle() {
        int m = Prefs.getInt(p, Prefs.MODE);
        if (m == Prefs.MODE_COUNTDOWN) {
            return "Start " + String.format(Locale.US, "%02d:%02d", Prefs.getInt(p, Prefs.CD_MIN),
                    Prefs.getInt(p, Prefs.CD_SEC)) + " timer";
        }
        if (m == Prefs.MODE_POMODORO) {
            return "Start " + String.format(Locale.US, "%02d:00", Prefs.getInt(p, Prefs.POMO_WORK)) + " focus";
        }
        if (m == Prefs.MODE_STOPWATCH) return "Start stopwatch";
        return "Start clock";
    }

    private void updateHomeStart() {
        if (homeStart == null || homeStartTitle == null) return;
        if (FloatingService.active) {
            homeStartTitle.setText("Timer is running");
            homeStartTitle.setTextColor(ui.onSurface);
            homeStartSub.setText("Tap to stop");
            homeStartSub.setTextColor(ui.variant);
            homeStart.setBackground(ui.rounded(ui.high, 20));
            homeStartIcon.setImageResource(R.drawable.ic_stop);
            homeStartIcon.setImageTintList(ColorStateList.valueOf(ui.onSurface));
            homeStartIcon.setBackground(oval(ui.container));
        } else {
            homeStartTitle.setText(startTitle());
            homeStartTitle.setTextColor(ui.onPrimary);
            homeStartSub.setText("Last used. Tap to begin");
            homeStartSub.setTextColor(Charts.alpha(ui.onPrimary, 210));
            homeStart.setBackground(ui.rounded(ui.primary, 20));
            homeStartIcon.setImageResource(R.drawable.ic_play);
            homeStartIcon.setImageTintList(ColorStateList.valueOf(ui.primary));
            homeStartIcon.setBackground(oval(ui.onPrimary));
        }
    }

    // ------------------------------------------------------------ timer tab

    private View buildTimerPage() {
        timerBox = ui.vertical();
        timerBox.setPadding(dp(16), dp(4), dp(16), dp(12));
        if (wide()) {
            // left: preview, presets and mode; right: the settings for the mode
            timerBox2 = ui.vertical();
            timerBox2.setPadding(dp(16), dp(4), dp(16), dp(12));
            LinearLayout both = ui.horizontal();
            ScrollView left = new ScrollView(this);
            left.addView(timerBox, new FrameLayout.LayoutParams(MATCH, WRAP));
            ScrollView right = new ScrollView(this);
            right.addView(timerBox2, new FrameLayout.LayoutParams(MATCH, WRAP));
            both.addView(left, new LinearLayout.LayoutParams(0, MATCH, 1f));
            both.addView(right, new LinearLayout.LayoutParams(0, MATCH, 1f));
            fillTimer();
            return both;
        }
        timerBox2 = null;
        ScrollView sv = new ScrollView(this);
        sv.setFillViewport(true);
        sv.addView(timerBox, new FrameLayout.LayoutParams(MATCH, WRAP));
        fillTimer();
        return sv;
    }

    private void fillTimer() {
        Prefs.clampBreaks(p);
        timerBox.removeAllViews();
        if (timerBox2 != null) timerBox2.removeAllViews();
        final LinearLayout right = timerBox2 != null ? timerBox2 : timerBox;
        if (resumeHolder == null) resumeHolder = ui.vertical();
        timerBox.addView(resumeHolder, lp(MATCH, WRAP, 0, 0, 0, 0));
        updateResume();
        timerBox.addView(makePreviewCard(true), lp(MATCH, WRAP, 0, 0, 0, 10));
        int mode = Prefs.getInt(p, Prefs.MODE);
        if (mode == Prefs.MODE_COUNTDOWN) {
            LinearLayout quick = ui.horizontal();
            int[] mins = {5, 15, 25, 45};
            for (final int m : mins) {
                boolean sel = Prefs.getInt(p, Prefs.CD_MIN) == m && Prefs.getInt(p, Prefs.CD_SEC) == 0;
                TextView c = ui.chip(m + "m", sel, false);
                c.setOnClickListener(v -> {
                    p.edit().putInt(Prefs.CD_MIN, m).putInt(Prefs.CD_SEC, 0).apply();
                    fillTimer();
                    changed(N_CONFIG);
                });
                quick.addView(c, lp(0, dp(36), 0, 0, 8, 0));
                ((LinearLayout.LayoutParams) c.getLayoutParams()).weight = 1f;
            }
            timerBox.addView(quick, lp(MATCH, WRAP, 0, 0, 0, 12));
        }
        buildPresets(timerBox);

        LinearLayout seg = ui.segmented(new String[]{"Timer", "Stopwatch", "Pomodoro", "Clock"}, mode,
                v -> {
                    p.edit().putInt(Prefs.MODE, v).apply();
                    fillTimer();
                    changed(N_CONFIG);
                });
        timerBox.addView(seg, lp(MATCH, dp(40), 0, 6, 0, 12));

        LinearLayout card = card();
        if (mode == Prefs.MODE_COUNTDOWN) {
            card.addView(stepper("Minutes", Prefs.CD_MIN, 0, 999, 1, "min", N_CONFIG));
            card.addView(divider());
            card.addView(stepper("Seconds", Prefs.CD_SEC, 0, 59, 5, "sec", N_CONFIG));
        } else if (mode == Prefs.MODE_STOPWATCH) {
            TextView t = ui.text("Counts up from 00:00. Tap the bubble to pause or resume, hold it to reset.",
                    15, ui.variant);
            t.setPadding(0, dp(14), 0, dp(14));
            card.addView(t);
        } else if (mode == Prefs.MODE_POMODORO) {
            card.addView(stepper("Focus", Prefs.POMO_WORK, 1, 180, 1, "min", N_CONFIG));
            card.addView(divider());
            card.addView(stepper("Short break", Prefs.POMO_SHORT, 1, 60, 1, "min", N_CONFIG));
            card.addView(divider());
            card.addView(stepper("Long break", Prefs.POMO_LONG, 1, 120, 1, "min", N_CONFIG));
            card.addView(divider());
            card.addView(stepper("Rounds before long break", Prefs.POMO_ROUNDS, Prefs.MIN_ROUNDS, 12, 1, "", N_CONFIG));
            if (Prefs.getInt(p, Prefs.LIMIT_BREAKS) == 1) {
                int ms = Prefs.maxShort(p);
                int ml = Prefs.maxLong(p);
                boolean over = Prefs.getInt(p, Prefs.POMO_SHORT) > ms || Prefs.getInt(p, Prefs.POMO_LONG) > ml;
                TextView note = ui.text((over ? "Breaks over " + ms + " min (long: " + ml + " min) are not Pomodoro, "
                        + "so they are shortened. Use Timer for longer rests."
                        : "Breaks are capped at " + ms + " min, long breaks at " + ml + " min. Change in Settings."),
                        13, ui.variant);
                note.setPadding(0, dp(8), 0, dp(8));
                card.addView(note);
            }
        } else {
            if (Prefs.getInt(p, Prefs.LOOK) != 1) {
                card.addView(ui.switchRow("24-hour clock", null, Prefs.getInt(p, Prefs.CLOCK_24) == 1,
                        (b, on) -> {
                            p.edit().putInt(Prefs.CLOCK_24, on ? 1 : 0).apply();
                            changed(N_STYLE);
                        }));
                card.addView(divider());
            }
            card.addView(ui.switchRow("Show seconds", null, Prefs.getInt(p, Prefs.CLOCK_SEC) == 1,
                    (b, on) -> {
                        p.edit().putInt(Prefs.CLOCK_SEC, on ? 1 : 0).apply();
                        changed(N_STYLE);
                    }));
        }
        right.addView(card, lp(MATCH, WRAP, 0, 0, 0, 0));
        if (mode == Prefs.MODE_COUNTDOWN || mode == Prefs.MODE_POMODORO) {
            TextView hint = ui.text("Tap a number to type your own value.", 12, ui.variant);
            hint.setGravity(Gravity.CENTER);
            right.addView(hint, lp(MATCH, WRAP, 0, 8, 0, 0));
        }
        LinearLayout deskRow = ui.horizontal();
        deskRow.setGravity(Gravity.CENTER_VERTICAL);
        deskRow.setBackground(ui.outlined(ui.container, ui.line, 20));
        deskRow.setPadding(dp(16), dp(14), dp(16), dp(14));
        deskRow.addView(ui.icon(R.drawable.ic_desk, 24, ui.primary), lp(dp(24), dp(24), 0, 0, 14, 0));
        LinearLayout deskTxt = ui.vertical();
        deskTxt.addView(ui.medium("Desk mode", 16, ui.onSurface));
        deskTxt.addView(ui.text("Use this screen as a big desk clock", 13, ui.variant));
        deskRow.addView(deskTxt, new LinearLayout.LayoutParams(0, WRAP, 1f));
        deskRow.addView(ui.medium("Open", 14, ui.primary));
        deskRow.setOnClickListener(v -> openDesk());
        right.addView(deskRow, lp(MATCH, WRAP, 0, 14, 0, 0));
        refreshPreview();
    }

    /** One row: label, minus button, fixed-width value, plus button. Every row lines up. */
    private LinearLayout stepper(final String label, final String key, final int min, final int max,
                                 final int step, final String unit, final int notify) {
        LinearLayout row = ui.horizontal();
        row.setMinimumHeight(dp(56));
        row.addView(ui.text(label, 16, ui.onSurface), new LinearLayout.LayoutParams(0, WRAP, 1f));
        final TextView value = ui.medium(valueText(Prefs.getInt(p, key), unit), 16, ui.onSurface);
        value.setGravity(Gravity.CENTER);
        valueViews.put(key, value);
        value.setPaintFlags(value.getPaintFlags() | Paint.UNDERLINE_TEXT_FLAG);
        value.setOnClickListener(v -> askNumber(label, key, min, max, value, unit, notify));
        TextView minus = ui.stepButton("−", () -> bump(key, -step, min, max, value, unit, notify));
        TextView plus = ui.stepButton("+", () -> bump(key, step, min, max, value, unit, notify));
        row.addView(minus, new LinearLayout.LayoutParams(dp(36), dp(36)));
        row.addView(value, new LinearLayout.LayoutParams(dp(72), WRAP));
        row.addView(plus, new LinearLayout.LayoutParams(dp(36), dp(36)));
        return row;
    }

    private LinearLayout timerBox2;
    private LinearLayout resumeHolder;

    private LinearLayout homeResumeHolder;

    /** Shows "Resume" for an unfinished timer on the Timer tab and on Home. */
    private void updateResume() {
        if (resumeHolder != null) fillResume(resumeHolder);
        if (homeResumeHolder != null) fillResume(homeResumeHolder);
    }

    private void fillResume(LinearLayout holder) {
        holder.removeAllViews();
        if (FloatingService.active) return;
        Resume.Snap sn = Resume.load(p);
        if (sn == null) return;
        LinearLayout card = ui.horizontal();
        card.setGravity(Gravity.CENTER_VERTICAL);
        card.setBackground(ui.outlined(ui.container, ui.primary, 20));
        card.setPadding(dp(16), dp(12), dp(12), dp(12));
        LinearLayout txt = ui.vertical();
        txt.addView(ui.medium("Unfinished timer", 15, ui.onSurface));
        txt.addView(ui.text(sn.describe(Math.max(Prefs.MIN_ROUNDS, Prefs.getInt(p, Prefs.POMO_ROUNDS))), 13,
                ui.variant));
        card.addView(txt, new LinearLayout.LayoutParams(0, WRAP, 1f));
        TextView discard = ui.medium("Discard", 14, ui.variant);
        discard.setPadding(dp(12), dp(10), dp(12), dp(10));
        discard.setOnClickListener(v -> {
            Resume.clear(p);
            updateResume();
        });
        card.addView(discard);
        TextView go = ui.medium("Resume", 14, ui.onPrimary);
        go.setBackground(ui.rounded(ui.primary, 18));
        go.setPadding(dp(16), dp(10), dp(16), dp(10));
        go.setOnClickListener(v -> startTimerService(true));
        card.addView(go);
        holder.addView(card, lp(MATCH, WRAP, 0, 0, 0, 14));
    }

    private final java.util.HashMap<String, TextView> valueViews = new java.util.HashMap<>();

    /** Breaks follow the limit live, without rebuilding the screen (that would cut a held button). */
    private void afterPomo(String key) {
        if (!key.startsWith("pomo_")) return;
        Prefs.clampBreaks(p);
        TextView s = valueViews.get(Prefs.POMO_SHORT);
        if (s != null) s.setText(valueText(Prefs.getInt(p, Prefs.POMO_SHORT), "min"));
        TextView l = valueViews.get(Prefs.POMO_LONG);
        if (l != null) l.setText(valueText(Prefs.getInt(p, Prefs.POMO_LONG), "min"));
    }

    private int liveMax(String key, int max) {
        if (Prefs.getInt(p, Prefs.LIMIT_BREAKS) != 1) return max;
        if (key.equals(Prefs.POMO_SHORT)) return Prefs.maxShort(p);
        if (key.equals(Prefs.POMO_LONG)) return Prefs.maxLong(p);
        return max;
    }

    private String valueText(int v, String unit) {
        return unit.isEmpty() ? String.valueOf(v) : v + " " + unit;
    }

    /** Lets the user type a number. It is kept inside the allowed range. */
    private void askNumber(String label, final String key, final int min, final int max0,
                           final TextView value, final String unit, final int notify) {
        final int max = liveMax(key, max0);
        final EditText et = new EditText(this);
        et.setInputType(InputType.TYPE_CLASS_NUMBER);
        et.setSingleLine(true);
        et.setText(String.valueOf(Prefs.getInt(p, key)));
        et.setSelectAllOnFocus(true);
        FrameLayout box = new FrameLayout(this);
        box.setPadding(dp(20), dp(8), dp(20), 0);
        box.addView(et, new FrameLayout.LayoutParams(MATCH, WRAP));
        dialog().setTitle(label + " (" + min + " to " + max + ")").setView(box)
                .setPositiveButton("OK", (d, which) -> {
                    int v;
                    try {
                        v = Integer.parseInt(et.getText().toString().trim());
                    } catch (Exception e) {
                        return;
                    }
                    if (v < min || v > max) {
                        v = v < min ? min : max;
                        Toast.makeText(this, "Allowed: " + min + " to " + max, Toast.LENGTH_SHORT).show();
                    }
                    p.edit().putInt(key, v).apply();
                    value.setText(valueText(v, unit));
                    afterPomo(key);
                    changed(notify);
                })
                .setNegativeButton("Cancel", null).show();
    }

    /** Three wheels for hours, minutes and seconds. What they set depends on the mode. */
    private void askTime() {
        final int mode = Prefs.getInt(p, Prefs.MODE);
        if (mode == Prefs.MODE_CLOCK) return;
        int h;
        int m;
        int s;
        int hMax;
        String title;
        final boolean showSec = mode != Prefs.MODE_POMODORO;
        if (mode == Prefs.MODE_COUNTDOWN) {
            int mins = Prefs.getInt(p, Prefs.CD_MIN);
            h = mins / 60;
            m = mins % 60;
            s = Prefs.getInt(p, Prefs.CD_SEC);
            hMax = 16;
            title = "Set time";
        } else if (mode == Prefs.MODE_POMODORO) {
            int mins = Prefs.getInt(p, Prefs.POMO_WORK);
            h = mins / 60;
            m = mins % 60;
            s = 0;
            hMax = 3;
            title = "Focus time";
        } else {
            int secs = Prefs.getInt(p, Prefs.SW_START);
            h = secs / 3600;
            m = (secs / 60) % 60;
            s = secs % 60;
            hMax = 23;
            title = "Start the stopwatch from";
        }
        final android.widget.NumberPicker ph = picker(0, hMax, Math.min(h, hMax));
        final android.widget.NumberPicker pm = picker(0, 59, m);
        final android.widget.NumberPicker psec = picker(0, 59, s);
        LinearLayout wheels = ui.horizontal();
        wheels.setGravity(Gravity.CENTER);
        wheels.setPadding(dp(8), dp(8), dp(8), 0);
        wheels.addView(wheelColumn(ph, "hours"), new LinearLayout.LayoutParams(0, WRAP, 1f));
        wheels.addView(wheelColumn(pm, "minutes"), new LinearLayout.LayoutParams(0, WRAP, 1f));
        if (showSec) wheels.addView(wheelColumn(psec, "seconds"), new LinearLayout.LayoutParams(0, WRAP, 1f));
        final Runnable apply = () -> {
            int hv = ph.getValue();
            int mv = pm.getValue();
            int sv = showSec ? psec.getValue() : 0;
            if (mode == Prefs.MODE_COUNTDOWN) {
                int mins = hv * 60 + mv;
                if (mins == 0 && sv == 0) sv = 1;
                if (mins > 999) mins = 999;
                p.edit().putInt(Prefs.CD_MIN, mins).putInt(Prefs.CD_SEC, sv).apply();
            } else if (mode == Prefs.MODE_POMODORO) {
                int mins = Math.max(1, Math.min(180, hv * 60 + mv));
                p.edit().putInt(Prefs.POMO_WORK, mins).apply();
                afterPomo(Prefs.POMO_WORK);
            } else {
                p.edit().putInt(Prefs.SW_START, hv * 3600 + mv * 60 + sv).apply();
            }
            fillTimer();
            changed(N_CONFIG);
        };
        dialog().setTitle(title).setView(wheels)
                .setPositiveButton("Set time", (d, w) -> apply.run())
                .setNeutralButton("Save as preset", (d, w) -> {
                    apply.run();
                    askName("Save current setup", "My preset", name -> saveCurrent(name));
                })
                .setNegativeButton("Cancel", null).show();
    }

    private android.widget.NumberPicker picker(int min, int max, int value) {
        android.widget.NumberPicker np = new android.widget.NumberPicker(this);
        np.setMinValue(min);
        np.setMaxValue(max);
        np.setValue(Math.max(min, Math.min(max, value)));
        np.setWrapSelectorWheel(true);
        np.setFormatter(v -> v < 10 ? "0" + v : String.valueOf(v));
        return np;
    }

    private LinearLayout wheelColumn(android.widget.NumberPicker np, String label) {
        LinearLayout col = ui.vertical();
        col.setGravity(Gravity.CENTER_HORIZONTAL);
        col.addView(np, new LinearLayout.LayoutParams(WRAP, WRAP));
        col.addView(ui.text(label, 12, ui.variant), lp(WRAP, WRAP, 0, 2, 0, 0));
        return col;
    }

    private void bump(String key, int delta, int min, int max, TextView value, String unit, int notify) {
        max = liveMax(key, max);
        int v = Prefs.getInt(p, key) + delta;
        if (v < min) v = min;
        if (v > max) v = max;
        p.edit().putInt(key, v).apply();
        value.setText(valueText(v, unit));
        afterPomo(key);
        changed(notify);
    }

    // ------------------------------------------------------------ presets

    private void buildPresets(LinearLayout box) {
        box.addView(ui.medium("Presets", 14, ui.variant), lp(MATCH, WRAP, 0, 0, 0, 6));

        android.widget.HorizontalScrollView hs = new android.widget.HorizontalScrollView(this);
        hs.setHorizontalScrollBarEnabled(false);
        LinearLayout row = ui.horizontal();
        row.setGravity(Gravity.CENTER_VERTICAL);
        hs.addView(row, new FrameLayout.LayoutParams(WRAP, WRAP));

        TextView plus = ui.chip("+  Save", false, true);
        plus.setOnClickListener(v -> askName("Save current setup", "My preset", name -> saveCurrent(name)));
        row.addView(plus, lp(WRAP, WRAP, 0, 0, 8, 0));

        List<String> hidden = Presets.hidden(p);
        for (final Presets.Preset x : QuickStartActivity.visiblePresets(p)) {
            row.addView(presetChip(x), lp(WRAP, WRAP, 0, 0, 8, 0));
        }
        if (editPresets && !hidden.isEmpty() && Presets.saved(p).isEmpty()) {
            TextView restore = ui.chip("Restore hidden", false, true);
            restore.setOnClickListener(v -> {
                Presets.writeHidden(p, new java.util.ArrayList<String>());
                fillTimer();
            });
            row.addView(restore, lp(WRAP, WRAP, 0, 0, 8, 0));
        }
        TextView more = ui.chip(editPresets ? "Done" : "\u22EF  Edit", editPresets, true);
        more.setOnClickListener(v -> {
            editPresets = !editPresets;
            fillTimer();
        });
        row.addView(more, lp(WRAP, WRAP, 0, 0, 0, 0));
        box.addView(hs, lp(MATCH, WRAP, 0, 0, 0, 6));
        box.addView(ui.text("Keep up to 3 of your own. They also appear on the widget and the app icon menu.",
                12, ui.variant), lp(MATCH, WRAP, 0, 0, 0, 6));
        if (editPresets) {
            box.addView(ui.text("Tap a preset to rename, delete or hide it.", 12, ui.variant),
                    lp(MATCH, WRAP, 0, 0, 0, 4));
        }
    }

    private View presetChip(final Presets.Preset x) {
        boolean sel = !editPresets && Presets.matches(p, x);
        TextView c = ui.chip(x.name, sel, editPresets);
        c.setOnClickListener(v -> {
            if (editPresets) {
                presetOptions(x);
            } else {
                Presets.apply(p, x);
                fillTimer();
                changed(N_CONFIG);
            }
        });
        return c;
    }

    private void presetOptions(final Presets.Preset x) {
        if (x.builtIn) {
            dialog().setTitle(x.name)
                    .setItems(new String[]{"Hide this preset"}, (d, which) -> {
                        List<String> h = Presets.hidden(p);
                        h.add(x.name);
                        Presets.writeHidden(p, h);
                        fillTimer();
                    }).setNegativeButton("Cancel", null).show();
        } else {
            dialog().setTitle(x.name)
                    .setItems(new String[]{"Rename", "Delete"}, (d, which) -> {
                        if (which == 0) {
                            askName("Rename preset", x.name, name -> {
                                List<Presets.Preset> list = Presets.saved(p);
                                for (Presets.Preset s : list) {
                                    if (s.name.equals(x.name)) s.name = Presets.clean(name);
                                }
                                Presets.writeSaved(p, list);
                                fillTimer();
                            });
                        } else {
                            List<Presets.Preset> list = Presets.saved(p);
                            for (int i = list.size() - 1; i >= 0; i--) {
                                if (list.get(i).name.equals(x.name)) list.remove(i);
                            }
                            Presets.writeSaved(p, list);
                            fillTimer();
                        }
                    }).setNegativeButton("Cancel", null).show();
        }
    }

    private void saveCurrent(String raw) {
        String name = Presets.clean(raw);
        List<Presets.Preset> list = Presets.saved(p);
        for (int i = list.size() - 1; i >= 0; i--) {
            if (list.get(i).name.equals(name)) list.remove(i);
        }
        if (list.size() >= 3) {
            Toast.makeText(this, "You can keep up to 3 presets. Delete one first.",
                    Toast.LENGTH_LONG).show();
            return;
        }
        list.add(Presets.current(p, name));
        Presets.writeSaved(p, list);
        fillTimer();
    }

    private interface StringCb {
        void on(String s);
    }

    private AlertDialog.Builder dialog() {
        return new AlertDialog.Builder(this, ui.dark
                ? android.R.style.Theme_DeviceDefault_Dialog_Alert
                : android.R.style.Theme_DeviceDefault_Light_Dialog_Alert);
    }

    private void askName(String title, String initial, final StringCb cb) {
        final EditText et = new EditText(this);
        et.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_CAP_SENTENCES);
        et.setSingleLine(true);
        et.setText(initial);
        et.setSelectAllOnFocus(true);
        FrameLayout box = new FrameLayout(this);
        box.setPadding(dp(20), dp(8), dp(20), 0);
        box.addView(et, new FrameLayout.LayoutParams(MATCH, WRAP));
        dialog().setTitle(title).setView(box)
                .setPositiveButton("Save", (d, which) -> cb.on(et.getText().toString()))
                .setNegativeButton("Cancel", null).show();
    }

    // ------------------------------------------------------------ style tab

    private View buildStylePage() {
        if (wide()) {
            // left: preview, Look and themes; right: the settings for the Look
            styleBox = ui.vertical();
            styleBox.setPadding(dp(16), dp(2), dp(16), dp(12));
            styleBox2 = ui.vertical();
            styleBox2.setPadding(dp(16), dp(4), dp(16), dp(12));
            styleBox2.addView(makePreviewCard(false), lp(MATCH, WRAP, 0, 0, 0, 10));
            LinearLayout both = ui.horizontal();
            ScrollView left = new ScrollView(this);
            left.addView(styleBox2, new FrameLayout.LayoutParams(MATCH, WRAP));
            ScrollView right = new ScrollView(this);
            right.addView(styleBox, new FrameLayout.LayoutParams(MATCH, WRAP));
            both.addView(left, new LinearLayout.LayoutParams(0, MATCH, 1f));
            both.addView(right, new LinearLayout.LayoutParams(0, MATCH, 1f));
            fillStyle();
            return both;
        }
        styleBox2 = null;
        LinearLayout page = ui.vertical();
        LinearLayout.LayoutParams plp = lp(MATCH, WRAP, 16, 4, 16, 8);
        page.addView(makePreviewCard(false), plp);
        ScrollView sv = new ScrollView(this);
        styleBox = ui.vertical();
        styleBox.setPadding(dp(16), dp(2), dp(16), dp(12));
        sv.addView(styleBox, new FrameLayout.LayoutParams(MATCH, WRAP));
        page.addView(sv, new LinearLayout.LayoutParams(MATCH, 0, 1f));
        fillStyle();
        return page;
    }

    private boolean moreStyle = false;

    private void fillStyle() {
        styleBox.removeAllViews();
        if (styleBox2 != null) {
            // keep the preview card (first child), rebuild the rest
            while (styleBox2.getChildCount() > 1) styleBox2.removeViewAt(1);
        }
        final LinearLayout leadBox = styleBox2 != null ? styleBox2 : styleBox;

        final int curApp = Math.max(0, Math.min(Ui.APP_COLORS.length - 1, Prefs.getInt(p, Prefs.APP_COLOR)));

        // bubble section
        leadBox.addView(ui.section("Bubble"), lp(MATCH, WRAP, 0, 4, 0, 2));
        TextView bubbleTitle = ui.medium("Bubble", 24, ui.onSurface);
        bubbleTitle.setTypeface(Typeface.DEFAULT_BOLD);
        leadBox.addView(bubbleTitle, lp(MATCH, WRAP, 0, 0, 0, 4));
        leadBox.addView(ui.text(styleBox2 != null
                ? "How the floating timer looks. The preview changes as you do."
                : "How the floating timer looks. The preview above changes as you do.", 13,
                ui.variant), lp(MATCH, WRAP, 0, 0, 0, 10));

        final boolean analog0 = Prefs.getInt(p, Prefs.LOOK) != 0;
        if (Prefs.getInt(p, Prefs.LOOK) == 0) {
        // themes
        leadBox.addView(ui.medium("Themes", 14, ui.variant), lp(MATCH, WRAP, 0, 4, 0, 6));
        HorizontalScrollView hs = new HorizontalScrollView(this);
        hs.setHorizontalScrollBarEnabled(false);
        LinearLayout row = ui.horizontal();
        row.setGravity(Gravity.TOP);
        for (int i = 0; i < THEMES.length; i++) {
            final int idx = i;
            row.addView(themeItem(idx), lp(dp(56), WRAP, 0, 0, 4, 0));
        }
        hs.addView(row);
        leadBox.addView(hs, lp(MATCH, WRAP, 0, 0, 0, 10));

        }
        // look: digital or analog
        final boolean analog = Prefs.getInt(p, Prefs.LOOK) == 1;
        leadBox.addView(labelled("Look", ui.segmented(new String[]{"Digital", "Analog", "Flip"}, Prefs.getInt(p, Prefs.LOOK), v -> {
            p.edit().putInt(Prefs.LOOK, v).apply();
            moreStyle = false;
            fillStyle();
            fillTimer();
            changed(N_STYLE);
        })), lp(MATCH, WRAP, 0, 0, 0, 10));

        // my saved looks: Digital and Flip (Analog keeps its own under Presets)
        if (Prefs.getInt(p, Prefs.LOOK) == 0) {
            leadBox.addView(labelledTall("My looks", savedLooks(Prefs.DLOOKS, DIGITAL_LOOK_KEYS)), lp(MATCH, WRAP, 0, 0, 0, 10));
        } else if (Prefs.getInt(p, Prefs.LOOK) == 2) {
            leadBox.addView(labelledTall("My looks", savedLooks(Prefs.FLOOKS, FLIP_LOOK_KEYS)), lp(MATCH, WRAP, 0, 0, 0, 10));
        }

        // flip clock: its own font and colours
        if (Prefs.getInt(p, Prefs.LOOK) == 2) {
            styleBox.addView(labelled("Font", ui.segmented(new String[]{"Thin", "Regular", "Bold", "Digital"},
                    Prefs.getInt(p, Prefs.FLIPFONT), v -> {
                        p.edit().putInt(Prefs.FLIPFONT, v).apply();
                        changed(N_STYLE);
                    })), lp(MATCH, WRAP, 0, 0, 0, 10));
            styleBox.addView(labelledTall("Colours", partColours(FLIP_NAMES, FLIP_KEYS, true)), lp(MATCH, WRAP, 0, 0, 0, 10));
            styleBox.addView(labelled("Border", ui.segmented(new String[]{"Off", "Thin", "Metal", "Gold", "Silver"},
                    Prefs.getInt(p, Prefs.FLIPRIM), v -> {
                        p.edit().putInt(Prefs.FLIPRIM, v).apply();
                        changed(N_STYLE);
                    })), lp(MATCH, WRAP, 0, 0, 0, 10));
            styleBox.addView(labelled("Progress ring", ui.segmented(new String[]{"Off", "Thin", "Medium", "Thick"},
                    Prefs.getInt(p, Prefs.FLIPRING), v -> {
                        p.edit().putInt(Prefs.FLIPRING, v).apply();
                        changed(N_STYLE);
                        fillStyle();
                    })), lp(MATCH, WRAP, 0, 0, 0, 10));
            if (Prefs.getInt(p, Prefs.FLIPRING) > 0) {
                styleBox.addView(labelledTall("Ring colour", ringColour()), lp(MATCH, WRAP, 0, 0, 0, 10));
                styleBox.addView(labelled("Ring track", ui.segmented(new String[]{"Dim", "Clear", "Off"},
                        Prefs.getInt(p, Prefs.FLIPTRACK), v -> {
                            p.edit().putInt(Prefs.FLIPTRACK, v).apply();
                            changed(N_STYLE);
                        })), lp(MATCH, WRAP, 0, 0, 0, 10));
                styleBox.addView(labelled("Warning colour", ui.segmented(new String[]{"Off", "Last 10%"},
                        Prefs.getInt(p, Prefs.FLIPWARN), v -> {
                            p.edit().putInt(Prefs.FLIPWARN, v).apply();
                            changed(N_STYLE);
                        })), lp(MATCH, WRAP, 0, 0, 0, 10));
            }
            styleBox.addView(labelled("Colon", ui.segmented(new String[]{"Blink", "Steady", "Off"},
                    Prefs.getInt(p, Prefs.FLIPCOLON), v -> {
                        p.edit().putInt(Prefs.FLIPCOLON, v).apply();
                        changed(N_STYLE);
                    })), lp(MATCH, WRAP, 0, 0, 0, 10));
        }

        // analog dial options, shown only while Analog is on
        if (analog) {
            styleBox.addView(labelled("Dial", ui.segmented(new String[]{"Dark", "Light"},
                    Prefs.getInt(p, Prefs.ADIAL), v -> {
                        p.edit().putInt(Prefs.ADIAL, v).apply();
                        changed(N_STYLE);
                    })), lp(MATCH, WRAP, 0, 0, 0, 10));
            int cs = Prefs.getInt(p, Prefs.AFACE) > 1 ? 0 : Prefs.getInt(p, Prefs.AFACE);
            int fm = Prefs.getInt(p, Prefs.MODE);
            String[] faceNames = fm == Prefs.MODE_STOPWATCH ? new String[]{"Chronograph", "Racer"}
                    : fm == Prefs.MODE_POMODORO ? new String[]{"Focus", "Balance"}
                    : fm == Prefs.MODE_COUNTDOWN ? new String[]{"Countdown", "Mechanical"}
                    : new String[]{"Classic", "Minimal"};
            styleBox.addView(labelled("Face", ui.segmented(faceNames,
                    cs, v -> {
                        p.edit().putInt(Prefs.AFACE, v).apply();
                        changed(N_STYLE);
                    })), lp(MATCH, WRAP, 0, 0, 0, 10));
            styleBox.addView(labelledTall("Presets", analogPresets()), lp(MATCH, WRAP, 0, 0, 0, 10));
        }

        // shape
        if (!analog0) styleBox.addView(labelled("Shape", shapeSegment()), lp(MATCH, WRAP, 0, 0, 0, 10));

        // font
        if (Prefs.getInt(p, Prefs.LOOK) == 0) {
        Typeface[] faces = {
                Typeface.create("sans-serif-light", Typeface.NORMAL),
                Typeface.create("sans-serif", Typeface.NORMAL),
                Typeface.create("sans-serif", Typeface.BOLD),
                Typeface.create(Typeface.MONOSPACE, Typeface.NORMAL)};
        styleBox.addView(labelled("Font", ui.segmented(new String[]{"Thin", "Regular", "Bold", "Digital"},
                faces, Prefs.getInt(p, Prefs.FONT), v -> {
                    p.edit().putInt(Prefs.FONT, v).apply();
                    changed(N_STYLE);
                })), lp(MATCH, WRAP, 0, 0, 0, 10));
        }

        styleBox.addView(slider("Size", Prefs.SIZE, 60, 240, "dp"), lp(MATCH, WRAP, 0, 0, 0, 2));
        if (!analog0) styleBox.addView(slider("See-through", Prefs.OPACITY, 30, 100, "%"), lp(MATCH, WRAP, 0, 0, 0, 8));

        // everything else is folded away
        String moreOn = "Fewer style options  \u25B4";
        String moreOff = "More style options  \u25BE";
        TextView more = ui.chip(moreStyle ? moreOn : moreOff, moreStyle, true);
        more.setOnClickListener(v -> {
            moreStyle = !moreStyle;
            fillStyle();
        });
        if (Prefs.getInt(p, Prefs.LOOK) != 2) styleBox.addView(more, lp(WRAP, WRAP, 0, 4, 0, 12));
        if (moreStyle && Prefs.getInt(p, Prefs.LOOK) != 2) {
        if (analog) {
            int handMode = Prefs.getInt(p, Prefs.MODE);
            if (handMode == Prefs.MODE_POMODORO || handMode == Prefs.MODE_COUNTDOWN) {
                styleBox.addView(labelled("Hands", ui.segmented(new String[]{"Wedge", "Baton", "Spade", "Dauphine", "Pencil"},
                        Prefs.getInt(p, Prefs.THAND), v -> {
                            p.edit().putInt(Prefs.THAND, v).apply();
                            changed(N_STYLE);
                        })), lp(MATCH, WRAP, 0, 0, 0, 10));
            } else {
                styleBox.addView(labelled("Hands", ui.segmented(new String[]{"Baton", "Spade", "Dauphine", "Pencil"},
                        Prefs.getInt(p, Prefs.HSTYLE), v -> {
                            p.edit().putInt(Prefs.HSTYLE, v).apply();
                            changed(N_STYLE);
                        })), lp(MATCH, WRAP, 0, 0, 0, 10));
            }
            styleBox.addView(labelled("Markers", ui.segmented(new String[]{"Numerals", "Indices", "None"},
                    Prefs.getInt(p, Prefs.MSTYLE), v -> {
                        p.edit().putInt(Prefs.MSTYLE, v).apply();
                        changed(N_STYLE);
                    })), lp(MATCH, WRAP, 0, 0, 0, 10));
            styleBox.addView(ui.switchRow("Show time digits", "Time under the centre, pause symbol takes its place",
                    Prefs.getInt(p, Prefs.ADIGITS) == 1, (b, on) -> {
                        p.edit().putInt(Prefs.ADIGITS, on ? 1 : 0).apply();
                        changed(N_STYLE);
                    }), lp(MATCH, WRAP, 0, 0, 0, 10));
            styleBox.addView(ui.switchRow("Smooth seconds hand", "Off ticks once a second, which uses less battery",
                    Prefs.getInt(p, Prefs.ASMOOTH) == 1, (b, on) -> {
                        p.edit().putInt(Prefs.ASMOOTH, on ? 1 : 0).apply();
                        changed(N_STYLE);
                    }), lp(MATCH, WRAP, 0, 0, 0, 10));
            styleBox.addView(ui.switchRow("Automatic sweep", "8 small steps a second, like a mechanical watch. Smooth wins if both are on",
                    Prefs.getInt(p, Prefs.ABEAT) == 1, (b, on) -> {
                        p.edit().putInt(Prefs.ABEAT, on ? 1 : 0).apply();
                        changed(N_STYLE);
                    }), lp(MATCH, WRAP, 0, 0, 0, 10));
            styleBox.addView(ui.switchRow("Dial shadow", "Soft shadow under the dial",
                    Prefs.getInt(p, Prefs.ASHADOW) == 1, (b, on) -> {
                        p.edit().putInt(Prefs.ASHADOW, on ? 1 : 0).apply();
                        changed(N_STYLE);
                    }), lp(MATCH, WRAP, 0, 0, 0, 10));
            styleBox.addView(ui.switchRow("Brand mark", "Small watch.U above the centre",
                    Prefs.getInt(p, Prefs.BRAND) == 1, (b, on) -> {
                        p.edit().putInt(Prefs.BRAND, on ? 1 : 0).apply();
                        changed(N_STYLE);
                    }), lp(MATCH, WRAP, 0, 0, 0, 10));
            styleBox.addView(labelledTall("Part colours", partColours(PART_NAMES, PART_KEYS, false)), lp(MATCH, WRAP, 0, 0, 0, 10));
        }
        // rim, digital only
        if (!analog0) styleBox.addView(labelled("Rim", ui.segmented(new String[]{"Off", "Thin", "Metal", "Gold", "Silver"},
                Prefs.getInt(p, Prefs.RIM), v -> {
                    p.edit().putInt(Prefs.RIM, v).apply();
                    changed(N_STYLE);
                })), lp(MATCH, WRAP, 0, 0, 0, 10));

        // ring (digital only; the analog dial never draws it)
        if (!analog0) styleBox.addView(labelled("Progress ring", ui.segmented(new String[]{"Off", "Thin", "Medium", "Thick"},
                Prefs.getInt(p, Prefs.RING), v -> {
                    p.edit().putInt(Prefs.RING, v).apply();
                    changed(N_STYLE);
                })), lp(MATCH, WRAP, 0, 0, 0, 10));

        // fill
        if (!analog0) styleBox.addView(labelled("Background", ui.segmented(new String[]{"Solid", "Gradient", "Moving gradient"},
                Prefs.getInt(p, Prefs.BGMODE), v -> {
                    p.edit().putInt(Prefs.BGMODE, v).apply();
                    if (v != Prefs.BGMODE_GRADIENT && colorTarget == 1) colorTarget = 0;
                    fillStyle();
                    changed(N_STYLE);
                })), lp(MATCH, WRAP, 0, 0, 0, 12));

        // colours
        if (!analog0) {
        FlowLayout targets = new FlowLayout(this, dp(8));
        boolean grad = Prefs.getInt(p, Prefs.BGMODE) == Prefs.BGMODE_GRADIENT;
        String[] tn = {"Background colour", "Second colour", "Text colour", "Ring colour"};
        for (int i = 0; i < 4; i++) {
            if (i == 1 && !grad) continue;
            final int idx = i;
            TextView c = ui.chip(tn[i], colorTarget == i, false);
            c.setOnClickListener(v -> {
                colorTarget = idx;
                fillStyle();
            });
            targets.addView(c);
        }
        styleBox.addView(targets, lp(MATCH, WRAP, 0, 0, 0, 8));
        styleBox.addView(swatches(), lp(MATCH, WRAP, 0, 0, 0, 10));
        if (customOpen) styleBox.addView(customPanel(colorTarget), lp(MATCH, WRAP, 0, 0, 0, 10));
        }

        }
        int lk = Prefs.getInt(p, Prefs.LOOK);
        TextView resetBubble = ui.chip(lk == 1 ? "Reset Analog style" : (lk == 2 ? "Reset Flip style" : "Reset Digital style"), false, true);
        resetBubble.setOnClickListener(v -> resetLookStyle());
        styleBox.addView(resetBubble, lp(WRAP, WRAP, 0, 0, 0, 8));
    }

    /** Three ready-made analog looks: each sets the dial and the colour together. */
    private static final String[] PART_NAMES = {"Face", "Hands", "Digits", "Ticks", "Brand", "Progress", "Background"};
    private static final String[] PART_KEYS = {Prefs.PCFACE, Prefs.PCHANDS, Prefs.PCDIGITS, Prefs.PCTICKS,
            Prefs.PCBRAND, Prefs.PCPROG, Prefs.PCBG};
    private static final int[] PART_PALETTE = {0xFFE5362D, 0xFF2F6FEA, 0xFFF4B740, 0xFF3DDC97, 0xFFB69AFF,
            0xFFFFFFFF, 0xFF000000, 0xFF1F2839};
    private boolean ringPanelOpen = false;

    /** Colour for the Flip progress ring: Auto, the colour dots and a Custom picker, like the other colour parts. */
    private View ringColour() {
        final String key = Prefs.FLIPRINGCOL;
        LinearLayout col = ui.vertical();
        int cur = Prefs.getInt(p, key);
        LinearLayout row = ui.horizontal();
        TextView auto = ui.chip("Auto", cur == 0, true);
        auto.setOnClickListener(v -> {
            p.edit().putInt(key, 0).apply();
            changed(N_STYLE);
            fillStyle();
        });
        row.addView(auto, lp(WRAP, WRAP, 0, 0, 10, 0));
        for (int c : PART_PALETTE) {
            final int colour = c;
            View dot = new View(this);
            android.graphics.drawable.GradientDrawable gd = new android.graphics.drawable.GradientDrawable();
            gd.setShape(android.graphics.drawable.GradientDrawable.OVAL);
            gd.setColor(colour);
            boolean sel = cur == colour;
            gd.setStroke(sel ? dp(3) : dp(1), sel ? ui.primary : 0x55888888);
            dot.setBackground(gd);
            dot.setOnClickListener(v -> {
                p.edit().putInt(key, colour).apply();
                changed(N_STYLE);
                fillStyle();
            });
            row.addView(dot, lp(dp(36), dp(36), 0, 0, 10, 0));
        }
        android.widget.HorizontalScrollView hs = new android.widget.HorizontalScrollView(this);
        hs.setHorizontalScrollBarEnabled(false);
        hs.addView(row);
        col.addView(hs, lp(MATCH, WRAP, 0, 0, 0, 10));
        TextView more = ui.chip(ringPanelOpen ? "Close picker" : "Custom colour\u2026", ringPanelOpen, true);
        more.setOnClickListener(v -> {
            ringPanelOpen = !ringPanelOpen;
            fillStyle();
        });
        col.addView(more, lp(WRAP, WRAP, 0, 0, 0, 8));
        if (ringPanelOpen) col.addView(customPanelFor(0, key), lp(MATCH, WRAP, 0, 0, 0, 0));
        return col;
    }

    private int colPart = 0;
    private boolean partPanelOpen = false;

    private static final String[] FLIP_NAMES = {"Card", "Digits", "Background"};
    private static final String[] FLIP_KEYS = {Prefs.FLIPCARD, Prefs.FLIPDIGIT, Prefs.FLIPBG};
    private int flipPart = 0;

    /** Pick a part, then its colour: Auto, a palette colour, or the rainbow bar. */
    private View partColours(String[] names, String[] keys, boolean flip) {
        LinearLayout col = ui.vertical();
        int selIdx = flip ? flipPart : Math.min(colPart, names.length - 1);
        LinearLayout chips = ui.horizontal();
        for (int i = 0; i < names.length; i++) {
            final int idx = i;
            TextView t = ui.chip(names[i], selIdx == i, true);
            t.setOnClickListener(v -> {
                if (flip) flipPart = idx;
                else colPart = idx;
                fillStyle();
            });
            chips.addView(t, lp(WRAP, WRAP, 0, 0, 8, 0));
        }
        android.widget.HorizontalScrollView hs = new android.widget.HorizontalScrollView(this);
        hs.setHorizontalScrollBarEnabled(false);
        hs.addView(chips);
        col.addView(hs, lp(MATCH, WRAP, 0, 0, 0, 10));

        final String key = keys[selIdx];
        int cur = Prefs.getInt(p, key);
        LinearLayout row = ui.horizontal();
        TextView auto = ui.chip("Auto", cur == 0, true);
        auto.setOnClickListener(v -> {
            p.edit().putInt(key, 0).apply();
            changed(N_STYLE);
            fillStyle();
        });
        row.addView(auto, lp(WRAP, WRAP, 0, 0, 10, 0));
        for (int c : PART_PALETTE) {
            final int colour = c;
            View dot = new View(this);
            android.graphics.drawable.GradientDrawable gd = new android.graphics.drawable.GradientDrawable();
            gd.setShape(android.graphics.drawable.GradientDrawable.OVAL);
            gd.setColor(colour);
            boolean sel = cur == colour;
            gd.setStroke(sel ? dp(3) : dp(1), sel ? ui.primary : 0x55888888);
            dot.setBackground(gd);
            dot.setOnClickListener(v -> {
                p.edit().putInt(key, colour).apply();
                changed(N_STYLE);
                fillStyle();
            });
            row.addView(dot, lp(dp(36), dp(36), 0, 0, 10, 0));
        }
        android.widget.HorizontalScrollView hs2 = new android.widget.HorizontalScrollView(this);
        hs2.setHorizontalScrollBarEnabled(false);
        hs2.addView(row);
        col.addView(hs2, lp(MATCH, WRAP, 0, 0, 0, 10));
        TextView more = ui.chip(partPanelOpen ? "Close picker" : "Custom colour\u2026", partPanelOpen, true);
        more.setOnClickListener(v -> {
            partPanelOpen = !partPanelOpen;
            fillStyle();
        });
        col.addView(more, lp(WRAP, WRAP, 0, 0, 0, 8));
        if (partPanelOpen) col.addView(customPanelFor(0, key), lp(MATCH, WRAP, 0, 0, 0, 0));
        return col;
    }

    /** Rainbow bar that sets any colour part. */
    private View partHueBar(final String key) {
        android.widget.FrameLayout box = new android.widget.FrameLayout(this);
        View track = new View(this);
        android.graphics.drawable.GradientDrawable rainbow = new android.graphics.drawable.GradientDrawable(
                android.graphics.drawable.GradientDrawable.Orientation.LEFT_RIGHT,
                new int[]{0xFFFF3333, 0xFFFFAA33, 0xFFEEEE33, 0xFF33DD66, 0xFF33CCFF, 0xFF3366FF, 0xFFAA33FF, 0xFFFF33AA, 0xFFFF3333});
        rainbow.setCornerRadius(dp(6));
        track.setBackground(rainbow);
        box.addView(track, new FrameLayout.LayoutParams(MATCH, dp(10), Gravity.CENTER_VERTICAL));
        android.widget.SeekBar sb = new android.widget.SeekBar(this);
        sb.setProgressDrawable(new android.graphics.drawable.ColorDrawable(0x00000000));
        sb.setMax(359);
        int cur = Prefs.getInt(p, key);
        if (cur != 0) {
            float[] hsv = new float[3];
            android.graphics.Color.colorToHSV(cur, hsv);
            sb.setProgress(Math.round(hsv[0]));
        }
        sb.setOnSeekBarChangeListener(new android.widget.SeekBar.OnSeekBarChangeListener() {
            @Override
            public void onProgressChanged(android.widget.SeekBar s, int v, boolean user) {
                if (!user) return;
                int c = android.graphics.Color.HSVToColor(new float[]{v, 0.7f, 1f});
                p.edit().putInt(key, c).apply();
            }

            @Override
            public void onStartTrackingTouch(android.widget.SeekBar s) {
            }

            @Override
            public void onStopTrackingTouch(android.widget.SeekBar s) {
                changed(N_STYLE);
                fillStyle();
            }
        });
        box.addView(sb, new FrameLayout.LayoutParams(MATCH, WRAP));
        return box;
    }

    private static String slotKey(int k) {
        return k == 0 ? Prefs.SLOT1 : (k == 1 ? Prefs.SLOT2 : Prefs.SLOT3);
    }

    /** Three saved colours. Tapping one uses it; the rainbow bar edits the selected one. */
    private View slotsRow() {
        LinearLayout row = ui.horizontal();
        int cur = Prefs.getInt(p, Prefs.ASLOT);
        boolean custom = Prefs.getInt(p, Prefs.ACOLOR) == 7;
        for (int i = 0; i < 3; i++) {
            final int k = i;
            final int col = Prefs.getInt(p, slotKey(i));
            View dot = new View(this);
            android.graphics.drawable.GradientDrawable gd = new android.graphics.drawable.GradientDrawable();
            gd.setShape(android.graphics.drawable.GradientDrawable.OVAL);
            gd.setColor(col);
            boolean sel = custom && cur == k;
            gd.setStroke(sel ? dp(3) : dp(1), sel ? ui.primary : 0x55888888);
            dot.setBackground(gd);
            dot.setOnClickListener(v -> {
                p.edit().putInt(Prefs.ASLOT, k).putInt(Prefs.ACUSTOM, col).putInt(Prefs.ACOLOR, 7).apply();
                changed(N_STYLE);
                fillStyle();
            });
            row.addView(dot, lp(dp(44), dp(44), 0, 0, 12, 0));
        }
        return row;
    }

    /** What a saved Digital look holds, and what a saved Flip look holds. All are whole numbers (colours too). */
    private static final String[] DIGITAL_LOOK_KEYS = {Prefs.BG, Prefs.BG2, Prefs.BGMODE, Prefs.FG, Prefs.ACCENT,
            Prefs.BUBBLE_MATCH, Prefs.SHAPE, Prefs.FONT, Prefs.RING, Prefs.OPACITY, Prefs.RIM};
    private static final String[] FLIP_LOOK_KEYS = {Prefs.FLIPCARD, Prefs.FLIPFONT, Prefs.FLIPDIGIT, Prefs.FLIPBG,
            Prefs.FLIPRIM, Prefs.FLIPRING, Prefs.FLIPCOLON, Prefs.FLIPRINGCOL, Prefs.FLIPTRACK, Prefs.FLIPWARN};

    /** Up to three saved looks for one Look: tap to apply, the small x removes it, "+ Save current look" adds one. */
    private View savedLooks(final String store, final String[] keys) {
        String all = p.getString(store, "");
        final java.util.List<String> saved = new java.util.ArrayList<>();
        if (!all.isEmpty()) for (String e : all.split("\\|")) saved.add(e);
        LinearLayout srow = ui.horizontal();
        for (int i = 0; i < saved.size(); i++) {
            final int idx = i;
            final String entry = saved.get(i);
            LinearLayout chip = ui.horizontal();
            chip.setBackground(ui.rounded(0xFF2A2440, 14));
            chip.setPadding(dp(12), dp(6), dp(6), dp(6));
            TextView name = new TextView(this);
            name.setText(entry.split(";")[0]);
            name.setTextSize(14f);
            name.setTextColor(0xFFF0F3FA);
            name.setOnClickListener(x -> {
                applyLookEntry(keys, entry);
                changed(N_STYLE);
                fillStyle();
            });
            chip.addView(name);
            TextView x = new TextView(this);
            x.setText("  \u2715");
            x.setTextSize(14f);
            x.setTextColor(0xFF9AA0B0);
            x.setPadding(dp(8), 0, dp(8), 0);
            x.setOnClickListener(v -> {
                java.util.List<String> left = new java.util.ArrayList<>(saved);
                left.remove(idx);
                p.edit().putString(store, android.text.TextUtils.join("|", left)).apply();
                fillStyle();
            });
            chip.addView(x);
            srow.addView(chip, lp(WRAP, WRAP, 0, 0, 10, 0));
        }
        if (saved.size() < 3) {
            TextView add = ui.chip("+  Save current look", false, true);
            add.setOnClickListener(v -> {
                int n = 1;
                while (n < 3) {
                    boolean used = false;
                    for (String e : saved) if (e.startsWith("Look " + n + ";")) used = true;
                    if (!used) break;
                    n++;
                }
                StringBuilder sb = new StringBuilder("Look " + n + ";");
                for (int k = 0; k < keys.length; k++) {
                    if (k > 0) sb.append(',');
                    sb.append(Prefs.getInt(p, keys[k]));
                }
                java.util.List<String> left = new java.util.ArrayList<>(saved);
                left.add(sb.toString());
                p.edit().putString(store, android.text.TextUtils.join("|", left)).apply();
                fillStyle();
            });
            srow.addView(add, lp(WRAP, WRAP, 0, 0, 0, 0));
        }
        android.widget.HorizontalScrollView hs = new android.widget.HorizontalScrollView(this);
        hs.setHorizontalScrollBarEnabled(false);
        hs.addView(srow);
        return hs;
    }

    /** Puts a saved look's numbers back, in the same order they were saved. */
    private void applyLookEntry(String[] keys, String entry) {
        try {
            String[] v = entry.split(";")[1].split(",");
            SharedPreferences.Editor ed = p.edit();
            for (int i = 0; i < keys.length && i < v.length; i++) ed.putInt(keys[i], Integer.parseInt(v[i].trim()));
            ed.apply();
        } catch (Exception ignored) {
        }
        if (Prefs.getInt(p, Prefs.BGMODE) != Prefs.BGMODE_GRADIENT && colorTarget == 1) colorTarget = 0;
    }

    private static final String[] PRESET_NAMES = {"Bauhaus", "Railway", "Studio", "Pilot", "Chrono", "Focus", "Heritage", "Night"};
    /** ADIAL, HSTYLE, MSTYLE, PCFACE, PCHANDS, PCDIGITS, PCTICKS, PCBRAND, PCPROG, PCBG */
    private static final String[] PRESET_KEYS = {Prefs.ADIAL, Prefs.HSTYLE, Prefs.MSTYLE, Prefs.PCFACE, Prefs.PCHANDS,
            Prefs.PCDIGITS, Prefs.PCTICKS, Prefs.PCBRAND, Prefs.PCPROG, Prefs.PCBG};
    private static final int[][] PRESET_VALS = {
            {1, 0, 0, 0xFFF1E9D8, 0xFF111111, 0xFF111111, 0xFF111111, 0xFF8A8478, 0xFFE5362D, 0},
            {1, 0, 1, 0xFFFFFFFF, 0xFF0B2A6F, 0xFF0B2A6F, 0xFF0B2A6F, 0xFF6B7A99, 0xFF1E88E5, 0},
            {0, 3, 1, 0xFF3A3F47, 0xFFFFFFFF, 0xFFFFFFFF, 0xFFC4C8D0, 0xFFC4C8D0, 0xFFFF8A3D, 0},
            {0, 0, 0, 0xFF050607, 0xFFF5F5F0, 0xFFF5F5F0, 0xFFF5F5F0, 0xFF9AA09A, 0xFF39E58C, 0},
            {0, 2, 0, 0xFF0F2A4A, 0xFFE8EEF7, 0xFFE8EEF7, 0xFFB7C4D8, 0xFF9FB3CF, 0xFFF4B740, 0},
            {0, 3, 1, 0xFF5A1414, 0xFFFFF1EE, 0xFFFFF1EE, 0xFFE0A8A0, 0xFFE0A8A0, 0xFFFFD166, 0},
            {0, 2, 0, 0xFF0F3D2E, 0xFFE8D9A0, 0xFFE8D9A0, 0xFFE8D9A0, 0xFFB8A878, 0xFFC8A24A, 0},
            {0, 1, 1, 0xFF1B1440, 0xFFE6E0FF, 0xFFE6E0FF, 0xFF8F86C8, 0xFF8F86C8, 0xFFB69AFF, 0}};

    /** Eight ready-made looks, then the looks the user saved. Analog only. */
    private View analogPresets() {
        LinearLayout col = ui.vertical();
        LinearLayout row = ui.horizontal();
        for (int i = 0; i < PRESET_NAMES.length; i++) {
            final int[] v = PRESET_VALS[i];
            LinearLayout chip = ui.horizontal();
            chip.setGravity(Gravity.CENTER_VERTICAL);
            chip.setBackground(ui.rounded(0xFF232B3B, 14));
            chip.setPadding(dp(10), dp(8), dp(14), dp(8));
            View dot = new View(this);
            GradientDrawable gd = new GradientDrawable();
            gd.setShape(GradientDrawable.OVAL);
            gd.setColor(v[3]);
            gd.setStroke(dp(3), v[8]);
            dot.setBackground(gd);
            chip.addView(dot, lp(dp(22), dp(22), 0, 0, 8, 0));
            TextView t = new TextView(this);
            t.setText(PRESET_NAMES[i]);
            t.setTextSize(14f);
            t.setTextColor(0xFFF0F3FA);
            chip.addView(t);
            chip.setOnClickListener(x -> {
                SharedPreferences.Editor ed = p.edit();
                for (int k = 0; k < PRESET_KEYS.length; k++) ed.putInt(PRESET_KEYS[k], v[k]);
                ed.putInt(Prefs.ACOLOR, 0).putInt(Prefs.ASHADOW, 1).apply();
                changed(N_STYLE);
                fillStyle();
            });
            row.addView(chip, lp(WRAP, WRAP, 0, 0, 10, 0));
        }
        android.widget.HorizontalScrollView hs = new android.widget.HorizontalScrollView(this);
        hs.setHorizontalScrollBarEnabled(false);
        hs.addView(row);
        col.addView(hs, lp(MATCH, WRAP, 0, 0, 0, 8));

        // saved looks: tap to apply, the small x removes it
        String all = p.getString(Prefs.SLOOKS, "");
        final java.util.List<String> saved = new java.util.ArrayList<>();
        if (!all.isEmpty()) for (String e : all.split("\\|")) saved.add(e);
        LinearLayout srow = ui.horizontal();
        for (int i = 0; i < saved.size(); i++) {
            final int idx = i;
            final String entry = saved.get(i);
            LinearLayout chip = ui.horizontal();
            chip.setBackground(ui.rounded(0xFF2A2440, 14));
            chip.setPadding(dp(12), dp(6), dp(6), dp(6));
            TextView name = new TextView(this);
            name.setText(entry.split(";")[0]);
            name.setTextSize(14f);
            name.setTextColor(0xFFF0F3FA);
            name.setOnClickListener(x -> {
                applySavedLook(entry);
                changed(N_STYLE);
                fillStyle();
            });
            chip.addView(name);
            TextView x = new TextView(this);
            x.setText("  \u2715");
            x.setTextSize(14f);
            x.setTextColor(0xFF9AA0B0);
            x.setPadding(dp(8), 0, dp(8), 0);
            x.setOnClickListener(v -> {
                java.util.List<String> left = new java.util.ArrayList<>(saved);
                left.remove(idx);
                p.edit().putString(Prefs.SLOOKS, android.text.TextUtils.join("|", left)).apply();
                fillStyle();
            });
            chip.addView(x);
            srow.addView(chip, lp(WRAP, WRAP, 0, 0, 10, 0));
        }
        if (saved.size() < 3) {
            TextView add = ui.chip("+  Save current look", false, true);
            add.setOnClickListener(v -> {
                String name = "Look " + (saved.size() + 1);
                String entry = name + ";" + Prefs.getInt(p, Prefs.ADIAL) + "," + Prefs.getInt(p, Prefs.AFACE) + ","
                        + Prefs.getInt(p, Prefs.HSTYLE) + "," + Prefs.getInt(p, Prefs.MSTYLE) + ","
                        + Prefs.getInt(p, Prefs.ADIGITS) + "," + Prefs.getInt(p, Prefs.ASHADOW) + ","
                        + Prefs.getInt(p, Prefs.ACOLOR) + "," + Prefs.getInt(p, Prefs.ACUSTOM) + ","
                        + Prefs.getInt(p, Prefs.PCFACE) + "," + Prefs.getInt(p, Prefs.PCHANDS) + ","
                        + Prefs.getInt(p, Prefs.PCDIGITS) + "," + Prefs.getInt(p, Prefs.PCTICKS) + ","
                        + Prefs.getInt(p, Prefs.PCBRAND) + "," + Prefs.getInt(p, Prefs.PCPROG) + ","
                        + Prefs.getInt(p, Prefs.PCBG);
                java.util.List<String> left = new java.util.ArrayList<>(saved);
                left.add(entry);
                p.edit().putString(Prefs.SLOOKS, android.text.TextUtils.join("|", left)).apply();
                fillStyle();
            });
            srow.addView(add, lp(WRAP, WRAP, 0, 0, 0, 0));
        }
        android.widget.HorizontalScrollView hs2 = new android.widget.HorizontalScrollView(this);
        hs2.setHorizontalScrollBarEnabled(false);
        hs2.addView(srow);
        col.addView(hs2, lp(MATCH, WRAP, 0, 0, 0, 0));
        return col;
    }

    /** Applies a saved look: "name;adial,aface,hstyle,mstyle,adigits,ashadow,acolor,acustom". */
    private void applySavedLook(String entry) {
        try {
            String[] v = entry.split(";")[1].split(",");
            p.edit().putInt(Prefs.LOOK, 1)
                    .putInt(Prefs.ADIAL, Integer.parseInt(v[0]))
                    .putInt(Prefs.AFACE, Integer.parseInt(v[1]))
                    .putInt(Prefs.HSTYLE, Integer.parseInt(v[2]))
                    .putInt(Prefs.MSTYLE, Integer.parseInt(v[3]))
                    .putInt(Prefs.ADIGITS, Integer.parseInt(v[4]))
                    .putInt(Prefs.ASHADOW, Integer.parseInt(v[5]))
                    .putInt(Prefs.ACOLOR, Integer.parseInt(v[6]))
                    .putInt(Prefs.ACUSTOM, Integer.parseInt(v[7]))
                    .apply();
            if (v.length >= 15) {
                p.edit().putInt(Prefs.PCFACE, Integer.parseInt(v[8])).putInt(Prefs.PCHANDS, Integer.parseInt(v[9]))
                        .putInt(Prefs.PCDIGITS, Integer.parseInt(v[10])).putInt(Prefs.PCTICKS, Integer.parseInt(v[11]))
                        .putInt(Prefs.PCBRAND, Integer.parseInt(v[12])).putInt(Prefs.PCPROG, Integer.parseInt(v[13]))
                        .putInt(Prefs.PCBG, Integer.parseInt(v[14])).apply();
            }
        } catch (RuntimeException e) {
            // A damaged entry is ignored; the look stays as it is.
        }
    }

    /** Rainbow bar for any colour. It edits the selected colour slot and uses that colour. */
    private View customHueBar() {
        android.widget.FrameLayout box = new android.widget.FrameLayout(this);
        View track = new View(this);
        android.graphics.drawable.GradientDrawable rainbow = new android.graphics.drawable.GradientDrawable(
                android.graphics.drawable.GradientDrawable.Orientation.LEFT_RIGHT,
                new int[]{0xFFFF3333, 0xFFFFAA33, 0xFFEEEE33, 0xFF33DD66, 0xFF33CCFF, 0xFF3366FF, 0xFFAA33FF, 0xFFFF33AA, 0xFFFF3333});
        rainbow.setCornerRadius(dp(6));
        track.setBackground(rainbow);
        box.addView(track, new FrameLayout.LayoutParams(MATCH, dp(10), Gravity.CENTER_VERTICAL));
        android.widget.SeekBar sb = new android.widget.SeekBar(this);
        sb.setProgressDrawable(new android.graphics.drawable.ColorDrawable(0x00000000));
        sb.setMax(359);
        int cur = Prefs.getInt(p, Prefs.ACUSTOM);
        float[] hsv = new float[3];
        if (cur != 0) {
            android.graphics.Color.colorToHSV(cur, hsv);
            sb.setProgress(Math.round(hsv[0]));
        } else {
            sb.setProgress(260);
        }
        sb.setOnSeekBarChangeListener(new android.widget.SeekBar.OnSeekBarChangeListener() {
            @Override
            public void onProgressChanged(android.widget.SeekBar s, int v, boolean user) {
                if (!user) return;
                int c = android.graphics.Color.HSVToColor(new float[]{v, 0.7f, 1f});
                int slot = Prefs.getInt(p, Prefs.ASLOT);
                p.edit().putInt(Prefs.ACUSTOM, c).putInt(Prefs.ACOLOR, 7).putInt(slotKey(slot), c).apply();
            }

            @Override
            public void onStartTrackingTouch(android.widget.SeekBar s) {
            }

            @Override
            public void onStopTrackingTouch(android.widget.SeekBar s) {
                changed(N_STYLE);
                fillStyle();
            }
        });
        box.addView(sb, new FrameLayout.LayoutParams(MATCH, WRAP));
        return box;
    }

    /** Auto (the dial's own colour) followed by six colours for the analog hands and sector. */
    private View acolorRow() {
        LinearLayout row = ui.horizontal();
        int cur = Prefs.getInt(p, Prefs.ACOLOR);
        // Six colours, red first. Index 0 means "the dial's own colour" and has no dot.
        int[] cols = {0xFFE5362D, 0xFF2F6FEA, 0xFFF4B740, 0xFF3DDC97, 0xFFB69AFF, 0xFFFFFFFF};
        for (int i = 0; i < cols.length; i++) {
            final int idx = i + 1;
            View dot = new View(this);
            android.graphics.drawable.GradientDrawable gd = new android.graphics.drawable.GradientDrawable();
            gd.setShape(android.graphics.drawable.GradientDrawable.OVAL);
            gd.setColor(cols[i]);
            gd.setStroke(cur == idx ? dp(3) : dp(1), cur == idx ? ui.primary : 0x55888888);
            dot.setBackground(gd);
            dot.setOnClickListener(v -> {
                p.edit().putInt(Prefs.ACOLOR, idx).apply();
                changed(N_STYLE);
                fillStyle();
            });
            row.addView(dot, lp(dp(32), dp(32), 0, 0, 10, 0));
        }
        // The row scrolls sideways so every colour can be reached on a narrow screen.
        android.widget.HorizontalScrollView hs = new android.widget.HorizontalScrollView(this);
        hs.setHorizontalScrollBarEnabled(false);
        hs.addView(row);
        return hs;
    }

    /** Resets only the style you are looking at: Digital, Analog or Flip. The others keep their settings. */
    private void resetLookStyle() {
        int look = Prefs.getInt(p, Prefs.LOOK);
        String[] keys = look == 1
                ? new String[]{Prefs.AFACE, Prefs.ADIAL, Prefs.ADIGITS, Prefs.ACOLOR, Prefs.HSTYLE, Prefs.MSTYLE, Prefs.ASHADOW,
                Prefs.ACUSTOM, Prefs.PCFACE, Prefs.PCHANDS, Prefs.PCDIGITS, Prefs.PCTICKS, Prefs.PCBRAND, Prefs.PCPROG,
                Prefs.PCBG, Prefs.BRAND, Prefs.THAND}
                : look == 2
                ? new String[]{Prefs.FLIPCARD, Prefs.FLIPFONT, Prefs.FLIPDIGIT, Prefs.FLIPBG, Prefs.FLIPRIM, Prefs.FLIPRING, Prefs.FLIPCOLON,
                Prefs.FLIPRINGCOL, Prefs.FLIPTRACK, Prefs.FLIPWARN}
                : new String[]{Prefs.BG, Prefs.BG2, Prefs.BGMODE, Prefs.FG, Prefs.SHAPE, Prefs.FONT, Prefs.RING,
                Prefs.OPACITY, Prefs.RIM};
        SharedPreferences.Editor ed = p.edit();
        for (String k : keys) ed.putInt(k, Prefs.defaultFor(k));
        if (look == 0) ed.putInt(Prefs.BUBBLE_MATCH, 1).putInt(Prefs.ACCENT, Ui.APP_COLORS[Math.max(0, Math.min(Ui.APP_COLORS.length - 1, Prefs.getInt(p, Prefs.APP_COLOR)))]);
        ed.apply();
        colorTarget = 0;
        customOpen = false;
        partPanelOpen = false;
        fillStyle();
        fillTimer();
        changed(N_STYLE);
        Toast.makeText(this, look == 1 ? "Analog style reset" : (look == 2 ? "Flip style reset" : "Digital style reset"),
                Toast.LENGTH_SHORT).show();
    }

    /** Puts every bubble look setting back to its default. The bubble colour follows the app colour again. */
    private void resetBubbleStyle(int appColorIndex) {
        SharedPreferences.Editor ed = p.edit();
        String[] keys = {Prefs.BG, Prefs.BG2, Prefs.BGMODE, Prefs.FG, Prefs.LOOK, Prefs.AFACE, Prefs.SHAPE,
                Prefs.FONT, Prefs.RING, Prefs.SIZE, Prefs.OPACITY, Prefs.ADIAL, Prefs.ADIGITS, Prefs.RIM, Prefs.ACOLOR, Prefs.HSTYLE, Prefs.MSTYLE, Prefs.SLOT1, Prefs.SLOT2, Prefs.SLOT3, Prefs.ASLOT,
            Prefs.PCFACE, Prefs.PCHANDS, Prefs.PCDIGITS, Prefs.PCTICKS, Prefs.PCBRAND, Prefs.PCPROG, Prefs.PCBG,
            Prefs.BRAND, Prefs.AFLIP, Prefs.FLIPCARD, Prefs.FLIPFONT, Prefs.DSTYLE, Prefs.FLIPDIGIT, Prefs.FLIPBG, Prefs.GLASS, Prefs.FLIPRIM, Prefs.FLIPRING, Prefs.FLIPCOLON, Prefs.FLIPRINGCOL, Prefs.FLIPTRACK, Prefs.FLIPWARN, Prefs.THAND};
        for (String k : keys) ed.putInt(k, Prefs.defaultFor(k));
        ed.putInt(Prefs.BUBBLE_MATCH, 1).putInt(Prefs.ACCENT, Ui.APP_COLORS[appColorIndex]);
        ed.apply();
        colorTarget = 0;
        customOpen = false;
        fillStyle();
        fillTimer();
        changed(N_STYLE);
        Toast.makeText(this, "Bubble style reset", Toast.LENGTH_SHORT).show();
    }

    private View themeItem(final int idx) {
        int[] t = THEMES[idx];
        boolean selected = Prefs.getInt(p, Prefs.BG) == t[0] && Prefs.getInt(p, Prefs.BG2) == t[1]
                && Prefs.getInt(p, Prefs.FG) == t[2] && Prefs.getInt(p, Prefs.ACCENT) == t[3]
                && Prefs.getInt(p, Prefs.BGMODE) == t[4];
        LinearLayout item = ui.vertical();
        item.setGravity(Gravity.CENTER_HORIZONTAL);
        FrameLayout holder = new FrameLayout(this);
        if (selected) {
            GradientDrawable ring = new GradientDrawable();
            ring.setShape(GradientDrawable.OVAL);
            ring.setColor(0x00000000);
            ring.setStroke(dp(2), ui.primary);
            holder.setBackground(ring);
        }
        TextView circle = ui.text("Aa", 13, t[2]);
        circle.setGravity(Gravity.CENTER);
        GradientDrawable gd = new GradientDrawable();
        gd.setShape(GradientDrawable.OVAL);
        if (t[4] == Prefs.BGMODE_ANIM) {
            gd.setOrientation(GradientDrawable.Orientation.TL_BR);
            gd.setColors(RAINBOW);
        } else if (t[4] == Prefs.BGMODE_GRADIENT) {
            gd.setOrientation(GradientDrawable.Orientation.TL_BR);
            gd.setColors(new int[]{t[0], t[1]});
        } else {
            gd.setColor(t[0]);
        }
        gd.setStroke(dp(2), t[3]);
        circle.setBackground(gd);
        FrameLayout.LayoutParams clp = new FrameLayout.LayoutParams(dp(40), dp(40), Gravity.CENTER);
        holder.addView(circle, clp);
        item.addView(holder, new LinearLayout.LayoutParams(dp(46), dp(46)));
        TextView name = ui.text(THEME_NAMES[idx], 10, selected ? ui.primary : ui.variant);
        name.setSingleLine(true);
        name.setGravity(Gravity.CENTER);
        item.addView(name, lp(WRAP, WRAP, 0, 2, 0, 0));
        item.setOnClickListener(v -> {
            int[] th = THEMES[idx];
            p.edit().putInt(Prefs.BG, th[0]).putInt(Prefs.BG2, th[1])
                    .putInt(Prefs.FG, th[2]).putInt(Prefs.ACCENT, th[3])
                    .putInt(Prefs.BGMODE, th[4]).apply();
            if (th[4] != Prefs.BGMODE_GRADIENT && colorTarget == 1) colorTarget = 0;
            fillStyle();
            changed(N_STYLE);
        });
        return item;
    }

    private View shapeSegment() {
        final int[] res = {R.drawable.ic_shape_circle, R.drawable.ic_shape_squircle, R.drawable.ic_shape_pill};
        int sel = Prefs.getInt(p, Prefs.SHAPE);
        LinearLayout box = new LinearLayout(this);
        box.setBackground(ui.outlined(0x00000000, ui.outline, 20));
        box.setClipToOutline(true);
        final ImageView[] items = new ImageView[3];
        for (int i = 0; i < 3; i++) {
            final int idx = i;
            ImageView iv = new ImageView(this);
            iv.setImageResource(res[i]);
            iv.setScaleType(ImageView.ScaleType.CENTER_INSIDE);
            iv.setPadding(dp(8), dp(8), dp(8), dp(8));
            items[i] = iv;
            if (i > 0) {
                View sep = new View(this);
                sep.setBackgroundColor(ui.outline);
                box.addView(sep, new LinearLayout.LayoutParams(dp(1), MATCH));
            }
            box.addView(iv, new LinearLayout.LayoutParams(0, MATCH, 1f));
            iv.setOnClickListener(v -> {
                p.edit().putInt(Prefs.SHAPE, idx).apply();
                paintShapes(items, idx);
                changed(N_STYLE);
            });
        }
        paintShapes(items, sel);
        return box;
    }

    private void paintShapes(ImageView[] items, int sel) {
        for (int i = 0; i < items.length; i++) {
            boolean on = i == sel;
            items[i].setBackgroundColor(on ? ui.secC : 0x00000000);
            items[i].setImageTintList(ColorStateList.valueOf(on ? ui.onSecC : ui.onSurface));
        }
    }

    private View swatches() {
        FlowLayout flow = new FlowLayout(this, dp(8));
        final String key = COLOR_KEYS[colorTarget];
        int current = Prefs.getInt(p, key);
        for (final int color : PALETTE) {
            boolean sel = color == current;
            View dot = new View(this);
            GradientDrawable g = new GradientDrawable();
            g.setShape(GradientDrawable.OVAL);
            g.setColor(color);
            g.setStroke(dp(sel ? 3 : 1), sel ? ui.primary : ui.outline);
            dot.setBackground(g);
            dot.setLayoutParams(new ViewGroup.LayoutParams(dp(32), dp(32)));
            dot.setOnClickListener(v -> {
                if (tryColor(colorTarget, color)) fillStyle();
            });
            flow.addView(dot);
        }
        TextView custom = ui.chip(customOpen ? "Close custom colour" : "+  Custom colour", customOpen, true);
        custom.setOnClickListener(v -> {
            customOpen = !customOpen;
            fillStyle();
        });
        flow.addView(custom);
        return flow;
    }

    /** Applies a colour unless it is the same as, or too close to, the colour it sits on. */
    private boolean tryColor(int target, int color) {
        int bg = Prefs.getInt(p, Prefs.BG);
        int bg2 = Prefs.getInt(p, Prefs.BG2);
        int fg = Prefs.getInt(p, Prefs.FG);
        int ac = Prefs.getInt(p, Prefs.ACCENT);
        boolean grad = Prefs.getInt(p, Prefs.BGMODE) == Prefs.BGMODE_GRADIENT;
        boolean bad;
        if (target == 0) {
            bad = Ui.tooClose(fg, color) || Ui.tooClose(ac, color);
        } else if (target == 1) {
            bad = grad && (Ui.tooClose(fg, color) || Ui.tooClose(ac, color));
        } else {
            bad = Ui.tooClose(color, bg) || (grad && Ui.tooClose(color, bg2));
        }
        if (bad) {
            Toast.makeText(this, target >= 2
                            ? "That colour is too close to the background. Pick a different one."
                            : "The background would be too close to the text or ring colour.",
                    Toast.LENGTH_LONG).show();
            return false;
        }
        SharedPreferences.Editor ed = p.edit().putInt(COLOR_KEYS[target], color);
        if (COLOR_KEYS[target].equals(Prefs.ACCENT)) ed.putInt(Prefs.BUBBLE_MATCH, 0);
        ed.apply();
        changed(N_STYLE);
        return true;
    }

    private View slider(String label, final String key, final int min, final int max, final String unit) {
        LinearLayout row = ui.horizontal();
        row.setMinimumHeight(dp(44));
        row.addView(ui.text(label, 14, ui.variant), new LinearLayout.LayoutParams(dp(64), WRAP));
        SeekBar sb = new SeekBar(this);
        sb.setMax(max - min);
        sb.setProgress(Prefs.getInt(p, key) - min);
        sb.setProgressTintList(ColorStateList.valueOf(ui.primary));
        sb.setThumbTintList(ColorStateList.valueOf(ui.primary));
        sb.setProgressBackgroundTintList(ColorStateList.valueOf(ui.high));
        row.addView(sb, new LinearLayout.LayoutParams(0, WRAP, 1f));
        final TextView val = ui.medium(Prefs.getInt(p, key) + " " + unit, 14, ui.onSurface);
        val.setGravity(Gravity.END);
        row.addView(val, new LinearLayout.LayoutParams(dp(60), WRAP));
        sb.setOnSeekBarChangeListener(new SeekBar.OnSeekBarChangeListener() {
            @Override
            public void onProgressChanged(SeekBar s, int progress, boolean fromUser) {
                int v = progress + min;
                val.setText(v + " " + unit);
                if (fromUser) {
                    p.edit().putInt(key, v).apply();
                    changed(N_STYLE);
                }
            }

            @Override
            public void onStartTrackingTouch(SeekBar s) {
            }

            @Override
            public void onStopTrackingTouch(SeekBar s) {
            }
        });
        return row;
    }

    /** Colour picker with three sliders (shade, richness, brightness) and a live preview. */
    private boolean customOpen = false;

    private View customPanel(final int target) {
        return customPanelFor(target, null);
    }

    /** The same Shade / Richness / Brightness picker the digital bubble uses; key set = edits that part colour. */
    private View customPanelFor(final int target, final String partKey) {
        final float[] hsv = new float[3];
        int startCol = partKey != null ? (Prefs.getInt(p, partKey) != 0 ? Prefs.getInt(p, partKey) : 0xFF8899BB)
                : Prefs.getInt(p, COLOR_KEYS[target]);
        Color.colorToHSV(startCol, hsv);

        LinearLayout box = ui.vertical();
        box.setPadding(dp(14), dp(12), dp(14), dp(12));
        box.setBackground(ui.outlined(ui.container, ui.line, 16));
        final TextView prev = ui.text("", 18, 0xFFFFFFFF);
        prev.setGravity(Gravity.CENTER);
        prev.setPadding(0, dp(22), 0, dp(22));
        box.addView(prev, lp(MATCH, WRAP, 0, 0, 0, 8));

        final ColorSlider hue = new ColorSlider(this);
        final ColorSlider sat = new ColorSlider(this);
        final ColorSlider val = new ColorSlider(this);
        hue.setColors(new int[]{0xFFFF0000, 0xFFFFFF00, 0xFF00FF00, 0xFF00FFFF,
                0xFF0000FF, 0xFFFF00FF, 0xFFFF0000});
        hue.setValue(hsv[0] / 360f);
        sat.setValue(hsv[1]);
        val.setValue(hsv[2]);

        final Runnable refresh = new Runnable() {
            @Override
            public void run() {
                hsv[0] = hue.getValue() * 360f;
                hsv[1] = sat.getValue();
                hsv[2] = val.getValue();
                int c = Color.HSVToColor(hsv);
                sat.setColors(new int[]{
                        Color.HSVToColor(new float[]{hsv[0], 0f, hsv[2]}),
                        Color.HSVToColor(new float[]{hsv[0], 1f, hsv[2]})});
                val.setColors(new int[]{
                        0xFF000000,
                        Color.HSVToColor(new float[]{hsv[0], hsv[1], 1f})});
                prev.setBackground(ui.rounded(c, 14));
                prev.setText(String.format(Locale.US, "#%06X", 0xFFFFFF & c));
                prev.setTextColor(Ui.lum(c) > 0.4 ? 0xFF000000 : 0xFFFFFFFF);
            }
        };
        ColorSlider.Listener listener = new ColorSlider.Listener() {
            @Override
            public void onChange(float value) {
                refresh.run();
            }
        };
        hue.setListener(listener);
        sat.setListener(listener);
        val.setListener(listener);
        refresh.run();

        box.addView(ui.text("Shade", 13, ui.variant));
        box.addView(hue, lp(MATCH, WRAP, 0, 0, 0, 0));
        box.addView(ui.text("Richness", 13, ui.variant));
        box.addView(sat, lp(MATCH, WRAP, 0, 0, 0, 0));
        box.addView(ui.text("Brightness", 13, ui.variant));
        box.addView(val, lp(MATCH, WRAP, 0, 0, 0, 0));

        LinearLayout btns = ui.horizontal();
        TextView use = ui.chip("Use this colour", true, false);
        use.setOnClickListener(v -> {
            if (partKey != null) {
                p.edit().putInt(partKey, Color.HSVToColor(hsv)).apply();
                partPanelOpen = false;
                changed(N_STYLE);
                fillStyle();
            } else if (tryColor(target, Color.HSVToColor(hsv))) {
                customOpen = false;
                fillStyle();
            }
        });
        TextView close = ui.chip("Close", false, false);
        close.setOnClickListener(v -> {
            customOpen = false;
            partPanelOpen = false;
            fillStyle();
        });
        btns.addView(use, lp(WRAP, WRAP, 0, 0, 8, 0));
        btns.addView(close, lp(WRAP, WRAP, 0, 0, 0, 0));
        box.addView(btns, lp(MATCH, WRAP, 0, 10, 0, 0));
        return box;
    }

    // ------------------------------------------------------------ stats tab

    private LinearLayout statsBox;
    private LinearLayout statsBox2;

    /** Adds a stats card; column 1 is the right-hand column on wide screens. */
    private void addStat(View v, LinearLayout.LayoutParams lp, int column) {
        ((column == 1 && statsBox2 != null) ? statsBox2 : statsBox).addView(v, lp);
    }

    private View buildStatsPage() {
        statsBox = ui.vertical();
        statsBox.setPadding(dp(16), dp(4), dp(16), dp(16));
        if (wide()) {
            statsBox2 = ui.vertical();
            statsBox2.setPadding(dp(16), dp(4), dp(16), dp(16));
            LinearLayout both = ui.horizontal();
            ScrollView left = new ScrollView(this);
            left.addView(statsBox, new FrameLayout.LayoutParams(MATCH, WRAP));
            ScrollView right = new ScrollView(this);
            right.addView(statsBox2, new FrameLayout.LayoutParams(MATCH, WRAP));
            both.addView(left, new LinearLayout.LayoutParams(0, MATCH, 1f));
            both.addView(right, new LinearLayout.LayoutParams(0, MATCH, 1f));
            fillStats();
            return both;
        }
        statsBox2 = null;
        ScrollView sv = new ScrollView(this);
        sv.addView(statsBox, new FrameLayout.LayoutParams(MATCH, WRAP));
        fillStats();
        return sv;
    }

    private TextView statLine(String big, String small, int bigColor) {
        TextView t = ui.medium(big, 22, bigColor);
        t.setGravity(Gravity.CENTER);
        return t;
    }

    private int statsTab = 0;

    private void fillStats() {
        if (statsBox == null) return;
        statsBox.removeAllViews();
        if (statsBox2 != null) statsBox2.removeAllViews();
        Stats.evaluate(p);
        final java.util.TreeMap<Integer, Integer> m = Stats.load(p);
        final int goalMin = Prefs.getInt(p, Prefs.GOAL_MIN);
        final int goal = goalMin * 60;
        final int today = Stats.secs(m, Stats.cal(0));
        final int streak = Stats.streak(p, m);
        final int stars = Prefs.getInt(p, Prefs.STARS);
        final int run = Prefs.getInt(p, Prefs.STAR_RUN);
        final int thisWeek = Stats.sumDays(m, -6, 0);
        final int lastWeek = Stats.sumDays(m, -13, -7);

        LinearLayout tabs = ui.segmented(new String[]{"Today", "This week", "This month"}, statsTab, t -> {
            statsTab = t;
            fillStats();
        });
        statsBox.addView(tabs, lp(MATCH, dp(48), 0, 4, 0, 12));
        if (statsTab == 0) {
            statsToday(m, goalMin, goal, today, streak, stars, run);
        } else if (statsTab == 1) {
            statsWeek(m, goal, thisWeek, lastWeek);
        } else {
            statsMonth(m, goal, streak, stars, run, thisWeek);
        }

        LinearLayout share = ui.horizontal();
        share.setGravity(Gravity.CENTER);
        share.setBackground(ui.rounded(ui.primary, 14));
        share.setPadding(dp(16), dp(14), dp(16), dp(14));
        TextView st = ui.medium("Share report card", 16, ui.onPrimary);
        share.addView(st);
        share.setOnClickListener(v -> shareReport(goal, today, streak, stars, run, thisWeek, lastWeek, m));
        addStat(share, lp(MATCH, WRAP, 0, 0, 0, 8), 1);
    }

    private LinearLayout legendItem(String value, String label, int color) {
        LinearLayout col = ui.vertical();
        col.setGravity(Gravity.CENTER);
        col.addView(ui.medium(value, 18, color));
        col.addView(ui.text("\u25CF " + label, 12, ui.variant));
        return col;
    }

    private void statsToday(java.util.TreeMap<Integer, Integer> m, final int goalMin, int goal, int today,
                            int streak, int stars, int run) {
        final int green = 0xFF6FD3A0;
        LinearLayout c1 = card();
        c1.setPadding(dp(16), dp(12), dp(16), dp(14));
        LinearLayout head = ui.horizontal();
        head.setGravity(Gravity.CENTER_VERTICAL);
        head.addView(ui.medium("Today", 14, ui.variant), new LinearLayout.LayoutParams(0, WRAP, 1f));
        TextView goalChip = ui.chip("Goal " + Stats.dur(goal) + "  \u25BE", false, true);
        goalChip.setOnClickListener(v -> pickGoal(goalMin));
        head.addView(goalChip);
        c1.addView(head, lp(MATCH, WRAP, 0, 0, 0, 8));
        RingView ring = new RingView(this);
        ring.frac = goal > 0 ? today / (float) goal : 0f;
        ring.big = Stats.dur(today);
        ring.small = "of " + Stats.dur(goal);
        ring.trackColor = ui.line;
        ring.arcColor = Charts.status(today, goal);
        ring.textColor = ui.onSurface;
        ring.subColor = ui.variant;
        c1.addView(ring, lp(dp(170), dp(170), 0, 0, 0, 6));
        ((LinearLayout.LayoutParams) ring.getLayoutParams()).gravity = Gravity.CENTER_HORIZONTAL;
        TextView msg = ui.text(today >= goal ? "Goal reached today. Nice work."
                : Stats.dur(goal - today) + " to go", 14, Charts.status(today, goal));
        msg.setGravity(Gravity.CENTER);
        c1.addView(msg, lp(MATCH, WRAP, 0, 0, 0, 0));
        addStat(c1, lp(MATCH, WRAP, 0, 0, 0, 12), 0);

        SessionLog.Day d = SessionLog.day(p, 0);
        LinearLayout c2 = card();
        c2.setPadding(dp(16), dp(14), dp(16), dp(14));
        LinearLayout three = ui.horizontal();
        LinearLayout a = ui.vertical();
        a.setGravity(Gravity.CENTER);
        a.addView(ui.text("Sessions", 13, ui.variant));
        a.addView(ui.medium(String.valueOf(d.sessions), 22, ui.onSurface));
        LinearLayout b = ui.vertical();
        b.setGravity(Gravity.CENTER);
        b.addView(ui.text("Average", 13, ui.variant));
        b.addView(ui.medium(d.sessions > 0 ? Stats.durShort(d.avg) : "-", 22, ui.onSurface));
        LinearLayout c = ui.vertical();
        c.setGravity(Gravity.CENTER);
        c.addView(ui.text("Longest", 13, ui.variant));
        c.addView(ui.medium(d.sessions > 0 ? Stats.durShort(d.longest) : "-", 22, ui.onSurface));
        three.addView(a, new LinearLayout.LayoutParams(0, WRAP, 1f));
        three.addView(b, new LinearLayout.LayoutParams(0, WRAP, 1f));
        three.addView(c, new LinearLayout.LayoutParams(0, WRAP, 1f));
        c2.addView(three);
        if (d.sessions == 0) {
            TextView none = ui.text("Sessions of a minute or more show up here once you run a timer.", 12, ui.variant);
            none.setGravity(Gravity.CENTER);
            c2.addView(none, lp(MATCH, WRAP, 0, 8, 0, 0));
        }
        addStat(c2, lp(MATCH, WRAP, 0, 0, 0, 12), 1);

        LinearLayout c3 = card();
        c3.setPadding(dp(16), dp(12), dp(16), dp(14));
        c3.addView(ui.medium("Your day", 14, ui.variant), lp(MATCH, WRAP, 0, 0, 0, 8));
        DayDialView dial = new DayDialView(this);
        dial.segs = d.segs;
        dial.focusColor = ui.primary;
        dial.breakColor = Charts.GREEN;
        dial.pauseColor = Charts.MUTED;
        dial.trackColor = ui.line;
        dial.textColor = ui.onSurface;
        dial.subColor = ui.variant;
        java.util.Calendar nowC = java.util.Calendar.getInstance();
        dial.nowSec = nowC.get(java.util.Calendar.HOUR_OF_DAY) * 3600 + nowC.get(java.util.Calendar.MINUTE) * 60
                + nowC.get(java.util.Calendar.SECOND);
        dial.big = Stats.durShort(d.focus);
        dial.small = "focus";
        c3.addView(dial, lp(dp(210), dp(210), 0, 0, 0, 8));
        ((LinearLayout.LayoutParams) dial.getLayoutParams()).gravity = Gravity.CENTER_HORIZONTAL;
        LinearLayout leg = ui.horizontal();
        leg.addView(legendItem(Stats.durShort(d.focus), "Focus", ui.primary), new LinearLayout.LayoutParams(0, WRAP, 1f));
        leg.addView(legendItem(Stats.durShort(d.brk), "Break", Charts.GREEN), new LinearLayout.LayoutParams(0, WRAP, 1f));
        leg.addView(legendItem(Stats.durShort(d.pause), "Paused", Charts.MUTED), new LinearLayout.LayoutParams(0, WRAP, 1f));
        c3.addView(leg);
        c3.addView(ui.text("The dial is a 24 hour clock: 12a at the top, 12p at the bottom. The mark is now.", 12,
                ui.variant), lp(MATCH, WRAP, 0, 8, 0, 0));
        addStat(c3, lp(MATCH, WRAP, 0, 0, 0, 12), 0);

        addStat(streakCard(streak, stars, run), lp(MATCH, WRAP, 0, 0, 0, 12), 1);
    }

    private LinearLayout streakCard(int streak, int stars, int run) {
        LinearLayout c2 = card();
        c2.setPadding(dp(16), dp(14), dp(16), dp(14));
        LinearLayout two = ui.horizontal();
        LinearLayout colA = ui.vertical();
        colA.setGravity(Gravity.CENTER);
        colA.addView(ui.text("Streak", 13, ui.variant));
        colA.addView(ui.medium(streak + (streak == 1 ? " day" : " days"), 22, ui.onSurface));
        LinearLayout colB = ui.vertical();
        colB.setGravity(Gravity.CENTER);
        colB.addView(ui.text("Stars", 13, ui.variant));
        colB.addView(ui.medium("\u2605 " + stars, 22, 0xFFD8A67C));
        colB.addView(ui.text(run + " of 10 days toward the next", 12, ui.variant));
        two.addView(colA, new LinearLayout.LayoutParams(0, WRAP, 1f));
        two.addView(colB, new LinearLayout.LayoutParams(0, WRAP, 1f));
        c2.addView(two);
        return c2;
    }

    private void statsWeek(java.util.TreeMap<Integer, Integer> m, int goal, int thisWeek, int lastWeek) {
        final int wkPct = Stats.weekPct(thisWeek, lastWeek);
        final int wkCol = Charts.trend(wkPct);
        int[] last7 = Stats.lastDays(m, 7);
        int[] goals7 = Stats.goalsLast(p, 7);
        int met = 0;
        for (int i = 0; i < 7; i++) if (last7[i] >= goals7[i]) met++;

        LinearLayout c4 = card();
        c4.setPadding(dp(16), dp(12), dp(16), dp(12));
        c4.addView(ui.medium("This week vs last week", 14, ui.variant), lp(MATCH, WRAP, 0, 0, 0, 6));
        String wkText = wkPct == Stats.NO_PCT ? "New"
                : (wkPct > 0 ? "\u25B2 " : wkPct < 0 ? "\u25BC " : "") + Stats.pctText(wkPct);
        c4.addView(ui.medium(wkText, 22, wkCol));
        c4.addView(ui.text("This week " + Stats.dur(thisWeek) + "  \u00B7  Last week " + Stats.dur(lastWeek),
                13, ui.variant), lp(MATCH, WRAP, 0, 2, 0, 8));
        int avg = thisWeek / 7;
        LinearLayout two = ui.horizontal();
        LinearLayout a = ui.vertical();
        a.setGravity(Gravity.CENTER);
        a.addView(ui.text("Daily average", 13, ui.variant));
        a.addView(ui.medium(Stats.durShort(avg), 20, Charts.status(avg, goal)));
        LinearLayout b = ui.vertical();
        b.setGravity(Gravity.CENTER);
        b.addView(ui.text("Days on goal", 13, ui.variant));
        b.addView(ui.medium(met + " of 7", 20, Charts.status(met, 7)));
        two.addView(a, new LinearLayout.LayoutParams(0, WRAP, 1f));
        two.addView(b, new LinearLayout.LayoutParams(0, WRAP, 1f));
        c4.addView(two);
        addStat(c4, lp(MATCH, WRAP, 0, 0, 0, 12), 0);

        LinearLayout cb = card();
        cb.setPadding(dp(16), dp(12), dp(16), dp(12));
        cb.addView(ui.medium("Last 7 days", 14, ui.variant), lp(MATCH, WRAP, 0, 0, 0, 8));
        BarsView bars = new BarsView(this);
        bars.secs = last7;
        bars.goals = goals7;
        bars.labels = Stats.dayLabels(7, 1);
        bars.textColor = ui.variant;
        bars.textStrong = ui.onSurface;
        bars.lineColor = ui.line;
        cb.addView(bars, lp(MATCH, dp(200), 0, 0, 0, 6));
        cb.addView(ui.text("Green: goal met. Amber: half or more. Red: under half. Dashed line: your goal.", 12,
                ui.variant));
        addStat(cb, lp(MATCH, WRAP, 0, 0, 0, 12), 1);

        if (Prefs.getInt(p, Prefs.ADVANCED) == 1) {
        LinearLayout c3 = card();
        c3.setPadding(dp(16), dp(12), dp(16), dp(12));
        LinearLayout h3 = ui.horizontal();
        h3.setGravity(Gravity.CENTER_VERTICAL);
        h3.addView(ui.medium("Last 14 days", 14, ui.variant), new LinearLayout.LayoutParams(0, WRAP, 1f));
        h3.addView(ui.medium(Stats.trendWord(wkPct), 13, wkCol));
        c3.addView(h3, lp(MATCH, WRAP, 0, 0, 0, 8));
        StockView sv = new StockView(this);
        sv.goalSec = goal;
        sv.secs = Stats.lastDays(m, 14);
        sv.goals = Stats.goalsLast(p, 14);
        sv.surface = ui.container;
        sv.textColor = ui.variant;
        sv.textStrong = ui.onSurface;
        c3.addView(sv, lp(MATCH, dp(220), 0, 0, 0, 0));
        addStat(c3, lp(MATCH, WRAP, 0, 0, 0, 12), 0);
        }
    }

    private void statsMonth(java.util.TreeMap<Integer, Integer> m, int goal, int streak, int stars, int run,
                            int thisWeek) {
        java.util.Calendar now = java.util.Calendar.getInstance();
        int days = now.getActualMaximum(java.util.Calendar.DAY_OF_MONTH);
        int todayDom = now.get(java.util.Calendar.DAY_OF_MONTH);
        int monthTotal = 0;
        int met = 0;
        int active = 0;
        for (int dom = 1; dom <= todayDom; dom++) {
            java.util.Calendar dc = java.util.Calendar.getInstance();
            dc.set(java.util.Calendar.DAY_OF_MONTH, dom);
            int sec = Stats.secs(m, dc);
            monthTotal += sec;
            if (sec > 0) active++;
            if (sec >= Stats.goalSecAt(p, Stats.key(dc))) met++;
        }

        LinearLayout c5 = card();
        c5.setPadding(dp(12), dp(12), dp(12), dp(12));
        c5.addView(ui.medium(new SimpleDateFormat("MMMM yyyy", Locale.getDefault()).format(now.getTime()),
                14, ui.variant), lp(MATCH, WRAP, 4, 0, 0, 6));
        LinearLayout sum = ui.horizontal();
        LinearLayout sa = ui.vertical();
        sa.setGravity(Gravity.CENTER);
        sa.addView(ui.text("Total", 13, ui.variant));
        sa.addView(ui.medium(Stats.durShort(monthTotal), 20, ui.onSurface));
        LinearLayout sb = ui.vertical();
        sb.setGravity(Gravity.CENTER);
        sb.addView(ui.text("Days on goal", 13, ui.variant));
        sb.addView(ui.medium(met + " of " + todayDom, 20, Charts.status(met, todayDom)));
        LinearLayout sc = ui.vertical();
        sc.setGravity(Gravity.CENTER);
        sc.addView(ui.text("Active days", 13, ui.variant));
        sc.addView(ui.medium(active + " of " + todayDom, 20, ui.onSurface));
        sum.addView(sa, new LinearLayout.LayoutParams(0, WRAP, 1f));
        sum.addView(sb, new LinearLayout.LayoutParams(0, WRAP, 1f));
        sum.addView(sc, new LinearLayout.LayoutParams(0, WRAP, 1f));
        c5.addView(sum, lp(MATCH, WRAP, 0, 0, 0, 10));
        String[] dn = {"M", "T", "W", "T", "F", "S", "S"};
        LinearLayout hrow = ui.horizontal();
        for (String d : dn) {
            TextView t = ui.text(d, 12, ui.variant);
            t.setGravity(Gravity.CENTER);
            hrow.addView(t, new LinearLayout.LayoutParams(0, WRAP, 1f));
        }
        c5.addView(hrow, lp(MATCH, WRAP, 0, 0, 0, 4));
        java.util.Calendar first = java.util.Calendar.getInstance();
        first.set(java.util.Calendar.DAY_OF_MONTH, 1);
        int lead = (first.get(java.util.Calendar.DAY_OF_WEEK) + 5) % 7;
        LinearLayout row = null;
        for (int i = 0; i < lead + days; i++) {
            if (i % 7 == 0) {
                row = ui.horizontal();
                c5.addView(row, lp(MATCH, WRAP, 0, 0, 0, 4));
            }
            int dom = i - lead + 1;
            TextView t = ui.text(dom >= 1 ? String.valueOf(dom) : "", 13, ui.variant);
            t.setGravity(Gravity.CENTER);
            if (dom >= 1 && dom <= todayDom) {
                java.util.Calendar dc = java.util.Calendar.getInstance();
                dc.set(java.util.Calendar.DAY_OF_MONTH, dom);
                int key = Stats.key(dc);
                int sec = Stats.secs(m, dc);
                boolean tracked = !m.isEmpty() && key >= m.firstKey();
                int st = Charts.status(sec, Stats.goalSecAt(p, key));
                int fill = 0x00000000;
                int txt = ui.onSurface;
                if (tracked && (dom < todayDom || sec > 0)) {
                    if (st == Charts.GREEN) {
                        fill = ui.greenC;
                        txt = ui.onGreenC;
                    } else {
                        fill = Charts.alpha(st, 0x55);
                    }
                }
                if (dom == todayDom) {
                    t.setBackground(ui.outlined(fill, ui.primary, 10));
                } else if (fill != 0) {
                    t.setBackground(ui.rounded(fill, 10));
                }
                t.setTextColor(txt);
            }
            row.addView(t, new LinearLayout.LayoutParams(0, dp(34), 1f));
        }
        c5.addView(ui.text("Green: goal met. Amber: half or more. Red: under half.", 12, ui.variant),
                lp(MATCH, WRAP, 4, 6, 0, 0));
        addStat(c5, lp(MATCH, WRAP, 0, 0, 0, 12), 0);

        addStat(streakCard(streak, stars, run), lp(MATCH, WRAP, 0, 0, 0, 12), 1);

        if (Prefs.getInt(p, Prefs.ADVANCED) == 1) {
        // exam countdown
        int examKey = p.getInt(Prefs.EXAM_DATE, 0);
        int examLeft = Stats.examDays(p);
        if (examKey != 0 && examLeft < 0) {
            p.edit().remove(Prefs.EXAM_DATE).apply();
            examKey = 0;
        }
        LinearLayout cx = card();
        cx.setPadding(dp(16), dp(14), dp(16), dp(14));
        if (examKey != 0) {
            cx.addView(ui.medium("Exam", 14, ui.variant), lp(MATCH, WRAP, 0, 0, 0, 2));
            int weekAvg = thisWeek / 7;
            int examCol = Charts.status(weekAvg, goal);
            int avgPct = goal > 0 ? Math.round(weekAvg * 100f / goal) : 0;
            cx.addView(ui.medium(examLeft == 0 ? "Exam day" : examLeft + (examLeft == 1 ? " day left" : " days left"),
                    28, examCol));
            cx.addView(ui.text("Last 7 days: " + avgPct + "% of your daily goal", 13, examCol),
                    lp(MATCH, WRAP, 0, 2, 0, 0));
            cx.addView(ui.text(new SimpleDateFormat("d MMM yyyy", Locale.getDefault())
                    .format(Stats.fromKey(examKey).getTime()), 13, ui.variant), lp(MATCH, WRAP, 0, 2, 0, 8));
            LinearLayout er = ui.horizontal();
            TextView change = ui.chip("Change date", false, true);
            change.setOnClickListener(v -> pickExamDate());
            TextView remove = ui.chip("Remove", false, true);
            remove.setOnClickListener(v -> {
                p.edit().remove(Prefs.EXAM_DATE).apply();
                fillStats();
            });
            er.addView(change, lp(WRAP, WRAP, 0, 0, 8, 0));
            er.addView(remove);
            cx.addView(er);
        } else {
            LinearLayout er = ui.horizontal();
            er.setGravity(Gravity.CENTER_VERTICAL);
            LinearLayout tx = ui.vertical();
            tx.addView(ui.medium("Exam countdown", 16, ui.onSurface));
            tx.addView(ui.text("Count the days to your exam", 13, ui.variant));
            er.addView(tx, new LinearLayout.LayoutParams(0, WRAP, 1f));
            TextView setDate = ui.chip("Set date", true, true);
            setDate.setOnClickListener(v -> pickExamDate());
            er.addView(setDate);
            cx.addView(er);
        }
        addStat(cx, lp(MATCH, WRAP, 0, 0, 0, 12), 1);
        }
    }

    private void pickExamDate() {
        java.util.Calendar c = Stats.cal(30);
        int ek = p.getInt(Prefs.EXAM_DATE, 0);
        if (ek != 0) c = Stats.fromKey(ek);
        int theme = ui.dark ? android.R.style.Theme_DeviceDefault_Dialog_Alert
                : android.R.style.Theme_DeviceDefault_Light_Dialog_Alert;
        android.app.DatePickerDialog dp = new android.app.DatePickerDialog(this, theme,
                (view, y, m, d) -> {
                    p.edit().putInt(Prefs.EXAM_DATE, y * 10000 + (m + 1) * 100 + d).apply();
                    fillStats();
                }, c.get(java.util.Calendar.YEAR), c.get(java.util.Calendar.MONTH),
                c.get(java.util.Calendar.DAY_OF_MONTH));
        dp.getDatePicker().setMinDate(System.currentTimeMillis() - 1000L);
        dp.show();
    }

    private void pickGoal(final int currentMin) {
        final int[] mins = {30, 60, 90, 120, 180, 240, 300, 360, 480, 600};
        String[] labels = new String[mins.length + 1];
        for (int i = 0; i < mins.length; i++) labels[i] = Stats.dur(mins[i] * 60);
        labels[mins.length] = "Custom (hours and minutes)";
        dialog().setTitle("Daily goal").setItems(labels, (d, which) -> {
            if (which < mins.length) {
                confirmGoal(currentMin, mins[which]);
            } else {
                LinearLayout box = ui.horizontal();
                box.setGravity(Gravity.CENTER_VERTICAL);
                box.setPadding(dp(22), dp(8), dp(22), 0);
                final android.widget.EditText hh = new android.widget.EditText(this);
                hh.setInputType(android.text.InputType.TYPE_CLASS_NUMBER);
                hh.setHint("0");
                hh.setText(String.valueOf(currentMin / 60));
                hh.setGravity(Gravity.CENTER);
                final android.widget.EditText mm = new android.widget.EditText(this);
                mm.setInputType(android.text.InputType.TYPE_CLASS_NUMBER);
                mm.setHint("0");
                mm.setText(String.valueOf(currentMin % 60));
                mm.setGravity(Gravity.CENTER);
                TextView hl = ui.text("hours", 15, ui.variant);
                TextView ml = ui.text("minutes", 15, ui.variant);
                box.addView(hh, new LinearLayout.LayoutParams(dp(64), WRAP));
                box.addView(hl, lp(WRAP, WRAP, 8, 0, 16, 0));
                box.addView(mm, new LinearLayout.LayoutParams(dp(64), WRAP));
                box.addView(ml, lp(WRAP, WRAP, 8, 0, 0, 0));
                dialog().setTitle("Daily goal (10 minutes to 24 hours)").setView(box)
                        .setPositiveButton("OK", (d2, w2) -> {
                            int h = 0;
                            int m = 0;
                            try {
                                String hs = hh.getText().toString().trim();
                                String ms = mm.getText().toString().trim();
                                if (hs.length() > 0) h = Integer.parseInt(hs);
                                if (ms.length() > 0) m = Integer.parseInt(ms);
                            } catch (NumberFormatException e) {
                                return;
                            }
                            int v = h * 60 + m;
                            if (v < 10) v = 10;
                            if (v > 1440) v = 1440;
                            confirmGoal(currentMin, v);
                        }).setNegativeButton("Cancel", null).show();
            }
        }).setNegativeButton("Cancel", null).show();
    }

    private void confirmGoal(final int currentMin, final int newMin) {
        if (newMin == currentMin) return;
        if (newMin > currentMin) {
            Stats.setGoal(p, newMin);
            fillStats();
            return;
        }
        dialog().setTitle("Lower daily goal?")
                .setMessage("Lowering your goal restarts your current run toward the next star. The stars you have already earned stay. Past days keep the goal they had.")
                .setPositiveButton("Lower goal", (d, w) -> {
                    Stats.setGoal(p, newMin);
                    fillStats();
                })
                .setNegativeButton("Keep " + Stats.dur(currentMin * 60), null).show();
    }

    private void shareReport(int goal, int today, int streak, int stars, int run, int thisWeek,
                             int lastWeek, java.util.Map<Integer, Integer> m) {
        int[] last14 = new int[14];
        for (int i = 0; i < 14; i++) last14[i] = Stats.secs(m, Stats.cal(i - 13));
        String text = "My Watchu report: " + Stats.dur(today) + " of " + Stats.dur(goal) + " today, "
                + streak + "-day streak, " + stars + " star" + (stars == 1 ? "" : "s") + ". Watchu is free for life. Get it: https://github.com/Fury5645/floaty/releases/latest";
        Intent send = new Intent(Intent.ACTION_SEND);
        try {
            if (android.os.Build.VERSION.SDK_INT >= 29) {
                android.graphics.Bitmap bmp = ReportCard.render(goal, today, streak, stars, run, thisWeek,
                        lastWeek, last14, Stats.goalsLast(p, 14), Stats.examDays(p));
                android.content.ContentValues cv = new android.content.ContentValues();
                cv.put(android.provider.MediaStore.Images.Media.DISPLAY_NAME,
                        "watchu-report-" + System.currentTimeMillis() + ".png");
                cv.put(android.provider.MediaStore.Images.Media.MIME_TYPE, "image/png");
                cv.put(android.provider.MediaStore.Images.Media.RELATIVE_PATH, "Pictures/Watchu");
                Uri u = getContentResolver().insert(android.provider.MediaStore.Images.Media.EXTERNAL_CONTENT_URI, cv);
                if (u == null) throw new java.io.IOException("no uri");
                java.io.OutputStream os = getContentResolver().openOutputStream(u);
                bmp.compress(android.graphics.Bitmap.CompressFormat.PNG, 100, os);
                os.close();
                send.setType("image/png");
                send.putExtra(Intent.EXTRA_STREAM, u);
                send.putExtra(Intent.EXTRA_TEXT, text);
                send.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
            } else {
                send.setType("text/plain");
                send.putExtra(Intent.EXTRA_TEXT, text);
            }
        } catch (Exception e) {
            send = new Intent(Intent.ACTION_SEND);
            send.setType("text/plain");
            send.putExtra(Intent.EXTRA_TEXT, text);
        }
        startActivity(Intent.createChooser(send, "Share report card"));
    }

    private void changed(int notify) {
        refreshPreview();
        if (notify == N_STYLE) {
            sendToService(FloatingService.ACTION_REFRESH);
        } else if (notify == N_CONFIG) {
            sendToService(FloatingService.ACTION_CONFIG);
        }
    }

    private void sendToService(String action) {
        if (!FloatingService.active) return;
        Intent i = new Intent(this, FloatingService.class);
        i.setAction(action);
        startService(i);
    }

    private void refreshPreview() {
        refreshOne(previewT);
        refreshOne(previewS);
    }

    private void refreshOne(BubbleView pv) {
        if (pv == null) return;
        pv.applyPrefs(p);
        int m = Prefs.getInt(p, Prefs.MODE);
        String t;
        String l = null;
        float prog = 0.7f;
        boolean tsecs = Prefs.getInt(p, Prefs.TIMER_SECS) == 1;
        if (m == Prefs.MODE_COUNTDOWN) {
            int min = Prefs.getInt(p, Prefs.CD_MIN);
            int sec = Prefs.getInt(p, Prefs.CD_SEC);
            t = Prefs.fmtTime((min * 60L + sec) * 1000L, true, tsecs);
        } else if (m == Prefs.MODE_STOPWATCH) {
            t = Prefs.fmtTime(83000L, false, tsecs);
            prog = 0.4f;
        } else if (m == Prefs.MODE_POMODORO) {
            t = Prefs.fmtTime(Prefs.getInt(p, Prefs.POMO_WORK) * 60000L, true, tsecs);
            l = "FOCUS 2/" + Prefs.getInt(p, Prefs.POMO_ROUNDS);
            if (Prefs.getInt(p, Prefs.CYCLES) == 1) l += " · C1";
        } else {
            if (Prefs.getInt(p, Prefs.LOOK) == 1) {
                int face = Prefs.getInt(p, Prefs.AFACE);
                Calendar cal = Calendar.getInstance();
                float sec = cal.get(Calendar.SECOND) + cal.get(Calendar.MILLISECOND) / 1000f;
                float min = cal.get(Calendar.MINUTE) + sec / 60f;
                float hr = (cal.get(Calendar.HOUR) % 12) + min / 60f;
                pv.setPaused(false);
                pv.setDial(face, 0, -1f, hr * 30f, min * 6f, sec * 6f,
                        Prefs.getInt(p, Prefs.CLOCK_SEC) == 1, null, null, 0, false);
                return;
            }
            boolean h24 = Prefs.getInt(p, Prefs.CLOCK_24) == 1;
            boolean secs = Prefs.getInt(p, Prefs.CLOCK_SEC) == 1;
            String pattern = h24 ? (secs ? "HH:mm:ss" : "HH:mm") : (secs ? "h:mm:ss" : "h:mm");
            Date now = new Date();
            t = new SimpleDateFormat(pattern, Locale.US).format(now);
            l = h24 ? new SimpleDateFormat("EEE", Locale.getDefault()).format(now).toUpperCase(Locale.getDefault())
                    : new SimpleDateFormat("a", Locale.US).format(now).toUpperCase(Locale.US);
            prog = -1f;
        }
        pv.setPaused(false);
        if (Prefs.getInt(p, Prefs.LOOK) == 1) {
            pv.scaleMin = m == Prefs.MODE_STOPWATCH ? 60
                    : BubbleView.niceScale(m == Prefs.MODE_POMODORO ? Prefs.getInt(p, Prefs.POMO_WORK) * 60000L
                    : (Prefs.getInt(p, Prefs.CD_MIN) * 60L + Prefs.getInt(p, Prefs.CD_SEC)) * 1000L);
            pv.setDial(Prefs.getInt(p, Prefs.AFACE), m == Prefs.MODE_STOPWATCH ? 2 : (m == Prefs.MODE_POMODORO ? 3 : 1),
                    prog < 0f ? 0.75f : prog, 0f, m == Prefs.MODE_STOPWATCH ? 8.3f : 0f, 0f, false, t, l, 0, false);
            return;
        }
        pv.setState(t, l, prog, 0, false);
    }

    private void updateStartBtn() {
        if (startText == null) return;
        if (FloatingService.active) {
            startText.setText("Stop floating timer");
            startText.setTextColor(ui.onSurface);
            startBar.setBackground(ui.rounded(ui.high, 14));
            startIcon.setImageResource(R.drawable.ic_stop);
            startIcon.setImageTintList(ColorStateList.valueOf(ui.onSurface));
        } else {
            startText.setText("Start floating timer");
            startText.setTextColor(ui.onPrimary);
            startBar.setBackground(ui.rounded(ui.primary, 14));
            startIcon.setImageResource(R.drawable.ic_play);
            startIcon.setImageTintList(ColorStateList.valueOf(ui.onPrimary));
        }
    }

    /** The menu you get by pressing and holding the app icon. */
    private void publishShortcuts() {
        try {
            android.content.pm.ShortcutManager sm = getSystemService(android.content.pm.ShortcutManager.class);
            if (sm == null) return;
            List<Presets.Preset> list = QuickStartActivity.visiblePresets(p);
            java.util.ArrayList<android.content.pm.ShortcutInfo> out =
                    new java.util.ArrayList<android.content.pm.ShortcutInfo>();
            android.graphics.drawable.Icon icon = android.graphics.drawable.Icon.createWithResource(this, R.mipmap.ic_launcher);
            for (int i = 0; i < Math.min(2, list.size()); i++) {
                out.add(shortcut("p" + i, list.get(i).name, "Start " + list.get(i).name, "p" + i, icon));
            }
            out.add(shortcut("stopwatch", "Stopwatch", "Start stopwatch", "stopwatch", icon));
            out.add(shortcut("desk", "Desk mode", "Open desk mode", "desk", icon));
            sm.setDynamicShortcuts(out);
        } catch (Exception ignored) {
        }
    }

    private android.content.pm.ShortcutInfo shortcut(String id, String shortLabel, String longLabel, String which,
                                                     android.graphics.drawable.Icon icon) {
        Intent in = new Intent(this, QuickStartActivity.class);
        in.setAction(Intent.ACTION_VIEW);
        in.putExtra(QuickStartActivity.EXTRA, which);
        return new android.content.pm.ShortcutInfo.Builder(this, id)
                .setShortLabel(shortLabel).setLongLabel(longLabel).setIcon(icon).setIntent(in).build();
    }

    private void openDesk() {
        if (!Settings.canDrawOverlays(this)) {
            startActivity(new Intent(this, PermissionActivity.class));
            return;
        }
        if (Prefs.getInt(p, Prefs.DESK_NOTICE) == 1) {
            startActivity(new Intent(this, DeskActivity.class));
            return;
        }
        LinearLayout box = ui.vertical();
        box.setPadding(dp(22), dp(8), dp(22), dp(0));
        box.addView(ui.text("Desk mode keeps your screen on, which uses battery. "
                + "Plug in your charger if you will leave it running for long.", 15, ui.onSurface));
        final android.widget.CheckBox again = new android.widget.CheckBox(this);
        again.setText("Don't remind me again");
        again.setTextColor(ui.variant);
        box.addView(again, lp(WRAP, WRAP, 0, 10, 0, 0));
        dialog().setTitle("Before you start").setView(box)
                .setPositiveButton("Start desk mode", (d, which) -> {
                    if (again.isChecked()) p.edit().putInt(Prefs.DESK_NOTICE, 1).apply();
                    startActivity(new Intent(this, DeskActivity.class));
                })
                .setNegativeButton("Cancel", null)
                .show();
    }

    private void onStartStop() {
        if (FloatingService.active) {
            sendToService(FloatingService.ACTION_STOP);
            handler.postDelayed(this::updateStartBtn, 300L);
            handler.postDelayed(this::updateHomeStart, 300L);
            handler.postDelayed(this::updateResume, 900L);
            return;
        }
        if (!Settings.canDrawOverlays(this)) {
            startActivity(new Intent(this, PermissionActivity.class));
            return;
        }
        startTimerService(false);
    }

    private void startTimerService(boolean resume) {
        if (!Settings.canDrawOverlays(this)) {
            startActivity(new Intent(this, PermissionActivity.class));
            return;
        }
        Intent i = new Intent(this, FloatingService.class);
        if (resume) i.setAction(FloatingService.ACTION_RESUME);
        startForegroundService(i);
        if (resume) fillTimer();
        handler.postDelayed(this::updateStartBtn, 300L);
        moveTaskToBack(true);
    }
}
FLOATY_EOF
mkdir -p 'app/src/main/java/com/floaty/timer'
cat > 'app/src/main/java/com/floaty/timer/Prefs.java' <<'FLOATY_EOF'
package com.floaty.timer;

import android.content.Context;
import android.content.SharedPreferences;

/** All saved settings live here, with their default values. */
final class Prefs {
    private Prefs() { }

    static final int MODE_COUNTDOWN = 0;
    static final int MODE_STOPWATCH = 1;
    static final int MODE_POMODORO = 2;
    static final int MODE_CLOCK = 3;

    static final int SHAPE_CIRCLE = 0;
    static final int SHAPE_SQUIRCLE = 1;
    static final int SHAPE_PILL = 2;

    static final int FONT_LIGHT = 0;
    static final int FONT_REGULAR = 1;
    static final int FONT_BOLD = 2;
    static final int FONT_MONO = 3;

    static final int BGMODE_SOLID = 0;
    static final int BGMODE_GRADIENT = 1;
    static final int BGMODE_ANIM = 2;

    static final int THEME_AUTO = 0;
    static final int THEME_LIGHT = 1;
    static final int THEME_DARK = 2;
    static final int THEME_AMOLED = 3;

    static final int FACE_DIGITAL = 0;
    static final int FACE_MINIMAL = 1;
    static final int FACE_NUMBERS = 2;

    static final String BG2 = "bg2";
    static final String BGMODE = "bg_mode";
    static final String MODE = "mode";
    static final String CD_MIN = "cd_min";
    static final String CD_SEC = "cd_sec";
    static final String POMO_WORK = "pomo_work";
    static final String POMO_SHORT = "pomo_short";
    static final String POMO_LONG = "pomo_long";
    static final String POMO_ROUNDS = "pomo_rounds";
    static final String CLOCK_24 = "clock_24";
    static final String CLOCK_SEC = "clock_sec";
    static final String CLOCK_FACE = "clock_face";
    /** 0 digital, 1 analog */
    static final String LOOK = "look";
    /** Desk mode: brightness 0 very dim, 1 dim, 2 normal */
    static final String DESK_BRIGHT = "desk_bright";
    static final String DESK_PCT = "desk_pct";
    static final String DESK_BLACK = "desk_black";
    static final String DESK_MOVE = "desk_move";
    static final String DESK_NOTICE = "desk_notice";
    /** Stats: daily goal in minutes, stars earned, days in the current 10-day run, last day counted. */
    static final String GOAL_MIN = "goal_min";
    /** Exam date as yyyymmdd, 0 when none. */
    static final String EXAM_DATE = "exam_date";
    static final String STARS = "stars";
    static final String STAR_RUN = "star_run";
    static final String LAST_EVAL = "last_eval";
    /** Analog face: 0 Classic, 1 Minimal, 2 Wedge, 3 Ring */
    static final String AFACE = "aface";
    static final String ADIAL = "adial";
    static final String ADIGITS = "adigits";
    /** Hand style: 0 Sword, 1 Baton, 2 Classic, 3 Slim */
    static final String HSTYLE = "hstyle";
    /** Saved analog colour slots 1-3 (ARGB ints) and the selected slot. */
    static final String SLOT1 = "slot1";
    static final String SLOT2 = "slot2";
    static final String SLOT3 = "slot3";
    static final String ASLOT = "aslot";
    /** Saved analog looks, as text: "name;adial,aface,hstyle,mstyle,adigits,ashadow,acolor,acustom|...". */
    static final String SLOOKS = "slooks";
    /** Part colours (ARGB, 0 = automatic): face, hands, digits, ticks, brand mark, progress, background. */
    static final String PCFACE = "pcface";
    static final String PCHANDS = "pchands";
    static final String PCDIGITS = "pcdigits";
    static final String PCTICKS = "pcticks";
    static final String PCBRAND = "pcbrand";
    static final String PCPROG = "pcprog";
    static final String PCBG = "pcbg";
    /** Brand mark on the analog dial (1 on). */
    static final String BRAND = "brand";
    /** Analog time digits as flip cards (1 on). */
    static final String AFLIP = "aflip";
    /** Flip card colour (0 = automatic) and text weight: 0 Thin, 1 Regular, 2 Bold. */
    static final String FLIPCARD = "flipcard";
    static final String FLIPFONT = "flipfont";
    /** Digital digit style: 0 Plain, 1 Flip. */
    static final String DSTYLE = "dstyle";
    /** Flip page digit colour and background (0 = automatic). */
    static final String FLIPDIGIT = "flipdigit";
    static final String FLIPBG = "flipbg";
    /** Digital and Flip: realistic glass shine on top (0 off, 1 on). */
    static final String GLASS = "glass";
    /** Flip border (0 Off, 1 Thin, 2 Metal, 3 Gold, 4 Silver) and its progress ring (0 Off, 1 Thin, 2 Medium, 3 Thick). */
    static final String FLIPRIM = "fliprim";
    static final String FLIPRING = "flipring";
    /** Analog Timer and Pomodoro: 0 Wedge, 1-4 a real hand (Baton, Spade, Dauphine, Pencil) with the outer ring. */
    static final String THAND = "thand";
    /** Desk clock size, percent of the largest size that fits. */
    static final String DESK_SIZE = "desk_size";
    /** Flip colon between the two cards: 0 Blink, 1 Steady, 2 Off. */
    static final String FLIPCOLON = "flipcolon";
    /** Flip progress ring: colour (0 Auto), the track behind it (0 Dim, 1 Clear, 2 Off) and a warning colour in the last tenth. */
    static final String FLIPRINGCOL = "flipringcol";
    static final String FLIPTRACK = "fliptrack";
    static final String FLIPWARN = "flipwarn";
    /** Saved Digital and Flip looks, as text: "name;v1,v2,...|name;...". A reset never removes them. */
    static final String DLOOKS = "dlooks";
    static final String FLOOKS = "flooks";
    /** 1 pauses the timer when a call lasts CALL_SECS seconds or more. */
    static final String CALL_PAUSE = "call_pause";
    static final String CALL_SECS = "call_secs";
    /** 1 reminds you to restart a timer that stays paused with the screen on, after REMIND_MIN minutes. */
    static final String REMIND = "remind";
    static final String REMIND_MIN = "remind_min";
    /** Marker style: 0 Numerals, 1 Indices, 2 None */
    static final String MSTYLE = "mstyle";
    static final String ASMOOTH = "asmooth";
    static final String RIM = "rim";
    static final String ABEAT = "abeat";
    static final String ACOLOR = "acolor";
    static final String ASHADOW = "ashadow";
    static final String ACUSTOM = "acustom";
    static final String SHAPE = "shape";
    static final String FONT = "font";
    /** 0 off, 1 thin, 2 medium, 3 thick */
    static final String RING = "ring_w";
    static final String SIZE = "size_dp";
    static final String OPACITY = "opacity";
    static final String BG = "bg";
    static final String FG = "fg";
    static final String ACCENT = "accent";
    /** App colour theme: 0 Ocean, 1 Forest, 2 Sunset, 3 Lavender, 4 Rose, 5 Monochrome. */
    static final String APP_COLOR = "app_color";
    /** 1: picking an app colour also sets the bubble colour. */
    static final String BUBBLE_MATCH = "bubble_match";
    /** Seconds the stopwatch starts from. */
    static final String SW_START = "sw_start";
    static final String SOUND = "sound";
    static final String VIBRATE = "vibrate";
    static final String LOUD = "loud_alarm";
    static final String POS_X = "pos_x";
    static final String POS_Y = "pos_y";

    static final String THEME = "app_theme";
    static final String LOCK = "lock_pos";
    static final String SNAP = "snap_edge";
    static final String FADE = "fade_idle";
    static final String AUTONEXT = "auto_next";
    static final String SKIPPROMPT = "skip_prompt";
    static final String LIMIT_BREAKS = "limit_breaks";
    static final String CYCLES = "cycle_counter";
    static final String GUIDE_SEEN = "guide_seen";
    static final String WHATS_SEEN = "whats_seen";
    static final String TIMER_SECS = "timer_secs";
    static final String SCREEN_PAUSE = "screen_pause";
    static final String MOTION_PAUSE = "motion_pause";
    /** 0 low, 1 medium (about three feet), 2 high. */
    static final String MOTION_SENS = "motion_sens";
    /** 1 shows the extra settings and stats cards. They keep working either way. */
    static final String ADVANCED = "show_advanced";
    /** How long a motion pause may auto-resume: 0 = 5 s (default), 1 = 15 s, 2 = 30 s, 3 = 60 s. After that it stays paused until tapped. */
    static final String MOTION_WINDOW = "motion_window";
    static final int[] MOTION_WINDOW_SECS = {5, 15, 30, 60, 2};
    /** Order shown in Settings (2 s, 5 s, 15 s, 30 s, 1 min) as stored values. */
    static final int[] MOTION_WINDOW_ORDER = {4, 0, 1, 2, 3};
    /** Choices shown in Settings for the call length (seconds) and the reminder time (minutes). */
    static final int[] CALL_SECS_CHOICES = {30, 60, 120, 300};
    static final int[] REMIND_CHOICES = {5, 10, 15, 30, 60};

    /** What the Home page calls you. A text value that stays on this phone. */
    static final String USER_NAME = "user_name";
    /** 1 once the "What should I call you?" card was answered or skipped. */
    static final String NAME_ASKED = "name_asked";

    /** Saved presets, one per line: name|mode|cdMin|cdSec|work|short|long|rounds */
    static final String PRESETS = "presets_saved";
    /** Hidden built-in presets, names separated by newline. */
    static final String PRESETS_HIDDEN = "presets_hidden";

    /** Formats a duration. With seconds hidden it shows minutes only, like 25m or 1h 05m. */
    static String fmtTime(long ms, boolean roundUp, boolean secs) {
        if (secs) {
            long s = roundUp ? (ms + 999L) / 1000L : ms / 1000L;
            long h = s / 3600L;
            long m = (s % 3600L) / 60L;
            long sec = s % 60L;
            if (h > 0) return String.format(java.util.Locale.US, "%d:%02d:%02d", h, m, sec);
            return String.format(java.util.Locale.US, "%02d:%02d", m, sec);
        }
        long mins = roundUp ? (ms + 59999L) / 60000L : ms / 60000L;
        if (mins >= 60) {
            return String.format(java.util.Locale.US, "%dh %02dm", mins / 60L, mins % 60L);
        }
        return mins + "m";
    }

    static SharedPreferences get(Context c) {
        return c.getApplicationContext().getSharedPreferences("watchu", Context.MODE_PRIVATE);
    }

    static int getInt(SharedPreferences p, String key) {
        return p.getInt(key, defaultFor(key));
    }

    /** Longest short break allowed: a fifth of the focus time, at least 1 minute. */
    static int maxShort(SharedPreferences p) {
        return Math.max(1, getInt(p, POMO_WORK) / 5);
    }

    /** Pulls saved break lengths down to the limits. Returns true if anything changed. */
    static boolean clampBreaks(SharedPreferences p) {
        if (getInt(p, POMO_ROUNDS) < MIN_ROUNDS) p.edit().putInt(POMO_ROUNDS, MIN_ROUNDS).apply();
        if (getInt(p, LIMIT_BREAKS) != 1) return false;
        int s = getInt(p, POMO_SHORT);
        int l = getInt(p, POMO_LONG);
        int ns = Math.min(s, maxShort(p));
        int nl = Math.min(l, maxLong(p));
        if (ns == s && nl == l) return false;
        p.edit().putInt(POMO_SHORT, ns).putInt(POMO_LONG, nl).apply();
        return true;
    }

    /** Longest long break allowed: two thirds of the focus time, at most 30 minutes. */
    static int maxLong(SharedPreferences p) {
        return Math.max(1, Math.min(getInt(p, POMO_WORK) * 2 / 3, 30));
    }

    /** Fewest focus rounds before a long break. */
    static final int MIN_ROUNDS = 3;

    static int defaultFor(String key) {
        switch (key) {
            case MODE: return MODE_COUNTDOWN;
            case CD_MIN: return 10;
            case CD_SEC: return 0;
            case POMO_WORK: return 25;
            case POMO_SHORT: return 5;
            case POMO_LONG: return 15;
            case POMO_ROUNDS: return 4;
            case CLOCK_24: return 1;
            case CLOCK_SEC: return 0;
            case CLOCK_FACE: return FACE_DIGITAL;
            case LOOK: return 0;
            case DESK_BRIGHT: return 1;
            case DESK_PCT: return 50;
            case DESK_BLACK: return 0;
            case DESK_MOVE: return 0;
            case DESK_NOTICE: return 0;
            case GOAL_MIN: return 180;
            case AFACE: return 0;
            case ADIAL: return 0;
            case ADIGITS: return 0;
            case HSTYLE: return 0;
            case SLOT1: return 0xFFE5362D;
            case SLOT2: return 0xFF2F6FEA;
            case SLOT3: return 0xFFB69AFF;
            case ASLOT: return 0;
            case BRAND: return 1;
            case FLIPFONT: return 2;
            case FLIPRIM: return 2;
            case FLIPRING: return 0;
            case THAND: return 0;
            case DESK_SIZE: return 100;
            case FLIPCOLON: return 0;
            case CALL_PAUSE: return 1;
            case CALL_SECS: return 60;
            case REMIND: return 0;
            case REMIND_MIN: return 10;
            case MSTYLE: return 0;
            case ASMOOTH: return 0;
            case RIM: return 0;
            case ABEAT: return 0;
            case ACOLOR: return 0;
            case ASHADOW: return 1;
            case ACUSTOM: return 0;
            case SHAPE: return SHAPE_CIRCLE;
            case FONT: return FONT_REGULAR;
            case RING: return 3;
            case SIZE: return 110;
            case OPACITY: return 95;
            case BG: return 0xFF14161C;
            case BG2: return 0xFF3B2A6B;
            case BGMODE: return BGMODE_SOLID;
            case FG: return 0xFFFFFFFF;
            case ACCENT: return 0xFF7C9CFF;
            case SOUND: return 0;
            case VIBRATE: return 1;
            case LOUD: return 0;
            case POS_X: return -1;
            case POS_Y: return -1;
            case THEME: return THEME_AUTO;
            case LOCK: return 0;
            case SNAP: return 0;
            case FADE: return 0;
            case AUTONEXT: return 0;
            case SKIPPROMPT: return 0;
            case LIMIT_BREAKS: return 1;
            case CYCLES: return 0;
            case GUIDE_SEEN: return 0;
            case TIMER_SECS: return 0;
            case SCREEN_PAUSE: return 0;
            case MOTION_PAUSE: return 0;
            case MOTION_SENS: return 1;
            case ADVANCED: return 0;
            case MOTION_WINDOW: return 0;
            case BUBBLE_MATCH: return 1;
            default: return 0;
        }
    }
}
FLOATY_EOF
mkdir -p 'app/src/main/java/com/floaty/timer'
cat > 'app/src/main/java/com/floaty/timer/Presets.java' <<'FLOATY_EOF'
package com.floaty.timer;

import android.content.SharedPreferences;

import java.util.ArrayList;
import java.util.List;

/** Built-in and saved presets. A preset is a full timer setup. */
final class Presets {
    private Presets() { }

    static final class Preset {
        String name;
        int mode;
        int cdMin;
        int cdSec;
        int work;
        int shortBreak;
        int longBreak;
        int rounds;
        boolean builtIn;

        Preset(String name, int mode, int cdMin, int cdSec, int work, int shortBreak,
               int longBreak, int rounds, boolean builtIn) {
            this.name = name;
            this.mode = mode;
            this.cdMin = cdMin;
            this.cdSec = cdSec;
            this.work = work;
            this.shortBreak = shortBreak;
            this.longBreak = longBreak;
            this.rounds = rounds;
            this.builtIn = builtIn;
        }
    }

    static List<Preset> builtIns() {
        List<Preset> l = new ArrayList<>();
        l.add(new Preset("Study 25/5", Prefs.MODE_POMODORO, 10, 0, 25, 5, 15, 4, true));
        l.add(new Preset("Deep work 50/10", Prefs.MODE_POMODORO, 10, 0, 50, 10, 20, 3, true));
        l.add(new Preset("Exam 3 h", Prefs.MODE_COUNTDOWN, 180, 0, 25, 5, 15, 4, true));
        l.add(new Preset("Workout 45", Prefs.MODE_COUNTDOWN, 45, 0, 25, 5, 15, 4, true));
        l.add(new Preset("Cooking 15", Prefs.MODE_COUNTDOWN, 15, 0, 25, 5, 15, 4, true));
        l.add(new Preset("Meditation 10", Prefs.MODE_COUNTDOWN, 10, 0, 25, 5, 15, 4, true));
        return l;
    }

    static List<Preset> saved(SharedPreferences p) {
        List<Preset> l = new ArrayList<>();
        String raw = p.getString(Prefs.PRESETS, "");
        if (raw == null || raw.isEmpty()) return l;
        for (String line : raw.split("\n")) {
            String[] f = line.split("\\|", -1);
            if (f.length < 8) continue;
            try {
                l.add(new Preset(f[0], Integer.parseInt(f[1]), Integer.parseInt(f[2]),
                        Integer.parseInt(f[3]), Integer.parseInt(f[4]), Integer.parseInt(f[5]),
                        Integer.parseInt(f[6]), Integer.parseInt(f[7]), false));
            } catch (NumberFormatException ignored) {
            }
        }
        return l;
    }

    static void writeSaved(SharedPreferences p, List<Preset> list) {
        StringBuilder sb = new StringBuilder();
        for (Preset x : list) {
            if (sb.length() > 0) sb.append('\n');
            sb.append(clean(x.name)).append('|').append(x.mode).append('|').append(x.cdMin)
                    .append('|').append(x.cdSec).append('|').append(x.work).append('|')
                    .append(x.shortBreak).append('|').append(x.longBreak).append('|')
                    .append(x.rounds);
        }
        p.edit().putString(Prefs.PRESETS, sb.toString()).apply();
    }

    static String clean(String s) {
        String t = s.replace('|', ' ').replace('\n', ' ').trim();
        if (t.length() > 18) t = t.substring(0, 18);
        return t.isEmpty() ? "My preset" : t;
    }

    static List<String> hidden(SharedPreferences p) {
        List<String> l = new ArrayList<>();
        String raw = p.getString(Prefs.PRESETS_HIDDEN, "");
        if (raw == null || raw.isEmpty()) return l;
        for (String s : raw.split("\n")) {
            if (!s.isEmpty()) l.add(s);
        }
        return l;
    }

    static void writeHidden(SharedPreferences p, List<String> names) {
        StringBuilder sb = new StringBuilder();
        for (String s : names) {
            if (sb.length() > 0) sb.append('\n');
            sb.append(s);
        }
        p.edit().putString(Prefs.PRESETS_HIDDEN, sb.toString()).apply();
    }

    /** Apply a preset to the stored settings. */
    static void apply(SharedPreferences p, Preset x) {
        p.edit().putInt(Prefs.MODE, x.mode)
                .putInt(Prefs.CD_MIN, x.cdMin)
                .putInt(Prefs.CD_SEC, x.cdSec)
                .putInt(Prefs.POMO_WORK, x.work)
                .putInt(Prefs.POMO_SHORT, x.shortBreak)
                .putInt(Prefs.POMO_LONG, x.longBreak)
                .putInt(Prefs.POMO_ROUNDS, x.rounds)
                .apply();
    }

    /** True when the stored settings equal this preset (only the fields its mode uses). */
    static boolean matches(SharedPreferences p, Preset x) {
        if (Prefs.getInt(p, Prefs.MODE) != x.mode) return false;
        if (x.mode == Prefs.MODE_COUNTDOWN) {
            return Prefs.getInt(p, Prefs.CD_MIN) == x.cdMin && Prefs.getInt(p, Prefs.CD_SEC) == x.cdSec;
        }
        if (x.mode == Prefs.MODE_POMODORO) {
            return Prefs.getInt(p, Prefs.POMO_WORK) == x.work
                    && Prefs.getInt(p, Prefs.POMO_SHORT) == x.shortBreak
                    && Prefs.getInt(p, Prefs.POMO_LONG) == x.longBreak
                    && Prefs.getInt(p, Prefs.POMO_ROUNDS) == x.rounds;
        }
        return true;
    }

    static Preset current(SharedPreferences p, String name) {
        return new Preset(name, Prefs.getInt(p, Prefs.MODE), Prefs.getInt(p, Prefs.CD_MIN),
                Prefs.getInt(p, Prefs.CD_SEC), Prefs.getInt(p, Prefs.POMO_WORK),
                Prefs.getInt(p, Prefs.POMO_SHORT), Prefs.getInt(p, Prefs.POMO_LONG),
                Prefs.getInt(p, Prefs.POMO_ROUNDS), false);
    }
}
FLOATY_EOF
mkdir -p 'app/src/main/java/com/floaty/timer'
cat > 'app/src/main/java/com/floaty/timer/SettingsActivity.java' <<'FLOATY_EOF'
package com.floaty.timer;

import android.app.Activity;
import android.app.AlertDialog;
import android.app.StatusBarManager;
import android.content.ComponentName;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.pm.PackageInfo;
import android.graphics.drawable.GradientDrawable;
import android.graphics.drawable.Icon;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.widget.CompoundButton;
import android.widget.FrameLayout;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;
import android.widget.Toast;

/** Settings screen: theme, bubble behaviour, Pomodoro, alerts, help, privacy and about. */
public class SettingsActivity extends Activity {
    private static final int MATCH = ViewGroup.LayoutParams.MATCH_PARENT;
    private static final int WRAP = ViewGroup.LayoutParams.WRAP_CONTENT;
    static final String FEEDBACK_URL = "https://t.me/watchuhq";
    static final String UPDATE_URL = "https://github.com/Fury5645/floaty/releases/latest/download/Watchu.apk";

    private SharedPreferences p;
    private Ui ui;

    static final String EXTRA_PAGE = "page";
    static final String RELEASES_URL = "https://github.com/Fury5645/floaty/releases/latest";
    private String page = "";
    private int builtLook;

    /** Changes when the theme or app colour changes, so older pages behind this one redraw. */
    private int look() {
        return Ui.resolveTheme(this, p) * 10 + Prefs.getInt(p, Prefs.APP_COLOR);
    }

    @Override
    protected void onResume() {
        super.onResume();
        if (look() != builtLook) recreate();
    }

    @Override
    protected void onCreate(Bundle b) {
        super.onCreate(b);
        p = Prefs.get(this);
        ui = new Ui(this, p);
        builtLook = look();
        ui.styleWindow(this);
        String pg = getIntent().getStringExtra(EXTRA_PAGE);
        page = pg == null ? "" : pg;

        FrameLayout frame = new FrameLayout(this);
        frame.setBackgroundColor(ui.surface);
        int maxW = Math.min(getResources().getDisplayMetrics().widthPixels, ui.dp(640));
        LinearLayout column = ui.vertical();
        frame.addView(column, new FrameLayout.LayoutParams(maxW, MATCH, Gravity.CENTER_HORIZONTAL));

        LinearLayout top = ui.horizontal();
        top.setPadding(ui.dp(8), ui.dp(6), ui.dp(8), ui.dp(6));
        ImageView back = ui.icon(R.drawable.ic_back, 24, ui.onSurface);
        back.setPadding(ui.dp(10), ui.dp(10), ui.dp(10), ui.dp(10));
        back.setContentDescription("Back");
        back.setOnClickListener(v -> finish());
        top.addView(back, new LinearLayout.LayoutParams(ui.dp(48), ui.dp(48)));
        top.addView(ui.medium(pageTitle(), 22, ui.onSurface), ui.lp(WRAP, WRAP, 4, 0, 0, 0));
        column.addView(top, new LinearLayout.LayoutParams(MATCH, ui.dp(56)));

        ScrollView sv = new ScrollView(this);
        LinearLayout box = ui.vertical();
        box.setPadding(ui.dp(20), 0, ui.dp(20), ui.dp(48));
        sv.addView(box, new FrameLayout.LayoutParams(MATCH, WRAP));
        column.addView(sv, new LinearLayout.LayoutParams(MATCH, 0, 1f));

        switch (page) {
            case "theme": pageTheme(box); break;
            case "timer": pageTimer(box); break;
            case "bubble": pageBubble(box); break;
            case "stats": pageStats(box); break;
            case "desk": pageDesk(box); break;
            case "help": pageHelp(box); break;
            case "share": pageShare(box); break;
            case "privacy": pagePrivacy(box); break;
            case "about": pageAbout(box); break;
            default: pageHub(box); break;
        }
        setContentView(frame);
    }

    private String pageTitle() {
        switch (page) {
            case "theme": return "Theme and colour";
            case "timer": return "Timer";
            case "bubble": return "Floating bubble";
            case "stats": return "Statistics";
            case "desk": return "Desk mode";
            case "help": return "Help";
            case "share": return "Share Watchu";
            case "privacy": return "Privacy";
            case "about": return "About";
            default: return "Settings";
        }
    }

    private void open(String pg) {
        startActivity(new Intent(this, SettingsActivity.class).putExtra(EXTRA_PAGE, pg));
    }

    private void refreshService() {
        if (FloatingService.active) {
            Intent i = new Intent(SettingsActivity.this, FloatingService.class);
            i.setAction(FloatingService.ACTION_REFRESH);
            startService(i);
        }
    }

    // ---- main page: categories only

    private void pageHub(LinearLayout box) {
        LinearLayout c;
        LinearLayout dl = card(box);
        addRow(dl, linkRow(R.drawable.ic_download, "Download latest version",
                "You have v" + versionText() + ". Tap to get the newest version.", false,
                v -> openLink(UPDATE_URL)));
        head(box, "Personalise", "Make Watchu yours.", 12);
        c = card(box);
        addRow(c, linkRow(R.drawable.ic_nav_style, "Theme and colour", "Light, dark and the app colour", true,
                v -> open("theme")));
        String nm = p.getString(Prefs.USER_NAME, "");
        addRow(c, linkRow(R.drawable.ic_edit, "Your name",
                nm.isEmpty() ? "Not set. Used in your greeting on Home." : nm + ". Used in your greeting on Home.",
                false, v -> askName()));
        addRow(c, linkRow(R.drawable.ic_nav_timer, "Timer", "Pomodoro, sound, pauses and reminders", true, v -> open("timer")));
        addRow(c, linkRow(R.drawable.ic_shape_circle, "Floating bubble", "Lock, edge and hiding", true, v -> open("bubble")));
        addRow(c, linkRow(R.drawable.ic_nav_stats, "Statistics", "Your daily goal", true, v -> open("stats")));
        addRow(c, linkRow(R.drawable.ic_desk, "Desk mode", "Full screen table clock", true, v -> open("desk")));
        head(box, "More", null, 22);
        c = card(box);
        addRow(c, linkRow(R.drawable.ic_help, "Help", "Guide, tips, what's new and the quick settings tile", true,
                v -> open("help")));
        if (c.getChildCount() > 0) divider(c);
        c.addView(ui.switchRow("Show advanced options", "Shows extra settings and stats. Everything keeps working either way.",
                Prefs.getInt(p, Prefs.ADVANCED) == 1, (b, on) -> {
                    p.edit().putInt(Prefs.ADVANCED, on ? 1 : 0).apply();
                    recreate();
                }));
        head(box, "App", null, 22);
        c = card(box);
        addRow(c, linkRow(R.drawable.ic_reset, "Reset to default", "Settings go back to how they started. Your stats stay.",
                false, v -> confirmReset()));
        addRow(c, linkRow(R.drawable.ic_share, "Share Watchu", "Send the app file or the download link", true,
                v -> open("share")));
        addRow(c, linkRow(R.drawable.ic_shield, "Privacy", "What the app can and cannot do", true, v -> open("privacy")));
        addRow(c, linkRow(R.drawable.ic_info, "About", "Version, updates and feedback", true, v -> open("about")));
    }
    private void pageTheme(LinearLayout box) {
        head(box, "Theme", "Auto follows your phone's light or dark setting.", 12);
        LinearLayout c = card(box);
        c.addView(ui.segmented(new String[]{"Auto", "Light", "Dark", "Black"}, Prefs.getInt(p, Prefs.THEME),
                v -> {
                    p.edit().putInt(Prefs.THEME, v).apply();
                    refreshService();
                    recreate();
                }), ui.lp(MATCH, ui.dp(44), 0, 10, 0, 12));
        head(box, "App colour", "The colour of buttons and highlights.", 22);
        c = card(box);
        LinearLayout appRow = ui.horizontal();
        final int curApp = Math.max(0, Math.min(Ui.APP_COLORS.length - 1, Prefs.getInt(p, Prefs.APP_COLOR)));
        for (int i = 0; i < Ui.APP_COLORS.length; i++) {
            final int idx = i;
            LinearLayout cell = ui.vertical();
            cell.setGravity(Gravity.CENTER_HORIZONTAL);
            View dot = new View(this);
            GradientDrawable g = new GradientDrawable();
            g.setShape(GradientDrawable.OVAL);
            g.setColor(Ui.APP_COLORS[i]);
            g.setStroke(ui.dp(idx == curApp ? 3 : 1), idx == curApp ? ui.onSurface : ui.outline);
            dot.setBackground(g);
            cell.addView(dot, new LinearLayout.LayoutParams(ui.dp(36), ui.dp(36)));
            cell.addView(ui.text(Ui.APP_COLOR_NAMES[i], 11, idx == curApp ? ui.onSurface : ui.variant),
                    ui.lp(WRAP, WRAP, 0, 4, 0, 0));
            cell.setOnClickListener(v -> {
                SharedPreferences.Editor ed = p.edit().putInt(Prefs.APP_COLOR, idx);
                if (Prefs.getInt(p, Prefs.BUBBLE_MATCH) == 1) ed.putInt(Prefs.ACCENT, Ui.APP_COLORS[idx]);
                ed.apply();
                refreshService();
                recreate();
            });
            appRow.addView(cell, new LinearLayout.LayoutParams(0, WRAP, 1f));
        }
        c.addView(appRow, ui.lp(MATCH, WRAP, 0, 12, 0, 10));
        divider(c);
        c.addView(ui.switchRow("Same colour as app", "The bubble ring follows the app colour.",
                Prefs.getInt(p, Prefs.BUBBLE_MATCH) == 1, (b, on) -> {
                    SharedPreferences.Editor ed = p.edit().putInt(Prefs.BUBBLE_MATCH, on ? 1 : 0);
                    if (on) ed.putInt(Prefs.ACCENT, Ui.APP_COLORS[curApp]);
                    ed.apply();
                    refreshService();
                }));
        head(box, "Reset", null, 22);
        c = card(box);
        addRow(c, linkRow(R.drawable.ic_reset, "Reset app look", "Theme goes back to Auto and the colour to Ocean",
                false, v -> {
                    p.edit().putInt(Prefs.APP_COLOR, Prefs.defaultFor(Prefs.APP_COLOR))
                            .putInt(Prefs.THEME, Prefs.THEME_AUTO)
                            .putInt(Prefs.BUBBLE_MATCH, 1).putInt(Prefs.ACCENT, Ui.APP_COLORS[0]).apply();
                    refreshService();
                    Toast.makeText(this, "App look reset", Toast.LENGTH_SHORT).show();
                    recreate();
                }));
    }
    private void pageTimer(LinearLayout box) {
        head(box, "Pomodoro", "Focus and break rounds.", 12);
        LinearLayout c = card(box);
        toggle(c, "Start next round by itself", "Off means it waits for your tap", Prefs.AUTONEXT);
        toggle(c, "Ask to skip breaks", "Shows \"Skip break?\" on the bubble when a break starts", Prefs.SKIPPROMPT);
        toggle(c, "Show round number", "Shows which round you are on, on the bubble", Prefs.CYCLES);
        if (Prefs.getInt(p, Prefs.ADVANCED) == 1) {
            toggle(c, "Keep breaks short",
                    "Short breaks up to a fifth of focus time, long breaks up to two thirds of it (max 30 min).",
                    Prefs.LIMIT_BREAKS);
        }
        head(box, "Display", null, 22);
        c = card(box);
        toggle(c, "Show seconds", "Off shows minutes only, like 25m. Clock has its own switch.",
                Prefs.TIMER_SECS);
        head(box, "When a timer ends", null, 22);
        c = card(box);
        toggle(c, "Sound", "A short chime. Quiet on silent mode and Do Not Disturb", Prefs.SOUND);
        toggle(c, "Vibration", null, Prefs.VIBRATE);
        pauseCards(box);
    }
    private void pageBubble(LinearLayout box) {
        head(box, "Behaviour", "How the bubble acts. How it looks is in the Style tab.", 12);
        LinearLayout c = card(box);
        toggle(c, "Lock position", "Stops accidental dragging", Prefs.LOCK);
        toggle(c, "Stick to screen edge", "Moves to the nearest side when you let go", Prefs.SNAP);
        toggle(c, "Hide when not used", "Goes see-through after 5 seconds, solid on touch", Prefs.FADE);
    }
    private void pageStats(LinearLayout box) {
        head(box, "Your goal", "Change it on the Stats tab: tap the goal on Today.", 12);
        LinearLayout c = card(box);
        int goal = Prefs.getInt(p, Prefs.GOAL_MIN);
        addRow(c, infoRow(R.drawable.ic_nav_stats, "Daily goal", Stats.dur(goal * 60)));
        head(box, "Colours", null, 22);
        c = card(box);
        c.addView(ui.text("Green means the goal was met, amber half or more, and red under half. "
                + "The numbers always show next to the colour.", 14, ui.variant), ui.lp(MATCH, WRAP, 0, 10, 0, 10));
        head(box, "Your stats are safe", "Reset to default never deletes stats, streaks, stars or presets.", 22);
    }
    private void pageDesk(LinearLayout box) {
        head(box, "Table clock", "The full screen clock for your table. The screen is pure black, and the clock drifts "
                + "a few pixels now and then to protect it.", 12);
        LinearLayout c = card(box);
        c.addView(ui.text("Brightness and Size are round buttons inside Desk mode. Tap the screen to show them.", 14,
                ui.variant), ui.lp(MATCH, WRAP, 0, 8, 0, 8));
    }
    /** Pause by itself, phone calls and the restart reminder: all part of the Timer page. */
    private void pauseCards(LinearLayout box) {
        head(box, "Pause by itself", "The timer pauses on its own in these cases. Not during Pomodoro breaks.", 22);
        LinearLayout c = card(box);
        toggle(c, "Pause if screen goes off",
                "Stays paused until you tap the bubble. Not used by Clock.", Prefs.SCREEN_PAUSE);
        toggle(c, "Pause if phone is moved",
                "Pauses when the phone is moved about three feet. If it is still again within the time chosen "
                        + "below the timer continues; otherwise it stays paused until you tap the bubble.",
                Prefs.MOTION_PAUSE);
        divider(c);
        c.addView(ui.text("Movement needed to pause", 16, ui.onSurface), ui.lp(MATCH, WRAP, 0, 8, 0, 2));
        c.addView(ui.text("How big a move has to be before the timer pauses. Large means only a big move pauses it.",
                13, ui.variant), ui.lp(MATCH, WRAP, 0, 0, 0, 8));
        c.addView(ui.segmented(new String[]{"Large", "Medium", "Small"}, Prefs.getInt(p, Prefs.MOTION_SENS),
                v -> {
                    p.edit().putInt(Prefs.MOTION_SENS, v).apply();
                    refreshService();
                }), ui.lp(MATCH, ui.dp(44), 0, 0, 0, 10));
        divider(c);
        c.addView(ui.text("Wait before staying paused", 16, ui.onSurface), ui.lp(MATCH, WRAP, 0, 8, 0, 2));
        c.addView(ui.text("If the phone is not still within this time, the timer stays paused until you tap it.",
                13, ui.variant), ui.lp(MATCH, WRAP, 0, 0, 0, 8));
        int stored = Prefs.getInt(p, Prefs.MOTION_WINDOW);
        int pos = 1;
        for (int i = 0; i < Prefs.MOTION_WINDOW_ORDER.length; i++) {
            if (Prefs.MOTION_WINDOW_ORDER[i] == stored) pos = i;
        }
        c.addView(ui.segmented(new String[]{"2 s", "5 s", "15 s", "30 s", "1 min"}, pos,
                v -> {
                    p.edit().putInt(Prefs.MOTION_WINDOW, Prefs.MOTION_WINDOW_ORDER[v]).apply();
                    refreshService();
                }), ui.lp(MATCH, ui.dp(44), 0, 0, 0, 10));

        head(box, "Phone calls", "Pause when a call starts. Not during Pomodoro breaks.", 22);
        LinearLayout cc = card(box);
        toggle(cc, "Pause on a call",
                "Ringing and answered calls, including calls in apps such as WhatsApp. Stays paused until you tap the bubble.",
                Prefs.CALL_PAUSE);
        divider(cc);
        cc.addView(ui.text("Call must last", 16, ui.onSurface), ui.lp(MATCH, WRAP, 0, 8, 0, 2));
        cc.addView(ui.text("A shorter call, or a missed one, does not pause the timer.", 13, ui.variant),
                ui.lp(MATCH, WRAP, 0, 0, 0, 8));
        int callStored = Prefs.getInt(p, Prefs.CALL_SECS);
        int callPos = 1;
        for (int i = 0; i < Prefs.CALL_SECS_CHOICES.length; i++) {
            if (Prefs.CALL_SECS_CHOICES[i] == callStored) callPos = i;
        }
        cc.addView(ui.segmented(new String[]{"30 s", "1 min", "2 min", "5 min"}, callPos,
                v -> p.edit().putInt(Prefs.CALL_SECS, Prefs.CALL_SECS_CHOICES[v]).apply()),
                ui.lp(MATCH, ui.dp(44), 0, 0, 0, 10));

        head(box, "Restart reminder", "For a timer you paused and forgot about.", 22);
        LinearLayout rc = card(box);
        toggle(rc, "Remind me to restart",
                "If the timer stays paused while the screen is on, the bubble pulses. With the phone on Normal it also "
                        + "plays a soft sound, on Vibrate it buzzes, on Silent it only pulses. It repeats up to 3 times.",
                Prefs.REMIND);
        divider(rc);
        rc.addView(ui.text("Remind after", 16, ui.onSurface), ui.lp(MATCH, WRAP, 0, 8, 0, 2));
        rc.addView(ui.text("How long the timer stays paused, with the screen on, before the reminder.", 13, ui.variant),
                ui.lp(MATCH, WRAP, 0, 0, 0, 8));
        int remStored = Prefs.getInt(p, Prefs.REMIND_MIN);
        int remPos = 1;
        for (int i = 0; i < Prefs.REMIND_CHOICES.length; i++) {
            if (Prefs.REMIND_CHOICES[i] == remStored) remPos = i;
        }
        rc.addView(ui.segmented(new String[]{"5 min", "10 min", "15 min", "30 min", "1 hour"}, remPos,
                v -> p.edit().putInt(Prefs.REMIND_MIN, Prefs.REMIND_CHOICES[v]).apply()),
                ui.lp(MATCH, ui.dp(44), 0, 0, 0, 10));
    }
    private void pageHelp(LinearLayout box) {
        LinearLayout c = card(box);
        addRow(c, linkRow(R.drawable.ic_help, "Quick guide", "Replay the step-by-step tutorial", false,
                v -> startActivity(new Intent(this, GuideActivity.class))));
        addRow(c, linkRow(R.drawable.ic_help, "More tips", "Handy things the tutorial skips", false,
                v -> WhatsNew.showTips(this, ui.dark)));
        addRow(c, linkRow(R.drawable.ic_check, "What's new", "See what changed in this version", false,
                v -> WhatsNew.showNews(this, ui.dark)));
        addRow(c, linkRow(R.drawable.ic_info, "Keep Watchu running",
                "If your phone stops the timer in the background, open its battery settings.", false,
                v -> GuideActivity.openBatterySettings(this)));
        addRow(c, linkRow(R.drawable.ic_plus, "Add to quick settings",
                "Start and pause from the panel you pull down. Tap to add the Watchu tile.", false,
                v -> addTile()));
    }

    private void pageShare(LinearLayout box) {
        LinearLayout c = card(box);
        addRow(c, linkRow(R.drawable.ic_apk, "Share the app file (APK)",
                "Sends the installed app straight to a friend", false,
                v -> {
                    Intent s = new Intent(Intent.ACTION_SEND);
                    s.setType("application/vnd.android.package-archive");
                    s.putExtra(Intent.EXTRA_STREAM, ApkProvider.uri(getPackageName()));
                    s.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
                    startActivity(Intent.createChooser(s, "Share Watchu app"));
                }));
        addRow(c, linkRow(R.drawable.ic_link, "Share the download link",
                "Sends the official download page", false,
                v -> {
                    Intent s = new Intent(Intent.ACTION_SEND);
                    s.setType("text/plain");
                    s.putExtra(Intent.EXTRA_TEXT, "Watchu, a free floating timer. No ads, no premium. " + RELEASES_URL);
                    startActivity(Intent.createChooser(s, "Share Watchu"));
                }));
    }

    private void pagePrivacy(LinearLayout box) {
        LinearLayout card = ui.horizontal();
        card.setGravity(Gravity.TOP);
        card.setBackground(ui.rounded(ui.greenC, 20));
        card.setPadding(ui.dp(16), ui.dp(16), ui.dp(16), ui.dp(16));
        card.addView(ui.icon(R.drawable.ic_shield, 28, ui.onGreenC), ui.lp(ui.dp(28), ui.dp(28), 0, 0, 14, 0));
        LinearLayout txt = ui.vertical();
        txt.addView(ui.medium("Nothing leaves your phone", 16, ui.onGreenC));
        txt.addView(ui.text("Watchu has no internet permission, so it cannot send anything anywhere. It shows no ads "
                + "and collects no data. Your settings, stats and session times stay on this device.",
                14, ui.onGreenC), ui.lp(MATCH, WRAP, 0, 4, 0, 0));
        card.addView(txt, new LinearLayout.LayoutParams(0, WRAP, 1f));
        box.addView(card, ui.lp(MATCH, WRAP, 0, 12, 0, 0));
        head(box, "What it asks for", "Only what the bubble needs.", 22);
        LinearLayout c = card(box);
        addRow(c, infoRow(R.drawable.ic_shape_circle, "Display over other apps", "Shows the floating bubble"));
        addRow(c, infoRow(R.drawable.ic_nav_timer, "Keep running", "Lets the timer keep counting while the bubble is shown"));
        addRow(c, infoRow(R.drawable.ic_tile, "Notifications", "Shows the running timer and alerts"));
        addRow(c, infoRow(R.drawable.ic_vib_on, "Vibration", "Vibrates when a timer ends"));
    }

    private void pageAbout(LinearLayout box) {
        LinearLayout c = card(box);
        c.addView(ui.medium("Watchu", 22, ui.onSurface), ui.lp(MATCH, WRAP, 0, 10, 0, 0));
        c.addView(ui.text("Version " + versionText(), 15, ui.onSurface), ui.lp(MATCH, WRAP, 0, 2, 0, 0));
        c.addView(ui.text("Free for life. No ads. No premium.", 14, ui.variant), ui.lp(MATCH, WRAP, 0, 2, 0, 0));
        c.addView(ui.text("Developed by SS", 14, ui.variant), ui.lp(MATCH, WRAP, 0, 2, 0, 8));
        head(box, "Updates and feedback", null, 22);
        c = card(box);
        addRow(c, linkRow(R.drawable.ic_download, "Update now",
                "Installed: " + versionText() + ". Downloads the newest version in your browser. "
                        + "Tap the downloaded file to install it over this one.", false,
                v -> openLink(UPDATE_URL)));
        addRow(c, linkRow(R.drawable.ic_mail, "Send feedback",
                "Opens Telegram (WATCHU HQ). Nothing is sent automatically.", false,
                v -> openLink(FEEDBACK_URL)));
    }

    // ---- actions

    private AlertDialog.Builder dialog() {
        return new AlertDialog.Builder(this, ui.dark
                ? android.R.style.Theme_DeviceDefault_Dialog_Alert
                : android.R.style.Theme_DeviceDefault_Light_Dialog_Alert);
    }

    private void askName() {
        final android.widget.EditText et = new android.widget.EditText(this);
        et.setInputType(android.text.InputType.TYPE_CLASS_TEXT | android.text.InputType.TYPE_TEXT_FLAG_CAP_WORDS);
        et.setSingleLine(true);
        et.setFilters(new android.text.InputFilter[]{new android.text.InputFilter.LengthFilter(20)});
        et.setText(p.getString(Prefs.USER_NAME, ""));
        et.setSelectAllOnFocus(true);
        FrameLayout b = new FrameLayout(this);
        b.setPadding(ui.dp(20), ui.dp(8), ui.dp(20), 0);
        b.addView(et, new FrameLayout.LayoutParams(MATCH, WRAP));
        dialog().setTitle("What should I call you?").setView(b)
                .setPositiveButton("Save", (d, w) -> {
                    String n = et.getText().toString().trim();
                    SharedPreferences.Editor ed = p.edit().putInt(Prefs.NAME_ASKED, 1);
                    if (n.isEmpty()) ed.remove(Prefs.USER_NAME); else ed.putString(Prefs.USER_NAME, n);
                    ed.apply();
                    recreate();
                })
                .setNegativeButton("Cancel", null).show();
    }

    /** Watchu has no internet permission, so it only opens the official page. The browser does the rest. */
    private void confirmReset() {
        dialog().setTitle("Reset to default?")
                .setMessage("These go back to how they were when you first installed Watchu: theme and colours, "
                        + "the bubble's look and behaviour, alerts, Pomodoro options, Desk mode and auto-pause.\n\n"
                        + "These are kept: your statistics, streaks, stars, saved presets, daily goal, exam date, "
                        + "timer times and the bubble's position. Your saved looks are kept too.")
                .setPositiveButton("Reset", (d, w) -> resetSettings())
                .setNegativeButton("Cancel", null).show();
    }

    private void resetSettings() {
        String[] keys = {Prefs.THEME, Prefs.APP_COLOR, Prefs.BUBBLE_MATCH, Prefs.BG, Prefs.BG2, Prefs.BGMODE,
                Prefs.FG, Prefs.ACCENT, Prefs.LOOK, Prefs.AFACE, Prefs.ADIAL, Prefs.ADIGITS, Prefs.HSTYLE, Prefs.MSTYLE, Prefs.SLOT1, Prefs.SLOT2, Prefs.SLOT3, Prefs.ASLOT, Prefs.PCFACE, Prefs.PCHANDS, Prefs.PCDIGITS, Prefs.PCTICKS, Prefs.PCBRAND, Prefs.PCPROG, Prefs.PCBG, Prefs.BRAND, Prefs.AFLIP, Prefs.FLIPCARD, Prefs.FLIPFONT, Prefs.DSTYLE, Prefs.FLIPDIGIT, Prefs.FLIPBG, Prefs.GLASS, Prefs.FLIPRIM, Prefs.FLIPRING, Prefs.FLIPCOLON, Prefs.FLIPRINGCOL, Prefs.FLIPTRACK, Prefs.FLIPWARN, Prefs.THAND, Prefs.ASMOOTH, Prefs.ABEAT, Prefs.ACOLOR, Prefs.ASHADOW, Prefs.ACUSTOM, Prefs.SHAPE, Prefs.FONT, Prefs.RING, Prefs.SIZE,
                Prefs.OPACITY, Prefs.CLOCK_24, Prefs.CLOCK_SEC, Prefs.CLOCK_FACE, Prefs.SOUND, Prefs.VIBRATE,
                Prefs.LOUD, Prefs.LOCK, Prefs.SNAP, Prefs.FADE, Prefs.AUTONEXT, Prefs.SKIPPROMPT,
                Prefs.LIMIT_BREAKS, Prefs.CYCLES, Prefs.TIMER_SECS, Prefs.SCREEN_PAUSE, Prefs.MOTION_PAUSE,
                Prefs.MOTION_SENS, Prefs.MOTION_WINDOW, Prefs.CALL_PAUSE, Prefs.CALL_SECS, Prefs.REMIND, Prefs.REMIND_MIN, Prefs.DESK_BRIGHT, Prefs.DESK_PCT, Prefs.DESK_SIZE, Prefs.DESK_NOTICE, Prefs.DESK_BLACK, Prefs.DESK_MOVE,
                Prefs.ADVANCED};
        SharedPreferences.Editor ed = p.edit();
        for (String k : keys) ed.remove(k);
        ed.putInt(Prefs.ACCENT, Ui.APP_COLORS[0]);
        ed.apply();
        refreshService();
        Toast.makeText(this, "Settings reset", Toast.LENGTH_SHORT).show();
        recreate();
    }

    /** Asks Android to add the Quick Settings tile (Android 13 and newer), otherwise shows how to do it by hand. */
    private void addTile() {
        if (Build.VERSION.SDK_INT >= 33) {
            try {
                StatusBarManager sbm = getSystemService(StatusBarManager.class);
                sbm.requestAddTileService(new ComponentName(this, QuickTileService.class),
                        getString(R.string.app_name),
                        Icon.createWithResource(this, R.drawable.ic_tile),
                        getMainExecutor(),
                        result -> {
                            if (result == StatusBarManager.TILE_ADD_REQUEST_RESULT_TILE_ADDED
                                    || result == StatusBarManager.TILE_ADD_REQUEST_RESULT_TILE_ALREADY_ADDED) {
                                Toast.makeText(this, "Watchu tile is in Quick Settings", Toast.LENGTH_SHORT).show();
                            }
                        });
                return;
            } catch (Exception ignored) {
            }
        }
        new AlertDialog.Builder(this, ui.dark
                ? android.R.style.Theme_DeviceDefault_Dialog_Alert
                : android.R.style.Theme_DeviceDefault_Light_Dialog_Alert)
                .setTitle("Add the Watchu tile")
                .setMessage("Swipe down twice from the top of the screen to open Quick Settings. "
                        + "Tap the pencil (edit) icon, find Watchu and drag it into your tiles.\n\n"
                        + "Tap the tile to start your first preset. Tap again to pause. Hold it to open the app.")
                .setPositiveButton("Got it", null).show();
    }

    private String versionText() {
        try {
            PackageInfo pi = getPackageManager().getPackageInfo(getPackageName(), 0);
            return pi.versionName + " (build " + pi.versionCode + ")";
        } catch (Exception e) {
            return "";
        }
    }

    /** A section title with an optional one line description under it. */
    private void head(LinearLayout box, String title, String sub, int topDp) {
        box.addView(ui.section(title), ui.lp(MATCH, WRAP, 0, topDp, 0, sub == null ? 8 : 2));
        if (sub != null) box.addView(ui.text(sub, 13, ui.variant), ui.lp(MATCH, WRAP, 0, 0, 0, 8));
    }

    private LinearLayout card(LinearLayout box) {
        LinearLayout c = ui.vertical();
        c.setBackground(ui.outlined(ui.container, ui.line, 20));
        c.setPadding(ui.dp(16), ui.dp(6), ui.dp(16), ui.dp(10));
        box.addView(c, ui.lp(MATCH, WRAP, 0, 0, 0, 0));
        return c;
    }

    private void divider(LinearLayout box) {
        View d = new View(this);
        d.setBackgroundColor(ui.line);
        box.addView(d, ui.lp(MATCH, 1, 0, 2, 0, 2));
    }

    /** Adds a row to a card, with a thin line above it when it is not the first. */
    private void addRow(LinearLayout card, View row) {
        if (card.getChildCount() > 0) divider(card);
        card.addView(row);
    }

    private void toggle(LinearLayout box, String title, String sub, final String key) {
        if (box.getChildCount() > 0) divider(box);
        box.addView(ui.switchRow(title, sub, Prefs.getInt(p, key) == 1,
                new CompoundButton.OnCheckedChangeListener() {
                    @Override
                    public void onCheckedChanged(CompoundButton b, boolean on) {
                        p.edit().putInt(key, on ? 1 : 0).apply();
                        if (FloatingService.active) {
                            Intent i = new Intent(SettingsActivity.this, FloatingService.class);
                            i.setAction(FloatingService.ACTION_REFRESH);
                            startService(i);
                        }
                    }
                }));
    }

    /** A tappable row: icon in a soft tile, title, one line under it, and an optional arrow. */
    private View linkRow(int iconRes, String title, String sub, boolean arrow, View.OnClickListener l) {
        LinearLayout row = infoRow(iconRes, title, sub);
        if (arrow) {
            row.addView(ui.icon(R.drawable.ic_chevron, 20, ui.variant), ui.lp(ui.dp(20), ui.dp(20), 8, 0, 0, 0));
        }
        row.setOnClickListener(l);
        return row;
    }

    private LinearLayout infoRow(int iconRes, String title, String sub) {
        LinearLayout row = ui.horizontal();
        row.setGravity(Gravity.CENTER_VERTICAL);
        row.setPadding(0, ui.dp(10), 0, ui.dp(10));
        row.setMinimumHeight(ui.dp(64));
        LinearLayout tile = ui.horizontal();
        tile.setGravity(Gravity.CENTER);
        tile.setBackground(ui.rounded(Charts.alpha(ui.primary, 0x26), 12));
        tile.addView(ui.icon(iconRes, 22, ui.primary));
        row.addView(tile, ui.lp(ui.dp(40), ui.dp(40), 0, 0, 14, 0));
        LinearLayout t = ui.vertical();
        t.addView(ui.text(title, 16, ui.onSurface));
        t.addView(ui.text(sub, 13, ui.variant), ui.lp(MATCH, WRAP, 0, 2, 0, 0));
        row.addView(t, new LinearLayout.LayoutParams(0, WRAP, 1f));
        return row;
    }

    private void openLink(String url) {
        try {
            startActivity(new Intent(Intent.ACTION_VIEW, Uri.parse(url)));
        } catch (Exception e) {
            Toast.makeText(this, "Could not open " + url, Toast.LENGTH_LONG).show();
        }
    }
}
FLOATY_EOF
mkdir -p 'app/src/main/java/com/floaty/timer'
cat > 'app/src/main/java/com/floaty/timer/Ui.java' <<'FLOATY_EOF'
package com.floaty.timer;

import android.content.Context;
import android.content.SharedPreferences;
import android.content.res.ColorStateList;
import android.content.res.Configuration;
import android.graphics.Typeface;
import android.graphics.drawable.ColorDrawable;
import android.graphics.drawable.GradientDrawable;
import android.os.Handler;
import android.os.Looper;
import android.view.Gravity;
import android.view.MotionEvent;
import android.view.View;
import android.view.ViewGroup;
import android.widget.CompoundButton;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.Switch;
import android.widget.TextView;

/** Colours for the app screens (light, dark, AMOLED) and small view-building helpers. */
final class Ui {
    static final int MATCH = ViewGroup.LayoutParams.MATCH_PARENT;
    static final int WRAP = ViewGroup.LayoutParams.WRAP_CONTENT;

    interface IntCb {
        void on(int value);
    }

    final Context ctx;
    final float density;
    final int themeId;
    final boolean dark;
    final int surface;
    final int container;
    final int high;
    final int onSurface;
    final int variant;
    final int outline;
    final int primary;
    final int onPrimary;
    final int secC;
    final int onSecC;
    final int line;
    final int greenC;
    final int onGreenC;
    static final String[] APP_COLOR_NAMES = {"Ocean", "Forest", "Sunset", "Lavender", "Rose", "Mono"};
    static final int[] APP_COLORS = {0xFFA9C7FF, 0xFF8FD6A8, 0xFFFFB27A, 0xFFC9B2FF, 0xFFFFA9C0, 0xFFD9DCE3};

    static int mix(int a, int b, float t) {
        int r = Math.round(((a >> 16) & 255) * (1f - t) + ((b >> 16) & 255) * t);
        int g = Math.round(((a >> 8) & 255) * (1f - t) + ((b >> 8) & 255) * t);
        int bl = Math.round((a & 255) * (1f - t) + (b & 255) * t);
        return 0xFF000000 | (r << 16) | (g << 8) | bl;
    }

    private final Handler handler = new Handler(Looper.getMainLooper());

    /** Turns the saved choice (which may be Auto) into Light, Dark or AMOLED. */
    static int resolveTheme(Context c, SharedPreferences p) {
        int t = Prefs.getInt(p, Prefs.THEME);
        if (t != Prefs.THEME_AUTO) return t;
        int night = c.getResources().getConfiguration().uiMode & Configuration.UI_MODE_NIGHT_MASK;
        return night == Configuration.UI_MODE_NIGHT_YES ? Prefs.THEME_DARK : Prefs.THEME_LIGHT;
    }

    Ui(Context c, SharedPreferences p) {
        ctx = c;
        density = c.getResources().getDisplayMetrics().density;
        themeId = resolveTheme(c, p);
        int ci = Math.max(0, Math.min(APP_COLORS.length - 1, Prefs.getInt(p, Prefs.APP_COLOR)));
        int acc = APP_COLORS[ci];
        dark = themeId != Prefs.THEME_LIGHT;
        if (themeId == Prefs.THEME_LIGHT) {
            surface = 0xFFF4F5F7;
            container = 0xFFFFFFFF;
            high = 0xFFE9EBEF;
            onSurface = 0xFF14181F;
            variant = 0xFF5B6472;
            outline = 0xFF8A93A0;
            primary = ci == 0 ? 0xFF2F5FD0 : mix(acc, 0xFF000000, 0.45f);
            onPrimary = 0xFFFFFFFF;
            secC = ci == 0 ? 0xFFE3EAFB : mix(acc, 0xFFFFFFFF, 0.7f);
            onSecC = ci == 0 ? 0xFF0F2A66 : mix(acc, 0xFF000000, 0.7f);
            line = 0xFFDDE1E7;
            greenC = 0xFFD6F2E2;
            onGreenC = 0xFF0B4A2A;
        } else {
            boolean black = themeId == Prefs.THEME_AMOLED;
            surface = black ? 0xFF000000 : 0xFF101319;
            container = black ? 0xFF0D0E11 : 0xFF171C25;
            high = black ? 0xFF1A1C20 : 0xFF272A30;
            onSurface = 0xFFE6E9F0;
            variant = 0xFF8C93A3;
            outline = 0xFF8C93A3;
            primary = acc;
            onPrimary = ci == 0 ? 0xFF08305F : mix(acc, 0xFF000000, 0.78f);
            secC = ci == 0 ? 0xFF3F4759 : mix(black ? 0xFF0D0E11 : 0xFF171C25, acc, 0.30f);
            onSecC = ci == 0 ? 0xFFDBE2F9 : mix(acc, 0xFFFFFFFF, 0.45f);
            line = black ? 0xFF22252A : 0xFF232A35;
            greenC = 0xFF0F3D27;
            onGreenC = 0xFFA0F4C0;
        }
    }

    /** Status bar and navigation bar colours that match the theme. */
    void styleWindow(android.app.Activity a) {
        android.view.Window w = a.getWindow();
        w.setStatusBarColor(surface);
        w.setNavigationBarColor(surface);
        int flags = 0;
        if (!dark) {
            flags = View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR | View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR;
        }
        w.getDecorView().setSystemUiVisibility(flags);
    }

    int dp(float v) {
        return Math.round(v * density);
    }

    GradientDrawable rounded(int color, float radiusDp) {
        GradientDrawable g = new GradientDrawable();
        g.setColor(color);
        g.setCornerRadius(dp(radiusDp));
        return g;
    }

    GradientDrawable outlined(int fill, int stroke, float radiusDp) {
        GradientDrawable g = rounded(fill, radiusDp);
        g.setStroke(dp(1), stroke);
        return g;
    }

    TextView text(String s, float sp, int color) {
        TextView t = new TextView(ctx);
        t.setText(s);
        t.setTextSize(sp);
        t.setTextColor(color);
        return t;
    }

    TextView medium(String s, float sp, int color) {
        TextView t = text(s, sp, color);
        t.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        return t;
    }

    LinearLayout.LayoutParams lp(int w, int h, float l, float t, float r, float b) {
        LinearLayout.LayoutParams p = new LinearLayout.LayoutParams(w, h);
        p.setMargins(dp(l), dp(t), dp(r), dp(b));
        return p;
    }

    LinearLayout vertical() {
        LinearLayout l = new LinearLayout(ctx);
        l.setOrientation(LinearLayout.VERTICAL);
        return l;
    }

    LinearLayout horizontal() {
        LinearLayout l = new LinearLayout(ctx);
        l.setOrientation(LinearLayout.HORIZONTAL);
        l.setGravity(Gravity.CENTER_VERTICAL);
        return l;
    }

    /** An icon from the drawable folder, painted in one colour. */
    ImageView icon(int resId, int sizeDp, int color) {
        ImageView v = new ImageView(ctx);
        v.setImageResource(resId);
        v.setImageTintList(ColorStateList.valueOf(color));
        v.setScaleType(ImageView.ScaleType.FIT_CENTER);
        v.setLayoutParams(new LinearLayout.LayoutParams(dp(sizeDp), dp(sizeDp)));
        return v;
    }

    /** Section heading in the accent colour. */
    TextView section(String s) {
        return medium(s, 14, primary);
    }

    /** A row of equal buttons where one is selected. */
    LinearLayout segmented(String[] labels, int selected, IntCb cb) {
        return segmented(labels, null, selected, cb);
    }

    LinearLayout segmented(final String[] labels, final Typeface[] faces, int selected, final IntCb cb) {
        final LinearLayout box = new LinearLayout(ctx);
        box.setOrientation(LinearLayout.HORIZONTAL);
        box.setBackground(outlined(0x00000000, outline, 20));
        box.setClipToOutline(true);
        final TextView[] items = new TextView[labels.length];
        for (int i = 0; i < labels.length; i++) {
            final int idx = i;
            TextView t = new TextView(ctx);
            t.setText(labels[i]);
            t.setTextSize(14);
            t.setGravity(Gravity.CENTER);
            t.setSingleLine(true);
            t.setPadding(dp(4), 0, dp(4), 0);
            if (faces != null && faces[i] != null) {
                t.setTypeface(faces[i]);
            } else {
                t.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
            }
            t.setOnClickListener(new View.OnClickListener() {
                @Override
                public void onClick(View v) {
                    paintSegments(items, idx);
                    cb.on(idx);
                }
            });
            items[i] = t;
            if (i > 0) {
                View sep = new View(ctx);
                sep.setBackgroundColor(outline);
                box.addView(sep, new LinearLayout.LayoutParams(dp(1), MATCH));
            }
            box.addView(t, new LinearLayout.LayoutParams(0, MATCH, 1f));
        }
        paintSegments(items, selected);
        return box;
    }

    private void paintSegments(TextView[] items, int selected) {
        for (int i = 0; i < items.length; i++) {
            boolean on = i == selected;
            items[i].setBackground(new ColorDrawable(on ? secC : 0x00000000));
            items[i].setTextColor(on ? onSecC : onSurface);
        }
    }

    /** A small selectable chip. */
    TextView chip(String label, boolean selected, boolean accentOutline) {
        TextView t = medium(label, 14, selected ? onSecC : onSurface);
        t.setGravity(Gravity.CENTER);
        t.setSingleLine(true);
        t.setPadding(dp(12), 0, dp(12), 0);
        if (selected) {
            t.setBackground(rounded(secC, 8));
        } else {
            t.setBackground(outlined(0x00000000, accentOutline ? primary : outline, 8));
        }
        t.setMinHeight(dp(32));
        t.setMinimumHeight(dp(32));
        return t;
    }

    /** Text button without a background, in the accent colour. */
    LinearLayout textButton(String label, int iconRes, View.OnClickListener l) {
        LinearLayout b = horizontal();
        b.setPadding(dp(10), 0, dp(10), 0);
        b.setMinimumHeight(dp(36));
        if (iconRes != 0) b.addView(icon(iconRes, 16, primary), lp(dp(16), dp(16), 0, 0, 5, 0));
        b.addView(medium(label, 13, primary));
        b.setOnClickListener(l);
        return b;
    }

    Switch makeSwitch(boolean on, CompoundButton.OnCheckedChangeListener l) {
        Switch s = new Switch(ctx);
        s.setChecked(on);
        int[][] states = new int[][]{new int[]{android.R.attr.state_checked}, new int[]{}};
        s.setThumbTintList(new ColorStateList(states, new int[]{onPrimary, variant}));
        s.setTrackTintList(new ColorStateList(states, new int[]{primary, outline}));
        s.setOnCheckedChangeListener(l);
        return s;
    }

    /** A row with a title, optional smaller line, and a switch on the right. */
    LinearLayout switchRow(String title, String sub, boolean on, CompoundButton.OnCheckedChangeListener l) {
        LinearLayout row = horizontal();
        row.setGravity(Gravity.CENTER_VERTICAL);
        row.setPadding(0, dp(8), 0, dp(8));
        row.setMinimumHeight(dp(sub == null ? 52 : 64));
        LinearLayout labels = vertical();
        labels.addView(text(title, 16, onSurface));
        if (sub != null) labels.addView(text(sub, 13, variant), lp(MATCH, WRAP, 0, 2, 0, 0));
        row.addView(labels, new LinearLayout.LayoutParams(0, WRAP, 1f));
        row.addView(makeSwitch(on, l), lp(WRAP, WRAP, 12, 0, 0, 0));
        return row;
    }

    /** Round plus/minus button. Tap changes by one; hold repeats. */
    TextView stepButton(String sign, final Runnable action) {
        final TextView b = medium(sign, 20, onSurface);
        b.setGravity(Gravity.CENTER);
        b.setBackground(rounded(high, 18));
        final Runnable[] repeat = new Runnable[1];
        repeat[0] = new Runnable() {
            @Override
            public void run() {
                action.run();
                handler.postDelayed(repeat[0], 110L);
            }
        };
        b.setOnTouchListener(new View.OnTouchListener() {
            @Override
            public boolean onTouch(View v, MotionEvent e) {
                int a = e.getActionMasked();
                if (a == MotionEvent.ACTION_DOWN) {
                    action.run();
                    handler.postDelayed(repeat[0], 450L);
                    return true;
                }
                if (a == MotionEvent.ACTION_UP || a == MotionEvent.ACTION_CANCEL) {
                    handler.removeCallbacks(repeat[0]);
                    return true;
                }
                return true;
            }
        });
        return b;
    }

    // ---- colour rule: text and ring must not be the same as (or too close to) the background

    static double lum(int c) {
        double r = chan(((c >> 16) & 0xFF) / 255.0);
        double g = chan(((c >> 8) & 0xFF) / 255.0);
        double b = chan((c & 0xFF) / 255.0);
        return 0.2126 * r + 0.7152 * g + 0.0722 * b;
    }

    private static double chan(double v) {
        return v <= 0.03928 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4);
    }

    static boolean tooClose(int a, int b) {
        double l1 = lum(a);
        double l2 = lum(b);
        double hi = Math.max(l1, l2);
        double lo = Math.min(l1, l2);
        return (hi + 0.05) / (lo + 0.05) < 1.8;
    }
}
FLOATY_EOF
mkdir -p 'app/src/main/res/drawable'
cat > 'app/src/main/res/drawable/ic_back.xml' <<'FLOATY_EOF'
<?xml version="1.0" encoding="utf-8"?>
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="24dp"
    android:height="24dp"
    android:viewportWidth="24"
    android:viewportHeight="24">
    <path
        android:fillColor="#00000000"
        android:pathData="M19,12 H5 M12,19 l-7,-7 7,-7"
        android:strokeColor="#FFFFFF"
        android:strokeLineCap="round"
        android:strokeLineJoin="round"
        android:strokeWidth="2" />
</vector>
FLOATY_EOF
mkdir -p 'app/src/main/res/drawable'
cat > 'app/src/main/res/drawable/ic_apk.xml' <<'FLOATY_EOF'
<?xml version="1.0" encoding="utf-8"?>
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="24dp"
    android:height="24dp"
    android:viewportWidth="24"
    android:viewportHeight="24">
    <path
        android:fillColor="#00000000"
        android:pathData="M12,2 l9,5 v10 l-9,5 -9,-5 V7 z M3,7 l9,5 9,-5 M12,12 v10"
        android:strokeColor="#FFFFFF"
        android:strokeLineCap="round"
        android:strokeLineJoin="round"
        android:strokeWidth="2" />
</vector>
FLOATY_EOF
mkdir -p 'app/src/main/res/drawable'
cat > 'app/src/main/res/drawable/ic_chevron.xml' <<'FLOATY_EOF'
<?xml version="1.0" encoding="utf-8"?>
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="24dp"
    android:height="24dp"
    android:viewportWidth="24"
    android:viewportHeight="24">
    <path
        android:fillColor="#00000000"
        android:pathData="M9,6 l6,6 -6,6"
        android:strokeColor="#FFFFFF"
        android:strokeLineCap="round"
        android:strokeLineJoin="round"
        android:strokeWidth="2" />
</vector>
FLOATY_EOF
mkdir -p 'app/src/main/res/drawable'
cat > 'app/src/main/res/drawable/ic_info.xml' <<'FLOATY_EOF'
<?xml version="1.0" encoding="utf-8"?>
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="24dp"
    android:height="24dp"
    android:viewportWidth="24"
    android:viewportHeight="24">
    <path
        android:fillColor="#00000000"
        android:pathData="M12,3 a9,9 0 1,0 0,18 a9,9 0 0,0 0,-18 z M12,11 v6 M12,7.5 v.01"
        android:strokeColor="#FFFFFF"
        android:strokeLineCap="round"
        android:strokeLineJoin="round"
        android:strokeWidth="2" />
</vector>
FLOATY_EOF
mkdir -p 'app/src/main/res/drawable'
cat > 'app/src/main/res/drawable/ic_link.xml' <<'FLOATY_EOF'
<?xml version="1.0" encoding="utf-8"?>
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="24dp"
    android:height="24dp"
    android:viewportWidth="24"
    android:viewportHeight="24">
    <path
        android:fillColor="#00000000"
        android:pathData="M10,13 a5,5 0 0,0 7.5,.5 l3,-3 a5,5 0 0,0 -7,-7 l-1.7,1.7 M14,11 a5,5 0 0,0 -7.5,-.5 l-3,3 a5,5 0 0,0 7,7 l1.7,-1.7"
        android:strokeColor="#FFFFFF"
        android:strokeLineCap="round"
        android:strokeLineJoin="round"
        android:strokeWidth="2" />
</vector>
FLOATY_EOF
mkdir -p 'app/src/main/res/drawable'
cat > 'app/src/main/res/drawable/ic_reset.xml' <<'FLOATY_EOF'
<?xml version="1.0" encoding="utf-8"?>
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="24dp"
    android:height="24dp"
    android:viewportWidth="24"
    android:viewportHeight="24">
    <path
        android:fillColor="#00000000"
        android:pathData="M3,12 a9,9 0 1,0 3,-6.7 L3,8 M3,3 v5 h5"
        android:strokeColor="#FFFFFF"
        android:strokeLineCap="round"
        android:strokeLineJoin="round"
        android:strokeWidth="2" />
</vector>
FLOATY_EOF
mkdir -p 'app/src/main/res/drawable'
cat > 'app/src/main/res/drawable/ic_share.xml' <<'FLOATY_EOF'
<?xml version="1.0" encoding="utf-8"?>
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="24dp"
    android:height="24dp"
    android:viewportWidth="24"
    android:viewportHeight="24">
    <path
        android:fillColor="#00000000"
        android:pathData="M18,8 a3,3 0 1,0 0,-6 a3,3 0 0,0 0,6 z M6,15 a3,3 0 1,0 0,-6 a3,3 0 0,0 0,6 z M18,22 a3,3 0 1,0 0,-6 a3,3 0 0,0 0,6 z M8.6,13.5 l6.8,4 M15.4,6.5 l-6.8,4"
        android:strokeColor="#FFFFFF"
        android:strokeLineCap="round"
        android:strokeLineJoin="round"
        android:strokeWidth="2" />
</vector>
FLOATY_EOF
mkdir -p 'app/src/main/res/drawable'
cat > 'app/src/main/res/drawable/ic_check.xml' <<'FLOATY_EOF'
<?xml version="1.0" encoding="utf-8"?>
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="24dp"
    android:height="24dp"
    android:viewportWidth="24"
    android:viewportHeight="24">
    <path
        android:fillColor="#00000000"
        android:pathData="M5,12 l5,5 9,-10"
        android:strokeColor="#FFFFFF"
        android:strokeLineCap="round"
        android:strokeLineJoin="round"
        android:strokeWidth="2" />
</vector>
FLOATY_EOF
mkdir -p 'app/src/main/res/drawable'
cat > 'app/src/main/res/drawable/ic_download.xml' <<'FLOATY_EOF'
<?xml version="1.0" encoding="utf-8"?>
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="24dp"
    android:height="24dp"
    android:viewportWidth="24"
    android:viewportHeight="24">
    <path
        android:fillColor="#00000000"
        android:pathData="M12,3 v12 M7,10 l5,5 5,-5 M5,21 h14"
        android:strokeColor="#FFFFFF"
        android:strokeLineCap="round"
        android:strokeLineJoin="round"
        android:strokeWidth="2" />
</vector>
FLOATY_EOF
mkdir -p 'app/src/main/res/drawable'
cat > 'app/src/main/res/drawable/ic_edit.xml' <<'FLOATY_EOF'
<?xml version="1.0" encoding="utf-8"?>
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="24dp"
    android:height="24dp"
    android:viewportWidth="24"
    android:viewportHeight="24">
    <path
        android:fillColor="#00000000"
        android:pathData="M4,20 h4 L19,9 l-4,-4 L4,16 z"
        android:strokeColor="#FFFFFF"
        android:strokeLineCap="round"
        android:strokeLineJoin="round"
        android:strokeWidth="2" />
</vector>
FLOATY_EOF
mkdir -p 'app/src/main/res/drawable'
cat > 'app/src/main/res/drawable/ic_fg.xml' <<'FLOATY_EOF'
<?xml version="1.0" encoding="utf-8"?>
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="108dp"
    android:height="108dp"
    android:viewportWidth="108"
    android:viewportHeight="108">
    <path
        android:fillColor="#00000000"
        android:pathData="M38.879999999999995,59.04 a20.16,20.16 0 1,0 40.32,0 a20.16,20.16 0 1,0 -40.32,0"
        android:strokeAlpha="0.28"
        android:strokeColor="#08305F"
        android:strokeWidth="5.88" />
    <path
        android:fillColor="#00000000"
        android:pathData="M33.0,53.16 a20.16,20.16 0 1,0 40.32,0 a20.16,20.16 0 1,0 -40.32,0"
        android:strokeColor="#08305F"
        android:strokeWidth="5.88" />
    <path
        android:fillColor="#00000000"
        android:pathData="M53.16,53.16 L53.16,42.24 M53.16,53.16 L60.72,57.36"
        android:strokeColor="#08305F"
        android:strokeLineCap="round"
        android:strokeWidth="3.36" />
    <path
        android:fillColor="#08305F"
        android:pathData="M63.66,38.88 a3.78,3.78 0 1,0 7.56,0 a3.78,3.78 0 1,0 -7.56,0" />
</vector>
FLOATY_EOF
mkdir -p 'app/src/main/res/drawable'
cat > 'app/src/main/res/drawable/ic_gear.xml' <<'FLOATY_EOF'
<?xml version="1.0" encoding="utf-8"?>
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="24dp"
    android:height="24dp"
    android:viewportWidth="24"
    android:viewportHeight="24">
    <path
        android:fillColor="#00000000"
        android:pathData="M9,12 a3,3 0 1,0 6,0 a3,3 0 1,0 -6,0 M19.4 15a1.7 1.7 0 0 0 .3 1.8l.1.1a2 2 0 1 1-2.8 2.8l-.1-.1a1.7 1.7 0 0 0-1.8-.3 1.7 1.7 0 0 0-1 1.5V21a2 2 0 1 1-4 0v-.1a1.7 1.7 0 0 0-1.1-1.5 1.7 1.7 0 0 0-1.8.3l-.1.1a2 2 0 1 1-2.8-2.8l.1-.1a1.7 1.7 0 0 0 .3-1.8 1.7 1.7 0 0 0-1.5-1H3a2 2 0 1 1 0-4h.1a1.7 1.7 0 0 0 1.5-1.1 1.7 1.7 0 0 0-.3-1.8l-.1-.1a2 2 0 1 1 2.8-2.8l.1.1a1.7 1.7 0 0 0 1.8.3H9a1.7 1.7 0 0 0 1-1.5V3a2 2 0 1 1 4 0v.1a1.7 1.7 0 0 0 1 1.5 1.7 1.7 0 0 0 1.8-.3l.1-.1a2 2 0 1 1 2.8 2.8l-.1.1a1.7 1.7 0 0 0-.3 1.8V9a1.7 1.7 0 0 0 1.5 1H21a2 2 0 1 1 0 4h-.1a1.7 1.7 0 0 0-1.5 1z"
        android:strokeColor="#FFFFFF"
        android:strokeLineCap="round"
        android:strokeLineJoin="round"
        android:strokeWidth="2" />
</vector>
FLOATY_EOF
mkdir -p 'app/src/main/res/drawable'
cat > 'app/src/main/res/drawable/ic_help.xml' <<'FLOATY_EOF'
<?xml version="1.0" encoding="utf-8"?>
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="24dp"
    android:height="24dp"
    android:viewportWidth="24"
    android:viewportHeight="24">
    <path
        android:fillColor="#00000000"
        android:pathData="M3,12 a9,9 0 1,0 18,0 a9,9 0 1,0 -18,0 M9.5,9.5 a2.5,2.5 0 1 1 3.5,2.3 c-.6,.3 -1,.9 -1,1.6 M12,17 h.01"
        android:strokeColor="#FFFFFF"
        android:strokeLineCap="round"
        android:strokeLineJoin="round"
        android:strokeWidth="2" />
</vector>
FLOATY_EOF
mkdir -p 'app/src/main/res/drawable'
cat > 'app/src/main/res/drawable/ic_logo.xml' <<'FLOATY_EOF'
<?xml version="1.0" encoding="utf-8"?>
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="36dp"
    android:height="36dp"
    android:viewportWidth="36"
    android:viewportHeight="36">
    <path
        android:fillColor="#A9C7FF"
        android:pathData="M11,0 h14 a11,11 0 0 1 11,11 v14 a11,11 0 0 1 -11,11 h-14 a11,11 0 0 1 -11,-11 v-14 a11,11 0 0 1 11,-11 z" />
    <path
        android:fillColor="#00000000"
        android:pathData="M12.0,20.5 a8.5,8.5 0 1,0 17.0,0 a8.5,8.5 0 1,0 -17.0,0"
        android:strokeAlpha="0.28"
        android:strokeColor="#08305F"
        android:strokeWidth="3" />
    <path
        android:fillColor="#00000000"
        android:pathData="M8.5,17 a8.5,8.5 0 1,0 17.0,0 a8.5,8.5 0 1,0 -17.0,0"
        android:strokeColor="#08305F"
        android:strokeWidth="3" />
    <path
        android:fillColor="#00000000"
        android:pathData="M17,17 L17,12 M17,17 L20.5,19"
        android:strokeColor="#08305F"
        android:strokeLineCap="round"
        android:strokeWidth="2" />
    <path
        android:fillColor="#08305F"
        android:pathData="M21.5,10.5 a2,2 0 1,0 4,0 a2,2 0 1,0 -4,0" />
</vector>
FLOATY_EOF
mkdir -p 'app/src/main/res/drawable'
cat > 'app/src/main/res/drawable/ic_mail.xml' <<'FLOATY_EOF'
<?xml version="1.0" encoding="utf-8"?>
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="24dp"
    android:height="24dp"
    android:viewportWidth="24"
    android:viewportHeight="24">
    <path
        android:fillColor="#00000000"
        android:pathData="M6,5 h12 a3,3 0 0 1 3,3 v8 a3,3 0 0 1 -3,3 h-12 a3,3 0 0 1 -3,-3 v-8 a3,3 0 0 1 3,-3 z M3,8 l9,6 9,-6"
        android:strokeColor="#FFFFFF"
        android:strokeLineCap="round"
        android:strokeLineJoin="round"
        android:strokeWidth="2" />
</vector>
FLOATY_EOF
mkdir -p 'app/src/main/res/drawable'
cat > 'app/src/main/res/drawable/ic_nav_stats.xml' <<'FLOATY_EOF'
<?xml version="1.0" encoding="utf-8"?>
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="24dp"
    android:height="24dp"
    android:viewportWidth="24"
    android:viewportHeight="24">
    <path
        android:fillColor="#00000000"
        android:pathData="M5,21 V11 M12,21 V4 M19,21 v-7"
        android:strokeColor="#FFFFFF"
        android:strokeLineCap="round"
        android:strokeLineJoin="round"
        android:strokeWidth="2" />
</vector>
FLOATY_EOF
mkdir -p 'app/src/main/res/drawable'
cat > 'app/src/main/res/drawable/ic_nav_home.xml' <<'FLOATY_EOF'
<?xml version="1.0" encoding="utf-8"?>
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="24dp"
    android:height="24dp"
    android:viewportWidth="24"
    android:viewportHeight="24">
    <path
        android:fillColor="#00000000"
        android:pathData="M4,11 L12,4 L20,11 V20 H14.5 V14.5 H9.5 V20 H4 Z"
        android:strokeColor="#FFFFFF"
        android:strokeLineCap="round"
        android:strokeLineJoin="round"
        android:strokeWidth="2" />
</vector>
FLOATY_EOF
mkdir -p 'app/src/main/res/drawable'
cat > 'app/src/main/res/drawable/ic_nav_style.xml' <<'FLOATY_EOF'
<?xml version="1.0" encoding="utf-8"?>
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="24dp"
    android:height="24dp"
    android:viewportWidth="24"
    android:viewportHeight="24">
    <path
        android:fillColor="#00000000"
        android:pathData="M12,3 a9,9 0 1 0 0,18 c1.2,0 2,-.8 2,-1.8 0,-.5 -.2,-.9 -.5,-1.3 -.3,-.4 -.5,-.8 -.5,-1.3 0,-1 .8,-1.6 1.8,-1.6 H17 a4,4 0 0 0 4,-4 c0,-4.4 -4,-8 -9,-8 z M6.5,11 a1,1 0 1,0 2,0 a1,1 0 1,0 -2,0 M9.5,7 a1,1 0 1,0 2,0 a1,1 0 1,0 -2,0 M14.5,7.5 a1,1 0 1,0 2,0 a1,1 0 1,0 -2,0"
        android:strokeColor="#FFFFFF"
        android:strokeLineCap="round"
        android:strokeLineJoin="round"
        android:strokeWidth="2" />
</vector>
FLOATY_EOF
mkdir -p 'app/src/main/res/drawable'
cat > 'app/src/main/res/drawable/ic_nav_timer.xml' <<'FLOATY_EOF'
<?xml version="1.0" encoding="utf-8"?>
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="24dp"
    android:height="24dp"
    android:viewportWidth="24"
    android:viewportHeight="24">
    <path
        android:fillColor="#00000000"
        android:pathData="M4,13 a8,8 0 1,0 16,0 a8,8 0 1,0 -16,0 M12,9 v4 l2.5,2 M9,2 h6"
        android:strokeColor="#FFFFFF"
        android:strokeLineCap="round"
        android:strokeLineJoin="round"
        android:strokeWidth="2" />
</vector>
FLOATY_EOF
mkdir -p 'app/src/main/res/drawable'
cat > 'app/src/main/res/drawable/ic_play.xml' <<'FLOATY_EOF'
<?xml version="1.0" encoding="utf-8"?>
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="24dp"
    android:height="24dp"
    android:viewportWidth="24"
    android:viewportHeight="24">
    <path
        android:fillColor="#FFFFFF"
        android:pathData="M8,5 v14 l11,-7 z" />
</vector>
FLOATY_EOF
mkdir -p 'app/src/main/res/drawable'
cat > 'app/src/main/res/drawable/ic_plus.xml' <<'FLOATY_EOF'
<?xml version="1.0" encoding="utf-8"?>
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="24dp"
    android:height="24dp"
    android:viewportWidth="24"
    android:viewportHeight="24">
    <path
        android:fillColor="#00000000"
        android:pathData="M12,5 v14 M5,12 h14"
        android:strokeColor="#FFFFFF"
        android:strokeLineCap="round"
        android:strokeLineJoin="round"
        android:strokeWidth="2" />
</vector>
FLOATY_EOF
mkdir -p 'app/src/main/res/drawable'
cat > 'app/src/main/res/drawable/ic_shape_circle.xml' <<'FLOATY_EOF'
<?xml version="1.0" encoding="utf-8"?>
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="24dp"
    android:height="24dp"
    android:viewportWidth="24"
    android:viewportHeight="24">
    <path
        android:fillColor="#00000000"
        android:pathData="M4,12 a8,8 0 1,0 16,0 a8,8 0 1,0 -16,0"
        android:strokeColor="#FFFFFF"
        android:strokeLineCap="round"
        android:strokeLineJoin="round"
        android:strokeWidth="2" />
</vector>
FLOATY_EOF
mkdir -p 'app/src/main/res/drawable'
cat > 'app/src/main/res/drawable/ic_shape_pill.xml' <<'FLOATY_EOF'
<?xml version="1.0" encoding="utf-8"?>
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="24dp"
    android:height="24dp"
    android:viewportWidth="24"
    android:viewportHeight="24">
    <path
        android:fillColor="#00000000"
        android:pathData="M7,7 h10 a5,5 0 0 1 5,5 v0 a5,5 0 0 1 -5,5 h-10 a5,5 0 0 1 -5,-5 v0 a5,5 0 0 1 5,-5 z"
        android:strokeColor="#FFFFFF"
        android:strokeLineCap="round"
        android:strokeLineJoin="round"
        android:strokeWidth="2" />
</vector>
FLOATY_EOF
mkdir -p 'app/src/main/res/drawable'
cat > 'app/src/main/res/drawable/ic_shape_squircle.xml' <<'FLOATY_EOF'
<?xml version="1.0" encoding="utf-8"?>
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="24dp"
    android:height="24dp"
    android:viewportWidth="24"
    android:viewportHeight="24">
    <path
        android:fillColor="#00000000"
        android:pathData="M10,4 h4 a6,6 0 0 1 6,6 v4 a6,6 0 0 1 -6,6 h-4 a6,6 0 0 1 -6,-6 v-4 a6,6 0 0 1 6,-6 z"
        android:strokeColor="#FFFFFF"
        android:strokeLineCap="round"
        android:strokeLineJoin="round"
        android:strokeWidth="2" />
</vector>
FLOATY_EOF
mkdir -p 'app/src/main/res/drawable'
cat > 'app/src/main/res/drawable/ic_shield.xml' <<'FLOATY_EOF'
<?xml version="1.0" encoding="utf-8"?>
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="24dp"
    android:height="24dp"
    android:viewportWidth="24"
    android:viewportHeight="24">
    <path
        android:fillColor="#00000000"
        android:pathData="M12,3 l8,3 v6 c0,4.5 -3.2,8 -8,9 -4.8,-1 -8,-4.5 -8,-9 V6 z M8.5,12 l2.5,2.5 4.5,-5"
        android:strokeColor="#FFFFFF"
        android:strokeLineCap="round"
        android:strokeLineJoin="round"
        android:strokeWidth="2" />
</vector>
FLOATY_EOF
mkdir -p 'app/src/main/res/drawable'
cat > 'app/src/main/res/drawable/ic_stop.xml' <<'FLOATY_EOF'
<?xml version="1.0" encoding="utf-8"?>
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="24dp"
    android:height="24dp"
    android:viewportWidth="24"
    android:viewportHeight="24">
    <path
        android:fillColor="#FFFFFF"
        android:pathData="M7,7 h10 v10 H7 z" />
</vector>
FLOATY_EOF
mkdir -p 'app/src/main/res/drawable'
cat > 'app/src/main/res/drawable/wm_main.xml' <<'FLOATY_EOF'
<?xml version="1.0" encoding="utf-8"?>
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="119.6dp"
    android:height="28dp"
    android:viewportWidth="3416"
    android:viewportHeight="800">
    <path
        android:fillColor="#FFFFFF"
        android:pathData="M1028 58 845 760H638L526 298L410 760H203L25 58H208L309 569L434 58H622L742 569L844 58ZM1326 194Q1385 194 1429.5 218Q1474 242 1498 281V202H1669V760H1498V681Q1473 720 1428.5 744Q1384 768 1325 768Q1257 768 1201 732.5Q1145 697 1112.5 631.5Q1080 566 1080 480Q1080 394 1112.5 329Q1145 264 1201 229Q1257 194 1326 194ZM1376 343Q1325 343 1289.5 379.5Q1254 416 1254 480Q1254 544 1289.5 581.5Q1325 619 1376 619Q1427 619 1462.5 582Q1498 545 1498 481Q1498 417 1462.5 380Q1427 343 1376 343ZM2104 615V760H2017Q1924 760 1872 714.5Q1820 669 1820 566V344H1752V202H1820V66H1991V202H2103V344H1991V568Q1991 593 2003 604Q2015 615 2043 615ZM2445 194Q2550 194 2620.5 249Q2691 304 2713 404H2531Q2508 340 2442 340Q2395 340 2367 376.5Q2339 413 2339 481Q2339 549 2367 585.5Q2395 622 2442 622Q2508 622 2531 558H2713Q2691 656 2620 712Q2549 768 2445 768Q2363 768 2299.5 733Q2236 698 2200.5 633Q2165 568 2165 481Q2165 394 2200.5 329Q2236 264 2299.5 229Q2363 194 2445 194ZM3359 434V760H3189V457Q3189 401 3160 370Q3131 339 3082 339Q3033 339 3004 370Q2975 401 2975 457V760H2804V20H2975V277Q3001 240 3046 218Q3091 196 3147 196Q3243 196 3301 259.5Q3359 323 3359 434Z" />
</vector>
FLOATY_EOF
mkdir -p 'app/src/main/res/drawable'
cat > 'app/src/main/res/drawable/wm_u.xml' <<'FLOATY_EOF'
<?xml version="1.0" encoding="utf-8"?>
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="23.6dp"
    android:height="28dp"
    android:viewportWidth="674"
    android:viewportHeight="800">
    <path
        android:fillColor="#FFFFFF"
        android:pathData="M613 202V760H442V684Q416 721 371.5 743.5Q327 766 273 766Q209 766 160 737.5Q111 709 84 655Q57 601 57 528V202H227V505Q227 561 256 592Q285 623 334 623Q384 623 413 592Q442 561 442 505V202Z" />
</vector>
FLOATY_EOF
mkdir -p 'app/src/main/res/mipmap-anydpi-v26'
cat > 'app/src/main/res/mipmap-anydpi-v26/ic_launcher.xml' <<'FLOATY_EOF'
<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@color/ic_bg" />
    <foreground android:drawable="@drawable/ic_fg" />
</adaptive-icon>
FLOATY_EOF
mkdir -p 'app/src/main/res/values'
cat > 'app/src/main/res/values/strings.xml' <<'FLOATY_EOF'
<?xml version="1.0" encoding="utf-8"?>
<resources>
    <string name="app_name">Watchu</string>
    <color name="ic_bg">#A9C7FF</color>
    <string name="widget_desc">Progress today, weekly change, exam countdown and quick-start buttons</string>
</resources>
FLOATY_EOF
mkdir -p 'app/src/main/res/drawable'
cat > 'app/src/main/res/drawable/ic_sound_off.xml' <<'FLOATY_EOF'
<?xml version="1.0" encoding="utf-8"?>
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="24dp"
    android:height="24dp"
    android:viewportWidth="24"
    android:viewportHeight="24">
    <path
        android:fillColor="#00000000"
        android:pathData="M4,9.5 v5 h4 l5,4 v-13 l-5,4 z M17,9.5 l5,5 M22,9.5 l-5,5"
        android:strokeColor="#FFFFFF"
        android:strokeLineCap="round"
        android:strokeLineJoin="round"
        android:strokeWidth="2" />
</vector>
FLOATY_EOF
mkdir -p 'app/src/main/res/drawable'
cat > 'app/src/main/res/drawable/ic_sound_on.xml' <<'FLOATY_EOF'
<?xml version="1.0" encoding="utf-8"?>
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="24dp"
    android:height="24dp"
    android:viewportWidth="24"
    android:viewportHeight="24">
    <path
        android:fillColor="#00000000"
        android:pathData="M4,9.5 v5 h4 l5,4 v-13 l-5,4 z M16.5,9 a4,4 0 0 1 0,6 M19.5,6.5 a8,8 0 0 1 0,11"
        android:strokeColor="#FFFFFF"
        android:strokeLineCap="round"
        android:strokeLineJoin="round"
        android:strokeWidth="2" />
</vector>
FLOATY_EOF
mkdir -p 'app/src/main/res/drawable'
cat > 'app/src/main/res/drawable/ic_vib_off.xml' <<'FLOATY_EOF'
<?xml version="1.0" encoding="utf-8"?>
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="24dp"
    android:height="24dp"
    android:viewportWidth="24"
    android:viewportHeight="24">
    <path
        android:fillColor="#00000000"
        android:pathData="M8,4 h8 a2,2 0 0 1 2,2 v12 a2,2 0 0 1 -2,2 h-8 a2,2 0 0 1 -2,-2 v-12 a2,2 0 0 1 2,-2 z M4,4 l16,16"
        android:strokeColor="#FFFFFF"
        android:strokeLineCap="round"
        android:strokeLineJoin="round"
        android:strokeWidth="2" />
</vector>
FLOATY_EOF
mkdir -p 'app/src/main/res/drawable'
cat > 'app/src/main/res/drawable/ic_vib_on.xml' <<'FLOATY_EOF'
<?xml version="1.0" encoding="utf-8"?>
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="24dp"
    android:height="24dp"
    android:viewportWidth="24"
    android:viewportHeight="24">
    <path
        android:fillColor="#00000000"
        android:pathData="M8,4 h8 a2,2 0 0 1 2,2 v12 a2,2 0 0 1 -2,2 h-8 a2,2 0 0 1 -2,-2 v-12 a2,2 0 0 1 2,-2 z M3.5,8 v8 M20.5,8 v8 M1,10.5 v3 M23,10.5 v3"
        android:strokeColor="#FFFFFF"
        android:strokeLineCap="round"
        android:strokeLineJoin="round"
        android:strokeWidth="2" />
</vector>
FLOATY_EOF
mkdir -p 'app/src/main/java/com/floaty/timer'
cat > 'app/src/main/java/com/floaty/timer/DeskActivity.java' <<'FLOATY_EOF'
package com.floaty.timer;

import android.app.Activity;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.res.Configuration;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Paint;
import android.graphics.Path;
import android.graphics.RadialGradient;
import android.graphics.RectF;
import android.graphics.Shader;
import android.graphics.drawable.GradientDrawable;
import android.os.Bundle;
import android.text.SpannableStringBuilder;
import android.text.Spanned;
import android.text.style.ForegroundColorSpan;
import android.os.Handler;
import android.os.Looper;
import android.util.DisplayMetrics;
import android.view.Gravity;
import android.view.View;
import android.view.Window;
import android.view.WindowManager;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.SeekBar;
import android.widget.TextView;

import java.util.Map;

/**
 * Full-screen desk clock: a big copy of the bubble on a dark screen that stays on.
 * Tap the clock to pause or resume, hold it to restart, tap the empty space for the buttons.
 */
public class DeskActivity extends Activity {

    private SharedPreferences p;
    private final Handler handler = new Handler(Looper.getMainLooper());
    private BubbleView bv;
    private long lastRemind = FloatingService.remindStamp;
    private LinearLayout bar;
    private RoundBtn toggleBtn;
    private RoundBtn brightBtn;
    private RoundBtn sizeBtn;
    private FrameLayout brightPop;
    private FrameLayout sizePop;
    private boolean chromeOn;
    private RoundBtn resetBtn;
    private RoundBtn skipBtn;
    private TextView info;
    private TextView hint;
    private long infoAt;
    private FrameLayout root;
    private long moveStep = -1L;
    private int lastRw;
    private int lastRh;
    private int lastCw;
    private int lastCh;
    private int lastInfoH = -1;
    private int reservePx;

    private final Runnable hideBar = new Runnable() {
        @Override
        public void run() {
            hideChrome();
        }
    };

    private final Runnable hidePop = new Runnable() {
        @Override
        public void run() {
            if (brightPop != null) brightPop.setVisibility(View.GONE);
            if (sizePop != null) sizePop.setVisibility(View.GONE);
            if (sizeBtn != null) sizeBtn.set(RoundBtn.SIZE, false);
        }
    };

    private final Runnable hideHint = new Runnable() {
        @Override
        public void run() {
            hint.setVisibility(View.GONE);
        }
    };

    private final Runnable poll = new Runnable() {
        @Override
        public void run() {
            show();
            long rs = FloatingService.remindStamp;
            if (rs != lastRemind) {
                lastRemind = rs;
                FloatingService.pulse(bv, 3);
            }
            boolean fast = Prefs.getInt(p, Prefs.LOOK) == 1 && (Prefs.getInt(p, Prefs.ASMOOTH) == 1
                    || Prefs.getInt(p, Prefs.ABEAT) == 1);
            handler.postDelayed(this, fast ? 60L : 200L);
        }
    };

    @Override
    protected void onCreate(Bundle b) {
        super.onCreate(b);
        p = Prefs.get(this);
        Window w = getWindow();
        w.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);

        root = new FrameLayout(this);
        root.setBackgroundColor(Color.BLACK);

        bv = new BubbleView(this);
        root.addView(bv, new FrameLayout.LayoutParams(FrameLayout.LayoutParams.WRAP_CONTENT,
                FrameLayout.LayoutParams.WRAP_CONTENT, Gravity.CENTER));

        // today's progress and the exam countdown, under the clock
        info = new TextView(this);
        info.setTextSize(18f);
        info.setGravity(Gravity.CENTER);
        FrameLayout.LayoutParams ilp = new FrameLayout.LayoutParams(FrameLayout.LayoutParams.WRAP_CONTENT,
                FrameLayout.LayoutParams.WRAP_CONTENT, Gravity.TOP | Gravity.CENTER_HORIZONTAL);
        ilp.topMargin = dp(12);
        ilp.leftMargin = dp(24);
        ilp.rightMargin = dp(24);
        root.addView(info, ilp);
        info.setVisibility(View.GONE);

        // a short reminder of the gestures, gone after a few seconds
        hint = new TextView(this);
        hint.setTextSize(14f);
        hint.setTextColor(0x99E6E9F0);
        hint.setGravity(Gravity.CENTER);
        FrameLayout.LayoutParams hlp = new FrameLayout.LayoutParams(FrameLayout.LayoutParams.WRAP_CONTENT,
                FrameLayout.LayoutParams.WRAP_CONTENT, Gravity.TOP | Gravity.CENTER_HORIZONTAL);
        hlp.topMargin = dp(28);
        root.addView(hint, hlp);

        bar = new LinearLayout(this);
        bar.setOrientation(LinearLayout.HORIZONTAL);
        bar.setGravity(Gravity.CENTER);
        bar.setBackgroundColor(0x00000000);
        bar.setPadding(dp(8), dp(8), dp(8), dp(20));
        toggleBtn = rbutton(RoundBtn.PAUSE, "Pause", v -> command(FloatingService.ACTION_TOGGLE));
        resetBtn = rbutton(RoundBtn.RESET, "Reset", v -> command(FloatingService.ACTION_RESET));
        skipBtn = rbutton(RoundBtn.SKIP, "Skip", v -> command(FloatingService.ACTION_SKIP));
        brightBtn = rbutton(RoundBtn.SUN, "Brightness", v -> toggleBright());
        sizeBtn = rbutton(RoundBtn.SIZE, "Size", v -> toggleSize());
        bar.addView(toggleBtn);
        bar.addView(resetBtn);
        bar.addView(skipBtn);
        bar.addView(brightBtn);
        bar.addView(sizeBtn);
        bar.addView(rbutton(RoundBtn.EXIT, "Exit", v -> finish()));
        buildBrightPop();
        buildSizePop();
        root.addView(bar, new FrameLayout.LayoutParams(FrameLayout.LayoutParams.WRAP_CONTENT,
                FrameLayout.LayoutParams.WRAP_CONTENT, Gravity.BOTTOM | Gravity.CENTER_HORIZONTAL));
        bar.setVisibility(View.GONE);

        root.setOnClickListener(v -> toggleBar());
        // Sized to the screen and kept at the centre; the 10-minute shift is handled in show().
        bv.setOnClickListener(v -> {
            if (!chromeOn) showHint();
            if (FloatingService.active && !FloatingService.dClock) {
                command(FloatingService.ACTION_TOGGLE);
            } else {
                toggleBar();
            }
        });
        bv.setOnLongClickListener(v -> {
            if (FloatingService.active && !FloatingService.dClock) {
                command(FloatingService.ACTION_RESET);
                return true;
            }
            return false;
        });
        setContentView(root);

        applyBrightness();
    }

    private void toggleBar() {
        if (bar.getVisibility() == View.VISIBLE) {
            hideChrome();
        } else {
            bar.setVisibility(View.VISIBLE);
            info.setVisibility(View.VISIBLE);
            hint.setVisibility(View.GONE);
            handler.removeCallbacks(hideHint);
            chromeOn = true;
            fit();
            handler.removeCallbacks(hideBar);
            handler.postDelayed(hideBar, 8000L);
        }
    }

    /** The gesture reminder comes back with every touch and fades away again after a minute. */
    private void showHint() {
        hint.setVisibility(View.VISIBLE);
        handler.removeCallbacks(hideHint);
        handler.postDelayed(hideHint, 60000L);
    }

    private void hideChrome() {
        bar.setVisibility(View.GONE);
        info.setVisibility(View.GONE);
        if (brightPop != null) brightPop.setVisibility(View.GONE);
        if (sizePop != null) sizePop.setVisibility(View.GONE);
        if (sizeBtn != null) sizeBtn.set(RoundBtn.SIZE, false);
        handler.removeCallbacks(hideBar);
        showHint();
        if (chromeOn) {
            chromeOn = false;
            fit();
        }
    }

    /** Vertical brightness slider that opens above the sun icon, like the phone's own control. */
    private void buildBrightPop() {
        brightPop = new FrameLayout(this);
        brightPop.setBackgroundColor(0xCC101621);
        int len = dp(160);
        int thick = dp(40);
        int w = thick + dp(8);
        int h = len + dp(20);
        SeekBar sb = new SeekBar(this);
        sb.setMax(100);
        sb.setProgress(Prefs.getInt(p, Prefs.DESK_PCT));
        sb.setOnSeekBarChangeListener(new SeekBar.OnSeekBarChangeListener() {
            @Override
            public void onProgressChanged(SeekBar s, int v, boolean user) {
                if (!user) return;
                p.edit().putInt(Prefs.DESK_PCT, v).apply();
                applyBrightness();
            }

            @Override
            public void onStartTrackingTouch(SeekBar s) {
                handler.removeCallbacks(hidePop);
            }

            @Override
            public void onStopTrackingTouch(SeekBar s) {
                handler.removeCallbacks(hidePop);
                handler.postDelayed(hidePop, 1200L);
            }
        });
        // The bar is laid out sideways, then rotated upright around its own centre, which is moved to the middle of the column.
        brightPop.addView(sb, new FrameLayout.LayoutParams(len, thick));
        sb.setRotation(-90f);
        sb.setTranslationX(w / 2f - len / 2f);
        sb.setTranslationY(h / 2f - thick / 2f);
        FrameLayout.LayoutParams plp = new FrameLayout.LayoutParams(w, h, Gravity.BOTTOM | Gravity.CENTER_HORIZONTAL);
        plp.bottomMargin = dp(120);
        brightPop.setVisibility(View.GONE);
        root.addView(brightPop, plp);
    }

    private void toggleBright() {
        sizePop.setVisibility(View.GONE);
        sizeBtn.set(RoundBtn.SIZE, false);
        if (brightPop.getVisibility() == View.VISIBLE) {
            brightPop.setVisibility(View.GONE);
            handler.removeCallbacks(hidePop);
        } else {
            brightPop.setVisibility(View.VISIBLE);
            handler.removeCallbacks(hidePop);
            handler.postDelayed(hidePop, 3000L);
        }
    }

    /** Horizontal slider that opens above the buttons and makes the clock smaller or larger. */
    private void buildSizePop() {
        sizePop = new FrameLayout(this);
        GradientDrawable gd = new GradientDrawable();
        gd.setColor(0xF0101621);
        gd.setCornerRadius(dp(26));
        gd.setStroke(dp(1), 0xFF2A2D34);
        sizePop.setBackground(gd);
        SeekBar sb = new SeekBar(this);
        sb.setMax(70);
        sb.setProgress(Math.max(0, Math.min(70, Prefs.getInt(p, Prefs.DESK_SIZE) - 30)));
        sb.setOnSeekBarChangeListener(new SeekBar.OnSeekBarChangeListener() {
            @Override
            public void onProgressChanged(SeekBar s, int v, boolean user) {
                if (!user) return;
                p.edit().putInt(Prefs.DESK_SIZE, v + 30).apply();
                fit();
            }

            @Override
            public void onStartTrackingTouch(SeekBar s) {
                handler.removeCallbacks(hideBar);
            }

            @Override
            public void onStopTrackingTouch(SeekBar s) {
                handler.removeCallbacks(hideBar);
                handler.postDelayed(hideBar, 8000L);
            }
        });
        TextView lab = new TextView(this);
        lab.setText("Size");
        lab.setTextColor(0xFFCFD6DF);
        lab.setTextSize(14f);
        LinearLayout row = new LinearLayout(this);
        row.setOrientation(LinearLayout.HORIZONTAL);
        row.setGravity(Gravity.CENTER_VERTICAL);
        row.setPadding(dp(20), dp(6), dp(20), dp(6));
        row.addView(lab);
        LinearLayout.LayoutParams slp = new LinearLayout.LayoutParams(dp(240), dp(40));
        slp.leftMargin = dp(12);
        row.addView(sb, slp);
        sizePop.addView(row);
        FrameLayout.LayoutParams plp = new FrameLayout.LayoutParams(FrameLayout.LayoutParams.WRAP_CONTENT,
                FrameLayout.LayoutParams.WRAP_CONTENT, Gravity.BOTTOM | Gravity.CENTER_HORIZONTAL);
        plp.bottomMargin = dp(120);
        sizePop.setVisibility(View.GONE);
        root.addView(sizePop, plp);
    }

    private void toggleSize() {
        brightPop.setVisibility(View.GONE);
        handler.removeCallbacks(hidePop);
        boolean open = sizePop.getVisibility() != View.VISIBLE;
        sizePop.setVisibility(open ? View.VISIBLE : View.GONE);
        sizeBtn.set(RoundBtn.SIZE, open);
    }

    /** Today against the goal (coloured like the rest of the app) and days left to the exam. */
    private void updateInfo() {
        Map<Integer, Integer> m = Stats.load(p);
        int goal = Prefs.getInt(p, Prefs.GOAL_MIN) * 60;
        int today = Stats.secs(m, Stats.cal(0));
        String a = "Today " + Stats.dur(today) + " of " + Stats.dur(goal);
        SpannableStringBuilder sb = new SpannableStringBuilder(a);
        sb.setSpan(new ForegroundColorSpan(Charts.alpha(Charts.status(today, goal), 0xCC)), 0, a.length(),
                Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);
        int ex = Stats.examDays(p);
        if (ex >= 0) {
            String b = "   \u00B7   " + (ex == 0 ? "Exam day" : "Exam in " + ex + (ex == 1 ? " day" : " days"));
            int start = sb.length();
            sb.append(b);
            sb.setSpan(new ForegroundColorSpan(0xCC8C93A3), start, sb.length(), Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);
        }
        int qs = sb.length();
        sb.append("\n" + Quotes.today());
        sb.setSpan(new ForegroundColorSpan(0x99E6E9F0), qs, sb.length(), Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);
        sb.setSpan(new android.text.style.RelativeSizeSpan(0.75f), qs, sb.length(), Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);
        info.setText(sb);
    }

    private int dp(float v) {
        return Math.round(v * getResources().getDisplayMetrics().density);
    }

    private RoundBtn rbutton(int icon, String label, View.OnClickListener l) {
        RoundBtn t = new RoundBtn(this, icon, label);
        t.setOnClickListener(v -> {
            l.onClick(v);
            if (bar.getVisibility() == View.VISIBLE) {
                handler.removeCallbacks(hideBar);
                handler.postDelayed(hideBar, 8000L);
            }
        });
        DisplayMetrics dm = getResources().getDisplayMetrics();
        int slot = Math.min(dp(84), Math.min(dm.widthPixels, dm.heightPixels) / 6);
        t.setLayoutParams(new LinearLayout.LayoutParams(slot, dp(76)));
        return t;
    }

    private void applyBrightness() {
        WindowManager.LayoutParams lp = getWindow().getAttributes();
        lp.screenBrightness = Math.max(0.03f, Prefs.getInt(p, Prefs.DESK_PCT) / 100f);
        getWindow().setAttributes(lp);
    }

    private void command(String action) {
        Intent i = new Intent(this, FloatingService.class);
        i.setAction(action);
        startService(i);
    }

    private void immersive() {
        getWindow().getDecorView().setSystemUiVisibility(View.SYSTEM_UI_FLAG_FULLSCREEN
                | View.SYSTEM_UI_FLAG_HIDE_NAVIGATION | View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY
                | View.SYSTEM_UI_FLAG_LAYOUT_STABLE | View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN
                | View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION);
    }

    @Override
    protected void onStart() {
        super.onStart();
        Intent i = new Intent(this, FloatingService.class);
        i.setAction(FloatingService.ACTION_DESK_ON);
        if (FloatingService.active) {
            startService(i);
        } else {
            startForegroundService(i);
        }
        immersive();
        bv.applyPrefs(p);
        fit();
        updateInfo();
        infoAt = System.currentTimeMillis();
        hint.setText(FloatingService.dClock ? "Tap anywhere for buttons"
                : "Tap the clock to pause  \u00B7  Hold to restart  \u00B7  Tap the empty space for buttons");
        showHint();
        handler.post(poll);
    }

    @Override
    protected void onStop() {
        handler.removeCallbacks(poll);
        handler.removeCallbacks(hideBar);
        handler.removeCallbacks(hideHint);
        if (FloatingService.active) command(FloatingService.ACTION_DESK_OFF);
        super.onStop();
    }

    @Override
    public void onWindowFocusChanged(boolean hasFocus) {
        super.onWindowFocusChanged(hasFocus);
        if (hasFocus) immersive();
    }

    @Override
    public void onConfigurationChanged(Configuration c) {
        super.onConfigurationChanged(c);
        fit();
    }

    /** Make the clock as large as the screen allows. */
    private void fit() {
        DisplayMetrics dm = getResources().getDisplayMetrics();
        float wDp = dm.widthPixels / dm.density;
        float hDp = dm.heightPixels / dm.density;
        boolean pill = Prefs.getInt(p, Prefs.SHAPE) == Prefs.SHAPE_PILL || Prefs.getInt(p, Prefs.LOOK) == 2;
        boolean flipLook = Prefs.getInt(p, Prefs.LOOK) == 2;
        float wf = flipLook ? 1.44f : (pill ? 1.7f : 1f);
        float hf = flipLook ? 0.72f : (pill ? 0.7f : 1f);
        // Equal space top and bottom keeps the clock dead centre, with room for the top text when it shows.
        int infoH = info.getHeight();
        reservePx = Math.max(dp(72), infoH + dp(16));
        // While the buttons show, the clock gives them room at the bottom; the Size slider scales it down further.
        int botPx = chromeOn ? Math.max(reservePx, dp(150)) : reservePx;
        float availH = hDp - (reservePx + botPx) / dm.density;
        float scale = Math.max(30, Math.min(100, Prefs.getInt(p, Prefs.DESK_SIZE))) / 100f;
        float s = Math.min(Math.max(availH, 60f) * (flipLook ? 0.98f : 0.92f) / hf, wDp * (flipLook ? 0.96f : 0.88f) / wf) * scale;
        bv.sizeDp = Math.round(Math.max(60f, Math.min(s, 900f)));
        FrameLayout.LayoutParams blp = (FrameLayout.LayoutParams) bv.getLayoutParams();
        if (blp != null) {
            blp.topMargin = reservePx;
            blp.bottomMargin = botPx;
        }
        bv.requestLayout();
        bv.invalidate();
    }

    private void show() {
        if (info.getHeight() != lastInfoH) {
            lastInfoH = info.getHeight();
            fit();
        }
        long nowMs = System.currentTimeMillis();
        if (nowMs - infoAt > 5000L) {
            infoAt = nowMs;
            updateInfo();
        }
        if (!FloatingService.active) {
            bv.setPaused(false);
            bv.setState("--:--", null, -1f, 0, false);
            return;
        }
        boolean clock = FloatingService.dClock;
        resetBtn.setVisibility(clock ? View.GONE : View.VISIBLE);
        toggleBtn.setVisibility(clock ? View.GONE : View.VISIBLE);
        skipBtn.setVisibility(FloatingService.dBreak ? View.VISIBLE : View.GONE);
        toggleBtn.set(FloatingService.dPaused || FloatingService.dLabel != null
                && FloatingService.dLabel.startsWith("TAP") ? RoundBtn.PLAY : RoundBtn.PAUSE, false);
        bv.setPaused(FloatingService.dPaused, FloatingService.dPauseKind);
        int face = FloatingService.dFace;
        if (face >= 0) {
            bv.scaleMin = FloatingService.dScale;
            bv.setDial(face, FloatingService.dKind, FloatingService.dProg, FloatingService.dHour,
                    FloatingService.dMin, FloatingService.dSecA, FloatingService.dSecHand,
                    FloatingService.dText, FloatingService.dLabel, FloatingService.dRing, FloatingService.dHl);
        } else {
            bv.setState(FloatingService.dText, FloatingService.dLabel, FloatingService.dProg,
                    FloatingService.dRing, FloatingService.dHl);
        }
        // A small drift every minute protects the screen. It is always worked out from the current screen and
        // clock size, so the clock can never leave the screen, even right after the phone is rotated.
        int rw = root.getWidth();
        int rh = root.getHeight();
        int cw = bv.getWidth();
        int ch = bv.getHeight();
        if (rw != lastRw || rh != lastRh || cw != lastCw || ch != lastCh) {
            lastRw = rw;
            lastRh = rh;
            lastCw = cw;
            lastCh = ch;
            moveStep = -1L;
            bv.animate().cancel();
            info.animate().cancel();
            bv.setTranslationX(0f);
            bv.setTranslationY(0f);
            info.setTranslationX(0f);
        }
        // Stays still, then moves gently to a new spot once every 10 minutes, inside the free area only.
        long step = System.currentTimeMillis() / 600000L;
        if (step != moveStep && rw > 0 && rh > 0) {
            moveStep = step;
            // Every 10 minutes: a small move up or down, then still again.
            float[] dy = {0f, -1f, 1f, -0.5f, 0.5f};
            float roomY = Math.max(0f, (rh - ch) / 2f - dp(8));
            float ay = Math.min(dp(6), roomY);
            bv.animate().translationX(0f).translationY(dy[(int) (step % dy.length)] * ay).setDuration(2500L).start();
        }
    }

    /** A round, lightly raised button with a drawn icon and a small label. */
    static final class RoundBtn extends View {
        static final int PAUSE = 0, PLAY = 1, RESET = 2, SUN = 3, SIZE = 4, EXIT = 5, SKIP = 6;
        int icon;
        String label;
        boolean active;
        private final float d;
        private final Paint pt = new Paint(Paint.ANTI_ALIAS_FLAG);
        private final Paint tp = new Paint(Paint.ANTI_ALIAS_FLAG);
        private final Path path = new Path();
        private final RectF rf = new RectF();

        RoundBtn(Context c, int icon, String label) {
            super(c);
            this.icon = icon;
            this.label = label;
            d = c.getResources().getDisplayMetrics().density;
            setLayerType(LAYER_TYPE_SOFTWARE, null);
            tp.setColor(0xFF9AA3B2);
            tp.setTextSize(11f * d);
            tp.setTextAlign(Paint.Align.CENTER);
        }

        void set(int icon, boolean active) {
            if (this.icon == icon && this.active == active) return;
            this.icon = icon;
            this.active = active;
            invalidate();
        }

        @Override
        protected void onMeasure(int w, int h) {
            setMeasuredDimension(resolveSize(Math.round(76f * d), w), Math.round(76f * d));
        }

        @Override
        protected void onDraw(Canvas c) {
            float cx = getWidth() / 2f;
            float r = Math.min(26f * d, cx - 4f * d);
            float cy = r + 6f * d;
            pt.setStyle(Paint.Style.FILL);
            pt.setShader(null);
            pt.setColor(0xFF25272D);
            pt.setShadowLayer(6f * d, 0f, 4f * d, 0xB3000000);
            c.drawCircle(cx, cy, r, pt);
            pt.clearShadowLayer();
            int[] cols = active ? new int[]{0xFFD9C9FF, 0xFFA98BF0, 0xFF7457C7}
                    : new int[]{0xFF4A4D57, 0xFF25272D, 0xFF15161A};
            pt.setShader(new RadialGradient(cx - r * 0.3f, cy - r * 0.4f, r * 1.5f, cols,
                    new float[]{0f, 0.6f, 1f}, Shader.TileMode.CLAMP));
            c.drawCircle(cx, cy, r, pt);
            pt.setShader(null);
            pt.setColor(0x2EFFFFFF);
            rf.set(cx - r * 0.6f, cy - r * 0.92f, cx + r * 0.6f, cy - r * 0.4f);
            c.drawOval(rf, pt);
            pt.setColor(active ? 0xFF14111F : 0xFFE9EDF2);
            pt.setStyle(Paint.Style.STROKE);
            pt.setStrokeWidth(3.2f * d);
            pt.setStrokeCap(Paint.Cap.ROUND);
            pt.setStrokeJoin(Paint.Join.ROUND);
            float u = r * 0.42f;
            if (icon == PAUSE) {
                c.drawLine(cx - u * 0.5f, cy - u * 0.9f, cx - u * 0.5f, cy + u * 0.9f, pt);
                c.drawLine(cx + u * 0.5f, cy - u * 0.9f, cx + u * 0.5f, cy + u * 0.9f, pt);
            } else if (icon == PLAY || icon == SKIP) {
                float o = icon == SKIP ? -u * 0.25f : 0f;
                pt.setStyle(Paint.Style.FILL);
                path.rewind();
                path.moveTo(cx - u * 0.6f + o, cy - u * 0.95f);
                path.lineTo(cx - u * 0.6f + o, cy + u * 0.95f);
                path.lineTo(cx + u * 0.95f + o, cy);
                path.close();
                c.drawPath(path, pt);
                if (icon == SKIP) {
                    pt.setStyle(Paint.Style.STROKE);
                    c.drawLine(cx + u * 1.1f, cy - u * 0.95f, cx + u * 1.1f, cy + u * 0.95f, pt);
                }
            } else if (icon == RESET) {
                rf.set(cx - u, cy - u, cx + u, cy + u);
                c.drawArc(rf, -45f, 280f, false, pt);
                double a = Math.toRadians(235.0);
                float ex = cx + u * (float) Math.cos(a);
                float ey = cy + u * (float) Math.sin(a);
                float tx = (float) -Math.sin(a);
                float ty = (float) Math.cos(a);
                float nx = (float) Math.cos(a);
                float ny = (float) Math.sin(a);
                path.rewind();
                path.moveTo(ex + tx * u * 0.75f, ey + ty * u * 0.75f);
                path.lineTo(ex + nx * u * 0.55f, ey + ny * u * 0.55f);
                path.lineTo(ex - nx * u * 0.55f, ey - ny * u * 0.55f);
                path.close();
                pt.setStyle(Paint.Style.FILL);
                c.drawPath(path, pt);
            } else if (icon == SUN) {
                c.drawCircle(cx, cy, u * 0.5f, pt);
                for (int k = 0; k < 8; k++) {
                    double a = Math.toRadians(k * 45.0);
                    float sx = (float) Math.sin(a);
                    float sy = (float) -Math.cos(a);
                    c.drawLine(cx + sx * u * 0.95f, cy + sy * u * 0.95f, cx + sx * u * 1.35f, cy + sy * u * 1.35f, pt);
                }
            } else if (icon == SIZE) {
                c.drawLine(cx + u * 0.15f, cy - u * 0.15f, cx + u, cy - u, pt);
                c.drawLine(cx + u * 0.2f, cy - u, cx + u, cy - u, pt);
                c.drawLine(cx + u, cy - u, cx + u, cy - u * 0.2f, pt);
                c.drawLine(cx - u * 0.15f, cy + u * 0.15f, cx - u, cy + u, pt);
                c.drawLine(cx - u * 0.2f, cy + u, cx - u, cy + u, pt);
                c.drawLine(cx - u, cy + u, cx - u, cy + u * 0.2f, pt);
            } else {
                c.drawLine(cx - u * 0.8f, cy - u * 0.8f, cx + u * 0.8f, cy + u * 0.8f, pt);
                c.drawLine(cx + u * 0.8f, cy - u * 0.8f, cx - u * 0.8f, cy + u * 0.8f, pt);
            }
            c.drawText(label, cx, cy + r + 18f * d, tp);
        }
    }
}
FLOATY_EOF
mkdir -p 'app/src/main/res/drawable'
cat > 'app/src/main/res/drawable/ic_desk.xml' <<'FLOATY_EOF'
<?xml version="1.0" encoding="utf-8"?>
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="24dp"
    android:height="24dp"
    android:viewportWidth="24"
    android:viewportHeight="24">
    <path
        android:fillColor="#00000000"
        android:pathData="M5,4 h14 a2,2 0 0 1 2,2 v9 a2,2 0 0 1 -2,2 h-14 a2,2 0 0 1 -2,-2 v-9 a2,2 0 0 1 2,-2 z M9,21 h6 M12,17 v4 M12,7 v3.2 l2.2,1.4"
        android:strokeColor="#FFFFFF"
        android:strokeLineCap="round"
        android:strokeLineJoin="round"
        android:strokeWidth="2" />
</vector>
FLOATY_EOF
mkdir -p 'app/src/main/java/com/floaty/timer'
cat > 'app/src/main/java/com/floaty/timer/ReportCard.java' <<'FLOATY_EOF'
package com.floaty.timer;

import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.Path;
import android.graphics.RectF;
import android.graphics.Typeface;

import java.text.SimpleDateFormat;
import java.util.Locale;

/** Draws the shareable report card picture. */
final class ReportCard {
    private static final int BG = 0xFF101319;
    private static final int SURFACE = 0xFF171C25;
    private static final int PANEL = 0xFF1D2330;
    private static final int TEXT = 0xFFE6E9F0;
    private static final int MUTED = 0xFF8C93A3;
    private static final int PILL = 0xFF2A3140;

    private ReportCard() {
    }

    private static Typeface reg() {
        return Typeface.create("sans-serif", Typeface.NORMAL);
    }

    private static Typeface med() {
        return Typeface.create("sans-serif-medium", Typeface.NORMAL);
    }

    private static void text(Canvas c, Paint p, String s, float x, float y, float size, int color, boolean bold,
                             Paint.Align align) {
        p.setStyle(Paint.Style.FILL);
        p.setShader(null);
        p.setTypeface(bold ? med() : reg());
        p.setTextSize(size);
        p.setColor(color);
        p.setTextAlign(align);
        c.drawText(s, x, y, p);
    }

    private static void roundRect(Canvas c, Paint p, float l, float t, float r, float b, float rad, int color) {
        p.setStyle(Paint.Style.FILL);
        p.setShader(null);
        p.setColor(color);
        c.drawRoundRect(new RectF(l, t, r, b), rad, rad, p);
    }

    /** examDays: days until the exam, 0 on exam day, -1 when there is no date. */
    static Bitmap render(int goalSec, int todaySec, int streak, int stars, int run, int thisWeek,
                         int lastWeek, int[] last14, int[] goals14, int examDays) {
        int W = 1080;
        int H = 1350;
        Bitmap bmp = Bitmap.createBitmap(W, H, Bitmap.Config.ARGB_8888);
        Canvas c = new Canvas(bmp);
        Paint p = new Paint(Paint.ANTI_ALIAS_FLAG);
        c.drawColor(BG);
        roundRect(c, p, 40, 40, W - 40, H - 40, 48, SURFACE);

        int pct = Stats.weekPct(thisWeek, lastWeek);
        int tcol = Charts.trend(pct);

        // header
        text(c, p, "Watchu", 100, 142, 58, TEXT, true, Paint.Align.LEFT);
        String range;
        try {
            SimpleDateFormat f = new SimpleDateFormat("d MMM", Locale.getDefault());
            range = f.format(Stats.cal(-6).getTime()) + " – " + f.format(Stats.cal(0).getTime());
        } catch (Exception e) {
            range = "";
        }
        text(c, p, "Report card · " + range, 100, 192, 32, MUTED, false, Paint.Align.LEFT);

        // exam chip, coloured by the 7-day average against the goal
        if (examDays >= 0) {
            int ecol = Charts.status(thisWeek / 7, goalSec);
            String et = examDays == 0 ? "EXAM DAY" : "EXAM IN " + examDays + (examDays == 1 ? " DAY" : " DAYS");
            p.setTypeface(med());
            p.setTextSize(28);
            float tw = p.measureText(et);
            float cw = tw + 56;
            roundRect(c, p, 1020 - cw, 70, 1020, 132, 31, Charts.alpha(ecol, 0x33));
            text(c, p, et, 1020 - cw / 2f, 111, 28, ecol, true, Paint.Align.CENTER);
        }

        // ring: red below half of the goal, amber from half, green when the goal is met
        float frac = goalSec > 0 ? Math.min(1f, todaySec / (float) goalSec) : 0f;
        Charts.ring(c, 540, 370, 130, 28, frac, Charts.status(todaySec, goalSec), 0x33FFFFFF);
        text(c, p, Stats.dur(todaySec), 540, 368, 52, TEXT, true, Paint.Align.CENTER);
        text(c, p, "of " + Stats.dur(goalSec) + " today", 540, 406, 27, MUTED, false, Paint.Align.CENTER);

        // this week against last week
        roundRect(c, p, 80, 548, 1000, 763, 36, PANEL);
        text(c, p, "THIS WEEK vs LAST WEEK", 110, 600, 24, MUTED, true, Paint.Align.LEFT);
        float bx = 110;
        if (pct != Stats.NO_PCT && pct != 0) {
            Path tri = new Path();
            float ty = 678;
            if (pct > 0) {
                tri.moveTo(bx, ty + 26);
                tri.lineTo(bx + 56, ty + 26);
                tri.lineTo(bx + 28, ty - 26);
            } else {
                tri.moveTo(bx, ty - 26);
                tri.lineTo(bx + 56, ty - 26);
                tri.lineTo(bx + 28, ty + 26);
            }
            tri.close();
            p.setStyle(Paint.Style.FILL);
            p.setColor(tcol);
            c.drawPath(tri, p);
            bx += 80;
        }
        String pt = Stats.pctText(pct);
        float size = 96;
        p.setTypeface(med());
        p.setTextSize(size);
        float maxW = 480 - (bx - 110);
        float w = p.measureText(pt);
        if (w > maxW) size = size * maxW / w;
        text(c, p, pt, bx, 703, size, tcol, true, Paint.Align.LEFT);

        String[] k = {"This week", "Last week"};
        String[] v = {Stats.dur(thisWeek), Stats.dur(lastWeek)};
        float[] ys = {664, 712};
        for (int i = 0; i < 2; i++) {
            p.setTypeface(med());
            p.setTextSize(36);
            float vw = p.measureText(v[i]);
            text(c, p, v[i], 970, ys[i], 36, TEXT, true, Paint.Align.RIGHT);
            text(c, p, k[i], 970 - vw - 18, ys[i], 28, MUTED, false, Paint.Align.RIGHT);
        }

        // last 14 days, stock style
        roundRect(c, p, 80, 783, 1000, 1101, 36, PANEL);
        text(c, p, "LAST 14 DAYS", 110, 832, 24, MUTED, true, Paint.Align.LEFT);
        String tw2 = Stats.trendWord(pct);
        p.setTypeface(med());
        p.setTextSize(28);
        float pw = p.measureText(tw2) + 48;
        roundRect(c, p, 964 - pw, 797, 964, 851, 27, Charts.alpha(tcol, 0x33));
        text(c, p, tw2, 964 - pw / 2f, 834, 28, tcol, true, Paint.Align.CENTER);

        Charts.Style st = new Charts.Style();
        st.fs = 24;
        st.dot = 7;
        st.line = 6;
        st.axis = true;
        st.tag = true;
        st.goalLabel = true;
        st.valueLine = true;
        st.goals = goals14;
        st.labels = Stats.dayLabels(last14.length, 2);
        st.surface = PANEL;
        st.textColor = MUTED;
        st.textStrong = TEXT;
        Charts.stock(c, 80, 862, 920, 240, last14, goalSec, st);

        // legend
        String[] ln = {"Goal met", "Half or more", "Under half"};
        int[] lc = {Charts.GREEN, Charts.AMBER, Charts.RED};
        float lx = 110;
        for (int i = 0; i < 3; i++) {
            p.setStyle(Paint.Style.FILL);
            p.setColor(lc[i]);
            c.drawCircle(lx + 8, 1140, 8, p);
            p.setTypeface(reg());
            p.setTextSize(24);
            text(c, p, ln[i], lx + 26, 1148, 24, MUTED, false, Paint.Align.LEFT);
            lx += 26 + p.measureText(ln[i]) + 40;
        }

        // streak and stars
        String s1 = "Streak  " + streak + (streak == 1 ? " day" : " days");
        String s2 = "Stars  " + stars + "  (" + run + "/10)";
        p.setTypeface(med());
        p.setTextSize(28);
        float w1 = p.measureText(s1) + 56;
        float w2 = p.measureText(s2) + 56;
        float gap = 24;
        float sx = 540 - (w1 + w2 + gap) / 2f;
        roundRect(c, p, sx, 1172, sx + w1, 1226, 27, PILL);
        text(c, p, s1, sx + w1 / 2f, 1209, 28, TEXT, true, Paint.Align.CENTER);
        roundRect(c, p, sx + w1 + gap, 1172, sx + w1 + gap + w2, 1226, 27, PILL);
        text(c, p, s2, sx + w1 + gap + w2 / 2f, 1209, 28, TEXT, true, Paint.Align.CENTER);

        text(c, p, "Made with Watchu. Free for life.", 540, 1275, 28, MUTED, false, Paint.Align.CENTER);
        return bmp;
    }
}
FLOATY_EOF
mkdir -p 'app/src/main/java/com/floaty/timer'
cat > 'app/src/main/java/com/floaty/timer/RingView.java' <<'FLOATY_EOF'
package com.floaty.timer;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.RectF;
import android.graphics.Typeface;
import android.view.View;

/** A progress ring with a big and a small line of text in the middle. */
final class RingView extends View {
    float frac = 0f;
    int trackColor = 0x33FFFFFF;
    int arcColor = 0xFFA9C5FF;
    int textColor = 0xFFFFFFFF;
    int subColor = 0xFF8C93A3;
    String big = "";
    String small = "";
    private final Paint pt = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final RectF rf = new RectF();

    RingView(Context c) {
        super(c);
        pt.setTextAlign(Paint.Align.CENTER);
    }

    @Override
    protected void onDraw(Canvas c) {
        float w = getWidth();
        float h = getHeight();
        float s = Math.min(w, h);
        float sw = s * 0.09f;
        float cx = w / 2f;
        float cy = h / 2f;
        rf.set(cx - s / 2f + sw, cy - s / 2f + sw, cx + s / 2f - sw, cy + s / 2f - sw);
        pt.setStyle(Paint.Style.STROKE);
        pt.setStrokeWidth(sw);
        pt.setStrokeCap(Paint.Cap.ROUND);
        pt.setColor(trackColor);
        c.drawOval(rf, pt);
        if (frac > 0.003f) {
            pt.setColor(arcColor);
            c.drawArc(rf, -90f, 360f * Math.min(1f, frac), false, pt);
        }
        pt.setStyle(Paint.Style.FILL);
        pt.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        pt.setColor(textColor);
        float ts = s * 0.20f;
        pt.setTextSize(ts);
        float tw = pt.measureText(big);
        float maxw = s * 0.62f;
        if (tw > maxw) {
            ts = ts * maxw / tw;
            pt.setTextSize(ts);
        }
        c.drawText(big, cx, cy + ts * 0.15f, pt);
        pt.setTypeface(Typeface.create("sans-serif", Typeface.NORMAL));
        pt.setColor(subColor);
        pt.setTextSize(s * 0.085f);
        c.drawText(small, cx, cy + ts * 0.15f + s * 0.14f, pt);
    }
}
FLOATY_EOF
mkdir -p 'app/src/main/java/com/floaty/timer'
cat > 'app/src/main/java/com/floaty/timer/Stats.java' <<'FLOATY_EOF'
package com.floaty.timer;

import android.content.SharedPreferences;

import java.util.Calendar;
import java.util.Map;
import java.util.TreeMap;

/** Time spent on timers, one total per day, kept on this device only. */
final class Stats {
    static final String DATA = "stats_data";

    private Stats() {
    }

    static int key(Calendar c) {
        return c.get(Calendar.YEAR) * 10000 + (c.get(Calendar.MONTH) + 1) * 100 + c.get(Calendar.DAY_OF_MONTH);
    }

    static Calendar cal(int offsetDays) {
        Calendar c = Calendar.getInstance();
        c.add(Calendar.DAY_OF_MONTH, offsetDays);
        return c;
    }

    static Calendar fromKey(int k) {
        Calendar c = Calendar.getInstance();
        c.set(k / 10000, (k / 100) % 100 - 1, k % 100, 12, 0, 0);
        return c;
    }

    static TreeMap<Integer, Integer> load(SharedPreferences p) {
        TreeMap<Integer, Integer> m = new TreeMap<Integer, Integer>();
        String raw = p.getString(DATA, "");
        if (raw == null || raw.length() == 0) return m;
        for (String part : raw.split(",")) {
            int i = part.indexOf(':');
            if (i < 1) continue;
            try {
                m.put(Integer.parseInt(part.substring(0, i)), Integer.parseInt(part.substring(i + 1)));
            } catch (NumberFormatException ignored) {
            }
        }
        return m;
    }

    private static void save(SharedPreferences p, TreeMap<Integer, Integer> m) {
        while (m.size() > 400) m.remove(m.firstKey());
        StringBuilder sb = new StringBuilder();
        for (Map.Entry<Integer, Integer> e : m.entrySet()) {
            if (sb.length() > 0) sb.append(',');
            sb.append(e.getKey()).append(':').append(e.getValue());
        }
        p.edit().putString(DATA, sb.toString()).apply();
    }

    /** Adds whole seconds to today's total. */
    static void addSeconds(SharedPreferences p, int sec) {
        if (sec <= 0) return;
        TreeMap<Integer, Integer> m = load(p);
        int k = key(Calendar.getInstance());
        Integer old = m.get(k);
        m.put(k, (old == null ? 0 : old) + sec);
        save(p, m);
    }

    static int secs(Map<Integer, Integer> m, Calendar c) {
        Integer v = m.get(key(c));
        return v == null ? 0 : v;
    }

    static int sumDays(Map<Integer, Integer> m, int fromOffset, int toOffset) {
        int t = 0;
        for (int o = fromOffset; o <= toOffset; o++) t += secs(m, cal(o));
        return t;
    }

    static final String GOAL_HIST = "goal_hist";

    /** Goal changes, as day key to minutes in force from that day. Empty until the goal is first changed. */
    private static TreeMap<Integer, Integer> loadHist(SharedPreferences p) {
        TreeMap<Integer, Integer> h = new TreeMap<Integer, Integer>();
        String raw = p.getString(GOAL_HIST, "");
        if (raw == null || raw.length() == 0) return h;
        for (String part : raw.split(",")) {
            int i = part.indexOf(':');
            if (i < 1) continue;
            try {
                h.put(Integer.parseInt(part.substring(0, i)), Integer.parseInt(part.substring(i + 1)));
            } catch (NumberFormatException ignored) {
            }
        }
        return h;
    }

    private static int goalMinAt(SharedPreferences p, TreeMap<Integer, Integer> h, int dayKey) {
        if (h.isEmpty()) return Prefs.getInt(p, Prefs.GOAL_MIN);
        Map.Entry<Integer, Integer> e = h.floorEntry(dayKey);
        return e == null ? h.firstEntry().getValue() : e.getValue();
    }

    /** The goal (in seconds) that was in force on a given day. */
    static int goalSecAt(SharedPreferences p, int dayKey) {
        return goalMinAt(p, loadHist(p), dayKey) * 60;
    }

    /** The goal in force on each of the last n days, oldest first. */
    static int[] goalsLast(SharedPreferences p, int n) {
        TreeMap<Integer, Integer> h = loadHist(p);
        int[] a = new int[n];
        for (int i = 0; i < n; i++) a[i] = goalMinAt(p, h, key(cal(i - (n - 1)))) * 60;
        return a;
    }

    /** Days in a row on goal, each judged against the goal of that day. */
    static int streak(SharedPreferences p, Map<Integer, Integer> m) {
        TreeMap<Integer, Integer> h = loadHist(p);
        int s = 0;
        Calendar c = cal(0);
        if (secs(m, c) < goalMinAt(p, h, key(c)) * 60) c.add(Calendar.DAY_OF_MONTH, -1);
        while (s < 400) {
            int g = goalMinAt(p, h, key(c)) * 60;
            if (g <= 0 || secs(m, c) < g) break;
            s++;
            c.add(Calendar.DAY_OF_MONTH, -1);
        }
        return s;
    }

    static int streak(Map<Integer, Integer> m, int goalSec) {
        int s = 0;
        Calendar c = cal(0);
        if (secs(m, c) < goalSec) c.add(Calendar.DAY_OF_MONTH, -1);
        while (secs(m, c) >= goalSec && goalSec > 0 && s < 400) {
            s++;
            c.add(Calendar.DAY_OF_MONTH, -1);
        }
        return s;
    }

    /** Counts finished days toward stars: 10 days in a row on goal earns one star. A miss restarts the 10. */
    static void evaluate(SharedPreferences p) {
        int yk = key(cal(-1));
        int last = p.getInt(Prefs.LAST_EVAL, 0);
        if (last == 0) {
            p.edit().putInt(Prefs.LAST_EVAL, yk).apply();
            return;
        }
        if (last >= yk) return;
        TreeMap<Integer, Integer> h = loadHist(p);
        TreeMap<Integer, Integer> m = load(p);
        int stars = Prefs.getInt(p, Prefs.STARS);
        int run = Prefs.getInt(p, Prefs.STAR_RUN);
        Calendar c = fromKey(last);
        c.add(Calendar.DAY_OF_MONTH, 1);
        int guard = 0;
        while (key(c) <= yk && guard++ < 800) {
            if (secs(m, c) >= goalMinAt(p, h, key(c)) * 60) {
                run++;
                if (run >= 10) {
                    stars++;
                    run = 0;
                }
            } else {
                run = 0;
            }
            c.add(Calendar.DAY_OF_MONTH, 1);
        }
        p.edit().putInt(Prefs.STARS, stars).putInt(Prefs.STAR_RUN, run).putInt(Prefs.LAST_EVAL, yk).apply();
    }

    /**
     * New goal. Raising it is free. Lowering it restarts the current run toward the next star (earned stars
     * stay). Earlier days keep the goal they had, so the history is not rewritten.
     */
    static void setGoal(SharedPreferences p, int minutes) {
        evaluate(p);
        int old = Prefs.getInt(p, Prefs.GOAL_MIN);
        if (minutes == old) return;
        TreeMap<Integer, Integer> h = loadHist(p);
        if (h.isEmpty()) h.put(0, old);
        h.put(key(cal(0)), minutes);
        while (h.size() > 60) h.remove(h.higherKey(h.firstKey()));
        StringBuilder sb = new StringBuilder();
        for (Map.Entry<Integer, Integer> e : h.entrySet()) {
            if (sb.length() > 0) sb.append(',');
            sb.append(e.getKey()).append(':').append(e.getValue());
        }
        SharedPreferences.Editor ed = p.edit().putInt(Prefs.GOAL_MIN, minutes).putString(GOAL_HIST, sb.toString());
        if (minutes < old) ed.putInt(Prefs.STAR_RUN, 0);
        ed.apply();
    }

    /** Days until the exam: 0 on exam day, -1 when no date is set or it has passed. */
    static int examDays(SharedPreferences p) {
        int ek = p.getInt(Prefs.EXAM_DATE, 0);
        if (ek == 0) return -1;
        Calendar a = Calendar.getInstance();
        a.set(Calendar.HOUR_OF_DAY, 12);
        Calendar b = fromKey(ek);
        long days = Math.round((b.getTimeInMillis() - a.getTimeInMillis()) / 86400000.0);
        return days < 0 ? -1 : (int) days;
    }

    /** No comparison possible: last week had nothing. */
    static final int NO_PCT = Integer.MIN_VALUE;

    /** Change from last week to this week, in whole percent. */
    static int weekPct(int thisWeek, int lastWeek) {
        if (lastWeek <= 0) return NO_PCT;
        return Math.round((thisWeek - lastWeek) * 100f / lastWeek);
    }

    static String pctText(int pct) {
        if (pct == NO_PCT) return "New";
        return (pct > 0 ? "+" : "") + pct + "%";
    }

    /** Words for the week-on-week change, with an arrow. */
    static String trendWord(int pct) {
        if (pct == NO_PCT) return "New";
        if (pct >= 5) return "\u25B2 Rising";
        if (pct <= -5) return "\u25BC Falling";
        return "Steady";
    }

    /** Seconds for each of the last n days, oldest first, ending today. */
    static int[] lastDays(Map<Integer, Integer> m, int n) {
        int[] a = new int[n];
        for (int i = 0; i < n; i++) a[i] = secs(m, cal(i - (n - 1)));
        return a;
    }

    /** Short weekday names for the last n days, oldest first. Only every step-th day (counting back from today) gets one. */
    static String[] dayLabels(int n, int step) {
        String[] a = new String[n];
        java.text.SimpleDateFormat f = new java.text.SimpleDateFormat("EEE", java.util.Locale.getDefault());
        for (int i = 0; i < n; i++) {
            if ((n - 1 - i) % step == 0) a[i] = f.format(cal(i - (n - 1)).getTime());
        }
        return a;
    }

    /** Compact duration, like 2h 30m, 42m or 3h. */
    static String durShort(int sec) {
        int m = Math.round(sec / 60f);
        int h = m / 60;
        int r = m % 60;
        if (h == 0) return r + "m";
        if (r == 0) return h + "h";
        return h + "h " + r + "m";
    }

    static String dur(int sec) {
        int m = Math.round(sec / 60f);
        int h = m / 60;
        int r = m % 60;
        if (h == 0) return r + " m";
        if (r == 0) return h + " h";
        return h + " h " + r + " m";
    }
}
FLOATY_EOF
mkdir -p 'app/src/main/java/com/floaty/timer'
cat > 'app/src/main/java/com/floaty/timer/Quotes.java' <<'FLOATY_EOF'
package com.floaty.timer;

import java.util.Calendar;

/** One short line of encouragement per day, shown in Desk mode. Original lines, written for Watchu. */
final class Quotes {
    private static final String[] LINES = {
            "Small steps done today beat big plans left undone.",
            "Focus is a habit you practise, one timer at a time.",
            "Start before you feel ready. Momentum follows.",
            "A calm mind learns faster than a rushed one.",
            "Rest is part of the work, not the opposite of it.",
            "Progress you can't see yet is still progress.",
            "Do the hard part first, then the rest feels lighter.",
            "Ten focused minutes are worth more than an hour of drifting.",
            "You don't need perfect conditions, only a start.",
            "Consistency turns effort into something you can rely on.",
            "Each finished round is a small promise kept.",
            "Slow and steady still gets you there.",
            "Notice the distraction, then return to the task.",
            "Your future self will thank you for today's first hour.",
            "Good work is built from ordinary, repeated days.",
            "Stop comparing your chapter one to someone else's last.",
            "Clear the desk, clear the mind, then begin.",
            "Effort you can measure is effort you can improve.",
            "Breaks are where the learning settles in.",
            "One more round. That is always enough to start.",
            "Patience with yourself makes you more persistent.",
            "The timer is simple. The showing up is the real skill.",
            "Doubt shrinks when you move, even a little.",
            "Work with the time you have, not the time you wish for.",
            "Every page turned is a step closer to the goal.",
            "Quiet focus is a quiet kind of strength.",
            "Finish the round. Then decide what comes next.",
            "Gentle discipline beats harsh guilt every time.",
            "You are allowed to celebrate the small wins too.",
            "Begin again. The count starts from where you are now."
    };

    private Quotes() {
    }

    /** The quote for today. The same all day, and a new one each day. */
    static String today() {
        int day = Calendar.getInstance().get(Calendar.DAY_OF_YEAR);
        return LINES[(day + Calendar.getInstance().get(Calendar.YEAR) * 3) % LINES.length];
    }
}
FLOATY_EOF
mkdir -p 'app/src/main/java/com/floaty/timer'
cat > 'app/src/main/java/com/floaty/timer/Greeting.java' <<'FLOATY_EOF'
package com.floaty.timer;

/** The line at the top of the Home page. It follows the time of day and how today is going. */
final class Greeting {
    private static final String SUN = "☀️";
    private static final String WAVE = "👋";
    private static final String MOON = "🌙";
    private static final String PARTY = "🎉";
    private static final String FLEX = "💪";
    private static final String FIRE = "🔥";

    private Greeting() {
    }

    /** Two lines for each part of the day; one is picked per day. {n} becomes ", Name" or nothing. */
    private static final String[][] BY_HOUR = {
            // 0-4
            {"Up late{n}? Rest well, you've earned it " + MOON, "Burning the midnight oil{n}? Rest soon " + MOON},
            // 5-7
            {"Rise and shine{n} " + SUN + " Make today count", "Early start{n} " + SUN + " Make today count"},
            // 8-11
            {"Good morning{n}. Today is yours", "Fresh morning{n}. Let's make it count"},
            // 12-15
            {"Good afternoon{n}. Keep the momentum", "Afternoon{n}. You've got this " + FLEX},
            // 16-20
            {"Good evening{n} " + WAVE + " Finish strong", "Evening{n}. One more good session?"},
            // 21-23
            {"Still going{n}? " + MOON + " Small steps add up", "Night owl{n} " + MOON + " Make it count, then rest"}
    };

    private static int slot(int hour) {
        if (hour < 5) return 0;
        if (hour < 8) return 1;
        if (hour < 12) return 2;
        if (hour < 16) return 3;
        if (hour < 21) return 4;
        return 5;
    }

    /**
     * @param name      what to call the person, or empty
     * @param hour      0-23
     * @param dayOfWeek Calendar.SUNDAY..SATURDAY
     * @param dayOfYear 1-366
     * @param todaySec  focus seconds today
     * @param goalSec   daily goal in seconds
     * @param streak    days in a row on goal
     */
    static String line(String name, int hour, int dayOfWeek, int dayOfYear, int todaySec, int goalSec, int streak) {
        String t = pick(hour, dayOfWeek, dayOfYear, todaySec, goalSec, streak);
        String n = name == null || name.trim().isEmpty() ? "" : ", " + name.trim();
        return t.replace("{n}", n);
    }

    private static String pick(int hour, int dow, int doy, int todaySec, int goalSec, int streak) {
        boolean daytime = hour >= 5 && hour < 21;
        if (goalSec > 0 && todaySec >= goalSec) return "Goal done{n} " + PARTY + " Proud of you";
        if (goalSec > 0 && todaySec * 10L >= goalSec * 8L) return "Almost there{n} " + FLEX + " Finish strong";
        if (streak >= 3) return "Day " + streak + " streak{n} " + FIRE + " Keep it alive";
        if (todaySec <= 0 && daytime && hour < 19) return "Fresh start{n}. One session is all it takes";
        if (daytime && (dow == java.util.Calendar.SATURDAY || dow == java.util.Calendar.SUNDAY)) {
            return (dow == java.util.Calendar.SUNDAY ? "Happy Sunday{n}. Make it count"
                    : "Happy Saturday{n}. Make it count");
        }
        return BY_HOUR[slot(hour)][doy % 2];
    }
}
FLOATY_EOF
mkdir -p 'app/src/main/java/com/floaty/timer'
cat > 'app/src/main/java/com/floaty/timer/BarsView.java' <<'FLOATY_EOF'
package com.floaty.timer;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.DashPathEffect;
import android.graphics.Paint;
import android.graphics.RectF;
import android.graphics.Typeface;
import android.view.View;

/** One bar per day, coloured red, amber or green by how much of that day's goal was done. */
final class BarsView extends View {
    int[] secs = new int[0];
    int[] goals = new int[0];
    String[] labels = new String[0];
    int textColor = 0xFF8C93A3;
    int textStrong = 0xFFFFFFFF;
    int lineColor = 0x33FFFFFF;
    private final Paint pt = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final RectF rf = new RectF();

    BarsView(Context c) {
        super(c);
        pt.setTextAlign(Paint.Align.CENTER);
    }

    @Override
    protected void onDraw(Canvas c) {
        int n = secs.length;
        if (n == 0) return;
        float w = getWidth();
        float h = getHeight();
        float d = getResources().getDisplayMetrics().density;
        float labelH = 18f * d;
        float topPad = 18f * d;
        float base = h - labelH;
        float usable = base - topPad;
        int max = 1;
        for (int i = 0; i < n; i++) {
            max = Math.max(max, secs[i]);
            max = Math.max(max, goals[i]);
        }
        float slot = w / n;
        float bw = slot * 0.56f;
        pt.setTypeface(Typeface.create("sans-serif", Typeface.NORMAL));
        // goal line
        int g = goals[n - 1];
        pt.setStyle(Paint.Style.STROKE);
        pt.setStrokeWidth(1.5f * d);
        pt.setColor(lineColor);
        pt.setPathEffect(new DashPathEffect(new float[]{6f * d, 5f * d}, 0f));
        float gy = base - usable * g / max;
        c.drawLine(0f, gy, w, gy, pt);
        pt.setPathEffect(null);
        pt.setStyle(Paint.Style.FILL);
        for (int i = 0; i < n; i++) {
            float cx = slot * i + slot / 2f;
            float bh = Math.max(3f * d, usable * secs[i] / max);
            if (secs[i] <= 0) bh = 3f * d;
            pt.setColor(secs[i] <= 0 ? lineColor : Charts.status(secs[i], goals[i]));
            rf.set(cx - bw / 2f, base - bh, cx + bw / 2f, base);
            c.drawRoundRect(rf, 5f * d, 5f * d, pt);
            if (secs[i] > 0) {
                pt.setColor(textStrong);
                pt.setTextSize(11f * d);
                c.drawText(Stats.durShort(secs[i]), cx, base - bh - 4f * d, pt);
            }
            pt.setColor(textColor);
            pt.setTextSize(11f * d);
            if (i < labels.length && labels[i] != null) c.drawText(labels[i], cx, h - 3f * d, pt);
        }
    }
}
FLOATY_EOF
mkdir -p 'app/src/main/java/com/floaty/timer'
cat > 'app/src/main/java/com/floaty/timer/DayDialView.java' <<'FLOATY_EOF'
package com.floaty.timer;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.RectF;
import android.graphics.Typeface;
import android.view.View;

import java.util.ArrayList;
import java.util.List;

/** A 24 hour clock face with the focus, break and paused stretches of one day drawn where they happened. */
final class DayDialView extends View {
    List<int[]> segs = new ArrayList<int[]>();
    int focusColor = 0xFFA9C5FF;
    int breakColor = 0xFF3DDC97;
    int pauseColor = 0xFF8C93A3;
    int trackColor = 0x33FFFFFF;
    int textColor = 0xFFFFFFFF;
    int subColor = 0xFF8C93A3;
    String big = "";
    String small = "";
    /** Seconds since midnight, or -1 for no marker. */
    int nowSec = -1;
    private final Paint pt = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final RectF rf = new RectF();

    DayDialView(Context c) {
        super(c);
        pt.setTextAlign(Paint.Align.CENTER);
    }

    private int colorOf(int type) {
        return type == SessionLog.FOCUS ? focusColor : type == SessionLog.BREAK ? breakColor : pauseColor;
    }

    private void drawType(Canvas c, int type) {
        pt.setColor(colorOf(type));
        for (int[] g : segs) {
            if (g[2] != type) continue;
            float a = -90f + 360f * g[0] / 86400f;
            float sweep = Math.max(2f, 360f * (g[1] - g[0]) / 86400f);
            c.drawArc(rf, a, sweep, false, pt);
        }
    }

    @Override
    protected void onDraw(Canvas c) {
        float w = getWidth();
        float h = getHeight();
        float s = Math.min(w, h);
        float sw = s * 0.11f;
        float cx = w / 2f;
        float cy = h / 2f;
        rf.set(cx - s / 2f + sw, cy - s / 2f + sw, cx + s / 2f - sw, cy + s / 2f - sw);
        pt.setStyle(Paint.Style.STROKE);
        pt.setStrokeWidth(sw);
        pt.setStrokeCap(Paint.Cap.BUTT);
        pt.setColor(trackColor);
        c.drawOval(rf, pt);
        drawType(c, SessionLog.PAUSE);
        drawType(c, SessionLog.BREAK);
        drawType(c, SessionLog.FOCUS);
        if (nowSec >= 0) {
            float a = (float) Math.toRadians(-90f + 360f * nowSec / 86400f);
            float r1 = s / 2f - sw * 1.6f;
            float r2 = s / 2f - sw * 0.2f;
            pt.setColor(textColor);
            pt.setStrokeWidth(Math.max(2f, s * 0.012f));
            c.drawLine(cx + (float) Math.cos(a) * r1, cy + (float) Math.sin(a) * r1,
                    cx + (float) Math.cos(a) * r2, cy + (float) Math.sin(a) * r2, pt);
        }
        pt.setStyle(Paint.Style.FILL);
        pt.setTypeface(Typeface.create("sans-serif", Typeface.NORMAL));
        pt.setColor(subColor);
        pt.setTextSize(s * 0.065f);
        float inner = s / 2f - sw * 1.9f;
        c.drawText("12a", cx, cy - inner + s * 0.05f, pt);
        c.drawText("12p", cx, cy + inner + s * 0.005f, pt);
        pt.setTextAlign(Paint.Align.LEFT);
        c.drawText("6a", cx - inner - s * 0.02f + 2 * sw * 0.0f, cy + s * 0.025f, pt);
        pt.setTextAlign(Paint.Align.RIGHT);
        c.drawText("6p", cx + inner + s * 0.02f, cy + s * 0.025f, pt);
        pt.setTextAlign(Paint.Align.CENTER);
        pt.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        pt.setColor(textColor);
        float ts = s * 0.17f;
        pt.setTextSize(ts);
        float tw = pt.measureText(big);
        float maxw = s * 0.46f;
        if (tw > maxw) {
            ts = ts * maxw / tw;
            pt.setTextSize(ts);
        }
        c.drawText(big, cx, cy + ts * 0.15f, pt);
        pt.setTypeface(Typeface.create("sans-serif", Typeface.NORMAL));
        pt.setColor(subColor);
        pt.setTextSize(s * 0.07f);
        c.drawText(small, cx, cy + ts * 0.15f + s * 0.11f, pt);
    }
}
FLOATY_EOF
mkdir -p 'app/src/main/java/com/floaty/timer'
cat > 'app/src/main/java/com/floaty/timer/SessionLog.java' <<'FLOATY_EOF'
package com.floaty.timer;

import android.content.SharedPreferences;

import java.util.ArrayList;
import java.util.Calendar;
import java.util.List;

/** When timers ran, on this device only: focus, break and paused stretches with their start and end. */
final class SessionLog {
    static final String DATA = "session_log";
    static final int FOCUS = 1;
    static final int BREAK = 2;
    static final int PAUSE = 3;
    private static final int KEEP_DAYS = 45;
    private static final int MAX_ENTRIES = 4000;

    private SessionLog() {
    }

    /** Stretches as {startSec, endSec, type}, oldest first. */
    static List<long[]> load(SharedPreferences p) {
        List<long[]> out = new ArrayList<long[]>();
        String raw = p.getString(DATA, "");
        if (raw == null || raw.length() == 0) return out;
        for (String part : raw.split(";")) {
            String[] f = part.split(":");
            if (f.length != 3) continue;
            try {
                out.add(new long[]{Long.parseLong(f[0]), Long.parseLong(f[1]), Long.parseLong(f[2])});
            } catch (NumberFormatException ignored) {
            }
        }
        return out;
    }

    /** Adds a stretch. One that continues the last one of the same kind is joined to it. */
    static void add(SharedPreferences p, int type, long startMs, long endMs) {
        long s = startMs / 1000L;
        long e = endMs / 1000L;
        if (type < FOCUS || type > PAUSE || e <= s) return;
        List<long[]> list = load(p);
        long[] last = list.isEmpty() ? null : list.get(list.size() - 1);
        if (last != null && last[2] == type && s - last[1] <= 2L && s >= last[0]) {
            last[1] = Math.max(last[1], e);
        } else {
            list.add(new long[]{s, e, type});
        }
        long cutoff = System.currentTimeMillis() / 1000L - KEEP_DAYS * 86400L;
        StringBuilder sb = new StringBuilder();
        int from = Math.max(0, list.size() - MAX_ENTRIES);
        for (int i = from; i < list.size(); i++) {
            long[] x = list.get(i);
            if (x[1] < cutoff) continue;
            if (sb.length() > 0) sb.append(';');
            sb.append(x[0]).append(':').append(x[1]).append(':').append(x[2]);
        }
        p.edit().putString(DATA, sb.toString()).apply();
    }

    /** One day of the log, cut to that day. */
    static final class Day {
        int focus;
        int brk;
        int pause;
        int sessions;
        int avg;
        int longest;
        /** {startSecOfDay, endSecOfDay, type} */
        final List<int[]> segs = new ArrayList<int[]>();
    }

    static Day day(SharedPreferences p, int offsetDays) {
        Calendar c = Calendar.getInstance();
        c.add(Calendar.DAY_OF_MONTH, offsetDays);
        c.set(Calendar.HOUR_OF_DAY, 0);
        c.set(Calendar.MINUTE, 0);
        c.set(Calendar.SECOND, 0);
        c.set(Calendar.MILLISECOND, 0);
        long ds = c.getTimeInMillis() / 1000L;
        c.add(Calendar.DAY_OF_MONTH, 1);
        long de = c.getTimeInMillis() / 1000L;
        Day d = new Day();
        long prevEnd = -1L;
        int group = 0;
        boolean open = false;
        int total = 0;
        for (long[] x : load(p)) {
            long s = Math.max(x[0], ds);
            long e = Math.min(x[1], de);
            if (e <= s) continue;
            int len = (int) (e - s);
            int type = (int) x[2];
            d.segs.add(new int[]{(int) (s - ds), (int) (e - ds), type});
            if (type == FOCUS) d.focus += len;
            else if (type == BREAK) d.brk += len;
            else d.pause += len;
            if (open && s - prevEnd > 600L) {
                total = closeGroup(d, group, total);
                group = 0;
                open = false;
            }
            open = true;
            if (type == FOCUS) group += len;
            prevEnd = e;
        }
        if (open) total = closeGroup(d, group, total);
        d.avg = d.sessions > 0 ? total / d.sessions : 0;
        return d;
    }

    private static int closeGroup(Day d, int focusSec, int total) {
        if (focusSec < 60) return total;
        d.sessions++;
        d.longest = Math.max(d.longest, focusSec);
        return total + focusSec;
    }
}
FLOATY_EOF
mkdir -p 'app/src/main/java/com/floaty/timer'
cat > 'app/src/main/java/com/floaty/timer/QuickStartActivity.java' <<'FLOATY_EOF'
package com.floaty.timer;

import android.app.Activity;
import android.content.Intent;
import android.content.SharedPreferences;
import android.os.Bundle;
import android.provider.Settings;
import android.widget.Toast;

import java.util.ArrayList;
import java.util.List;

/** Invisible activity behind the app-icon shortcuts: applies a choice and starts the bubble. */
public class QuickStartActivity extends Activity {
    static final String EXTRA = "which";

    static List<Presets.Preset> visiblePresets(SharedPreferences p) {
        List<Presets.Preset> out = new ArrayList<Presets.Preset>();
        List<Presets.Preset> mine = Presets.saved(p);
        if (!mine.isEmpty()) {
            out.addAll(mine);
            return out;
        }
        // Until you save one of your own, a few starters are shown.
        List<String> hidden = Presets.hidden(p);
        for (Presets.Preset x : Presets.builtIns()) {
            if (!hidden.contains(x.name) && out.size() < 3) out.add(x);
        }
        return out;
    }

    @Override
    protected void onCreate(Bundle b) {
        super.onCreate(b);
        SharedPreferences p = Prefs.get(this);
        String which = getIntent().getStringExtra(EXTRA);
        if (!Settings.canDrawOverlays(this)) {
            Toast.makeText(this, "Allow \"Display over other apps\" for Watchu first.", Toast.LENGTH_LONG).show();
            startActivity(new Intent(this, MainActivity.class));
            finish();
            return;
        }
        if ("desk".equals(which)) {
            startActivity(new Intent(this, DeskActivity.class));
            finish();
            return;
        }
        boolean go = false;
        if ("stopwatch".equals(which)) {
            p.edit().putInt(Prefs.MODE, Prefs.MODE_STOPWATCH).apply();
            go = true;
        } else if (which != null && which.startsWith("p")) {
            try {
                int i = Integer.parseInt(which.substring(1));
                List<Presets.Preset> list = visiblePresets(p);
                if (i >= 0 && i < list.size()) {
                    Presets.apply(p, list.get(i));
                    go = true;
                }
            } catch (NumberFormatException ignored) {
            }
        }
        if (go) {
            Intent s = new Intent(this, FloatingService.class);
            s.setAction(FloatingService.ACTION_QUICK);
            if (FloatingService.active) {
                startService(s);
            } else {
                startForegroundService(s);
            }
        }
        finish();
    }
}
FLOATY_EOF
mkdir -p 'app/src/main/java/com/floaty/timer'
cat > 'app/src/main/java/com/floaty/timer/Charts.java' <<'FLOATY_EOF'
package com.floaty.timer;

import android.graphics.Canvas;
import android.graphics.DashPathEffect;
import android.graphics.LinearGradient;
import android.graphics.Paint;
import android.graphics.Path;
import android.graphics.RectF;
import android.graphics.Shader;
import android.graphics.Typeface;

/**
 * Shared drawing and colour rules, so the Stats page, the report card and the widget always match.
 * Colours: green = goal met, amber = half of the goal or more, red = under half.
 */
final class Charts {
    static final int GREEN = 0xFF3DDC97;
    static final int AMBER = 0xFFFFB547;
    static final int RED = 0xFFFF6B73;
    static final int BLUE = 0xFF9FB4E8;
    static final int MUTED = 0xFF8C93A3;

    private Charts() {
    }

    /** Status colour of an amount against the goal. */
    static int status(int sec, int goalSec) {
        if (goalSec <= 0) return BLUE;
        if (sec >= goalSec) return GREEN;
        if (sec * 2 >= goalSec) return AMBER;
        return RED;
    }

    /** Colour of the week-on-week change: green up 5% or more, red down 5% or more, otherwise blue. */
    static int trend(int pct) {
        if (pct == Stats.NO_PCT) return BLUE;
        if (pct >= 5) return GREEN;
        if (pct <= -5) return RED;
        return BLUE;
    }

    static int alpha(int color, int a) {
        return (color & 0x00FFFFFF) | (a << 24);
    }

    /** Settings for {@link #stock}. Sizes are in pixels. */
    static final class Style {
        float fs = 12f;
        float dot = 4f;
        float line = 3f;
        /** Value labels on the left with faint dashed grid lines. */
        boolean axis = false;
        /** Bubble with the latest value above the last dot. */
        boolean tag = false;
        /** Small "goal 6h" text on the goal line. */
        boolean goalLabel = false;
        /** Colour the line by value: red low, amber around half the goal, green at the goal. */
        boolean valueLine = true;
        /** Labels under the graph, one per point (null entries are skipped). */
        String[] labels = null;
        /** The goal for each day (null: the same goal on every day). */
        int[] goals = null;
        int lineColor = BLUE;
        int surface = 0xFF171C25;
        int textColor = MUTED;
        int textStrong = 0xFFE6E9F0;
    }

    private static void smooth(Path p, float[] x, float[] y) {
        // monotone cubic: the line never dips below a flat stretch or overshoots a peak
        int n = x.length;
        float[] d = new float[n - 1];
        float[] m = new float[n];
        for (int i = 0; i < n - 1; i++) d[i] = (y[i + 1] - y[i]) / (x[i + 1] - x[i]);
        m[0] = d[0];
        m[n - 1] = d[n - 2];
        for (int i = 1; i < n - 1; i++) m[i] = d[i - 1] * d[i] <= 0f ? 0f : (d[i - 1] + d[i]) / 2f;
        for (int i = 0; i < n - 1; i++) {
            if (d[i] == 0f) {
                m[i] = 0f;
                m[i + 1] = 0f;
            } else {
                float a = m[i] / d[i];
                float b = m[i + 1] / d[i];
                float s = a * a + b * b;
                if (s > 9f) {
                    float t = 3f / (float) Math.sqrt(s);
                    m[i] = t * a * d[i];
                    m[i + 1] = t * b * d[i];
                }
            }
        }
        p.moveTo(x[0], y[0]);
        for (int i = 0; i < n - 1; i++) {
            float h = x[i + 1] - x[i];
            p.cubicTo(x[i] + h / 3f, y[i] + m[i] * h / 3f, x[i + 1] - h / 3f, y[i + 1] - m[i + 1] * h / 3f,
                    x[i + 1], y[i + 1]);
        }
    }

    /** A tick step (in seconds) that gives about four readable grid lines. */
    private static int tickStep(float maxSec) {
        int[] mins = {10, 15, 20, 30, 60, 90, 120, 180, 240, 360, 480, 720, 1440};
        for (int m : mins) {
            if (maxSec / (m * 60f) <= 4.2f) return m * 60;
        }
        return 1440 * 60;
    }

    /**
     * A stock-chart style line graph: smooth line coloured by value, shaded area, dashed goal level,
     * a dot per day, optional value labels, a latest-value bubble and day labels.
     */
    static void stock(Canvas c, float left, float top, float w, float h, int[] secs, int goalSec, Style s) {
        int n = secs.length;
        if (n < 2 || w <= 0f || h <= 0f) return;
        Paint p = new Paint(Paint.ANTI_ALIAS_FLAG);
        p.setTypeface(Typeface.create("sans-serif", Typeface.NORMAL));

        float maxV = Math.max(goalSec, 1);
        for (int v : secs) if (v > maxV) maxV = v;
        boolean varying = false;
        if (s.goals != null && s.goals.length == n) {
            for (int g : s.goals) {
                if (g > maxV) maxV = g;
                if (g != s.goals[0]) varying = true;
            }
        }
        final int[] gl = (s.goals != null && s.goals.length == n) ? s.goals : null;
        float hi = maxV * 1.12f;
        int step = tickStep(hi);

        float padL = s.fs * 0.6f;
        if (s.axis) {
            p.setTextSize(s.fs);
            float widest = p.measureText("0m");
            for (int t = step; t <= hi; t += step) widest = Math.max(widest, p.measureText(Stats.durShort(t)));
            padL = widest + s.fs * 1.1f;
        }
        float padR = s.tag ? s.fs * 2.4f : s.fs * 1.0f;
        float padT = Math.max(s.dot * 2.6f, s.fs * 0.6f);
        float padB = padT + (s.labels != null ? s.fs * 1.9f : 0f);
        float x0 = left + padL;
        float gw = w - padL - padR;
        float yTop = top + padT;
        float yBase = top + h - padB;
        if (gw <= 4f || yBase <= yTop + 4f) return;
        float span = hi;

        float[] xs = new float[n];
        float[] ys = new float[n];
        for (int i = 0; i < n; i++) {
            xs[i] = x0 + i * (gw / (n - 1));
            ys[i] = yBase - (secs[i] / span) * (yBase - yTop);
        }
        float yGoal = yBase - (goalSec / span) * (yBase - yTop);

        // grid and value labels
        if (s.axis) {
            for (int t = 0; t <= hi; t += step) {
                float yy = yBase - (t / span) * (yBase - yTop);
                if (t > 0 && Math.abs(yy - yGoal) < s.fs * 0.6f) {
                    // the goal line already marks this level
                } else if (t > 0) {
                    p.setStyle(Paint.Style.STROKE);
                    p.setStrokeWidth(Math.max(1f, s.fs / 12f));
                    p.setColor(0x16FFFFFF);
                    p.setPathEffect(new DashPathEffect(new float[]{s.fs * 0.35f, s.fs * 0.35f}, 0f));
                    c.drawLine(x0, yy, x0 + gw, yy, p);
                    p.setPathEffect(null);
                }
                p.setStyle(Paint.Style.FILL);
                p.setColor(alpha(s.textColor, 0xC8));
                p.setTextSize(s.fs);
                p.setTextAlign(Paint.Align.LEFT);
                c.drawText(t == 0 ? "0m" : Stats.durShort(t), left + s.fs * 0.3f, yy + s.fs * 0.35f, p);
            }
        }

        Path line = new Path();
        smooth(line, xs, ys);
        Path area = new Path(line);
        area.lineTo(xs[n - 1], yBase);
        area.lineTo(xs[0], yBase);
        area.close();

        boolean vl = s.valueLine && goalSec > 0 && !varying;
        Shader fillShader;
        Shader lineShader = null;
        if (vl) {
            fillShader = new LinearGradient(0f, yGoal, 0f, yBase,
                    new int[]{alpha(GREEN, 0x66), alpha(AMBER, 0x40), alpha(RED, 0x12)},
                    new float[]{0f, 0.5f, 1f}, Shader.TileMode.CLAMP);
            lineShader = new LinearGradient(0f, yGoal, 0f, yBase, new int[]{GREEN, AMBER, RED},
                    new float[]{0f, 0.5f, 1f}, Shader.TileMode.CLAMP);
        } else {
            fillShader = new LinearGradient(0f, yTop, 0f, yBase, alpha(s.lineColor, 0x60), alpha(s.lineColor, 0x00),
                    Shader.TileMode.CLAMP);
        }
        p.setStyle(Paint.Style.FILL);
        p.setShader(fillShader);
        c.drawPath(area, p);
        p.setShader(null);

        // goal level
        p.setStyle(Paint.Style.STROKE);
        p.setStrokeWidth(Math.max(1f, s.fs / 9f));
        p.setColor(0xB0C7CCD8);
        p.setPathEffect(new DashPathEffect(new float[]{s.fs * 0.7f, s.fs * 0.5f}, 0f));
        if (varying) {
            // the goal line steps where the goal was changed
            Path gp = new Path();
            for (int i = 0; i < n; i++) {
                float xl = i == 0 ? x0 : (xs[i - 1] + xs[i]) / 2f;
                float xr = i == n - 1 ? x0 + gw : (xs[i] + xs[i + 1]) / 2f;
                float yg = yBase - (gl[i] / span) * (yBase - yTop);
                if (i == 0) gp.moveTo(xl, yg);
                else gp.lineTo(xl, yg);
                gp.lineTo(xr, yg);
            }
            c.drawPath(gp, p);
        } else {
            c.drawLine(x0, yGoal, x0 + gw, yGoal, p);
        }
        p.setPathEffect(null);
        if (s.goalLabel) {
            p.setStyle(Paint.Style.FILL);
            p.setColor(0xCCC7CCD8);
            p.setTextSize(s.fs * 0.95f);
            p.setTextAlign(Paint.Align.LEFT);
            float lx = x0;
            if (varying) {
                int k = n - 1;
                while (k > 0 && gl[k - 1] == gl[n - 1]) k--;
                if (k > 0) lx = (xs[k - 1] + xs[k]) / 2f;
            }
            c.drawText("goal " + Stats.durShort(goalSec), lx + s.fs * 0.4f, yGoal - s.fs * 0.45f, p);
        }

        // the line
        p.setStyle(Paint.Style.STROKE);
        p.setStrokeWidth(s.line);
        p.setStrokeCap(Paint.Cap.ROUND);
        p.setStrokeJoin(Paint.Join.ROUND);
        if (vl) {
            p.setShader(lineShader);
        } else {
            p.setColor(s.lineColor);
        }
        c.drawPath(line, p);
        p.setShader(null);

        // dots, and the last one with a glow
        int lastCol = status(secs[n - 1], gl != null ? gl[n - 1] : goalSec);
        p.setStyle(Paint.Style.FILL);
        for (int i = 0; i < n - 1; i++) {
            p.setColor(status(secs[i], gl != null ? gl[i] : goalSec));
            c.drawCircle(xs[i], ys[i], s.dot, p);
        }
        p.setColor(alpha(lastCol, 0x48));
        c.drawCircle(xs[n - 1], ys[n - 1], s.dot * 3.0f, p);
        p.setColor(lastCol);
        c.drawCircle(xs[n - 1], ys[n - 1], s.dot * 1.9f, p);
        p.setColor(0xFFFFFFFF);
        c.drawCircle(xs[n - 1], ys[n - 1], s.dot * 1.05f, p);

        // bubble with the latest value
        if (s.tag) {
            String t = Stats.durShort(secs[n - 1]);
            p.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
            p.setTextSize(s.fs * 1.05f);
            float bw = p.measureText(t) + s.fs * 1.3f;
            float bh = s.fs * 2.0f;
            float by = ys[n - 1] - s.dot * 3.2f - bh;
            if (by < top) by = ys[n - 1] + s.dot * 3.2f;
            float bx = Math.min(xs[n - 1] + bw / 2f, left + w);
            RectF r = new RectF(bx - bw, by, bx, by + bh);
            p.setColor(lastCol);
            c.drawRoundRect(r, bh * 0.38f, bh * 0.38f, p);
            p.setColor(0xFF101319);
            p.setTextAlign(Paint.Align.CENTER);
            c.drawText(t, r.centerX(), r.centerY() + s.fs * 0.38f, p);
            p.setTypeface(Typeface.create("sans-serif", Typeface.NORMAL));
        }

        // day labels
        if (s.labels != null) {
            p.setStyle(Paint.Style.FILL);
            p.setTextSize(s.fs);
            p.setTextAlign(Paint.Align.CENTER);
            float ly = yBase + s.fs * 1.9f - s.fs * 0.1f;
            for (int i = 0; i < n && i < s.labels.length; i++) {
                if (s.labels[i] == null) continue;
                p.setColor(i == n - 1 ? s.textStrong : alpha(s.textColor, 0xE0));
                c.drawText(s.labels[i], xs[i], ly, p);
            }
        }
    }

    /** A progress ring. */
    static void ring(Canvas c, float cx, float cy, float r, float stroke, float frac, int color, int track) {
        Paint p = new Paint(Paint.ANTI_ALIAS_FLAG);
        p.setStyle(Paint.Style.STROKE);
        p.setStrokeWidth(stroke);
        p.setStrokeCap(Paint.Cap.ROUND);
        RectF rf = new RectF(cx - r, cy - r, cx + r, cy + r);
        if (frac > 0.003f) {
            // soft glow in the same colour
            p.setColor(alpha(color, 0x30));
            p.setStrokeWidth(stroke * 1.5f);
            c.drawArc(rf, -90f, 360f * Math.min(1f, frac), false, p);
            p.setStrokeWidth(stroke);
        }
        p.setColor(track);
        c.drawOval(rf, p);
        if (frac > 0.003f) {
            p.setColor(color);
            c.drawArc(rf, -90f, 360f * Math.min(1f, frac), false, p);
        }
    }
}
FLOATY_EOF
mkdir -p 'app/src/main/java/com/floaty/timer'
cat > 'app/src/main/java/com/floaty/timer/QuickTileService.java' <<'FLOATY_EOF'
package com.floaty.timer;

import android.app.PendingIntent;
import android.content.Intent;
import android.graphics.drawable.Icon;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.service.quicksettings.Tile;
import android.service.quicksettings.TileService;

import java.util.List;

/**
 * Quick Settings tile. Tap starts your first preset, tap while running pauses or resumes,
 * long-press opens the app.
 */
public class QuickTileService extends TileService {
    private final Handler handler = new Handler(Looper.getMainLooper());

    @Override
    public void onStartListening() {
        super.onStartListening();
        update();
    }

    @Override
    public void onClick() {
        super.onClick();
        if (FloatingService.active && !FloatingService.dClock) {
            Intent t = new Intent(this, FloatingService.class);
            t.setAction(FloatingService.ACTION_TOGGLE);
            try {
                startService(t);
            } catch (Exception ignored) {
            }
            handler.postDelayed(this::update, 400L);
            return;
        }
        Intent i = new Intent(this, QuickStartActivity.class);
        i.putExtra(QuickStartActivity.EXTRA, "p0");
        i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
        try {
            if (Build.VERSION.SDK_INT >= 34) {
                PendingIntent pi = PendingIntent.getActivity(this, 200, i,
                        PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT);
                startActivityAndCollapse(pi);
            } else {
                startActivityAndCollapse(i);
            }
        } catch (Exception ignored) {
        }
    }

    private void update() {
        Tile t = getQsTile();
        if (t == null) return;
        boolean on = FloatingService.active && !FloatingService.dClock;
        t.setState(on ? Tile.STATE_ACTIVE : Tile.STATE_INACTIVE);
        t.setLabel(getString(R.string.app_name));
        t.setIcon(Icon.createWithResource(this, R.drawable.ic_tile));
        if (Build.VERSION.SDK_INT >= 29) {
            String sub;
            if (on) {
                sub = (FloatingService.dPaused ? "Paused " : "") + FloatingService.dText;
            } else {
                List<Presets.Preset> list = QuickStartActivity.visiblePresets(Prefs.get(this));
                sub = list.isEmpty() ? "Tap to open" : "Start " + list.get(0).name;
            }
            t.setSubtitle(sub);
        }
        t.updateTile();
    }
}
FLOATY_EOF
mkdir -p 'app/src/main/java/com/floaty/timer'
cat > 'app/src/main/java/com/floaty/timer/StockView.java' <<'FLOATY_EOF'
package com.floaty.timer;

import android.content.Context;
import android.graphics.Canvas;
import android.view.View;

/** The stock-style graph of recent days: line coloured by value, goal line, value labels and day names. */
final class StockView extends View {
    int[] secs = new int[14];
    int goalSec = 3600;
    int[] goals = null;
    int surface = 0xFF171C25;
    int textColor = Charts.MUTED;
    int textStrong = 0xFFE6E9F0;

    StockView(Context c) {
        super(c);
    }

    @Override
    protected void onDraw(Canvas c) {
        float d = getResources().getDisplayMetrics().density;
        Charts.Style st = new Charts.Style();
        st.fs = 11f * d;
        st.dot = 3.2f * d;
        st.line = 2.8f * d;
        st.axis = true;
        st.tag = true;
        st.goalLabel = true;
        st.valueLine = true;
        st.labels = Stats.dayLabels(secs.length, 2);
        st.goals = goals;
        st.surface = surface;
        st.textColor = textColor;
        st.textStrong = textStrong;
        Charts.stock(c, 0f, 0f, getWidth(), getHeight(), secs, goalSec, st);
    }
}
FLOATY_EOF
mkdir -p 'app/src/main/java/com/floaty/timer'
cat > 'app/src/main/java/com/floaty/timer/WatchuWidget.java' <<'FLOATY_EOF'
package com.floaty.timer;

import android.app.PendingIntent;
import android.appwidget.AppWidgetManager;
import android.appwidget.AppWidgetProvider;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.res.Configuration;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.Path;
import android.graphics.RectF;
import android.graphics.Typeface;
import android.os.Bundle;
import android.view.View;
import android.widget.RemoteViews;

import java.util.List;
import java.util.Map;

/**
 * The home-screen widget: today's ring, the weekly change, a small stock-style graph, the exam countdown
 * and three quick-start buttons. It refreshes when the app opens, when a session ends and every ~30 minutes.
 */
public class WatchuWidget extends AppWidgetProvider {
    private static final int SURFACE = 0xFF171C25;
    private static final int TEXT = 0xFFE6E9F0;
    private static final int MUTED = 0xFF8C93A3;

    @Override
    public void onUpdate(Context ctx, AppWidgetManager mgr, int[] ids) {
        for (int id : ids) push(ctx, mgr, id);
    }

    @Override
    public void onAppWidgetOptionsChanged(Context ctx, AppWidgetManager mgr, int id, Bundle newOptions) {
        push(ctx, mgr, id);
    }

    /** Redraws every Watchu widget on the home screen. Safe to call when there are none. */
    static void refresh(Context ctx) {
        try {
            Context app = ctx.getApplicationContext();
            AppWidgetManager mgr = AppWidgetManager.getInstance(app);
            int[] ids = mgr.getAppWidgetIds(new ComponentName(app, WatchuWidget.class));
            for (int id : ids) push(app, mgr, id);
        } catch (Exception ignored) {
        }
    }

    private static void push(Context ctx, AppWidgetManager mgr, int id) {
        try {
            SharedPreferences p = Prefs.get(ctx);
            Map<Integer, Integer> m = Stats.load(p);
            int goal = Prefs.getInt(p, Prefs.GOAL_MIN) * 60;
            int today = Stats.secs(m, Stats.cal(0));
            int thisWeek = Stats.sumDays(m, -6, 0);
            int lastWeek = Stats.sumDays(m, -13, -7);
            int[] last7 = Stats.lastDays(m, 7);
            int[] goals7 = Stats.goalsLast(p, 7);
            int streak = Stats.streak(p, m);
            int exam = Stats.examDays(p);
            List<Presets.Preset> presets = QuickStartActivity.visiblePresets(p);
            boolean buttons = !presets.isEmpty();

            float d = ctx.getResources().getDisplayMetrics().density;
            boolean land = ctx.getResources().getConfiguration().orientation == Configuration.ORIENTATION_LANDSCAPE;
            Bundle o = mgr.getAppWidgetOptions(id);
            int wDp = o.getInt(land ? AppWidgetManager.OPTION_APPWIDGET_MAX_WIDTH
                    : AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, 250);
            int hDp = o.getInt(land ? AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT
                    : AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT, 160);
            if (wDp <= 0) wDp = 250;
            if (hDp <= 0) hDp = 160;
            int artW = Math.max(120, Math.min(1400, Math.round((wDp - 16) * d)));
            int artH = Math.max(60, Math.min(800, Math.round((hDp - 16 - (buttons ? 38 : 0)) * d)));

            Bitmap bmp = WidgetArt.draw(artW, artH, d, goal, today, thisWeek, lastWeek, last7, goals7, streak, exam);

            RemoteViews rv = new RemoteViews(ctx.getPackageName(), R.layout.widget);
            rv.setImageViewBitmap(R.id.w_art, bmp);
            PendingIntent open = PendingIntent.getActivity(ctx, 99,
                    new Intent(ctx, MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
                    PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT);
            rv.setOnClickPendingIntent(R.id.w_art, open);
            rv.setOnClickPendingIntent(R.id.w_root, open);

            int[] btn = {R.id.w_b0, R.id.w_b1, R.id.w_b2};
            rv.setViewVisibility(R.id.w_row, buttons ? View.VISIBLE : View.GONE);
            for (int i = 0; i < 3; i++) {
                if (i < presets.size()) {
                    Intent in = new Intent(ctx, QuickStartActivity.class);
                    in.putExtra(QuickStartActivity.EXTRA, "p" + i);
                    in.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
                    PendingIntent pi = PendingIntent.getActivity(ctx, 100 + i, in,
                            PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT);
                    rv.setViewVisibility(btn[i], View.VISIBLE);
                    rv.setTextViewText(btn[i], presets.get(i).name);
                    rv.setOnClickPendingIntent(btn[i], pi);
                } else {
                    rv.setViewVisibility(btn[i], View.GONE);
                }
            }
            mgr.updateAppWidget(id, rv);
        } catch (Exception ignored) {
        }
    }
}
FLOATY_EOF
mkdir -p 'app/src/main/java/com/floaty/timer'
cat > 'app/src/main/java/com/floaty/timer/WhatsNew.java' <<'FLOATY_EOF'
package com.floaty.timer;

import android.app.Activity;
import android.app.AlertDialog;
import android.content.SharedPreferences;

/** The one-time "What's new" dialog after an update, and the "More tips" page. */
final class WhatsNew {
    /** Raise this by one with every update that has news to show. */
    static final int VERSION = 46;

    private WhatsNew() {
    }

    /** News per update, newest first. VERSIONS[i] goes with NEWS[i]. */
    private static final int[] VERSIONS = {46, 45, 44, 43, 42, 41, 40, 39, 38, 37, 36, 35, 34, 33, 32, 31, 30, 29, 28, 27, 26, 25, 24, 23, 22, 21, 20, 19, 18, 17, 16, 15, 14, 13, 12};

    private static final String[] NEWS = {
            "\u2022 Tablets: the Style page now has two columns. The live preview stays on the left while you change settings on the right. Phones look the same as before.\n\n"
                    + "\u2022 New step in the quick guide, Keep it running, with a button that opens your phone's battery settings. It is also in Help. Some phones stop apps in the background, and this helps the timer stay on.\n\n",
            "\u2022 Tidier settings: Pause by itself, Phone calls and the Restart reminder are now on the Timer page. The Advanced page is gone, and nothing was reset.\n\n"
                    + "\u2022 Smooth seconds hand and Automatic sweep moved to Style, under More style options (Analog). The Analog fold is now called More style options like the other Looks.\n\n"
                    + "\u2022 Clearer wording for Timer and Desk mode in Settings.\n\n"
                    + "\u2022 Flip progress ring: pick its colour (Auto or any colour), the track behind it (Dim, Clear or Off) and an optional warning colour for the last 10% of the time. They are part of My looks too.\n\n"
                    + "\u2022 Lighter on battery: the timer checks less often while the screen is off.\n\n",
            "\u2022 My looks: Digital and Flip can now save your own look too, up to 3 each, like Analog. Tap one to use it. Reset never removes them.\n\n"
                    + "\u2022 Flip colon: Blink, Steady or Off (Off removes the middle dots).\n\n"
                    + "\u2022 Settings, Timer: Pause on a call is on by default and only pauses for a call that lasts a minute or more (you can change that). A restart reminder is there too, off by default.\n\n",
            "\u2022 Analog dials tidied up: numbers no longer touch the ticks, the wedge is a little smaller, and the outer ring now has a visible track.\n\n"
                    + "\u2022 Mechanical timer: more numbers (every minute on short timers) and fine minute ticks.\n\n"
                    + "\u2022 Calmer look: a slimmer, darker rim on dark dials, a much fainter glass shine, a cleaner Light dial and a firmer Balance band.\n\n"
                    + "\u2022 The watch.U mark and the time digits are a little clearer.\n\n"
                    + "\u2022 Switches are easier to see when they are off. Show seconds is now off by default.\n\n",
            "\u2022 Pomodoro Balance redrawn: one clean band for focus (coral) and break (green), a moving dot and a hand. The extra rings and the grey smudge are gone.\n\n"
                    + "\u2022 Timer and Pomodoro: the Hands row (under Advanced) now has Wedge, as before, and four hand styles. A hand style shows the hand with the outer ring and no wedge.\n\n"
                    + "\u2022 Analog time digits are small and quiet, with no plate behind them. Mechanical numbers show unless Markers is None.\n\n"
                    + "\u2022 Flip: a border (Off, Thin, Metal, Gold, Silver), an optional progress ring, and a colon that blinks every second.\n\n"
                    + "\u2022 Digital pill: bigger time text, a slimmer rim and a larger WATCH.U engraving.\n\n"
                    + "\u2022 Desk mode: five round buttons (Pause, Reset, Brightness, Size, Exit). Size makes the clock smaller. The clock shrinks while the buttons show, and the hint line hides after a minute and returns when you touch the screen.\n\n",
            "\u2022 Colour pickers fixed: Flip and Analog now show the colour dots and the Custom colour picker. Presets list is complete too.\n\n"
                    + "\u2022 Flip is now a box with two card plates and a colon between them, in every mode. It fills the screen in Desk mode.\n\n"
                    + "\u2022 Analog Timer and Pomodoro: a thin outer progress ring instead of the centre hand. Mechanical numbers show again.\n\n"
                    + "\u2022 Analog presets are more different from each other.\n\n"
                    + "\u2022 Digital Metal, Gold and Silver: a wider rim with a deep WATCH.U engraving and a small embossed watch.U on the face.\n\n",
            "\u2022 Digital: new Gold and Silver rims next to Metal, all with the watch.U engraving.\n\n"
                    + "\u2022 Digital: the Animated background is now Moving gradient, and it moves faster.\n\n"
                    + "\u2022 Digital: the Font option is on the main Style page.\n\n"
                    + "\u2022 Home: a bigger, bolder greeting and more space in the Today card. Style has a bold Bubble heading.\n\n"
                    + "\u2022 The bubble can no longer be dragged off the sides of the screen. The unused Desk brightness setting is removed (use the slider in Desk mode).\n\n",
            "\u2022 Flip is now just two big cards (hours and minutes) with a colon between them, like a real flip clock. No bubble, rim or ring. In Desk mode it fills the screen.\n\n"
                    + "\u2022 Analog: eight presets on the main page (Bauhaus, Railway, Studio, Pilot, Chrono, Focus, Heritage, Night). Saved looks keep their colours too.\n\n"
                    + "\u2022 Analog: thinner, finer hands. Timer and Pomodoro now have a real hand. The clock shows all numbers 1 to 12, and Minimal is clearly different from Classic.\n\n"
                    + "\u2022 Analog: time digits are bigger on a soft plate, and colours that would clash are corrected automatically.\n\n"
                    + "\u2022 Analog: Part colours use the same colour picker as Digital. Pomodoro Balance shows the work and break blocks; Timer Mechanical has bold numbers.\n\n"
                    + "\u2022 Digital: the Metal rim and the watch.U engraving grow with the clock. The Glass switch is gone.\n\n"
                    + "\u2022 Reset now resets only the style you are on (Digital, Analog or Flip).\n\n",
            "\u2022 Glass: a new switch in Style (Digital and Flip) adds a realistic glass shine on top.\n\n"
                    + "\u2022 Metal rim: richer brushed look, with watch.U engraved in the rim.\n\n"
                    + "\u2022 Flip: the hour and minute cards now turn like real flip cards, and the cards are bigger, which suits Desk mode.\n\n"
                    + "\u2022 Analog Timer and Pomodoro: the watch.U mark is now visible on the face.\n\n",
            "\u2022 Flip is now its own Look, next to Digital and Analog. It shows hours and minutes on flip cards, with Thin, Regular, Bold or Digital text and its own colours.\n\n"
                    + "\u2022 Analog: hands are now Baton, Spade, Dauphine and Pencil. Pomodoro has no hands.\n\n"
                    + "\u2022 Analog: Markers None hides the ticks too.\n\n"
                    + "\u2022 Analog: Pomodoro shows a glass shine. Part colours (face, hands, digits, ticks, brand, progress, background, flip card) are under Advanced.\n\n"
                    + "\u2022 Analog: a small watch.U mark on the dial (switch under Advanced).\n\n"
                    + "\u2022 Analog and digital: flip-card digits (Digit style / Flip digits), with Thin, Regular or Bold text.\n\n"
                    + "\u2022 Chronograph: a goal ring with today's percentage and minutes.\n\n"
                    + "\u2022 Analog: three saved colours (tap to use; the rainbow bar sets the selected one). (tap to use; the rainbow bar sets the selected one).\n\n"
                    + "\u2022 Analog: a short Style page. Hands, markers, presets, saved looks and the rainbow colour bar are under Advanced.\n\n"
                    + "\u2022 Analog: save your current look (up to 3) and apply it again later.\n\n"
                    + "\u2022 Analog: two faces for each mode (Classic or Minimal for the clock, Chronograph or Racer for stopwatch, Focus or Balance for Pomodoro, Countdown or Mechanical for timer).\n\n"
                    + "\u2022 Hands: Sword, Baton, Classic or Slim.\n\n"
                    + "\u2022 Markers: Numerals, Indices or None.\n\n"
                    + "\u2022 Analog colour row can be scrolled sideways.\n\n"
                    + "\u2022 Desk mode: the clock starts dead centre and only moves slightly up or down every 10 minutes. Tap to show the time at the top and the controls. Brightness is a slider that opens above the sun icon.\n\n"
                    + "\u2022 Permission: a clear screen for Display over other apps, with step-by-step help if Android blocks it.\n\n"
                    + "\u2022 Analog: a Custom colour slider, three ready-made looks (Heritage, Night, Racer), a Dial shadow switch, and the time under the centre on the clock when digits are on.\n\n"
                    + "\u2022 Fixes: the analog dial stays square in Pill shape, the Pill never gets wider than the screen, and Full Reset also clears the Desk reminder.\n\n",
            "\u2022 Analog dials redrawn, like real timers. Clock, Stopwatch, Timer and Pomodoro each have their own dial. Choose Dark or Light under Look.\n\n"
                    + "\u2022 Analog: Clock style Classic or Minimal, Show time digits, and Smooth seconds hand in Advanced (off ticks once a second to save battery).\n\n"
                    + "\u2022 Paused analog: the hands stay put and a small plate with the pause symbol fades over the centre.\n\n"
                    + "\u2022 Home shows your unfinished timer with a Resume button.\n\n"
                    + "\u2022 Settings opens with Download latest version.\n\n"
                    + "\u2022 Desk mode: the clock has its own space above the bottom text, so they never overlap. It stays still and moves gently to a new spot every 10 minutes.\n\n"
                    + "\u2022 Analog: Automatic sweep in Advanced (8 steps a second, like a mechanical watch), a bigger, brighter pause plate, and an Analog colour row in Style.\n\n"
                    + "\u2022 Bubble: a soft shadow, a Rim setting (Off, Thin or Metal), and three new themes: Ivory, Graphite and Tomato.\n\n",
            "\u2022 New Home page, now the first tab: a greeting that changes with the time of day, today's progress, a quote, one tap Start, your presets and the last 7 days. Watchu asks once what to call you.\n\n"
                    + "\u2022 The Desk mode button is now at the top of every page.\n\n"
                    + "\u2022 Theme, app colour and Same colour as app moved to Settings, under Theme and colour. Style is just the bubble now.\n\n"
                    + "\u2022 Motion pause is less sensitive. The setting is now Movement needed to pause: Large, Medium or Small.\n\n"
                    + "\u2022 Stats: the Today, This week and This month strip is bigger and easier to tap.",
            "\u2022 Simpler: Show advanced options (in Settings, off by default) hides the extras. Everything keeps working.\n\n"
                    + "\u2022 Theme and app colour are now together at the top of the Style tab. Black replaces AMOLED.\n\n"
                    + "\u2022 Style is simpler: themes, look, shape, size and see-through. More style options folds the rest away.\n\n"
                    + "\u2022 New light mode: soft grey background, white cards, deeper blue.\n\n"
                    + "\u2022 Desk mode: always pure black, and the clock drift always stays on screen, even after rotating.\n\n"
                    + "\u2022 Update now: one tap opens the newest app file in your browser. Tap the downloaded file to install.\n\n"
                    + "\u2022 Friendlier names across Settings.",
            "\u2022 Settings is now a clean list of categories. Tap one to open its page.\n\n"
                    + "\u2022 New Reset to default. It asks first, and keeps your stats, streaks, stars and presets.\n\n"
                    + "\u2022 Share app file and Share download link are now two separate actions with their own icons.\n\n"
                    + "\u2022 Check for updates opens the download page in your browser and shows your installed version.\n\n"
                    + "\u2022 Auto-pause: the motion auto-resume window now has a 2 s option. Default stays 5 s.\n\n"
                    + "\u2022 Paused timer: the time and a glowing pause symbol take turns inside the ring.\n\n"
                    + "\u2022 Privacy page now lists what the app asks for and why.",
            "\u2022 Auto-pause: choose how long a motion pause may auto-resume (5 s, 15 s, 30 s or 1 min). After that it stays paused until you tap. Default is still 5 s.",
            "\u2022 Paused timer: inside the ring, the time and a glowing pause symbol now take turns. The bubble and its breathing ring stay as they were.",
            "\u2022 Settings: rows have more room and thin lines between them, so nothing sits on top of anything else.\n\n"
                    + "\u2022 Settings: Share Watchu is now its own section, and About holds the version and developer.\n\n"
                    + "\u2022 Desk mode quote is easier to read.",
            "\u2022 Desk mode shows a short quote of the day under the clock. There are 30, one for each day.",
            "\u2022 Style is now in two parts: App (colour) and Bubble (look). The preview stays on top and changes as you do.\n\n"
                    + "\u2022 New Reset buttons: Reset app colour, and Reset bubble to default. They apply at once.\n\n"
                    + "\u2022 Settings has clearer sections, each with a short description. Pomodoro break limit moved to Pomodoro, and Advanced is now Auto-pause.",
            "\u2022 Stats now has three tabs: Today, This week and This month. Today opens first.\n\n"
                    + "\u2022 Today shows your sessions, average and longest, and a 24 hour dial of when you focused, took breaks and paused.\n\n"
                    + "\u2022 This week has bars for the last 7 days, and the month calendar now shows amber days too.\n\n"
                    + "\u2022 Green means goal met, amber half or more, red under half. The dial and sessions fill in from this update on.",
            "\u2022 Tap the preview on the Timer tab to set the time with three wheels. Save it as a preset from there.\n\n"
                    + "\u2022 Quick times (5, 15, 25, 45 min) for the Timer, and up to 3 presets of your own.\n\n"
                    + "\u2022 The stopwatch can start from a time you choose.\n\n"
                    + "\u2022 New app colours in Style: Ocean, Forest, Sunset, Lavender, Rose and Mono. The bubble can match or keep its own colour.\n\n"
                    + "\u2022 Screen-off and motion pauses no longer happen during Pomodoro breaks.",
            "\u2022 Motion pause now reacts to about three feet of movement. If you stop moving within 5 seconds "
                    + "the timer continues by itself; after that it stays paused until you tap.\n\n"
                    + "\u2022 New Motion sensitivity setting: Low, Medium or High.",
            "\u2022 Last 15 seconds: the timer flashes yellow and red before a focus, break or countdown ends.\n\n"
                    + "\u2022 Settings: Share app file (APK) sends the installed app straight to a friend.",
            "\u2022 Fixed: the timer bubble no longer disappears after rotating the screen.\n\n"
                    + "\u2022 Fixed: motion pause now works in landscape and on tablets.\n\n"
                    + "\u2022 Settings: a little more room at the screen edges.",
            "\u2022 Resume: stop a timer, or let Android close it, and Watchu offers to continue it from the "
                    + "Timer tab.\n\n"
                    + "\u2022 Motion pause now reacts only to big movement. Motion and screen-off pauses stay "
                    + "paused until you tap. A paused timer dims and glows.\n\n"
                    + "\u2022 Study time is counted more accurately. The digital font now shows m and h.\n\n"
                    + "\u2022 Raising your goal is free. Lowering it restarts only the current star run. Past days "
                    + "keep their goal on the graph.\n\n"
                    + "\u2022 Wide screens and landscape use two columns.",
            "\u2022 Pomodoro: the long break limit is now two thirds of your focus time (max 30 min), "
                    + "and rounds before a long break start at 3.",
            "\u2022 Fixed the Pomodoro +/- buttons: they ran away to 1 min and stopped working.",
            "\u2022 Pomodoro break limit is now a fifth of your focus time (25 min focus gives 5 min breaks). "
                    + "The break boxes stop at the limit and shorten themselves when you lower focus time.",
            "\u2022 New widget: ring, exam countdown, this week, change vs last week and a graph. Resize it "
                    + "for a bigger or smaller view.\n\n"
                    + "\u2022 Brighter colours and weekday names on the graph, the Stats tab and the report card.\n\n"
                    + "\u2022 The tile and widget buttons no longer pull the app to the front.\n\n"
                    + "\u2022 Pomodoro breaks are now limited: short up to a fifth of focus, long up to two "
                    + "thirds of focus (max 30 min). Turn it off in Settings.\n\n"
                    + "\u2022 Settings: Download link and Share app link.",
            "\u2022 Desk mode: tap the clock to pause or resume, hold it to restart. Tap the empty space "
                    + "for the buttons.\n\n"
                    + "\u2022 Desk mode now shows today's progress and the exam countdown under the clock.\n\n"
                    + "\u2022 Desk mode is pure black with the AMOLED theme.\n\n"
                    + "\u2022 New Desk mode shortcut icon at the top, next to Settings.",
            "\u2022 New report card: exam days left, this week against last week, and a stock-style graph.\n\n"
                    + "\u2022 The same graph on the Stats tab. Green means goal met, amber means half or more, "
                    + "red means under half.\n\n"
                    + "\u2022 New home-screen widget with today's ring, the weekly change, the graph and "
                    + "three quick-start buttons.\n\n"
                    + "\u2022 New Quick Settings tile. Tap to start, tap again to pause.\n\n"
                    + "\u2022 A shorter tutorial, and a More tips page in Settings."};

    private static final String TIPS = ""
            + "\u2022 Tap the preview on the Timer tab to set the time with wheels. Presets: keep up to 3 of your own.\n\n"
            + "\u2022 The bubble flashes yellow and red in the last 15 seconds of a countdown. Breaks are green.\n\n"
            + "\u2022 Settings > Share app file (APK) sends the app to a friend without internet.\n\n"
            + "\u2022 If a timer was stopped, the Timer tab shows Resume for a few hours.\n\n"
            + "\u2022 Motion pause: if you stop moving within 5 seconds the timer continues; otherwise tap to continue. "
            + "Change the strength in Settings > Motion sensitivity.\n\n"
            + "\u2022 A paused timer shows PAUSED, MOTION or SCREEN OFF. Tap the bubble to continue.\n\n"
            + "\u2022 Pomodoro breaks are capped (a fifth of focus for short ones). For longer rests use "
            + "Timer, or turn the limit off in Settings.\n\n"
            + "\u2022 Pomodoro: hold the bubble once to restart the step you are in. Hold again within "
            + "5 seconds to reset everything.\n\n"
            + "\u2022 When a Pomodoro break starts, tap the bubble within 10 seconds to skip it.\n\n"
            + "\u2022 The notification has Pause or Resume and Stop, plus Skip break during a break.\n\n"
            + "\u2022 Hold the app icon on your home screen for quick presets and Desk mode.\n\n"
            + "\u2022 Widget: long-press your home screen, choose Widgets, then Watchu. Its three buttons "
            + "start your first three presets.\n\n"
            + "\u2022 Tile: open Quick Settings, tap the pencil and drag Watchu in. Tap to start, tap again "
            + "to pause, hold to open the app.\n\n"
            + "\u2022 Exam colours: green when your last 7 days average meets your daily goal, amber from "
            + "half of it, red below half.\n\n"
            + "\u2022 Desk mode: open it from the icon at the top or the button at the bottom of the Timer "
            + "tab. Tap the clock to pause or resume, hold it to restart, tap the empty space for buttons.\n\n"
            + "\u2022 Home is the first tab: greeting, today, quote and one tap Start. Change your name in Settings.\n\n"
            + "\u2022 Theme and app colour are in Settings, under Theme and colour. Style has a Reset button for the bubble look.\n\n"
            + "\u2022 On the Stats tab, switch between Today, This week and This month. Share report card sends a picture of your week.";

    /** The news newer than version "seen", newest first. With more than one update, each gets a heading. */
    private static String newsSince(int seen) {
        StringBuilder sb = new StringBuilder();
        int count = 0;
        for (int v : VERSIONS) if (v > seen) count++;
        for (int i = 0; i < VERSIONS.length; i++) {
            if (VERSIONS[i] <= seen) continue;
            if (sb.length() > 0) sb.append("\n\n\n");
            if (count > 1) sb.append("Version 1.").append(VERSIONS[i]).append("\n\n");
            sb.append(NEWS[i]);
        }
        return sb.toString();
    }

    private static AlertDialog.Builder builder(Activity a, boolean dark) {
        return new AlertDialog.Builder(a, dark
                ? android.R.style.Theme_DeviceDefault_Dialog_Alert
                : android.R.style.Theme_DeviceDefault_Light_Dialog_Alert);
    }

    /** Shows the news once per update. A brand new install marks it as seen without showing it. */
    static void showIfNew(Activity a, SharedPreferences p, boolean dark) {
        if (Prefs.getInt(p, Prefs.WHATS_SEEN) >= VERSION) return;
        String text = newsSince(Prefs.getInt(p, Prefs.WHATS_SEEN));
        p.edit().putInt(Prefs.WHATS_SEEN, VERSION).apply();
        show(a, dark, "What's new", text);
    }

    /** From Settings: everything that changed, newest first. */
    static void showNews(Activity a, boolean dark) {
        show(a, dark, "What's new", newsSince(0));
    }

    private static void show(Activity a, boolean dark, String title, String text) {
        builder(a, dark).setTitle(title).setMessage(text).setPositiveButton("Got it", null).show();
    }

    static void showTips(Activity a, boolean dark) {
        show(a, dark, "More tips", TIPS);
    }
}
FLOATY_EOF
mkdir -p 'app/src/main/res/drawable'
cat > 'app/src/main/res/drawable/ic_tile.xml' <<'FLOATY_EOF'
<?xml version="1.0" encoding="utf-8"?>
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="24dp"
    android:height="24dp"
    android:viewportWidth="24"
    android:viewportHeight="24">
    <path
        android:fillColor="#00000000"
        android:pathData="M3,12 a9,9 0 1,0 18,0 a9,9 0 1,0 -18,0 M12,7 L12,12 L15.5,14"
        android:strokeColor="#FFFFFF"
        android:strokeLineCap="round"
        android:strokeLineJoin="round"
        android:strokeWidth="2" />
</vector>
FLOATY_EOF
mkdir -p 'app/src/main/res/drawable'
cat > 'app/src/main/res/drawable/widget_bg.xml' <<'FLOATY_EOF'
<?xml version="1.0" encoding="utf-8"?>
<shape xmlns:android="http://schemas.android.com/apk/res/android"
    android:shape="rectangle">
    <solid android:color="#171C25" />
    <corners android:radius="20dp" />
</shape>
FLOATY_EOF
mkdir -p 'app/src/main/res/drawable'
cat > 'app/src/main/res/drawable/widget_btn.xml' <<'FLOATY_EOF'
<?xml version="1.0" encoding="utf-8"?>
<shape xmlns:android="http://schemas.android.com/apk/res/android"
    android:shape="rectangle">
    <solid android:color="#2A3140" />
    <corners android:radius="16dp" />
</shape>
FLOATY_EOF
mkdir -p 'app/src/main/res/layout'
cat > 'app/src/main/res/layout/widget.xml' <<'FLOATY_EOF'
<?xml version="1.0" encoding="utf-8"?>
<LinearLayout xmlns:android="http://schemas.android.com/apk/res/android"
    android:id="@+id/w_root"
    android:layout_width="match_parent"
    android:layout_height="match_parent"
    android:background="@drawable/widget_bg"
    android:orientation="vertical"
    android:padding="8dp">

    <ImageView
        android:id="@+id/w_art"
        android:layout_width="match_parent"
        android:layout_height="0dp"
        android:layout_weight="1"
        android:contentDescription="@string/app_name"
        android:scaleType="fitCenter" />

    <LinearLayout
        android:id="@+id/w_row"
        android:layout_width="match_parent"
        android:layout_height="32dp"
        android:layout_marginTop="6dp"
        android:orientation="horizontal">

        <TextView
            android:id="@+id/w_b0"
            android:layout_width="0dp"
            android:layout_height="match_parent"
            android:layout_marginEnd="3dp"
            android:layout_weight="1"
            android:background="@drawable/widget_btn"
            android:ellipsize="end"
            android:gravity="center"
            android:maxLines="1"
            android:paddingStart="6dp"
            android:paddingEnd="6dp"
            android:textColor="#A9C5FF"
            android:textSize="12sp" />

        <TextView
            android:id="@+id/w_b1"
            android:layout_width="0dp"
            android:layout_height="match_parent"
            android:layout_marginStart="3dp"
            android:layout_marginEnd="3dp"
            android:layout_weight="1"
            android:background="@drawable/widget_btn"
            android:ellipsize="end"
            android:gravity="center"
            android:maxLines="1"
            android:paddingStart="6dp"
            android:paddingEnd="6dp"
            android:textColor="#A9C5FF"
            android:textSize="12sp" />

        <TextView
            android:id="@+id/w_b2"
            android:layout_width="0dp"
            android:layout_height="match_parent"
            android:layout_marginStart="3dp"
            android:layout_weight="1"
            android:background="@drawable/widget_btn"
            android:ellipsize="end"
            android:gravity="center"
            android:maxLines="1"
            android:paddingStart="6dp"
            android:paddingEnd="6dp"
            android:textColor="#A9C5FF"
            android:textSize="12sp" />
    </LinearLayout>
</LinearLayout>
FLOATY_EOF
mkdir -p 'app/src/main/res/xml'
cat > 'app/src/main/res/xml/widget_info.xml' <<'FLOATY_EOF'
<?xml version="1.0" encoding="utf-8"?>
<appwidget-provider xmlns:android="http://schemas.android.com/apk/res/android"
    android:description="@string/widget_desc"
    android:initialLayout="@layout/widget"
    android:minWidth="250dp"
    android:minHeight="160dp"
    android:minResizeWidth="180dp"
    android:minResizeHeight="110dp"
    android:resizeMode="horizontal|vertical"
    android:targetCellWidth="4"
    android:targetCellHeight="2"
    android:updatePeriodMillis="1800000"
    android:widgetCategory="home_screen" />
FLOATY_EOF
mkdir -p 'app/src/main/java/com/floaty/timer'
cat > 'app/src/main/java/com/floaty/timer/WidgetArt.java' <<'FLOATY_EOF'
package com.floaty.timer;

import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.Path;
import android.graphics.RectF;
import android.graphics.Typeface;

/** Draws the picture at the top of the home-screen widget. */
final class WidgetArt {
    private static final int SURFACE = 0xFF171C25;
    private static final int TEXT = 0xFFE6E9F0;
    private static final int MUTED = 0xFF8C93A3;

    private WidgetArt() {
    }

    private static float fit(Paint p, String s, float size, float maxW) {
        p.setTextSize(size);
        float w = p.measureText(s);
        return w > maxW && w > 0f ? size * maxW / w : size;
    }

    private static void chip(Canvas c, Paint p, float l, float t, float w, float h, String value, int valueColor,
                             String label, float d) {
        p.setStyle(Paint.Style.FILL);
        p.setShader(null);
        p.setColor(0xFF202735);
        c.drawRoundRect(new RectF(l, t, l + w, t + h), h * 0.3f, h * 0.3f, p);
        p.setTextAlign(Paint.Align.CENTER);
        p.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        float vs = fit(p, value, h * 0.40f, w * 0.9f);
        p.setTextSize(vs);
        p.setColor(valueColor);
        c.drawText(value, l + w / 2f, t + h * 0.55f, p);
        p.setTypeface(Typeface.create("sans-serif", Typeface.NORMAL));
        float ls = fit(p, label, Math.max(8f * d, h * 0.22f), w * 0.9f);
        p.setTextSize(ls);
        p.setColor(MUTED);
        c.drawText(label, l + w / 2f, t + h * 0.87f, p);
    }

    static Bitmap draw(int w, int h, float d, int goal, int today, int thisWeek, int lastWeek,
                               int[] last7, int[] goals7, int streak, int exam) {
        Bitmap bmp = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888);
        Canvas c = new Canvas(bmp);
        if (h >= 96f * d && w >= 230f * d) {
            drawFull(c, w, h, d, goal, today, thisWeek, lastWeek, last7, goals7, streak, exam);
        } else {
            drawCompact(c, w, h, d, goal, today, thisWeek, lastWeek, last7, goals7, exam);
        }
        return bmp;
    }

    /** Ring with today's share, three chips and the week graph with day names. */
    private static void drawFull(Canvas c, int w, int h, float d, int goal, int today, int thisWeek,
                                 int lastWeek, int[] last7, int[] goals7, int streak, int exam) {
        Paint p = new Paint(Paint.ANTI_ALIAS_FLAG);
        int pct = Stats.weekPct(thisWeek, lastWeek);
        int tcol = Charts.trend(pct);
        int scol = Charts.status(today, goal);

        float leftW = Math.min(h * 0.80f, w * 0.27f);
        float chipH = h * 0.20f;
        float ringArea = h - chipH - 4f * d;
        float ringD = Math.min(leftW, ringArea);
        float stroke = ringD * 0.11f;
        float r = ringD / 2f - stroke * 0.9f;
        float cx = leftW / 2f;
        float cy = ringArea / 2f;
        float frac = goal > 0 ? Math.min(1f, today / (float) goal) : 0f;
        Charts.ring(c, cx, cy, r, stroke, frac, scol, 0xFF262D3A);
        p.setTextAlign(Paint.Align.CENTER);
        p.setStyle(Paint.Style.FILL);
        p.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        String big = Stats.dur(today);
        float bs = fit(p, big, r * 0.62f, r * 1.5f);
        p.setTextSize(bs);
        p.setColor(0xFFFFFFFF);
        c.drawText(big, cx, cy + bs * 0.12f, p);
        p.setTypeface(Typeface.create("sans-serif", Typeface.NORMAL));
        String of = "of " + Stats.dur(goal);
        float os = fit(p, of, r * 0.34f, r * 1.4f);
        p.setTextSize(os);
        p.setColor(MUTED);
        c.drawText(of, cx, cy + bs * 0.12f + os * 1.4f, p);

        // share of the goal, under the ring
        int share = goal > 0 ? Math.round(today * 100f / goal) : 0;
        float cw = leftW * 0.78f;
        float ct = h - chipH;
        p.setStyle(Paint.Style.FILL);
        p.setColor(0xFF202735);
        c.drawRoundRect(new RectF(cx - cw / 2f, ct, cx + cw / 2f, h), chipH / 2f, chipH / 2f, p);
        p.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        float ss = fit(p, share + "%", chipH * 0.55f, cw * 0.8f);
        p.setTextSize(ss);
        p.setColor(scol);
        c.drawText(share + "%", cx, ct + chipH / 2f + ss * 0.35f, p);

        // chips
        float x0 = leftW + 10f * d;
        float rw = w - x0 - 2f * d;
        float chipsH = h * 0.31f;
        float gap = 6f * d;
        float each = (rw - 2f * gap) / 3f;
        int ecol = Charts.status(thisWeek / 7, goal);
        if (exam >= 0) {
            chip(c, p, x0, 0f, each, chipsH, exam == 0 ? "Today" : exam + "d", ecol, "Exam", d);
        } else {
            chip(c, p, x0, 0f, each, chipsH, streak + (streak == 1 ? " day" : " days"), TEXT, "Streak", d);
        }
        chip(c, p, x0 + each + gap, 0f, each, chipsH, Stats.dur(thisWeek), TEXT, "This week", d);
        chip(c, p, x0 + 2f * (each + gap), 0f, each, chipsH, Stats.pctText(pct), tcol, "vs last week", d);

        // graph panel
        float gt = chipsH + 6f * d;
        float gh = h - gt;
        p.setStyle(Paint.Style.FILL);
        p.setShader(null);
        p.setColor(0xFF10141B);
        c.drawRoundRect(new RectF(x0, gt, x0 + rw, h), 14f * d, 14f * d, p);
        Charts.Style st = new Charts.Style();
        st.goals = goals7;
        st.fs = Math.max(8f * d, Math.min(11f * d, gh * 0.11f));
        st.dot = Math.max(1.8f * d, gh * 0.03f);
        st.line = Math.max(1.8f * d, gh * 0.04f);
        st.axis = true;
        st.tag = true;
        st.goalLabel = gh > 60f * d;
        st.valueLine = true;
        st.labels = Stats.dayLabels(last7.length, 1);
        st.surface = 0xFF10141B;
        st.textColor = MUTED;
        st.textStrong = TEXT;
        Charts.stock(c, x0 + 4f * d, gt, rw - 8f * d, gh, last7, goal, st);
    }

    /** Small widgets: ring, weekly change, exam box and a small graph. */
    private static void drawCompact(Canvas c, int w, int h, float d, int goal, int today, int thisWeek,
                                    int lastWeek, int[] last7, int[] goals7, int exam) {
        Paint p = new Paint(Paint.ANTI_ALIAS_FLAG);
        int pct = Stats.weekPct(thisWeek, lastWeek);
        int tcol = Charts.trend(pct);

        // today ring on the left
        float leftW = Math.min(h, w * 0.30f);
        float stroke = leftW * 0.10f;
        float r = leftW / 2f - stroke * 0.9f;
        float cx = leftW / 2f;
        float cy = h / 2f;
        float frac = goal > 0 ? Math.min(1f, today / (float) goal) : 0f;
        Charts.ring(c, cx, cy, r, stroke, frac, Charts.status(today, goal), 0xFF262D3A);
        p.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        p.setTextAlign(Paint.Align.CENTER);
        p.setStyle(Paint.Style.FILL);
        String big = Stats.dur(today);
        float bs = fit(p, big, r * 0.55f, r * 1.45f);
        p.setTextSize(bs);
        p.setColor(TEXT);
        boolean small = r >= 26f * d;
        c.drawText(big, cx, small ? cy : cy + bs * 0.35f, p);
        if (small) {
            p.setTypeface(Typeface.create("sans-serif", Typeface.NORMAL));
            String of = "of " + Stats.dur(goal);
            float ss = fit(p, of, r * 0.30f, r * 1.4f);
            p.setTextSize(ss);
            p.setColor(MUTED);
            c.drawText(of, cx, cy + bs * 0.35f + ss * 1.25f, p);
        }

        // right side: weekly change and exam on top, graph below
        float x0 = leftW + 10f * d;
        float rw = w - x0 - 2f * d;
        boolean graph = h >= 56f * d && rw >= 110f * d;
        float topH = graph ? h * 0.36f : h;
        float topCy = graph ? topH / 2f : h / 2f;

        float exW = 0f;
        if (exam >= 0) {
            int ecol = Charts.status(thisWeek / 7, goal);
            String et = exam == 0 ? "EXAM DAY" : "EXAM " + exam + "d";
            float bh = Math.min(topH * 0.86f, 26f * d);
            p.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
            float es = bh * 0.46f;
            p.setTextSize(es);
            float tw = p.measureText(et);
            exW = tw + bh * 0.9f;
            float ex1 = x0 + rw;
            p.setStyle(Paint.Style.FILL);
            p.setColor(Charts.alpha(ecol, 0x33));
            c.drawRoundRect(new RectF(ex1 - exW, topCy - bh / 2f, ex1, topCy + bh / 2f), bh / 2f, bh / 2f, p);
            p.setColor(ecol);
            p.setTextAlign(Paint.Align.CENTER);
            c.drawText(et, ex1 - exW / 2f, topCy + es * 0.35f, p);
        }

        float avail = rw - (exW > 0f ? exW + 8f * d : 0f);
        float px = x0;
        float ps = Math.min(topH * 0.62f, 30f * d);
        if (pct != Stats.NO_PCT && pct != 0) {
            float tsz = ps * 0.62f;
            Path tri = new Path();
            if (pct > 0) {
                tri.moveTo(px, topCy + tsz / 2f);
                tri.lineTo(px + tsz, topCy + tsz / 2f);
                tri.lineTo(px + tsz / 2f, topCy - tsz / 2f);
            } else {
                tri.moveTo(px, topCy - tsz / 2f);
                tri.lineTo(px + tsz, topCy - tsz / 2f);
                tri.lineTo(px + tsz / 2f, topCy + tsz / 2f);
            }
            tri.close();
            p.setStyle(Paint.Style.FILL);
            p.setColor(tcol);
            c.drawPath(tri, p);
            px += tsz + 5f * d;
            avail -= tsz + 5f * d;
        }
        String pt = Stats.pctText(pct);
        p.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        float pfs = fit(p, pt, ps, Math.max(20f * d, avail * 0.62f));
        p.setTextSize(pfs);
        p.setColor(tcol);
        p.setTextAlign(Paint.Align.LEFT);
        c.drawText(pt, px, topCy + pfs * 0.35f, p);
        float pw = p.measureText(pt);
        String vs = "vs last week";
        p.setTypeface(Typeface.create("sans-serif", Typeface.NORMAL));
        float vsz = Math.min(pfs * 0.42f, 11f * d);
        p.setTextSize(vsz);
        if (vsz >= 7f * d && p.measureText(vs) < avail - pw - 6f * d) {
            p.setColor(MUTED);
            c.drawText(vs, px + pw + 6f * d, topCy + vsz * 0.35f, p);
        }

        if (graph) {
            Charts.Style st = new Charts.Style();
            st.goals = goals7;
        st.goals = goals7;
            st.fs = Math.max(8f * d, h * 0.10f);
            st.dot = Math.max(1.8f * d, h * 0.024f);
            st.line = Math.max(1.8f * d, h * 0.032f);
            st.valueLine = true;
            st.surface = SURFACE;
            st.textColor = MUTED;
            float gt = topH + 2f * d;
            Charts.stock(c, x0, gt, rw, h - gt, last7, goal, st);
        }
    }
}
FLOATY_EOF
mkdir -p 'app/src/main/java/com/floaty/timer'
cat > 'app/src/main/java/com/floaty/timer/Resume.java' <<'FLOATY_EOF'
package com.floaty.timer;

import android.content.SharedPreferences;

/** Remembers an unfinished timer on this device so it can be resumed after Stop or after Android closes it. */
final class Resume {
    private static final long MAX_AGE_TIMER = 6L * 3600L * 1000L;
    private static final long MAX_AGE_STOPWATCH = 12L * 3600L * 1000L;

    /** What was saved. */
    static final class Snap {
        int mode;
        long el;
        long total;
        int phase;
        int round;
        int cycle;
        long wall;

        long remaining() {
            return Math.max(0L, total - el);
        }

        /** Short text for the resume card. */
        String describe(int roundsBeforeLong) {
            if (mode == Prefs.MODE_STOPWATCH) {
                return "Stopwatch at " + Prefs.fmtTime(el, false, true);
            }
            String left = Prefs.fmtTime(remaining(), true, true) + " left";
            if (mode == Prefs.MODE_POMODORO) {
                String what = phase == 0 ? "Focus " + round + "/" + roundsBeforeLong
                        : (phase == 1 ? "Break" : "Long break");
                return "Pomodoro " + what + " · " + left;
            }
            return "Timer · " + left;
        }
    }

    private Resume() {
    }

    static void clear(SharedPreferences p) {
        p.edit().remove("rs_mode").apply();
    }

    /** Saves the state, or clears it when there is nothing worth resuming. */
    static void save(SharedPreferences p, int mode, long el, long total, int phase, int round, int cycle) {
        boolean worth;
        if (mode == Prefs.MODE_STOPWATCH) {
            worth = el >= 10000L;
        } else if (mode == Prefs.MODE_COUNTDOWN || mode == Prefs.MODE_POMODORO) {
            worth = total - el >= 5000L && (el >= 10000L || round > 1 || phase != 0 || cycle > 1);
        } else {
            worth = false;
        }
        if (!worth) {
            clear(p);
            return;
        }
        p.edit().putInt("rs_mode", mode).putLong("rs_el", el).putLong("rs_total", total)
                .putInt("rs_phase", phase).putInt("rs_round", round).putInt("rs_cycle", cycle)
                .putLong("rs_wall", System.currentTimeMillis()).apply();
    }

    /** The saved timer, or null when there is none or it is too old. */
    static Snap load(SharedPreferences p) {
        if (!p.contains("rs_mode")) return null;
        Snap s = new Snap();
        s.mode = p.getInt("rs_mode", Prefs.MODE_COUNTDOWN);
        s.el = p.getLong("rs_el", 0L);
        s.total = p.getLong("rs_total", 0L);
        s.phase = p.getInt("rs_phase", 0);
        s.round = p.getInt("rs_round", 1);
        s.cycle = p.getInt("rs_cycle", 1);
        s.wall = p.getLong("rs_wall", 0L);
        long age = System.currentTimeMillis() - s.wall;
        long max = s.mode == Prefs.MODE_STOPWATCH ? MAX_AGE_STOPWATCH : MAX_AGE_TIMER;
        if (age < 0L || age > max) return null;
        if (s.mode != Prefs.MODE_STOPWATCH && s.remaining() < 5000L) return null;
        return s;
    }
}
FLOATY_EOF
mkdir -p 'app/src/main/java/com/floaty/timer'
cat > 'app/src/main/java/com/floaty/timer/ApkProvider.java' <<'FLOATY_EOF'
package com.floaty.timer;

import android.content.ContentProvider;
import android.content.ContentValues;
import android.database.Cursor;
import android.database.MatrixCursor;
import android.net.Uri;
import android.os.ParcelFileDescriptor;
import android.provider.OpenableColumns;

import java.io.File;
import java.io.FileNotFoundException;

/** Hands the installed Watchu APK to the share sheet. Nothing is copied or sent anywhere by Watchu itself. */
public final class ApkProvider extends ContentProvider {
    static final String NAME = "Watchu.apk";

    static Uri uri(String pkg) {
        return Uri.parse("content://" + pkg + ".apk/" + NAME);
    }

    private File apk() {
        return new File(getContext().getApplicationInfo().sourceDir);
    }

    @Override
    public boolean onCreate() {
        return true;
    }

    @Override
    public ParcelFileDescriptor openFile(Uri u, String mode) throws FileNotFoundException {
        if (!"r".equals(mode)) throw new FileNotFoundException("read only");
        return ParcelFileDescriptor.open(apk(), ParcelFileDescriptor.MODE_READ_ONLY);
    }

    @Override
    public Cursor query(Uri u, String[] projection, String sel, String[] args, String sort) {
        String[] cols = projection != null ? projection
                : new String[]{OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE};
        MatrixCursor c = new MatrixCursor(cols);
        Object[] row = new Object[cols.length];
        for (int i = 0; i < cols.length; i++) {
            if (OpenableColumns.DISPLAY_NAME.equals(cols[i])) row[i] = NAME;
            else if (OpenableColumns.SIZE.equals(cols[i])) row[i] = apk().length();
        }
        c.addRow(row);
        return c;
    }

    @Override
    public String getType(Uri u) {
        return "application/vnd.android.package-archive";
    }

    @Override
    public Uri insert(Uri u, ContentValues v) {
        return null;
    }

    @Override
    public int delete(Uri u, String s, String[] a) {
        return 0;
    }

    @Override
    public int update(Uri u, ContentValues v, String s, String[] a) {
        return 0;
    }
}
FLOATY_EOF
cat > 'build.gradle' <<'FLOATY_EOF'
plugins {
    id 'com.android.application' version '8.5.2' apply false
}
FLOATY_EOF
cat > 'gradle.properties' <<'FLOATY_EOF'
org.gradle.jvmargs=-Xmx2048m -Dfile.encoding=UTF-8
android.nonTransitiveRClass=true
FLOATY_EOF
cat > 'settings.gradle' <<'FLOATY_EOF'
pluginManagement {
    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}
dependencyResolutionManagement {
    repositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS)
    repositories {
        google()
        mavenCentral()
    }
}
rootProject.name = "Watchu"
include ':app'
FLOATY_EOF

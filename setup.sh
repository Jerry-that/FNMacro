set -e
cat > settings.gradle.kts <<'FNEOF'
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
rootProject.name = "FNMacro"
include(":app")
FNEOF
cat > build.gradle.kts <<'FNEOF'
plugins {
    id("com.android.application") version "8.2.2" apply false
    id("org.jetbrains.kotlin.android") version "1.9.22" apply false
}
FNEOF
cat > gradle.properties <<'FNEOF'
org.gradle.jvmargs=-Xmx2g -Dfile.encoding=UTF-8
android.useAndroidX=true
android.nonTransitiveRClass=true
kotlin.code.style=official
FNEOF
mkdir -p app
cat > app/build.gradle.kts <<'FNEOF'
plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
}

android {
    namespace = "com.example.fnmacro"
    compileSdk = 34

    defaultConfig {
        applicationId = "com.example.fnmacro"
        minSdk = 30            // AccessibilityService.takeScreenshot needs Android 11+
        targetSdk = 34
        versionCode = 1
        versionName = "1.0"
        ndk { abiFilters.add("arm64-v8a") }   // all modern phones; keeps the APK small
    }

    buildTypes {
        release { isMinifyEnabled = false }
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions { jvmTarget = "17" }
}

dependencies {
    implementation("org.opencv:opencv:4.9.0")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.7.3")
    implementation("androidx.core:core-ktx:1.12.0")
}
FNEOF
mkdir -p app/src/main
cat > app/src/main/AndroidManifest.xml <<'FNEOF'
<?xml version="1.0" encoding="utf-8"?>
<manifest xmlns:android="http://schemas.android.com/apk/res/android">

    <queries>
        <package android:name="com.epicgames.fortnite" />
    </queries>

    <application
        android:allowBackup="false"
        android:label="@string/app_name"
        android:theme="@android:style/Theme.DeviceDefault.NoActionBar">

        <activity
            android:name=".MainActivity"
            android:exported="true">
            <intent-filter>
                <action android:name="android.intent.action.MAIN" />
                <category android:name="android.intent.category.LAUNCHER" />
            </intent-filter>
        </activity>

        <activity android:name=".CropActivity" android:exported="false" />

        <service
            android:name=".MacroService"
            android:exported="true"
            android:label="@string/app_name"
            android:permission="android.permission.BIND_ACCESSIBILITY_SERVICE">
            <intent-filter>
                <action android:name="android.accessibilityservice.AccessibilityService" />
            </intent-filter>
            <meta-data
                android:name="android.accessibilityservice"
                android:resource="@xml/accessibility_config" />
        </service>
    </application>
</manifest>
FNEOF
mkdir -p app/src/main/res/xml
cat > app/src/main/res/xml/accessibility_config.xml <<'FNEOF'
<?xml version="1.0" encoding="utf-8"?>
<accessibility-service xmlns:android="http://schemas.android.com/apk/res/android"
    android:accessibilityEventTypes="typeWindowStateChanged"
    android:accessibilityFeedbackType="feedbackGeneric"
    android:accessibilityFlags="flagDefault"
    android:canPerformGestures="true"
    android:canTakeScreenshot="true"
    android:description="@string/a11y_desc"
    android:notificationTimeout="100" />
FNEOF
mkdir -p app/src/main/res/values
cat > app/src/main/res/values/strings.xml <<'FNEOF'
<resources>
    <string name="app_name">FN Macro</string>
    <string name="a11y_desc">Lets FN Macro read the screen and tap buttons on your behalf to run the queue/leave loop. Only used while you press Start.</string>
</resources>
FNEOF
mkdir -p app/src/main/java/com/example/fnmacro
cat > app/src/main/java/com/example/fnmacro/CropActivity.kt <<'FNEOF'
package com.example.fnmacro

import android.app.Activity
import android.app.AlertDialog
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Rect
import android.graphics.RectF
import android.os.Bundle
import android.text.InputType
import android.view.MotionEvent
import android.view.View
import android.widget.Button
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.TextView
import android.widget.Toast
import kotlin.math.max
import kotlin.math.min

/** Shows the last snapshot; drag a box, then save it as a named button. */
class CropView(ctx: Context) : View(ctx) {
    var bitmap: Bitmap? = null
        set(v) { field = v; box = null; invalidate() }
    var box: RectF? = null
    var marks: List<Triple<String, Float, Float>> = emptyList()
        set(v) { field = v; invalidate() }

    private var scale = 1f
    private var offX = 0f
    private var offY = 0f
    private var startX = 0f
    private var startY = 0f
    private val boxPaint = Paint().apply { style = Paint.Style.STROKE; color = Color.RED }
    private val markPaint = Paint().apply { style = Paint.Style.STROKE; color = Color.GREEN }
    private val textPaint = Paint().apply { color = Color.GREEN }

    private fun toImg(x: Float, y: Float) = Pair((x - offX) / scale, (y - offY) / scale)

    override fun onDraw(c: Canvas) {
        val b = bitmap ?: return
        scale = min(width / b.width.toFloat(), height / b.height.toFloat())
        offX = (width - b.width * scale) / 2
        offY = (height - b.height * scale) / 2
        c.save()
        c.translate(offX, offY)
        c.scale(scale, scale)
        c.drawBitmap(b, 0f, 0f, null)
        boxPaint.strokeWidth = 4f / scale
        markPaint.strokeWidth = 4f / scale
        textPaint.textSize = 28f / scale
        box?.let { c.drawRect(it, boxPaint) }
        for ((name, x, y) in marks) {
            c.drawCircle(x, y, 30f / scale, markPaint)
            c.drawText(name, x + 36f / scale, y, textPaint)
        }
        c.restore()
    }

    override fun onTouchEvent(e: MotionEvent): Boolean {
        if (bitmap == null) return false
        val (x, y) = toImg(e.x, e.y)
        when (e.action) {
            MotionEvent.ACTION_DOWN -> { startX = x; startY = y; box = RectF(x, y, x, y) }
            MotionEvent.ACTION_MOVE -> box = RectF(min(startX, x), min(startY, y), max(startX, x), max(startY, y))
        }
        invalidate()
        return true
    }

    fun cropRect(): Rect? {
        val b = bitmap ?: return null
        val r = box ?: return null
        val l = max(0, r.left.toInt()); val t = max(0, r.top.toInt())
        val rr = min(b.width, r.right.toInt()); val bb = min(b.height, r.bottom.toInt())
        return if (rr - l < 8 || bb - t < 8) null else Rect(l, t, rr, bb)
    }
}

class CropActivity : Activity() {
    private lateinit var cropView: CropView
    private lateinit var info: TextView
    private lateinit var templates: Templates

    private fun toast(m: String) = Toast.makeText(this, m, Toast.LENGTH_SHORT).show()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        Matcher.init()
        templates = Templates(this)

        val root = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
        cropView = CropView(this)
        root.addView(cropView, LinearLayout.LayoutParams(-1, 0, 1f))
        info = TextView(this).apply { textSize = 12f; setPadding(16, 8, 16, 8) }
        root.addView(info)

        fun row(vararg views: View) {
            val r = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL }
            views.forEach { r.addView(it, LinearLayout.LayoutParams(0, -2, 1f)) }
            root.addView(r)
        }
        fun btn(label: String, onClick: () -> Unit) =
            Button(this).apply { text = label; textSize = 12f; setOnClickListener { onClick() } }

        row(btn("Play") { save("play") }, btn("Menu") { save("menu") },
            btn("Leave") { save("leave") }, btn("Confirm") { save("confirm") })
        row(btn("Popup closer") { askPopupName() }, btn("Test") { test() }, btn("Back") { finish() })
        setContentView(root)

        val f = Store.snapFile(this)
        val bmp = if (f.exists()) BitmapFactory.decodeFile(f.path) else null
        if (bmp == null) info.text = "No snapshot yet. Open the game and tap SNAP on the floating panel."
        else { cropView.bitmap = bmp; info.text = "Drag a box around a button, then tap its name." }
    }

    private fun save(name: String) {
        val r = cropView.cropRect()
        val b = cropView.bitmap
        if (r == null || b == null) { toast("Drag a box on the image first"); return }
        templates.dir().resolve("$name.png").outputStream().use {
            Bitmap.createBitmap(b, r.left, r.top, r.width(), r.height())
                .compress(Bitmap.CompressFormat.PNG, 100, it)
        }
        templates.clear()
        toast("Saved $name")
    }

    private fun askPopupName() {
        val input = EditText(this).apply { hint = "e.g. ok"; inputType = InputType.TYPE_CLASS_TEXT }
        AlertDialog.Builder(this).setTitle("Popup closer name").setView(input)
            .setPositiveButton("Save") { _, _ ->
                val n = input.text.toString().lowercase().replace(Regex("[^a-z0-9_]"), "").take(20)
                if (n.isEmpty()) toast("Enter a name") else save("dismiss_$n")
            }.setNegativeButton("Cancel", null).show()
    }

    private fun test() {
        val b = cropView.bitmap ?: return
        val cfg = Store.load(this)
        val frame = Matcher.gray(b)
        val marks = ArrayList<Triple<String, Float, Float>>()
        val sb = StringBuilder()
        for (n in templates.names()) {
            val t = templates.get(n, frame.cols(), cfg.refW) ?: continue
            val s = Matcher.score(frame, t) ?: continue
            val found = s.score >= cfg.threshold
            sb.append("$n ${"%.2f".format(s.score)}${if (found) " FOUND" else ""}   ")
            if (found) marks.add(Triple(n, s.x.toFloat(), s.y.toFloat()))
        }
        frame.release()
        cropView.marks = marks
        info.text = if (sb.isEmpty()) "No buttons saved yet." else sb.toString()
    }
}
FNEOF
mkdir -p app/src/main/java/com/example/fnmacro
cat > app/src/main/java/com/example/fnmacro/MacroService.kt <<'FNEOF'
package com.example.fnmacro

import android.accessibilityservice.AccessibilityService
import android.accessibilityservice.GestureDescription
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.Path
import android.graphics.PixelFormat
import android.os.SystemClock
import android.view.Display
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.WindowManager
import android.view.accessibility.AccessibilityEvent
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView
import android.widget.Toast
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import org.opencv.core.Mat
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import kotlin.coroutines.resume
import kotlin.random.Random

/**
 * Accessibility service that does all the work:
 *  - takes screenshots (Android 11+ API, no extra permission prompt)
 *  - recognises game screens by template matching
 *  - taps buttons with gestures
 *  - shows a small floating panel (play/stop + snapshot) over every app
 */
class MacroService : AccessibilityService() {

    companion object {
        @Volatile var instance: MacroService? = null
        val REQUIRED = listOf("play", "menu", "leave", "confirm")
        private val logBuf = ArrayDeque<String>()

        @Synchronized
        fun log(msg: String) {
            val t = SimpleDateFormat("HH:mm:ss", Locale.US).format(Date())
            logBuf.addLast("$t $msg")
            while (logBuf.size > 60) logBuf.removeFirst()
        }

        @Synchronized
        fun logText(): String = logBuf.joinToString("\n")
    }

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private var job: Job? = null
    private lateinit var templates: Templates
    private var wm: WindowManager? = null
    private var panel: LinearLayout? = null
    private var toggleBtn: Button? = null

    @Volatile var running = false
    @Volatile var cycles = 0

    private data class Det(val state: String, val x: Int = 0, val y: Int = 0, val name: String = "")

    // ------------------------------------------------------------ lifecycle
    override fun onServiceConnected() {
        instance = this
        Matcher.init()
        templates = Templates(this)
        showPanel()
        log("Service connected")
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {}
    override fun onInterrupt() {}

    override fun onUnbind(intent: Intent?): Boolean {
        stopMacro()
        removePanel()
        instance = null
        return super.onUnbind(intent)
    }

    override fun onDestroy() {
        scope.cancel()
        instance = null
        super.onDestroy()
    }

    // ------------------------------------------------------- floating panel
    private fun dp(v: Int) = (v * resources.displayMetrics.density).toInt()

    private fun showPanel() {
        val manager = getSystemService(WINDOW_SERVICE) as WindowManager
        wm = manager
        val p = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(0x99000000.toInt())
            setPadding(dp(4), dp(4), dp(4), dp(4))
        }
        val handle = TextView(this).apply {
            text = "::: FN"
            setTextColor(Color.WHITE)
            textSize = 11f
            setPadding(dp(6), dp(6), dp(6), dp(6))
        }
        val toggle = Button(this).apply {
            text = "PLAY"
            textSize = 11f
            setOnClickListener { if (running) stopMacro() else startMacro() }
        }
        val snap = Button(this).apply {
            text = "SNAP"
            textSize = 11f
            setOnClickListener { snapScreen() }
        }
        toggleBtn = toggle
        p.addView(handle)
        p.addView(toggle, LinearLayout.LayoutParams(dp(64), dp(44)))
        p.addView(snap, LinearLayout.LayoutParams(dp(64), dp(44)))

        val lp = WindowManager.LayoutParams(
            WindowManager.LayoutParams.WRAP_CONTENT,
            WindowManager.LayoutParams.WRAP_CONTENT,
            WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE,
            PixelFormat.TRANSLUCENT
        ).apply {
            gravity = Gravity.TOP or Gravity.START
            x = 0
            y = dp(120)
        }

        var sx = 0f; var sy = 0f; var ox = 0; var oy = 0
        handle.setOnTouchListener { _, e ->
            when (e.action) {
                MotionEvent.ACTION_DOWN -> { sx = e.rawX; sy = e.rawY; ox = lp.x; oy = lp.y; true }
                MotionEvent.ACTION_MOVE -> {
                    lp.x = ox + (e.rawX - sx).toInt()
                    lp.y = oy + (e.rawY - sy).toInt()
                    manager.updateViewLayout(p, lp)
                    true
                }
                else -> false
            }
        }
        manager.addView(p, lp)
        panel = p
    }

    private fun removePanel() {
        try { panel?.let { wm?.removeView(it) } } catch (_: Exception) {}
        panel = null
    }

    private fun toast(msg: String) =
        Toast.makeText(applicationContext, msg, Toast.LENGTH_SHORT).show()

    private fun setToggleText() {
        toggleBtn?.text = if (running) "STOP" else "PLAY"
    }

    // ------------------------------------------------ screenshot & tapping
    private suspend fun screenshot(): Bitmap? = suspendCancellableCoroutine { cont ->
        takeScreenshot(Display.DEFAULT_DISPLAY, mainExecutor,
            object : AccessibilityService.TakeScreenshotCallback {
                override fun onSuccess(result: AccessibilityService.ScreenshotResult) {
                    val hb = result.hardwareBuffer
                    val hw = Bitmap.wrapHardwareBuffer(hb, result.colorSpace)
                    val sw = hw?.copy(Bitmap.Config.ARGB_8888, false)
                    hw?.recycle()
                    hb.close()
                    if (cont.isActive) cont.resume(sw)
                }

                override fun onFailure(errorCode: Int) {
                    if (cont.isActive) cont.resume(null)
                }
            })
    }

    private suspend fun tap(x: Int, y: Int): Boolean = suspendCancellableCoroutine { cont ->
        val path = Path().apply { moveTo(x.toFloat(), y.toFloat()) }
        val gesture = GestureDescription.Builder()
            .addStroke(GestureDescription.StrokeDescription(path, 0, 60))
            .build()
        val ok = dispatchGesture(gesture, object : AccessibilityService.GestureResultCallback() {
            override fun onCompleted(g: GestureDescription?) { if (cont.isActive) cont.resume(true) }
            override fun onCancelled(g: GestureDescription?) { if (cont.isActive) cont.resume(false) }
        }, null)
        if (!ok && cont.isActive) cont.resume(false)
    }

    private fun snapScreen() {
        if (running) { toast("Stop the macro first"); return }
        scope.launch {
            panel?.visibility = View.INVISIBLE
            delay(400)
            val bmp = screenshot()
            panel?.visibility = View.VISIBLE
            if (bmp == null) { toast("Screenshot failed, try again"); return@launch }
            withContext(Dispatchers.IO) {
                Store.snapFile(this@MacroService).outputStream().use {
                    bmp.compress(Bitmap.CompressFormat.PNG, 100, it)
                }
            }
            val cfg = Store.load(this@MacroService)
            cfg.refW = bmp.width
            Store.save(this@MacroService, cfg)
            templates.clear()
            log("Snapshot saved ${bmp.width}x${bmp.height}")
            toast("Saved. Open FN Macro > Define buttons")
            bmp.recycle()
        }
    }

    private fun launchGame() {
        try {
            val i = packageManager.getLaunchIntentForPackage(Store.load(this).pkg)
            if (i == null) { log("Game package not found"); return }
            i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            startActivity(i)
            log("Launching game")
        } catch (e: Exception) {
            log("Launch failed: ${e.message}")
        }
    }

    // ------------------------------------------------------------ detection
    private fun hit(frame: Mat, name: String, cfg: Config): Pair<Int, Int>? {
        val t = templates.get(name, frame.cols(), cfg.refW) ?: return null
        val r = Matcher.score(frame, t) ?: return null
        return if (r.score >= cfg.threshold) Pair(r.x, r.y) else null
    }

    private fun detect(bmp: Bitmap, cfg: Config): Det {
        val frame = Matcher.gray(bmp)
        try {
            for (n in templates.names().filter { it.startsWith("dismiss_") }) {
                hit(frame, n, cfg)?.let { return Det("DISMISS", it.first, it.second, n) }
            }
            val order = listOf("CONFIRM" to "confirm", "MENU" to "leave",
                             

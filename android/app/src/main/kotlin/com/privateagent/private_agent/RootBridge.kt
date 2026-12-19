package com.privateagent.private_agent

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Base64
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.w3c.dom.Element
import org.xml.sax.InputSource
import java.io.BufferedReader
import java.io.File
import java.io.InputStreamReader
import java.io.OutputStreamWriter
import java.io.StringReader
import java.util.concurrent.Executors
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicLong
import java.util.concurrent.locks.ReentrantLock
import javax.xml.parsers.DocumentBuilderFactory
import kotlin.concurrent.withLock

/**
 * Result of one root command execution.
 */
data class RootCommandResult(
    val exitCode: Int,
    val stdout: String,
    val stderr: String,
    val timedOut: Boolean
) {
    val ok: Boolean get() = !timedOut && exitCode == 0
}

/**
 * RootBridge — the single privileged system-control backend of JARVIS.
 *
 * Design goals:
 *  - Every command runs through `su` (Android root).
 *  - A single persistent root shell is kept alive and reused, so we do not
 *    spawn a new root process for every tap / key event.
 *  - Commands are serialised with a lock, stdout/stderr are captured, and
 *    every call has a timeout. A timed-out shell is torn down and recreated.
 *  - If an interactive `su` session is not available on a device we fall
 *    back to one-shot `su -c "<command>"`.
 *
 * NOTE: [run] is intentionally only reachable from Kotlin. Flutter/Gemini
 * never receive unrestricted shell access — they go through [RootActions],
 * which is a strict allowlist with parameter validation.
 */
object RootBridge {
    private const val DEFAULT_TIMEOUT_MS = 8000L

    private val lock = ReentrantLock()
    private val commandIds = AtomicLong(0)

    private class Session(
        val process: Process,
        val writer: OutputStreamWriter,
        val lines: LinkedBlockingQueue<String>
    )

    private var session: Session? = null

    // ------------------------------------------------------------------
    // Availability / authorization
    // ------------------------------------------------------------------

    /**
     * Always probes the device instead of serving a cached positive result.
     * Root access can be revoked from Magisk/KernelSU/Superuser at any time;
     * a stale cache would otherwise keep reporting a dead root connection.
     */
    fun isRootAvailable(): Boolean = lock.withLock {
        val probe = runOneShot("id", 4000L)
        val ok = probe.ok && probe.stdout.contains("uid=0")
        if (!ok) closeSession()
        ok
    }

    /**
     * Explicitly asks for root. Triggers the su authorization dialog when the
     * device's root manager supports it. Returns true when uid=0 is obtained.
     */
    fun requestRoot(): Boolean = lock.withLock {
        closeSession()
        val probe = runOneShot("id", 15000L)
        probe.ok && probe.stdout.contains("uid=0")
    }

    fun resetAvailability() {
        lock.withLock {
            closeSession()
        }
    }

    // ------------------------------------------------------------------
    // Command execution
    // ------------------------------------------------------------------

    /**
     * Executes [command] as root. Never accepts newlines (commands are
     * single-line). Internal use only — external callers use [RootActions].
     */
    fun run(command: String, timeoutMs: Long = DEFAULT_TIMEOUT_MS): RootCommandResult {
        if (command.contains('\n') || command.contains('\r')) {
            return RootCommandResult(-1, "", "multi-line command rejected", false)
        }
        return lock.withLock {
            val active = ensureSession()
            if (active == null) {
                return@withLock runOneShot(command, timeoutMs)
            }

            val id = commandIds.incrementAndGet()
            val begin = "__JARVIS_B_${id}__"
            val end = "__JARVIS_E_${id}__"

            try {
                active.writer.write("echo $begin\n$command 2>&1\necho $end:\$?\n")
                active.writer.flush()

                val stdout = StringBuilder()
                val deadline = System.currentTimeMillis() + timeoutMs
                var exitCode = -1
                var finished = false
                var timedOut = false

                while (!finished) {
                    val remaining = deadline - System.currentTimeMillis()
                    if (remaining <= 0) {
                        timedOut = true
                        break
                    }
                    val line = active.lines.poll(minOf(remaining, 200L), TimeUnit.MILLISECONDS)
                        ?: continue
                    when {
                        line.startsWith(end + ":") -> {
                            exitCode = line.substring(end.length + 1).trim().toIntOrNull() ?: -1
                            finished = true
                        }
                        line == begin -> Unit
                        else -> {
                            if (stdout.isNotEmpty()) stdout.append('\n')
                            stdout.append(line)
                        }
                    }
                }

                if (timedOut) {
                    closeSession()
                    RootCommandResult(-1, stdout.toString(), "timeout after ${timeoutMs}ms", true)
                } else {
                    RootCommandResult(exitCode, stdout.toString(), "", false)
                }
            } catch (e: Exception) {
                closeSession()
                runOneShot(command, timeoutMs)
            }
        }
    }

    private fun ensureSession(): Session? {
        val existing = session
        if (existing != null) {
            if (existing.process.isAlive) return existing
            closeSession()
        }

        return try {
            val process = ProcessBuilder("su")
                .redirectErrorStream(true)
                .start()
            val writer = OutputStreamWriter(process.outputStream, Charsets.UTF_8)
            val queue = LinkedBlockingQueue<String>()

            Thread {
                try {
                    val reader = BufferedReader(InputStreamReader(process.inputStream, Charsets.UTF_8))
                    while (true) {
                        val line = reader.readLine() ?: break
                        queue.offer(line)
                    }
                } catch (_: Exception) {
                    // stream closed
                }
            }.apply {
                isDaemon = true
                start()
            }

            // Probe the fresh shell: wait for `id` to report uid=0.
            val probeId = commandIds.incrementAndGet()
            val begin = "__JARVIS_B_${probeId}__"
            val end = "__JARVIS_E_${probeId}__"
            writer.write("echo $begin; id; echo $end:\$?\n")
            writer.flush()

            var sawEnd = false
            var sawRoot = false
            val deadline = System.currentTimeMillis() + 6000L
            while (System.currentTimeMillis() < deadline) {
                val line = queue.poll(100L, TimeUnit.MILLISECONDS) ?: continue
                if (line.contains("uid=0")) sawRoot = true
                if (line.startsWith(end + ":")) {
                    sawEnd = true
                    break
                }
            }

            if (!sawEnd || !sawRoot) {
                try { process.destroyForcibly() } catch (_: Exception) {}
                queue.clear()
                null
            } else {
                Session(process, writer, queue).also { session = it }
            }
        } catch (_: Exception) {
            null
        }
    }

    private fun closeSession() {
        val active = session ?: return
        session = null
        try { active.writer.close() } catch (_: Exception) {}
        try { active.process.destroyForcibly() } catch (_: Exception) {}
    }

    private fun runOneShot(command: String, timeoutMs: Long): RootCommandResult {
        return try {
            val process = ProcessBuilder("su", "-c", command)
                .redirectErrorStream(true)
                .start()
            val queue = LinkedBlockingQueue<String>()
            val outThread = Thread {
                try {
                    val reader = BufferedReader(InputStreamReader(process.inputStream, Charsets.UTF_8))
                    while (true) {
                        val line = reader.readLine() ?: break
                        queue.offer(line)
                    }
                } catch (_: Exception) {}
            }.apply {
                isDaemon = true
                start()
            }

            val finished = process.waitFor(timeoutMs, TimeUnit.MILLISECONDS)
            if (!finished) {
                try { process.destroyForcibly() } catch (_: Exception) {}
                RootCommandResult(-1, "", "timeout", true)
            } else {
                outThread.join(300L)
                val sb = StringBuilder()
                while (true) {
                    val line = queue.poll() ?: break
                    if (sb.isNotEmpty()) sb.append('\n')
                    sb.append(line)
                }
                RootCommandResult(process.exitValue(), sb.toString(), "", false)
            }
        } catch (e: Exception) {
            RootCommandResult(-1, "", e.message ?: "root unavailable", false)
        }
    }
}

/**
 * RootActions — the validated, allowlisted command layer.
 *
 * Flutter and the AI tool router can only ask for a named action. Every action
 * validates its arguments and builds its command internally. There is no way
 * to run an arbitrary shell command through this layer.
 */
object RootActions {
    private const val MAX_COORD = 20000

    private val KEY_CODES = mapOf(
        "back" to 4,
        "home" to 3,
        "recents" to 187,
        "recent" to 187,
        "notifications" to 83,
        "quick_settings" to 86,
        "power_dialog" to 26,
        "lock" to 26,
        "enter" to 66,
        "volume_up" to 24,
        "volume_down" to 25,
        "mute" to 164,
        "play_pause" to 85,
        "next" to 87,
        "previous" to 88,
        "wake" to 224,
        "sleep" to 223,
        "camera" to 27
    )

    val allowedActions: List<String> = listOf(
        "device_info",
        "tap",
        "swipe",
        "scroll",
        "key",
        "type_text",
        "dump_ui",
        "screenshot",
        "screen_size",
        "set_brightness",
        "get_brightness",
        "app_start",
        "app_force_stop"
    )

    fun execute(context: Context, action: String, args: Map<String, Any?>): Map<String, Any?> {
        return when (action) {
            "device_info" -> deviceInfo()
            "tap" -> tap(args)
            "swipe" -> swipe(args)
            "scroll" -> scroll(args)
            "key" -> key(args)
            "type_text" -> typeText(context, args)
            "dump_ui" -> dumpUi(context)
            "screenshot" -> screenshot(context)
            "screen_size" -> screenSize()
            "set_brightness" -> setBrightness(args)
            "get_brightness" -> getBrightness()
            "app_start" -> appStart(args)
            "app_force_stop" -> appForceStop(args)
            else -> fail("unknown_action", "অনুমোদিত নয় এমন অ্যাকশন: $action")
        }
    }

    // ------------------------------------------------------------------
    // Actions
    // ------------------------------------------------------------------

    private fun deviceInfo(): Map<String, Any?> {
        val res = RootBridge.run("getprop ro.build.version.release; getprop ro.product.model; getprop ro.build.version.sdk")
        if (!res.ok) return failure(res)
        val lines = res.stdout.lines()
        return success(
            data = mapOf(
                "androidVersion" to (lines.getOrNull(0)?.trim() ?: ""),
                "model" to (lines.getOrNull(1)?.trim() ?: ""),
                "sdk" to (lines.getOrNull(2)?.trim() ?: "")
            ),
            result = res
        )
    }

    private fun tap(args: Map<String, Any?>): Map<String, Any?> {
        val x = asInt(args["x"]) ?: return fail("bad_args", "x স্থানাঙ্ক প্রয়োজন")
        val y = asInt(args["y"]) ?: return fail("bad_args", "y স্থানাঙ্ক প্রয়োজন")
        if (x !in 0..MAX_COORD || y !in 0..MAX_COORD) {
            return fail("bad_args", "স্থানাঙ্ক সীমার বাইরে")
        }
        return runAction("input tap $x $y")
    }

    private fun swipe(args: Map<String, Any?>): Map<String, Any?> {
        val x1 = asInt(args["startX"]) ?: return fail("bad_args", "startX প্রয়োজন")
        val y1 = asInt(args["startY"]) ?: return fail("bad_args", "startY প্রয়োজন")
        val x2 = asInt(args["endX"]) ?: return fail("bad_args", "endX প্রয়োজন")
        val y2 = asInt(args["endY"]) ?: return fail("bad_args", "endY প্রয়োজন")
        val duration = (asInt(args["durationMs"]) ?: 350).coerceIn(50, 10000)
        if (listOf(x1, y1, x2, y2).any { it !in 0..MAX_COORD }) {
            return fail("bad_args", "সোয়াইপ স্থানাঙ্ক সীমার বাইরে")
        }
        return runAction("input swipe $x1 $y1 $x2 $y2 $duration")
    }

    private fun scroll(args: Map<String, Any?>): Map<String, Any?> {
        val direction = (args["direction"] as? String)?.lowercase() ?: "down"
        val size = screenMetrics() ?: return fail("screen_size_failed", "স্ক্রিনের আকার পাওয়া যায়নি")
        val w = size.first
        val h = size.second
        val cx = w / 2
        val cy = h / 2
        val dy = (h * 0.30).toInt()
        val dx = (w * 0.30).toInt()
        val duration = 380
        val command = when (direction) {
            "down" -> "input swipe $cx ${cy + dy / 2} $cx ${cy - dy / 2} $duration"
            "up" -> "input swipe $cx ${cy - dy / 2} $cx ${cy + dy / 2} $duration"
            "left" -> "input swipe ${cx - dx / 2} $cy ${cx + dx / 2} $cy $duration"
            "right" -> "input swipe ${cx + dx / 2} $cy ${cx - dx / 2} $cy $duration"
            else -> return fail("bad_args", "অজানা স্ক্রল দিক: $direction")
        }
        return runAction(command)
    }

    private fun key(args: Map<String, Any?>): Map<String, Any?> {
        val key = (args["key"] as? String)?.lowercase() ?: return fail("bad_args", "key প্রয়োজন")
        val code = KEY_CODES[key] ?: return fail("bad_args", "অনুমোদিত নয় এমন কী: $key")
        return runAction("input keyevent $code")
    }

    private fun typeText(context: Context, args: Map<String, Any?>): Map<String, Any?> {
        val text = args["text"] as? String ?: return fail("bad_args", "লেখার টেক্সট প্রয়োজন")
        if (text.isEmpty()) return fail("bad_args", "খালি টেক্সট")

        // `input text` only supports simple printable ASCII and treats `%s`
        // specially. Use it for that safe subset; for Bangla/Unicode, newlines
        // or literal percent signs use the clipboard + PASTE keyevent instead.
        if (isDirectInputText(text)) {
            val escaped = text.replace("'", "'\\''").replace(" ", "%s")
            return runAction("input text '$escaped'")
        }

        val clipboard = context.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
            ?: return fail("paste_failed", "ক্লিপবোর্ড পাওয়া যায়নি; টেক্সট ইনপুট ব্যর্থ হয়েছে।")
        try {
            clipboard.setPrimaryClip(ClipData.newPlainText("JARVIS input", text))
        } catch (e: Exception) {
            return fail("paste_failed", "ক্লিপবোর্ডে লেখা যায়নি: ${e.message}")
        }
        val res = RootBridge.run("input keyevent 279", 8000L)
        return if (res.ok) success(result = res) else failure(res, "paste_failed")
    }

    private fun isDirectInputText(text: String): Boolean =
        text.all { it.code in 32..126 } && !text.contains('%')

    private fun dumpUi(context: Context): Map<String, Any?> {
        val file = File(context.cacheDir, "jarvis_ui_dump.xml")
        try { if (file.exists()) file.delete() } catch (_: Exception) {}

        val path = file.absolutePath
        val res = RootBridge.run("uiautomator dump '$path' >/dev/null 2>&1; chmod 644 '$path'", 10000L)
        if (!res.ok) {
            try { if (file.exists()) file.delete() } catch (_: Exception) {}
            return failure(res, "ui_dump_failed")
        }
        if (!file.exists() || file.length() == 0L) {
            return fail(
                "ui_dump_failed",
                "স্ক্রিনের UI ট্রি পড়া যায়নি (uiautomator dump ব্যর্থ)। কিছু ডিভাইসে বা লক স্ক্রিনে এটি সীমাবদ্ধ।"
            )
        }

        val nodes = try {
            parseUiXml(file.readText())
        } catch (e: Exception) {
            return fail("ui_parse_failed", "UI XML বিশ্লেষণ ব্যর্থ: ${e.message}")
        } finally {
            try { file.delete() } catch (_: Exception) {}
        }

        return success(data = nodes, result = res)
    }

    private fun parseUiXml(xml: String): List<Map<String, Any>> {
        val out = mutableListOf<Map<String, Any>>()
        val factory = DocumentBuilderFactory.newInstance()
        val builder = factory.newDocumentBuilder()
        val doc = builder.parse(InputSource(StringReader(xml)))
        val nodeList = doc.getElementsByTagName("node")
        var index = 0
        val boundsRegex = Regex("\\[(-?\\d+),(-?\\d+)\\]\\[(-?\\d+),(-?\\d+)\\]")

        for (i in 0 until nodeList.length) {
            val el = nodeList.item(i) as? Element ?: continue
            val text = el.getAttribute("text") ?: ""
            val desc = el.getAttribute("content-desc") ?: ""
            val className = el.getAttribute("class") ?: ""
            val viewId = el.getAttribute("resource-id") ?: ""
            val clickable = el.getAttribute("clickable") == "true"
            val checkable = el.getAttribute("checkable") == "true"
            val scrollable = el.getAttribute("scrollable") == "true"
            val enabled = el.getAttribute("enabled") != "false"
            val editable = className.contains("EditText") || className.contains("AutoComplete")
            val bounds = el.getAttribute("bounds") ?: ""
            val match = boundsRegex.find(bounds) ?: continue

            val left = match.groupValues[1].toIntOrNull() ?: 0
            val top = match.groupValues[2].toIntOrNull() ?: 0
            val right = match.groupValues[3].toIntOrNull() ?: 0
            val bottom = match.groupValues[4].toIntOrNull() ?: 0

            if (right - left <= 0 || bottom - top <= 0) continue
            val interesting = text.isNotBlank() || desc.isNotBlank() ||
                clickable || editable || scrollable || checkable
            if (!interesting) continue

            out.add(
                hashMapOf(
                    "index" to index,
                    "text" to text,
                    "contentDescription" to desc,
                    "className" to className,
                    "viewId" to viewId,
                    "isClickable" to clickable,
                    "isEditable" to editable,
                    "isScrollable" to scrollable,
                    "isCheckable" to checkable,
                    "isEnabled" to enabled,
                    "left" to left,
                    "top" to top,
                    "right" to right,
                    "bottom" to bottom,
                    "centerX" to (left + right) / 2,
                    "centerY" to (top + bottom) / 2
                )
            )
            index++
            if (index >= 200) break
        }
        return out
    }

    private fun screenshot(context: Context): Map<String, Any?> {
        val file = File(context.cacheDir, "jarvis_screenshot.png")
        try { if (file.exists()) file.delete() } catch (_: Exception) {}

        val path = file.absolutePath
        val res = RootBridge.run("screencap -p '$path'; chmod 644 '$path'", 10000L)
        if (!res.ok) {
            try { if (file.exists()) file.delete() } catch (_: Exception) {}
            return failure(res, "screenshot_failed")
        }
        if (!file.exists() || file.length() == 0L) {
            return fail("screenshot_failed", "স্ক্রিনশট নেওয়া যায়নি")
        }
        return try {
            val bytes = file.readBytes()
            val b64 = Base64.encodeToString(bytes, Base64.NO_WRAP)
            success(data = b64, result = res)
        } catch (e: Exception) {
            fail("screenshot_failed", "স্ক্রিনশট পড়া যায়নি: ${e.message}")
        } finally {
            try { file.delete() } catch (_: Exception) {}
        }
    }

    private fun screenSize(): Map<String, Any?> {
        val metrics = screenMetrics() ?: return fail("screen_size_failed", "স্ক্রিনের আকার পাওয়া যায়নি")
        return success(data = mapOf("width" to metrics.first, "height" to metrics.second))
    }

    private fun screenMetrics(): Pair<Int, Int>? {
        val res = RootBridge.run("wm size")
        if (!res.ok) return null
        val override = Regex("Override size:\\s*(\\d+)x(\\d+)").find(res.stdout)
        val physical = Regex("Physical size:\\s*(\\d+)x(\\d+)").find(res.stdout)
        val match = override ?: physical ?: return null
        val w = match.groupValues[1].toIntOrNull() ?: return null
        val h = match.groupValues[2].toIntOrNull() ?: return null
        return Pair(w, h)
    }

    private fun setBrightness(args: Map<String, Any?>): Map<String, Any?> {
        val value = asInt(args["value"]) ?: return fail("bad_args", "brightness মান প্রয়োজন (0-255)")
        if (value !in 0..255) return fail("bad_args", "brightness 0-255 এর মধ্যে হতে হবে")
        return runAction("settings put system screen_brightness_mode 0; settings put system screen_brightness $value; am broadcast -a android.intent.action.SCREEN_BRIGHTNESS_CHANGED")
    }

    private fun getBrightness(): Map<String, Any?> {
        val res = RootBridge.run("settings get system screen_brightness")
        if (!res.ok) return failure(res)
        val value = res.stdout.trim().toIntOrNull() ?: -1
        return success(data = value, result = res)
    }

    private fun appStart(args: Map<String, Any?>): Map<String, Any?> {
        val pkg = (args["package"] as? String)?.trim() ?: return fail("bad_args", "প্যাকেজ নাম প্রয়োজন")
        if (!isValidPackage(pkg)) return fail("bad_args", "প্যাকেজ নাম অবৈধ")
        return runAction("monkey -p $pkg -c android.intent.category.LAUNCHER 1")
    }

    private fun appForceStop(args: Map<String, Any?>): Map<String, Any?> {
        val pkg = (args["package"] as? String)?.trim() ?: return fail("bad_args", "প্যাকেজ নাম প্রয়োজন")
        if (!isValidPackage(pkg)) return fail("bad_args", "প্যাকেজ নাম অবৈধ")
        return runAction("am force-stop $pkg")
    }

    // ------------------------------------------------------------------
    // Helpers
    // ------------------------------------------------------------------

    private fun isValidPackage(pkg: String): Boolean =
        pkg.isNotEmpty() && pkg.length <= 150 && pkg.all { it.isLetterOrDigit() || it == '.' || it == '_' }

    private fun asInt(v: Any?): Int? = when (v) {
        is Number -> v.toInt()
        is String -> v.toIntOrNull()
        else -> null
    }

    private fun runAction(command: String, timeoutMs: Long = 8000L): Map<String, Any?> {
        val res = RootBridge.run(command, timeoutMs)
        return if (res.ok) success(result = res) else failure(res)
    }

    private fun success(data: Any? = null, result: RootCommandResult? = null): Map<String, Any?> {
        val r = result
        return mapOf(
            "success" to true,
            "exitCode" to (r?.exitCode ?: 0),
            "stdout" to (r?.stdout ?: ""),
            "stderr" to (r?.stderr ?: ""),
            "data" to data,
            "error" to null
        )
    }

    private fun failure(result: RootCommandResult, code: String? = null): Map<String, Any?> {
        val output = (if (result.stderr.isNotBlank()) result.stderr else result.stdout).trim()
        val lower = output.lowercase()
        val inferred = when {
            result.timedOut -> "timeout"
            lower.contains("root unavailable") ||
                lower.contains("permission denied") ||
                ((lower.contains("not found") || lower.contains("no such file")) &&
                    lower.contains("su")) -> "root_unavailable"
            else -> null
        }
        val error = inferred ?: code ?: "action_failed"
        val message = when {
            result.timedOut && output.isNotBlank() -> output
            result.timedOut -> "রুট কমান্ডের সময়সীমা অতিক্রম করেছে।"
            output.isNotBlank() -> output
            else -> "রুট কমান্ড ব্যর্থ হয়েছে (exit ${result.exitCode})।"
        }
        return mapOf(
            "success" to false,
            "exitCode" to result.exitCode,
            "stdout" to result.stdout,
            "stderr" to output.ifBlank { message },
            "data" to null,
            "error" to error,
            "message" to message
        )
    }

    private fun fail(code: String, message: String): Map<String, Any?> = mapOf(
        "success" to false,
        "exitCode" to -1,
        "stdout" to "",
        "stderr" to message,
        "data" to null,
        "error" to code,
        "message" to message
    )
}

/**
 * Flutter MethodChannel `com.privateagent/root`.
 */
object RootChannel {
    const val CHANNEL = "com.privateagent/root"

    // Root/su work must never run on the Android main thread. A single daemon
    // worker also preserves command ordering and prevents overlapping su calls.
    private val executor = Executors.newSingleThreadExecutor { runnable ->
        Thread(runnable, "jarvis-root").apply { isDaemon = true }
    }
    private val mainHandler = Handler(Looper.getMainLooper())

    private fun internalError(e: Exception): Map<String, Any?> = mapOf(
        "success" to false,
        "exitCode" to -1,
        "stdout" to "",
        "stderr" to (e.message ?: "root action failed"),
        "data" to null,
        "error" to "root_action_failed",
        "message" to (e.message ?: "root action failed")
    )

    /**
     * Runs an allowlisted root action on the background executor and delivers
     * the raw result map on the main thread. Used by both MethodChannel
     * handlers and MainActivity's root-backed screen-control methods.
     */
    fun runActionAsync(
        context: Context,
        action: String,
        params: Map<String, Any?>,
        callback: (Map<String, Any?>) -> Unit
    ) {
        val appContext = context.applicationContext
        executor.execute {
            val response = try {
                RootActions.execute(appContext, action, params)
            } catch (e: Exception) {
                internalError(e)
            }
            mainHandler.post {
                try {
                    callback(response)
                } catch (_: Exception) {
                    // The Flutter engine may have detached while work completed.
                }
            }
        }
    }

    fun handle(context: Context, call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "isRootAvailable" -> executor.execute {
                val available = try {
                    RootBridge.isRootAvailable()
                } catch (_: Exception) {
                    false
                }
                mainHandler.post {
                    try { result.success(available) } catch (_: Exception) {}
                }
            }

            "requestRoot" -> executor.execute {
                val available = try {
                    RootBridge.requestRoot()
                } catch (_: Exception) {
                    false
                }
                mainHandler.post {
                    try { result.success(available) } catch (_: Exception) {}
                }
            }

            "getStatus" -> executor.execute {
                val available = try {
                    RootBridge.isRootAvailable()
                } catch (_: Exception) {
                    false
                }
                mainHandler.post {
                    try {
                        result.success(
                            mapOf(
                                "available" to available,
                                "mode" to if (available) "root" else "none"
                            )
                        )
                    } catch (_: Exception) {}
                }
            }

            "getAllowedActions" -> result.success(RootActions.allowedActions)

            "runAction" -> {
                val action = call.argument<String>("action")
                if (action.isNullOrBlank()) {
                    result.error("BAD_ARGS", "অ্যাকশন প্রয়োজন", null)
                    return
                }
                @Suppress("UNCHECKED_CAST")
                val params = (call.argument<Map<String, Any?>>("params")) ?: emptyMap()
                runActionAsync(context, action, params) { response ->
                    result.success(response)
                }
            }

            else -> result.notImplemented()
        }
    }
}

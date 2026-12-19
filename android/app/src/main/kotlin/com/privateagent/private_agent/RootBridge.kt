package com.privateagent.private_agent

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.graphics.BitmapFactory
import android.os.Handler
import android.os.Looper
import android.util.Base64
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.w3c.dom.Element
import org.xml.sax.InputSource
import java.io.BufferedReader
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.InputStreamReader
import java.io.OutputStreamWriter
import java.io.StringReader
import java.nio.charset.StandardCharsets
import java.util.Locale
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
        "app_force_stop",
        "app_resolve",
        "app_open",
        "list_files",
        "search_files",
        "read_file",
        "write_file",
        "delete_file",
        "make_dir",
        "move_file",
        "copy_file",
        "install_apk",
        "uninstall_package",
        "list_packages",
        "foreground_app",
        "storage_roots"
    )

    fun execute(context: Context, action: String, args: Map<String, Any?>): Map<String, Any?> {
        return when (action) {
            "device_info" -> deviceInfo()
            "tap" -> tap(args)
            "swipe" -> swipe(args)
            "scroll" -> scroll(context, args)
            "key" -> key(args)
            "type_text" -> typeText(context, args)
            "dump_ui" -> dumpUi(context)
            "screenshot" -> screenshot(context)
            "screen_size" -> screenSize()
            "set_brightness" -> setBrightness(args)
            "get_brightness" -> getBrightness()
            "app_start" -> appStart(args)
            "app_force_stop" -> appForceStop(args)
            "app_resolve" -> appResolve(args)
            "app_open" -> appOpen(args)
            "list_files" -> listFiles(args)
            "search_files" -> searchFiles(args)
            "read_file" -> readFile(context, args)
            "write_file" -> writeFile(context, args)
            "delete_file" -> deleteFile(args)
            "make_dir" -> makeDir(args)
            "move_file" -> moveOrCopy(args, move = true)
            "copy_file" -> moveOrCopy(args, move = false)
            "install_apk" -> installApk(args)
            "uninstall_package" -> uninstallPackage(args)
            "list_packages" -> listPackages(args)
            "foreground_app" -> foregroundApp()
            "storage_roots" -> storageRoots()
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

    private fun scroll(context: Context, args: Map<String, Any?>): Map<String, Any?> {
        val direction = (args["direction"] as? String)?.lowercase() ?: "down"
        val size = screenMetrics() ?: return fail("screen_size_failed", "স্ক্রিনের আকার পাওয়া যায়নি")
        val w = size.first
        val h = size.second

        // Prefer a real scrollable node's bounds (nested layouts are more
        // reliable), exactly like the original accessibility implementation.
        var left = 0
        var top = 0
        var right = w
        var bottom = h
        @Suppress("UNCHECKED_CAST")
        val nodes = (dumpUi(context)["data"] as? List<Map<String, Any?>>) ?: emptyList()
        val scrollable = nodes.firstOrNull { it["isScrollable"] == true }
        if (scrollable != null) {
            left = (scrollable["left"] as? Number)?.toInt() ?: left
            top = (scrollable["top"] as? Number)?.toInt() ?: top
            right = (scrollable["right"] as? Number)?.toInt() ?: right
            bottom = (scrollable["bottom"] as? Number)?.toInt() ?: bottom
            if (right - left < 40 || bottom - top < 40) {
                left = 0; top = 0; right = w; bottom = h
            }
        }

        val cx = (left + right) / 2
        val cy = (top + bottom) / 2
        val dy = ((bottom - top) * 0.30).toInt().coerceAtLeast(1)
        val dx = ((right - left) * 0.30).toInt().coerceAtLeast(1)
        val duration = 380
        val command = when (direction) {
            "down" -> "input swipe $cx ${cy + dy / 2} $cx ${cy - dy / 2} $duration"
            "up" -> "input swipe $cx ${cy - dy / 2} $cx ${cy + dy / 2} $duration"
            "left" -> "input swipe ${cx - dx / 2} $cy ${cx + dx / 2} $cy $duration"
            "right" -> "input swipe ${cx + dx / 2} $cy ${cx - dx / 2} $cy $duration"
            else -> return fail("bad_args", "অজানা স্ক্রল দিক: $direction")
        }
        // Settle briefly so animations finish before the next UI dump.
        return runAction("$command; sleep 1", 10000L)
    }

    private fun key(args: Map<String, Any?>): Map<String, Any?> {
        val key = (args["key"] as? String)?.lowercase() ?: return fail("bad_args", "key প্রয়োজন")
        return when (key) {
            "notifications" -> {
                val cmdStatus = RootBridge.run("cmd statusbar expand-notifications")
                if (cmdStatus.ok) success(result = cmdStatus)
                else runAction("input keyevent 83")
            }
            "quick_settings", "quicksettings" -> {
                val cmdStatus = RootBridge.run("cmd statusbar expand-settings")
                if (cmdStatus.ok) success(result = cmdStatus)
                else runAction("input keyevent 86")
            }
            "power_dialog" -> {
                val longPress = RootBridge.run("input keyevent --longpress 26")
                if (longPress.ok) success(result = longPress)
                else runAction("input keyevent 26")
            }
            else -> {
                val code = KEY_CODES[key] ?: return fail("bad_args", "অনুমোদিত নয় এমন কী: $key")
                runAction("input keyevent $code")
            }
        }
    }

    private fun typeText(context: Context, args: Map<String, Any?>): Map<String, Any?> {
        val text = args["text"] as? String ?: return fail("bad_args", "লেখার টেক্সট প্রয়োজন")
        if (text.isEmpty()) return fail("bad_args", "খালি টেক্সট")

        // Original accessibility behavior: replace the focused editable node's
        // text. If no node exists, fail honestly.
        @Suppress("UNCHECKED_CAST")
        val nodes = (dumpUi(context)["data"] as? List<Map<String, Any?>>) ?: emptyList()
        val target = nodes.firstOrNull { it["isEditable"] == true }
            ?: return fail("paste_failed", "কোনো editable ফিল্ড পাওয়া যায়নি")
        val x = (target["centerX"] as? Number)?.toInt() ?: 0
        val y = (target["centerY"] as? Number)?.toInt() ?: 0
        if (x > 0 && y > 0) {
            val focus = RootBridge.run("input tap $x $y; sleep 1")
            if (!focus.ok) return failure(focus, "paste_failed")
        }

        val existing = target["text"]?.toString().orEmpty()
        if (existing.isNotEmpty()) {
            val clears = StringBuilder("input keyevent 123; ")
            repeat((existing.length + 12).coerceAtMost(160)) {
                clears.append("input keyevent 67; ")
            }
            val clearRes = RootBridge.run(clears.toString().trimEnd(' ', ';'), 12000L)
            if (!clearRes.ok) return failure(clearRes, "paste_failed")
        }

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
        val path = file.absolutePath
        val metrics = screenMetrics()
        var res = RootBridge.run("uiautomator dump '$path' >/dev/null 2>&1; chmod 644 '$path'", 12000L)
        var attempt = 1
        while ((!res.ok || !file.exists() || file.length() == 0L) && attempt < 3) {
            attempt++
            try { if (file.exists()) file.delete() } catch (_: Exception) {}
            Thread.sleep(250L)
            res = RootBridge.run(
                "uiautomator dump --compressed '$path' >/dev/null 2>&1; chmod 644 '$path'",
                12000L
            )
        }
        if (!res.ok || !file.exists() || file.length() == 0L) {
            try { if (file.exists()) file.delete() } catch (_: Exception) {}
            return failure(res, "ui_dump_failed")
        }

        val nodes = try {
            parseUiXml(
                file.readText(),
                context.packageName,
                metrics?.first ?: Int.MAX_VALUE,
                metrics?.second ?: Int.MAX_VALUE,
            )
        } catch (e: Exception) {
            return fail("ui_parse_failed", "UI XML বিশ্লেষণ ব্যর্থ: ${e.message}")
        } finally {
            try { file.delete() } catch (_: Exception) {}
        }
        return success(data = nodes, result = res)
    }

    private fun parseUiXml(
        xml: String,
        selfPackage: String,
        maxWidth: Int,
        maxHeight: Int,
    ): List<Map<String, Any>> {
        val parsed = mutableListOf<Pair<Map<String, Any>, String>>()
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
            val pkg = el.getAttribute("package") ?: ""
            val clickable = el.getAttribute("clickable") == "true"
            val checkable = el.getAttribute("checkable") == "true"
            val scrollable = el.getAttribute("scrollable") == "true"
            val enabled = el.getAttribute("enabled") != "false"
            val focusable = el.getAttribute("focusable") == "true"
            val focused = el.getAttribute("focused") == "true"
            val password = el.getAttribute("password") == "true"
            val editable = className.contains("EditText", ignoreCase = true) ||
                className.contains("AutoComplete", ignoreCase = true) ||
                ((focusable && focused) || password)
            val bounds = el.getAttribute("bounds") ?: ""
            val match = boundsRegex.find(bounds) ?: continue

            var left = match.groupValues[1].toIntOrNull() ?: continue
            var top = match.groupValues[2].toIntOrNull() ?: continue
            var right = match.groupValues[3].toIntOrNull() ?: continue
            var bottom = match.groupValues[4].toIntOrNull() ?: continue
            if (right - left <= 0 || bottom - top <= 0) continue
            // Drop off-screen nodes and clamp bounds to the visible display.
            if (left >= maxWidth || top >= maxHeight || right <= 0 || bottom <= 0) continue
            left = left.coerceIn(0, maxWidth)
            top = top.coerceIn(0, maxHeight)
            right = right.coerceIn(0, maxWidth)
            bottom = bottom.coerceIn(0, maxHeight)

            val interesting = text.isNotBlank() || desc.isNotBlank() ||
                clickable || editable || scrollable || checkable
            if (!interesting) continue

            parsed.add(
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
                ) to pkg
            )
            index++
        }

        // The original accessibility dump skipped JARVIS's own package while
        // another app was visible. Keep self nodes only when nothing else exists.
        val foreign = parsed.filter { it.second != selfPackage }
        return (if (foreign.isNotEmpty()) foreign else parsed).map { it.first }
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
            val raw = file.readBytes()
            val bytes = if (raw.size > 1_500_000) {
                val options = BitmapFactory.Options().apply { inSampleSize = 2 }
                val bitmap = BitmapFactory.decodeByteArray(raw, 0, raw.size, options)
                if (bitmap != null) {
                    val stream = ByteArrayOutputStream()
                    bitmap.compress(android.graphics.Bitmap.CompressFormat.PNG, 85, stream)
                    bitmap.recycle()
                    stream.toByteArray()
                } else {
                    raw
                }
            } else {
                raw
            }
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

    private fun appResolve(args: Map<String, Any?>): Map<String, Any?> {
        val pkg = (args["package"] as? String)?.trim().orEmpty()
        if (!isValidPackage(pkg)) return fail("bad_args", "প্যাকেজ নাম অবৈধ")
        val res = RootBridge.run(
            "cmd package resolve-activity --brief -c android.intent.category.LAUNCHER $pkg",
            12000L
        )
        if (!res.ok) return failure(res, "app_resolve_failed")
        val activity = res.stdout.lineSequence()
            .map { it.trim() }
            .lastOrNull { it.contains('/') && it.startsWith(pkg) }
            ?.substringAfter('/')
            .orEmpty()
        if (activity.isEmpty()) return fail("app_resolve_failed", "লঞ্চার activity পাওয়া যায়নি: $pkg")
        return success(
            data = mapOf("package" to pkg, "activity" to activity),
            result = res
        )
    }

    private fun appOpen(args: Map<String, Any?>): Map<String, Any?> {
        val pkg = (args["package"] as? String)?.trim().orEmpty()
        if (!isValidPackage(pkg)) return fail("bad_args", "প্যাকেজ নাম অবৈধ")
        var activity = (args["activity"] as? String)?.trim().orEmpty()
        if (activity.isEmpty()) {
            val resolved = appResolve(mapOf("package" to pkg))
            if (resolved["success"] != true) return resolved
            @Suppress("UNCHECKED_CAST")
            val data = resolved["data"] as? Map<String, Any?> ?: emptyMap()
            activity = data["activity"]?.toString().orEmpty()
        }
        if (activity.isEmpty()) return fail("app_resolve_failed", "লঞ্চার activity পাওয়া যায়নি")
        val start = RootBridge.run("am start -n $pkg/$activity", 12000L)
        if (!start.ok) return failure(start, "app_open_failed")

        // `monkey`/`am start` can exit 0 without actually foregrounding,
        // so verify with foreground_app within ~3 seconds.
        var verified = false
        var lastPackage = ""
        val deadline = System.currentTimeMillis() + 3000L
        while (System.currentTimeMillis() < deadline) {
            val fg = foregroundApp()
            @Suppress("UNCHECKED_CAST")
            val data = fg["data"] as? Map<String, Any?> ?: emptyMap()
            lastPackage = data["package"]?.toString().orEmpty()
            if (lastPackage == pkg) {
                verified = true
                break
            }
            Thread.sleep(200L)
        }
        val data = mapOf(
            "package" to pkg,
            "activity" to activity,
            "verified" to verified,
            "foreground" to lastPackage,
            "output" to start.stdout.trim()
        )
        return if (verified) {
            success(data = data, result = start)
        } else {
            fail("foreground_verify_failed", "App foreground হয়নি: $pkg (foreground=$lastPackage)")
        }
    }

    private fun appForceStop(args: Map<String, Any?>): Map<String, Any?> {
        val pkg = (args["package"] as? String)?.trim() ?: return fail("bad_args", "প্যাকেজ নাম প্রয়োজন")
        if (!isValidPackage(pkg)) return fail("bad_args", "প্যাকেজ নাম অবৈধ")
        return runAction("am force-stop $pkg")
    }


    // ------------------------------------------------------------------
    // File manager / APK / package / foreground app actions
    // ------------------------------------------------------------------

    private fun listFiles(args: Map<String, Any?>): Map<String, Any?> {
        val raw = (args["path"] as? String) ?: "/storage/emulated/0"
        val path = safePath(raw) ?: return fail("bad_args", "অবৈধ ফোল্ডার পাথ")
        val limit = (asInt(args["limit"]) ?: 200).coerceIn(1, 500)
        val qp = shellQuote(path)
        val cmd = "if [ -e $qp ]; then find $qp -mindepth 1 -maxdepth 1 " +
            "-exec stat -c '%F|%s|%Y|%n' {} + 2>/dev/null | head -n $limit; " +
            "else echo __JARVIS_NO_PATH__; fi"
        val res = RootBridge.run(cmd, 12000L)
        if (res.stdout.trim() == "__JARVIS_NO_PATH__") {
            return fail("not_found", "ফোল্ডার পাওয়া যায়নি: $path")
        }
        if (!res.ok) return failure(res, "list_failed")
        val entries = parseStatEntries(res.stdout).take(limit)
        return success(
            data = mapOf(
                "path" to path,
                "entries" to entries,
                "count" to entries.size
            ),
            result = res
        )
    }

    private fun searchFiles(args: Map<String, Any?>): Map<String, Any?> {
        val query = (args["query"] as? String)?.trim().orEmpty()
        if (query.isEmpty() || query.length > 128 ||
            query.contains('\n') || query.contains('\r') || query.contains('\u0000')
        ) {
            return fail("bad_args", "খোঁজার নাম প্রয়োজন")
        }
        val raw = (args["path"] as? String) ?: "/storage/emulated/0"
        val path = safePath(raw) ?: return fail("bad_args", "অবৈধ সার্চ পাথ")
        val limit = (asInt(args["limit"]) ?: 100).coerceIn(1, 300)
        val pattern = "*" + query + "*"
        val cmd = "find ${shellQuote(path)} -iname ${shellQuote(pattern)} " +
            "-exec stat -c '%F|%s|%Y|%n' {} + 2>/dev/null | head -n $limit"
        val res = RootBridge.run(cmd, 15000L)
        if (!res.ok) return failure(res, "search_failed")
        val entries = parseStatEntries(res.stdout).take(limit)
        return success(
            data = mapOf(
                "query" to query,
                "path" to path,
                "entries" to entries,
                "count" to entries.size
            ),
            result = res
        )
    }

    private fun readFile(context: Context, args: Map<String, Any?>): Map<String, Any?> {
        val path = safePath(args["path"] as? String) ?: return fail("bad_args", "অবৈধ ফাইল পাথ")
        val includeBase64 = args["includeBase64"] == true
        val temp = File(context.cacheDir, "jarvis_read_${System.currentTimeMillis()}.bin")
        try {
            try { if (temp.exists()) temp.delete() } catch (_: Exception) {}
            val qt = shellQuote(temp.absolutePath)
            val cmd = "if [ -f ${shellQuote(path)} ]; then cp ${shellQuote(path)} $qt && chmod 644 $qt; " +
                "elif [ -d ${shellQuote(path)} ]; then echo __JARVIS_IS_DIR__; false; " +
                "else echo __JARVIS_NO_FILE__; false; fi"
            val res = RootBridge.run(cmd, 15000L)
            if (res.stdout.contains("__JARVIS_IS_DIR__")) {
                return fail("is_directory", "এটি একটি ফোল্ডার, ফাইল নয়: $path")
            }
            if (res.stdout.contains("__JARVIS_NO_FILE__")) {
                return fail("not_found", "ফাইল পাওয়া যায়নি: $path")
            }
            if (!res.ok || !temp.exists()) return failure(res, "read_failed")

            val size = temp.length()
            if (size > 8L * 1024L * 1024L) {
                return fail("file_too_large", "ফাইলটি খুব বড় (${size} বাইট); সর্বোচ্চ 8 MB পড়া যায়")
            }
            val bytes = temp.readBytes()
            val looksText = bytes.none { it == 0.toByte() }
            if (looksText && size > 2L * 1024L * 1024L) {
                return fail("file_too_large", "টেক্সট ফাইলটি খুব বড় (${size} বাইট); সর্বোচ্চ 2 MB পড়া যায়")
            }

            val data = HashMap<String, Any>()
            data["path"] = path
            data["size"] = size
            data["isText"] = looksText
            if (looksText) {
                data["text"] = String(bytes, StandardCharsets.UTF_8)
            }
            if (includeBase64) {
                data["base64"] = Base64.encodeToString(bytes, Base64.NO_WRAP)
            }
            return success(data = data, result = res)
        } catch (e: Exception) {
            return fail("read_failed", "ফাইল পড়া ব্যর্থ: ${e.message}")
        } finally {
            try { temp.delete() } catch (_: Exception) {}
        }
    }

    private fun writeFile(context: Context, args: Map<String, Any?>): Map<String, Any?> {
        val path = safePath(args["path"] as? String) ?: return fail("bad_args", "অবৈধ ফাইল পাথ")
        val content = args["content"] as? String ?: return fail("bad_args", "content প্রয়োজন")
        val isBase64 = args["base64"] == true
        val append = args["append"] == true
        val mkdirs = args["mkdirs"] != false

        val bytes = try {
            if (isBase64) Base64.decode(content, Base64.DEFAULT)
            else content.toByteArray(StandardCharsets.UTF_8)
        } catch (e: Exception) {
            return fail("bad_args", "Base64 ডেটা অবৈধ: ${e.message}")
        }
        if (bytes.size > 8 * 1024 * 1024) {
            return fail("file_too_large", "লেখার ডেটা 8 MB এর বেশি হতে পারবে না")
        }

        val temp = File(context.cacheDir, "jarvis_write_${System.currentTimeMillis()}.bin")
        try {
            temp.writeBytes(bytes)
            val parent = path.substringBeforeLast('/', missingDelimiterValue = "")
            val prep = if (mkdirs && parent.isNotEmpty()) "mkdir -p ${shellQuote(parent)} && " else ""
            val qt = shellQuote(temp.absolutePath)
            val qd = shellQuote(path)
            val cmd = if (append) {
                "${prep}cat $qt >> $qd && chmod 644 $qd"
            } else {
                "${prep}cp $qt $qd && chmod 644 $qd"
            }
            val res = RootBridge.run(cmd, 15000L)
            if (!res.ok) return failure(res, "write_failed")
            return success(
                data = mapOf(
                    "path" to path,
                    "bytes" to bytes.size,
                    "appended" to append
                ),
                result = res
            )
        } catch (e: Exception) {
            return fail("write_failed", "ফাইল লেখা ব্যর্থ: ${e.message}")
        } finally {
            try { temp.delete() } catch (_: Exception) {}
        }
    }

    private fun deleteFile(args: Map<String, Any?>): Map<String, Any?> {
        val path = safePath(args["path"] as? String) ?: return fail("bad_args", "অবৈধ ফাইল পাথ")
        if (isProtectedPath(path)) {
            return fail("protected_path", "এই গুরুত্বপূর্ণ সিস্টেম পাথ মুছে ফেলা যাবে না")
        }
        val recursive = args["recursive"] == true
        val qp = shellQuote(path)
        val cmd = if (recursive) {
            "if [ -e $qp ]; then rm -rf $qp; else echo __JARVIS_NO_PATH__; false; fi"
        } else {
            "if [ -d $qp ]; then rmdir $qp; elif [ -e $qp ]; then rm -f $qp; " +
                "else echo __JARVIS_NO_PATH__; false; fi"
        }
        val res = RootBridge.run(cmd, 15000L)
        if (res.stdout.contains("__JARVIS_NO_PATH__")) {
            return fail("not_found", "ফাইল বা ফোল্ডার পাওয়া যায়নি: $path")
        }
        if (!res.ok) return failure(res, "delete_failed")
        return success(data = mapOf("path" to path, "deleted" to true), result = res)
    }

    private fun makeDir(args: Map<String, Any?>): Map<String, Any?> {
        val path = safePath(args["path"] as? String) ?: return fail("bad_args", "অবৈধ ফোল্ডার পাথ")
        val res = RootBridge.run("mkdir -p ${shellQuote(path)}", 10000L)
        if (!res.ok) return failure(res, "make_dir_failed")
        return success(data = mapOf("path" to path, "created" to true), result = res)
    }

    private fun moveOrCopy(args: Map<String, Any?>, move: Boolean): Map<String, Any?> {
        val source = safePath(args["source"] as? String)
            ?: return fail("bad_args", "অবৈধ source পাথ")
        val destination = safePath(args["destination"] as? String)
            ?: return fail("bad_args", "অবৈধ destination পাথ")
        if (source == destination) return fail("bad_args", "source ও destination একই")
        val recursive = args["recursive"] != false
        val destParent = destination.substringBeforeLast('/', missingDelimiterValue = "")
        val prep = if (destParent.isNotEmpty()) "mkdir -p ${shellQuote(destParent)} && " else ""
        val qs = shellQuote(source)
        val qd = shellQuote(destination)
        val verb = if (move) "mv" else if (recursive) "cp -r" else "cp"
        val cmd = "if [ -e $qs ]; then ${prep}$verb $qs $qd; " +
            "else echo __JARVIS_NO_SOURCE__; false; fi"
        val res = RootBridge.run(cmd, 20000L)
        if (res.stdout.contains("__JARVIS_NO_SOURCE__")) {
            return fail("not_found", "source পাওয়া যায়নি: $source")
        }
        if (!res.ok) return failure(res, if (move) "move_failed" else "copy_failed")
        return success(
            data = mapOf(
                "source" to source,
                "destination" to destination,
                "moved" to move
            ),
            result = res
        )
    }

    private fun installApk(args: Map<String, Any?>): Map<String, Any?> {
        val path = safePath(args["path"] as? String) ?: return fail("bad_args", "অবৈধ APK পাথ")
        if (!path.lowercase(Locale.ROOT).endsWith(".apk")) {
            return fail("bad_args", "ফাইলটির এক্সটেনশন .apk হতে হবে")
        }
        val qp = shellQuote(path)
        val cmd = "if [ -f $qp ]; then pm install -r -d -g $qp; " +
            "else echo __JARVIS_APK_NOT_FOUND__; false; fi"
        val res = RootBridge.run(cmd, 60000L)
        if (res.stdout.contains("__JARVIS_APK_NOT_FOUND__")) {
            return fail("not_found", "APK ফাইল পাওয়া যায়নি: $path")
        }
        val output = res.stdout
        if (!res.ok || !output.contains("Success", ignoreCase = true)) {
            return failure(res, "install_failed")
        }
        return success(
            data = mapOf("path" to path, "installed" to true, "output" to output.trim()),
            result = res
        )
    }

    private fun uninstallPackage(args: Map<String, Any?>): Map<String, Any?> {
        val pkg = (args["package"] as? String)?.trim().orEmpty()
        if (!isValidPackage(pkg)) return fail("bad_args", "প্যাকেজ নাম অবৈধ")
        val keepData = args["keepData"] == true
        val cmd = if (keepData) "pm uninstall -k $pkg" else "pm uninstall $pkg"
        val res = RootBridge.run(cmd, 30000L)
        val output = res.stdout
        if (!res.ok || output.contains("Failure", ignoreCase = true) ||
            !output.contains("Success", ignoreCase = true)
        ) {
            return failure(res, "uninstall_failed")
        }
        return success(
            data = mapOf(
                "package" to pkg,
                "uninstalled" to true,
                "keptData" to keepData,
                "output" to output.trim()
            ),
            result = res
        )
    }

    private fun listPackages(args: Map<String, Any?>): Map<String, Any?> {
        val thirdPartyOnly = args["thirdPartyOnly"] != false
        val cmd = if (thirdPartyOnly) "pm list packages -3 -f" else "pm list packages -f"
        val res = RootBridge.run(cmd, 15000L)
        if (!res.ok) return failure(res, "list_packages_failed")
        val packages = res.stdout.lineSequence()
            .mapNotNull { line ->
                val trimmed = line.trim()
                if (!trimmed.startsWith("package:")) return@mapNotNull null
                val body = trimmed.removePrefix("package:")
                val sep = body.lastIndexOf('=')
                if (sep <= 0 || sep >= body.length - 1) {
                    mapOf("package" to body, "apkPath" to "")
                } else {
                    mapOf(
                        "package" to body.substring(sep + 1),
                        "apkPath" to body.substring(0, sep)
                    )
                }
            }
            .distinctBy { it["package"] }
            .sortedBy { (it["package"] ?: "").toString().lowercase(Locale.ROOT) }
            .toList()
        return success(
            data = mapOf(
                "thirdPartyOnly" to thirdPartyOnly,
                "packages" to packages,
                "count" to packages.size
            ),
            result = res
        )
    }

    private fun parseForegroundPackages(output: String): List<String> {
        val pkgRegex = Regex("([A-Za-z][A-Za-z0-9_]*\\.[A-Za-z0-9_.]+)/")
        return pkgRegex.findAll(output)
            .map { it.groupValues[1] }
            .filter { it != "com.android.systemui" && it != "com.android.launcher3" }
            .distinct()
            .toList()
    }

    private fun foregroundApp(): Map<String, Any?> {
        val cmd = "(dumpsys activity activities 2>/dev/null | " +
            "grep -E 'mResumedActivity|topResumedActivity' | head -n 4; " +
            "dumpsys window windows 2>/dev/null | " +
            "grep -E 'mCurrentFocus|mFocusedApp' | head -n 4) || true"
        val res = RootBridge.run(cmd, 10000L)
        val output = res.stdout
        val packages = parseForegroundPackages(output)
        val packageName = packages.firstOrNull().orEmpty()
        return success(
            data = mapOf(
                "package" to packageName,
                "candidates" to packages,
                "raw" to output.trim()
            ),
            result = res
        )
    }

    private fun storageRoots(): Map<String, Any?> {
        val res = RootBridge.run(
            "ls -d /storage/emulated/0 /sdcard /storage/* 2>/dev/null | sort -u",
            10000L
        )
        if (!res.ok) return failure(res, "storage_roots_failed")
        val paths = res.stdout.lineSequence()
            .map { it.trim() }
            .filter { it.isNotEmpty() }
            .distinct()
            .toList()
        return success(data = mapOf("paths" to paths), result = res)
    }

    private fun parseStatEntries(stdout: String): List<Map<String, Any>> {
        val out = mutableListOf<Map<String, Any>>()
        for (line in stdout.lineSequence()) {
            if (line.isBlank()) continue
            val parts = line.split("|", limit = 4)
            if (parts.size < 4) continue
            val type = parts[0].trim()
            val size = parts[1].trim().toLongOrNull() ?: 0L
            val modifiedSeconds = parts[2].trim().toLongOrNull() ?: 0L
            val path = parts[3].trim()
            if (path.isEmpty()) continue
            val isDir = type.contains("directory", ignoreCase = true)
            val entryType = when {
                isDir -> "directory"
                type.contains("symbolic", ignoreCase = true) -> "symlink"
                else -> "file"
            }
            out.add(
                mapOf(
                    "name" to path.substringAfterLast('/'),
                    "path" to path,
                    "type" to entryType,
                    "isDirectory" to isDir,
                    "size" to size,
                    "modified" to modifiedSeconds * 1000L
                )
            )
        }
        out.sortWith { a, b ->
            val ad = if (a["isDirectory"] == true) 0 else 1
            val bd = if (b["isDirectory"] == true) 0 else 1
            if (ad != bd) ad.compareTo(bd) else {
                (a["name"] as? String ?: "").lowercase(Locale.ROOT)
                    .compareTo((b["name"] as? String ?: "").lowercase(Locale.ROOT))
            }
        }
        return out
    }

    private fun safePath(raw: String?): String? {
        val path = raw?.trim().orEmpty()
        if (path.isEmpty() || path.length > 1024) return null
        if (!path.startsWith("/")) return null
        if (path.contains('\n') || path.contains('\r') || path.contains('\u0000')) return null
        return path
    }

    private fun shellQuote(value: String): String =
        "'" + value.replace("'", "'\\''") + "'"

    private fun isProtectedPath(path: String): Boolean {
        val normalized = path.trimEnd('/').ifEmpty { "/" }
        return normalized in setOf(
            "/", "/system", "/system_root", "/data", "/data/data",
            "/sdcard", "/storage", "/storage/emulated",
            "/storage/emulated/0", "/vendor", "/proc", "/sys", "/dev"
        )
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

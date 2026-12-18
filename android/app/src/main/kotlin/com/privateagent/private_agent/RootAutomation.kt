package com.privateagent.private_agent

import java.util.concurrent.TimeUnit

/**
 * Optional, user-authorized root backend.
 * Uses a small allow-list of Android input/screen commands; it does not expose
 * an arbitrary shell-command API to Flutter or remote models.
 */
object RootAutomation {
    private fun run(command: String, timeoutSeconds: Long = 8): String? {
        return try {
            val process = ProcessBuilder("su", "-c", command)
                .redirectErrorStream(true)
                .start()
            val output = process.inputStream.bufferedReader().use { it.readText() }
            if (!process.waitFor(timeoutSeconds, TimeUnit.SECONDS)) {
                process.destroyForcibly()
                return null
            }
            if (process.exitValue() == 0) output else null
        } catch (_: Exception) {
            null
        }
    }

    fun isAvailable(): Boolean =
        run("id", 3)?.contains("uid=0") == true

    private fun quote(value: String): String =
        "'" + value.replace("'", "'\\''") + "'"

    fun click(x: Int, y: Int): Boolean =
        isAvailable() && run("input tap $x $y") != null

    fun swipe(sx: Int, sy: Int, ex: Int, ey: Int, duration: Int): Boolean {
        if (!isAvailable()) return false
        val d = duration.coerceIn(80, 2000)
        return run("input swipe $sx $sy $ex $ey $d") != null
    }

    fun scroll(direction: String): Boolean {
        val (sx, sy, ex, ey) = when (direction.lowercase()) {
            "up" -> listOf(540, 350, 540, 1500)
            "left" -> listOf(900, 800, 150, 800)
            "right" -> listOf(150, 800, 900, 800)
            else -> listOf(540, 1500, 540, 350)
        }
        return swipe(sx, sy, ex, ey, 350)
    }

    fun typeText(value: String): Boolean {
        if (!isAvailable() || value.isEmpty()) return false
        // Android's input tool accepts UTF-8 text on most current builds.
        val escaped = value.replace("%", "%25").replace(" ", "%s")
            .replace("&", "\\&").replace("|", "\\|")
        return run("input text ${quote(escaped)}") != null
    }

    fun pressKey(key: String): Boolean {
        if (!isAvailable()) return false
        val code = when (key.lowercase()) {
            "back" -> 4
            "home" -> 3
            "enter" -> 66
            "recent", "recents" -> 187
            "volume_up" -> 24
            "volume_down" -> 25
            "power" -> 26
            else -> return false
        }
        return run("input keyevent $code") != null
    }

    fun screenshotBase64(): String? {
        if (!isAvailable()) return null
        val file = "/sdcard/.jarvis_root_screen.png"
        if (run("screencap -p $file") == null) return null
        return try {
            val data = run("base64 $file") ?: return null
            run("rm -f $file")
            data.trim().replace("\n", "")
        } catch (_: Exception) { null }
    }

    fun dumpScreen(): List<Map<String, Any>> {
        if (!isAvailable()) return emptyList()
        val path = "/sdcard/.jarvis_root_ui.xml"
        val xml = run("uiautomator dump $path >/dev/null 2>&1; cat $path", 12)
            ?: return emptyList()
        run("rm -f $path")
        val regex = Regex("<node\\s+([^>]*?)\\s*/>")
        val attr = Regex("([A-Za-z]+)=\"([^\"]*)\"")
        val out = mutableListOf<Map<String, Any>>()
        for (match in regex.findAll(xml)) {
            val fields = attr.findAll(match.groupValues[1])
                .associate { it.groupValues[1] to it.groupValues[2] }
            val bounds = Regex("\\[(\\d+),(\\d+)\\]\\[(\\d+),(\\d+)\\]")
                .find(fields["bounds"] ?: "") ?: continue
            val left = bounds.groupValues[1].toInt()
            val top = bounds.groupValues[2].toInt()
            val right = bounds.groupValues[3].toInt()
            val bottom = bounds.groupValues[4].toInt()
            val text = fields["text"].orEmpty()
            val desc = fields["content-desc"].orEmpty()
            val clickable = fields["clickable"] == "true"
            val editable = fields["editable"] == "true"
            val scrollable = fields["scrollable"] == "true"
            if (text.isBlank() && desc.isBlank() && !clickable && !editable && !scrollable) continue
            out.add(mapOf(
                "index" to out.size,
                "text" to text,
                "contentDescription" to desc,
                "className" to fields["class"].orEmpty(),
                "viewId" to fields["resource-id"].orEmpty(),
                "isClickable" to clickable,
                "isEditable" to editable,
                "isScrollable" to scrollable,
                "isCheckable" to (fields["checkable"] == "true"),
                "isEnabled" to (fields["enabled"] != "false"),
                "left" to left, "top" to top, "right" to right, "bottom" to bottom,
                "centerX" to (left + right) / 2,
                "centerY" to (top + bottom) / 2
            ))
        }
        return out
    }
}

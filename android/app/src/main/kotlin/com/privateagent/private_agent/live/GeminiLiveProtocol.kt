package com.privateagent.private_agent.live

import org.json.JSONArray
import org.json.JSONObject
import java.util.Base64

/** Events decoded from the Gemini Live BidiGenerateContent WebSocket. */
sealed interface LiveEvent {
    data object SetupComplete : LiveEvent
    data class Audio(val pcm: ByteArray, val sampleRate: Int) : LiveEvent
    data class UserText(val text: String) : LiveEvent
    data class AssistantText(val text: String) : LiveEvent
    data object Interrupted : LiveEvent
    data object TurnComplete : LiveEvent
    data class ResumeHandle(val handle: String) : LiveEvent
    data object GoAway : LiveEvent
    data class ServerError(val code: Int, val message: String) : LiveEvent
    data class ToolCall(val calls: List<FunctionCall>) : LiveEvent
    data class ToolCancelled(val ids: List<String>) : LiveEvent
}

data class FunctionCall(val id: String, val name: String, val args: JSONObject)

/**
 * JSON protocol for the Gemini Live WebSocket.
 *
 * The API key is never included here: it is sent only through OkHttp's
 * `x-goog-api-key` request header.
 */
object GeminiLiveProtocol {
    const val INPUT_SAMPLE_RATE = 16_000
    private const val DEFAULT_OUTPUT_RATE = 24_000
    private val RATE = Regex("""rate=(\d+)""")

    data class Setup(
        val model: String,
        val systemInstruction: String,
        val voice: String?,
        val languages: List<String>,
        val resumeHandle: String?,
    )

    private fun functionDecl(
        name: String,
        description: String,
        params: Map<String, String>,
    ): JSONObject = JSONObject()
        .put("name", name)
        .put("description", description)
        .put(
            "parameters",
            JSONObject()
                .put("type", "OBJECT")
                .put(
                    "properties",
                    JSONObject().apply {
                        params.forEach { (key, type) ->
                            put(key, JSONObject().put("type", type))
                        }
                    },
                )
                .put("required", JSONArray(params.keys)),
        )

    private fun toolDeclarations(): JSONArray = JSONArray()
        .put(functionDecl("open_app", "Open an installed app by name or package.", mapOf("app" to "STRING")))
        .put(functionDecl("close_app", "Force stop an installed app. Risky: ask the user first.", mapOf("app" to "STRING")))
        .put(functionDecl("run_task", "Run a multi-step on-device automation task.", mapOf("goal" to "STRING")))
        .put(functionDecl("tap_text", "Tap a visible on-screen label.", mapOf("text" to "STRING")))
        .put(functionDecl("type_text", "Type into the focused input field.", mapOf("text" to "STRING")))
        .put(functionDecl("press_key", "Press a system key: back, home, enter, recents.", mapOf("key" to "STRING")))
        .put(functionDecl("take_screenshot", "Capture the current screen.", emptyMap()))
        .put(functionDecl("call_contact", "Call a contact by name or phone number.", mapOf("name" to "STRING")))
        .put(functionDecl("send_sms", "Send an SMS. Risky: ask the user first.", mapOf("to" to "STRING", "body" to "STRING", "confirmed" to "BOOLEAN")))
        .put(functionDecl("set_brightness", "Set screen brightness from 0 to 100.", mapOf("level" to "NUMBER")))
        .put(functionDecl("set_volume", "Set media volume from 0 to 100.", mapOf("level" to "NUMBER")))
        .put(functionDecl("get_battery", "Get battery level and charging state.", emptyMap()))
        .put(functionDecl("get_time", "Get current local date and time.", emptyMap()))

    fun setupMessage(setup: Setup): String {
        val generation = JSONObject().put("responseModalities", JSONArray().put("AUDIO"))
        if (!setup.voice.isNullOrBlank()) {
            generation.put(
                "speechConfig",
                JSONObject().put(
                    "voiceConfig",
                    JSONObject().put(
                        "prebuiltVoiceConfig",
                        JSONObject().put("voiceName", setup.voice),
                    ),
                ),
            )
        }

        val inputTranscription = JSONObject()
        if (setup.languages.isNotEmpty()) {
            inputTranscription.put("languageCodes", JSONArray(setup.languages))
        }

        val resumption = JSONObject()
        if (!setup.resumeHandle.isNullOrBlank()) {
            resumption.put("handle", setup.resumeHandle)
        }

        val body = JSONObject()
            .put("tools", JSONArray().put(JSONObject().put("functionDeclarations", toolDeclarations())))
            .put(
                "model",
                if (setup.model.startsWith("models/")) setup.model else "models/${setup.model}",
            )
            .put("generationConfig", generation)
            .put(
                "systemInstruction",
                JSONObject().put(
                    "parts",
                    JSONArray().put(JSONObject().put("text", setup.systemInstruction)),
                ),
            )
            .put("inputAudioTranscription", inputTranscription)
            .put("outputAudioTranscription", JSONObject())
            .put("sessionResumption", resumption)
            .put(
                "contextWindowCompression",
                JSONObject().put("slidingWindow", JSONObject()),
            )
            .put(
                "realtimeInputConfig",
                JSONObject().put(
                    "automaticActivityDetection",
                    JSONObject()
                        .put("startOfSpeechSensitivity", "START_SENSITIVITY_HIGH")
                        .put("prefixPaddingMs", 200)
                        .put("silenceDurationMs", 700),
                ),
            )

        return JSONObject().put("setup", body).toString()
    }

    fun audioMessage(pcm: ByteArray): String {
        val audio = JSONObject()
            .put("data", Base64.getEncoder().encodeToString(pcm))
            .put("mimeType", "audio/pcm;rate=$INPUT_SAMPLE_RATE")
        return JSONObject()
            .put("realtimeInput", JSONObject().put("audio", audio))
            .toString()
    }

    /** One server message can carry several events; preserve their protocol order. */
    fun parse(text: String): List<LiveEvent> {
        val message = runCatching { JSONObject(text) }.getOrNull() ?: return emptyList()
        val events = mutableListOf<LiveEvent>()

        if (message.has("setupComplete")) events += LiveEvent.SetupComplete

        message.optJSONObject("sessionResumptionUpdate")?.let { update ->
            val handle = update.optString("newHandle")
            if (update.optBoolean("resumable", true) && handle.isNotEmpty()) {
                events += LiveEvent.ResumeHandle(handle)
            }
        }

        message.optJSONObject("serverContent")?.let { content ->
            events += parseContent(content)
        }

        message.optJSONObject("toolCall")?.optJSONArray("functionCalls")?.let { calls ->
            val parsed = (0 until calls.length()).mapNotNull { index ->
                val call = calls.optJSONObject(index) ?: return@mapNotNull null
                val name = call.optString("name").takeIf { it.isNotEmpty() }
                    ?: return@mapNotNull null
                FunctionCall(
                    call.optString("id"),
                    name,
                    call.optJSONObject("args") ?: JSONObject(),
                )
            }
            if (parsed.isNotEmpty()) events += LiveEvent.ToolCall(parsed)
        }

        message.optJSONObject("toolCallCancellation")?.optJSONArray("ids")?.let { ids ->
            events += LiveEvent.ToolCancelled(
                (0 until ids.length()).map { ids.optString(it) },
            )
        }

        if (message.has("goAway")) events += LiveEvent.GoAway

        message.optJSONObject("error")?.let { error ->
            events += LiveEvent.ServerError(
                error.optInt("code", -1),
                error.optString("message").ifBlank { "Gemini Live returned an error." },
            )
        }

        return events
    }

    private fun parseContent(content: JSONObject): List<LiveEvent> {
        val events = mutableListOf<LiveEvent>()

        if (content.optBoolean("interrupted")) events += LiveEvent.Interrupted

        content.optJSONObject("inputTranscription")?.optString("text")
            ?.takeIf { it.isNotEmpty() }
            ?.let { events += LiveEvent.UserText(it) }

        val parts = content.optJSONObject("modelTurn")?.optJSONArray("parts")
        for (index in 0 until (parts?.length() ?: 0)) {
            val blob = parts?.optJSONObject(index)?.optJSONObject("inlineData") ?: continue
            val mime = blob.optString("mimeType")
            val data = blob.optString("data")
            if (mime.startsWith("audio/") && data.isNotEmpty()) {
                val decoded = runCatching { Base64.getDecoder().decode(data) }.getOrNull()
                if (decoded != null && decoded.isNotEmpty()) {
                    events += LiveEvent.Audio(decoded, sampleRate(mime))
                }
            }
        }

        content.optJSONObject("outputTranscription")?.optString("text")
            ?.takeIf { it.isNotEmpty() }
            ?.let { events += LiveEvent.AssistantText(it) }

        if (content.optBoolean("turnComplete")) events += LiveEvent.TurnComplete

        return events
    }

    private fun sampleRate(mime: String): Int =
        RATE.find(mime)?.groupValues?.getOrNull(1)?.toIntOrNull() ?: DEFAULT_OUTPUT_RATE

    /** User-facing reason for a closed/failed session. Never includes the API key. */
    fun describeClose(code: Int, reason: String): String {
        val lower = reason.lowercase()
        return when {
            code == 401 || code == 403 ||
                "api key" in lower || "unauth" in lower || "permission" in lower ||
                "forbidden" in lower ->
                "Gemini rejected the API key. Check it in Settings."
            code == 429 || "quota" in lower || "exceeded" in lower || "rate limit" in lower ->
                "Gemini rate limit reached. Try again in a minute."
            code == 404 || "not found" in lower || "model" in lower ->
                "The Gemini Live model is unavailable for this key."
            code == 400 || "invalid" in lower ->
                "Gemini rejected the Live setup request."
            code == 1000 -> "Gemini ended the session."
            else -> "Lost the connection to Gemini."
        }
    }
}

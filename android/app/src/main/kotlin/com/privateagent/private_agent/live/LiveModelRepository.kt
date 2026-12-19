package com.privateagent.private_agent.live

import android.content.Context
import android.util.Log
import okhttp3.OkHttpClient
import okhttp3.Request
import org.json.JSONObject
import java.util.concurrent.TimeUnit

/**
 * Discovers Live-capable Gemini models for the current key and keeps a safe fallback list.
 *
 * The model list endpoint is queried directly (never through a proxy). The API key is placed
 * in the x-goog-api-key header and is never logged or written to SharedPreferences.
 */
class LiveModelRepository(context: Context) {
    private val prefs = context.applicationContext
        .getSharedPreferences("jarvis_live_models", Context.MODE_PRIVATE)

    /** Select the newest known live-capable model, refreshing discovery at most once a day. */
    fun pickModel(http: OkHttpClient, apiKey: String): String {
        val now = System.currentTimeMillis()
        val lastListed = prefs.getLong(KEY_LISTED, 0L)
        val cached = prefs.getString(KEY_RANKED, "")
            ?.split(',')
            ?.map { it.trim() }
            ?.filter { it.isNotEmpty() }
            .orEmpty()

        if (cached.isEmpty() || now - lastListed >= DAY_MS) {
            refresh(http, apiKey)
        }

        val ranked = (readRanked() + FALLBACKS).distinct()
        val current = System.currentTimeMillis()
        return ranked.firstOrNull { prefs.getLong(BAD + it, 0L) <= current }
            ?: FALLBACKS.first()
    }

    /** Remember that setup completed with this model. */
    fun markWorked(model: String) {
        prefs.edit().putBoolean(GOOD + model, true).remove(BAD + model).apply()
    }

    /** A model that failed before it ever worked is skipped for a while. */
    fun markFailed(model: String) {
        if (model == FALLBACKS.last()) return
        if (prefs.getBoolean(GOOD + model, false)) return
        prefs.edit()
            .putLong(BAD + model, System.currentTimeMillis() + SKIP_MS)
            .apply()
    }

    private fun readRanked(): List<String> =
        prefs.getString(KEY_RANKED, "")
            ?.split(',')
            ?.map { it.trim() }
            ?.filter { it.isNotEmpty() }
            .orEmpty()

    private fun refresh(http: OkHttpClient, apiKey: String) {
        try {
            val request = Request.Builder()
                .url(MODELS_URL)
                .header("x-goog-api-key", apiKey)
                .build()
            val call = http.newCall(request)
            call.timeout().timeout(12, TimeUnit.SECONDS)
            call.execute().use { response ->
                if (!response.isSuccessful) {
                    Log.w(TAG, "Live model list failed with HTTP ${response.code}")
                    return
                }
                val ranked = rank(response.body?.string().orEmpty())
                if (ranked.isEmpty()) return
                prefs.edit()
                    .putString(KEY_RANKED, ranked.joinToString(","))
                    .putLong(KEY_LISTED, System.currentTimeMillis())
                    .apply()
                Log.i(TAG, "Discovered ${ranked.size} live-capable models")
            }
        } catch (e: Exception) {
            Log.w(TAG, "Live model discovery skipped: ${e.javaClass.simpleName}")
        }
    }

    /** Pure ranking helper, also testable without a device. */
    fun rank(json: String): List<String> {
        val models = runCatching { JSONObject(json).optJSONArray("models") }
            .getOrNull() ?: return emptyList()
        return (0 until models.length()).mapNotNull { index ->
            val model = models.optJSONObject(index) ?: return@mapNotNull null
            val methods = model.optJSONArray("supportedGenerationMethods")
            val supportsLive = methods != null && (0 until methods.length()).any {
                methods.optString(it) == "bidiGenerateContent"
            }
            val name = model.optString("name").removePrefix("models/")
            val lower = name.lowercase()
            name.takeIf {
                supportsLive &&
                    lower.startsWith("gemini-") &&
                    SKIP.none { word -> word in lower }
            }
        }.distinct().sortedWith(
            compareByDescending<String> { version(it) }
                .thenBy { if ("preview" in it || "exp" in it) 1 else 0 }
                .thenBy { if (DATED.containsMatchIn(it)) 1 else 0 }
                .thenBy { it.length },
        )
    }

    private fun version(name: String): Int {
        val match = VERSION.find(name) ?: return 0
        val major = match.groupValues[1].toIntOrNull() ?: 0
        val minor = match.groupValues[2].toIntOrNull() ?: 0
        return major * 1000 + minor
    }

    companion object {
        const val DEFAULT_MODEL = "gemini-3.1-flash-live-preview"
        private const val MODELS_URL =
            "https://generativelanguage.googleapis.com/v1beta/models?pageSize=1000"
        private const val TAG = "GeminiLiveModels"
        private const val KEY_RANKED = "ranked"
        private const val KEY_LISTED = "listed_at"
        private const val BAD = "bad:"
        private const val GOOD = "good:"
        private const val DAY_MS = 24 * 60 * 60 * 1000L
        private const val SKIP_MS = 3 * DAY_MS

        private val VERSION = Regex("""-(\d+)(?:\.(\d+))?(?=-|$)""")
        private val DATED = Regex("""-\d{2}-\d{4}$|-\d{3,}$""")
        private val SKIP = listOf(
            "transcribe",
            "tts",
            "image",
            "thinking",
            "embedding",
            "robotics",
            "computer-use",
        )

        private val FALLBACKS = listOf(
            DEFAULT_MODEL,
            "gemini-2.5-flash-native-audio-preview-09-2025",
            "gemini-2.5-flash-preview-native-audio-dialog",
            "gemini-2.0-flash-live-001",
        )
    }
}

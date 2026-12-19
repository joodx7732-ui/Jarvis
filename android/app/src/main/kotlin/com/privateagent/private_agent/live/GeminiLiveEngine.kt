package com.privateagent.private_agent.live

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.os.Handler
import android.os.Looper
import android.util.Log
import okhttp3.OkHttpClient
import okhttp3.Request
import org.json.JSONArray
import org.json.JSONObject
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okio.ByteString
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicLong

/**
 * Owns one Gemini Live audio-to-audio session.
 *
 * Lifecycle:
 *  - start(): discover a live-capable model, open one WebSocket, send setup.
 *  - setupComplete: start continuous AudioRecord capture (16 kHz PCM16 mono).
 *  - server audio: stream straight into AudioTrack at the MIME sample rate.
 *  - disconnect/failure: stop mic, retry up to 3 times with resume handle/model fallback.
 *  - stop()/release(): close socket, stop mic, flush/release AudioTrack and cancel callbacks.
 *
 * Callbacks are delivered on the Android main thread so the EventChannel sink is always
 * touched safely. The API key is kept in memory only and is never emitted or logged.
 */
class GeminiLiveEngine(
    private val context: Context,
    private val onEvent: (Map<String, Any?>) -> Unit,
) {
    private val mainHandler = Handler(Looper.getMainLooper())
    private val http: OkHttpClient = OkHttpClient.Builder()
        .connectTimeout(15, TimeUnit.SECONDS)
        .writeTimeout(15, TimeUnit.SECONDS)
        .readTimeout(0, TimeUnit.MILLISECONDS)
        .pingInterval(20, TimeUnit.SECONDS)
        .retryOnConnectionFailure(true)
        .build()

    private val models = LiveModelRepository(context)
    private val connector: ExecutorService =
        Executors.newSingleThreadExecutor { Thread(it, "GeminiLiveConnect") }

    @Volatile
    private var active = false

    @Volatile
    private var generation = 0L

    @Volatile
    private var socket: WebSocket? = null

    /** Invalidates callbacks from a superseded connection attempt. */
    private val socketAttempt = AtomicLong(0L)

    @Volatile
    private var setupComplete = false

    @Volatile
    private var speaking = false

    @Volatile
    private var retries = 0

    @Volatile
    private var currentModel = ""

    @Volatile
    private var apiKey = ""

    @Volatile
    private var voice = "Puck"

    @Volatile
    private var systemInstruction = ""

    @Volatile
    private var languages: List<String> = emptyList()

    @Volatile
    private var resumeHandle: String? = null

    @Volatile
    private var player: LiveAudioPlayer? = null

    @Volatile
    private var mic: LiveMicRecorder? = null

    @Volatile
    private var turnToken = 0L

    private val transcriptLock = Any()
    private val userTranscript = StringBuilder()
    private val assistantTranscript = StringBuilder()

    val isActive: Boolean get() = active

    fun start(
        key: String,
        liveVoice: String?,
        languageCodes: List<String>,
        instruction: String,
    ): Boolean {
        if (active) return false

        val trimmedKey = key.trim()
        if (trimmedKey.isEmpty()) {
            emitError("AUTH", "Add a Gemini API key in Settings.")
            return false
        }
        if (!hasMicrophonePermission()) {
            emitError("PERMISSION", "Microphone permission is required for Live Voice.")
            return false
        }

        val gen = ++generation
        active = true
        setupComplete = false
        speaking = false
        retries = 0
        resumeHandle = null
        currentModel = ""
        apiKey = trimmedKey
        voice = liveVoice?.trim()?.takeIf { it.isNotEmpty() } ?: "Puck"
        languages = languageCodes.map { it.trim() }.filter { it.isNotEmpty() }.ifEmpty {
            listOf("bn-BD", "en-IN")
        }
        systemInstruction = instruction.trim().ifEmpty {
            "You are JARVIS, a helpful voice assistant. Keep spoken replies short and natural."
        }
        clearTranscripts()

        player = LiveAudioPlayer()
        mic = LiveMicRecorder { pcm -> sendMicChunk(gen, pcm) }

        emit("connecting", mapOf("attempt" to 1))
        Log.i(TAG, "Live session requested")

        connector.execute {
            val model = models.pickModel(http, trimmedKey)
            mainHandler.post {
                if (active && generation == gen) connectSocket(gen, model)
            }
        }
        return true
    }

    fun stop(reason: String = "user stopped", emitDisconnected: Boolean = true) {
        stopInternal(reason, emitDisconnected = emitDisconnected, manual = true)
    }

    fun release() {
        stopInternal("engine released", emitDisconnected = true, manual = true)
        connector.shutdownNow()
        runCatching { http.dispatcher.executorService.shutdown() }
        runCatching { http.connectionPool.evictAll() }
    }

    private fun connectSocket(gen: Long, model: String) {
        if (!active || gen != generation) return
        currentModel = model
        setupComplete = false
        speaking = false

        val attempt = socketAttempt.incrementAndGet()
        val old = socket
        socket = null
        old?.close(1000, null)

        val request = try {
            Request.Builder()
                .url(WS_URL)
                .header("x-goog-api-key", apiKey)
                .build()
        } catch (e: IllegalArgumentException) {
            emitError("AUTH", "The Gemini API key contains invalid characters.")
            stopInternal("invalid key", emitDisconnected = false, manual = false)
            return
        }

        emit(
            "connecting",
            mapOf("model" to model, "attempt" to (retries + 1)),
        )

        val listener = object : WebSocketListener() {
            private var peerCloseCode = -1
            private var peerCloseReason = ""

            private fun stale(): Boolean =
                !active || gen != generation || attempt != socketAttempt.get()

            override fun onOpen(webSocket: WebSocket, response: Response) {
                if (stale()) return
                if (socket == null) socket = webSocket
                if (socket !== webSocket) return
                val setup = GeminiLiveProtocol.Setup(
                    model = currentModel,
                    systemInstruction = systemInstruction,
                    voice = voice,
                    languages = languages,
                    resumeHandle = resumeHandle,
                )
                val sent = webSocket.send(GeminiLiveProtocol.setupMessage(setup))
                if (!sent) {
                    Log.w(TAG, "Could not enqueue setup message")
                    webSocket.cancel()
                }
            }

            override fun onMessage(webSocket: WebSocket, text: String) {
                if (stale()) return
                deliver(gen, webSocket, text)
            }

            override fun onMessage(webSocket: WebSocket, bytes: ByteString) {
                if (stale()) return
                deliver(gen, webSocket, bytes.utf8())
            }

            override fun onClosing(webSocket: WebSocket, code: Int, reason: String) {
                peerCloseCode = code
                peerCloseReason = reason
                webSocket.close(1000, null)
            }

            override fun onClosed(webSocket: WebSocket, code: Int, reason: String) {
                if (stale()) return
                if (socket === webSocket) socket = null
                socketAttempt.incrementAndGet()
                val effectiveCode = if (peerCloseCode != -1) peerCloseCode else code
                val effectiveReason = if (peerCloseReason.isNotEmpty()) peerCloseReason else reason
                Log.i(TAG, "Live socket closed (code=$effectiveCode)")
                handleDisconnect(gen, effectiveCode, effectiveReason)
            }

            override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
                if (stale()) return
                if (socket === webSocket || socket == null) socket = null
                socketAttempt.incrementAndGet()
                val httpCode = response?.code ?: -1
                Log.w(
                    TAG,
                    "Live socket failed: ${t.javaClass.simpleName} http=$httpCode",
                )
                if (!setupComplete && httpCode in MODEL_REFUSED) {
                    models.markFailed(currentModel)
                }
                val failureReason = response?.message.orEmpty().ifBlank { t.message.orEmpty() }
                handleDisconnect(gen, httpCode, failureReason)
            }
        }

        val ws = try {
            http.newWebSocket(request, listener)
        } catch (e: Exception) {
            Log.w(TAG, "WebSocket create failed: ${e.javaClass.simpleName}")
            emitError("NETWORK", "Could not open the Gemini Live connection.")
            stopInternal("socket create failed", emitDisconnected = false, manual = false)
            return
        }
        // onOpen/onFailure may already have run on another thread. Only retain this
        // socket if this attempt is still live; otherwise cancel it so it cannot leak.
        if (active && gen == generation && attempt == socketAttempt.get()) {
            if (socket == null) socket = ws
        } else {
            ws.cancel()
        }
    }

    private fun deliver(gen: Long, webSocket: WebSocket, text: String) {
        if (!isCurrent(gen, webSocket)) return
        for (event in GeminiLiveProtocol.parse(text)) {
            if (!isCurrent(gen, webSocket)) return
            handleEvent(gen, event)
        }
    }

    private fun handleEvent(gen: Long, event: LiveEvent) {
        if (!active || gen != generation) return
        when (event) {
            LiveEvent.SetupComplete -> {
                setupComplete = true
                retries = 0
                speaking = false
                models.markWorked(currentModel)

                val currentMic = mic ?: LiveMicRecorder { pcm ->
                    sendMicChunk(gen, pcm)
                }.also { mic = it }
                val started = currentMic.start()
                if (!started) {
                    emitError(
                        "AUDIO",
                        "Microphone unavailable. Another app may be using it.",
                    )
                    stopInternal("microphone unavailable", emitDisconnected = false, manual = false)
                    return
                }

                Log.i(TAG, "Live session ready")
                emit("connected", mapOf("model" to currentModel))
                emit("listening", mapOf("active" to true))
            }

            is LiveEvent.Audio -> {
                if (!speaking) {
                    speaking = true
                    // A new reply invalidates any previous turn's drain callback.
                    turnToken++
                    emit("audioStarted", mapOf("sampleRate" to event.sampleRate))
                }
                player?.play(event.pcm, event.sampleRate)
            }

            is LiveEvent.UserText -> appendTranscript(gen, fromUser = true, piece = event.text)

            is LiveEvent.AssistantText ->
                appendTranscript(gen, fromUser = false, piece = event.text)

            LiveEvent.Interrupted -> {
                turnToken++
                player?.flush()
                speaking = false
                finishInterruptedTurn(gen)
            }

            LiveEvent.TurnComplete -> handleTurnComplete(gen)

            is LiveEvent.ResumeHandle -> {
                resumeHandle = event.handle
            }

            LiveEvent.GoAway -> reconnectAfterGoAway(gen)

            is LiveEvent.ServerError -> {
                if (!setupComplete && event.code in MODEL_REFUSED) {
                    models.markFailed(currentModel)
                }
                // Rate limits and server faults are transient; let the normal
                // reconnect policy try again. Auth/setup faults are terminal.
                if (event.code == 429 || event.code in 500..599) {
                    handleDisconnect(gen, event.code, event.message)
                    return
                }
                val message = if (event.code <= 0 && event.message.isNotBlank()) {
                    event.message
                } else {
                    GeminiLiveProtocol.describeClose(event.code, event.message)
                }
                val errorCode = if (event.code == 401 || event.code == 403) {
                    "AUTH"
                } else {
                    "SERVER"
                }
                emitError(errorCode, message)
                stopInternal("server error", emitDisconnected = false, manual = false)
            }

            is LiveEvent.ToolCall -> {
                val calls = event.calls.map { call ->
                    val args = HashMap<String, Any?>()
                    val keys = call.args.keys()
                    while (keys.hasNext()) {
                        val key = keys.next()
                        args[key] = call.args.opt(key)
                    }
                    mapOf("id" to call.id, "name" to call.name, "args" to args)
                }
                emit("toolCall", mapOf("calls" to calls))
            }

            is LiveEvent.ToolCancelled -> {
                emit("toolCancellation", mapOf("ids" to event.ids))
            }
        }
    }

    private fun appendTranscript(gen: Long, fromUser: Boolean, piece: String) {
        if (piece.isEmpty() || !active || gen != generation) return
        val full = synchronized(transcriptLock) {
            val buffer = if (fromUser) userTranscript else assistantTranscript
            buffer.append(piece)
            normalizeSpaces(buffer.toString())
        }
        emit(
            if (fromUser) "userTranscript" else "assistantTranscript",
            mapOf(
                "text" to full,
                "delta" to piece,
                "final" to false,
            ),
        )
    }

    private fun handleTurnComplete(gen: Long) {
        if (!active || gen != generation) return

        // The server is done generating this reply; audio may still be draining.
        speaking = false
        val token = ++turnToken
        val (userFinal, assistantFinal) = transcriptSnapshot()
        clearTranscripts()
        emitFinalTranscriptsIfPresent(userFinal, assistantFinal)

        val currentPlayer = player
        if (currentPlayer == null) {
            completeTurn(gen, token, userFinal, assistantFinal)
            return
        }
        currentPlayer.afterDrained {
            completeTurn(gen, token, userFinal, assistantFinal)
        }
    }

    private fun completeTurn(
        gen: Long,
        token: Long,
        userFinal: String,
        assistantFinal: String,
    ) {
        mainHandler.post {
            if (!active || gen != generation || token != turnToken) return@post
            speaking = false
            emit(
                "turnComplete",
                mapOf(
                    "userText" to userFinal,
                    "assistantText" to assistantFinal,
                ),
            )
            if (active) emit("listening", mapOf("active" to true))
        }
    }

    private fun finishInterruptedTurn(gen: Long) {
        if (!active || gen != generation) return
        val (userFinal, assistantFinal) = transcriptSnapshot()
        clearTranscripts()
        emitFinalTranscriptsIfPresent(userFinal, assistantFinal)
        // The server normally follows with turnComplete; do not emit a duplicate
        // here. Status returns to listening immediately for the barge-in.
        emit("listening", mapOf("active" to true))
    }

    private fun emitFinalTranscriptsIfPresent(userFinal: String, assistantFinal: String) {
        if (userFinal.isNotEmpty()) {
            emit(
                "userTranscript",
                mapOf("text" to userFinal, "delta" to "", "final" to true),
            )
        }
        if (assistantFinal.isNotEmpty()) {
            emit(
                "assistantTranscript",
                mapOf("text" to assistantFinal, "delta" to "", "final" to true),
            )
        }
    }

    private fun reconnectAfterGoAway(gen: Long) {
        if (!active || gen != generation) return
        Log.i(TAG, "Server requested GoAway reconnect")
        socketAttempt.incrementAndGet()
        val old = socket
        socket = null
        old?.close(1000, null)
        setupComplete = false
        speaking = false
        turnToken++
        retries = 0
        mic?.stop()
        mic = null
        player?.flush()
        emit(
            "disconnected",
            mapOf(
                "reason" to "Gemini asked to reconnect.",
                "willReconnect" to true,
                "serverRequested" to true,
            ),
        )
        mainHandler.postDelayed({
            if (!active || gen != generation) return@postDelayed
            connectSocket(gen, currentModel)
        }, 250L)
    }

    private fun handleDisconnect(gen: Long, code: Int, rawReason: String) {
        if (!active || gen != generation) return

        val wasSetupComplete = setupComplete
        setupComplete = false
        speaking = false
        turnToken++
        socketAttempt.incrementAndGet()
        val oldSocket = socket
        socket = null
        oldSocket?.close(1000, null)
        mic?.stop()
        mic = null
        player?.flush()
        clearTranscripts()

        if (!wasSetupComplete && code in MODEL_REFUSED) {
            models.markFailed(currentModel)
        }

        val message = GeminiLiveProtocol.describeClose(code, rawReason)
        if (code in FATAL_CODES) {
            emitError(if (code == 401 || code == 403) "AUTH" else "SERVER", message)
            stopInternal("fatal close ($code)", emitDisconnected = false, manual = false)
            return
        }
        if (retries < MAX_RETRIES) {
            retries++
            Log.i(TAG, "Live reconnect scheduled (retry=$retries, code=$code)")
            emit(
                "disconnected",
                mapOf(
                    "reason" to message,
                    "code" to code,
                    "willReconnect" to true,
                    "retry" to retries,
                ),
            )
            mainHandler.postDelayed({
                if (!active || gen != generation) return@postDelayed
                connector.execute {
                    val model = models.pickModel(http, apiKey)
                    mainHandler.post {
                        if (active && gen == generation) connectSocket(gen, model)
                    }
                }
            }, 700L * retries)
        } else {
            Log.w(TAG, "Live retries exhausted (code=$code)")
            emitError(
                "CONNECTION",
                message,
                extra = mapOf("code" to code, "retryable" to false),
            )
            stopInternal("connection lost", emitDisconnected = false, manual = false)
        }
    }

    fun sendToolResponses(responses: List<Map<String, Any?>>) {
        val socket = socket ?: return
        if (!active) return
        val array = JSONArray()
        for (response in responses) {
            array.put(JSONObject(response))
        }
        val message = JSONObject()
            .put("toolResponse", JSONObject().put("functionResponses", array))
        socket.send(message.toString())
    }

    private fun sendMicChunk(gen: Long, pcm: ByteArray) {
        if (!active || gen != generation || !setupComplete) return
        val ws = socket ?: return
        // If OkHttp's send queue is full this returns false; dropping that chunk is
        // safer than growing memory, and the next chunks keep the stream alive.
        ws.send(GeminiLiveProtocol.audioMessage(pcm))
    }

    private fun stopInternal(
        reason: String,
        emitDisconnected: Boolean,
        manual: Boolean,
    ) {
        val wasActive = active
        active = false
        generation++
        setupComplete = false
        speaking = false
        turnToken++

        socketAttempt.incrementAndGet()
        val old = socket
        socket = null
        old?.close(1000, null)

        val currentMic = mic
        mic = null
        currentMic?.stop()

        val currentPlayer = player
        player = null
        currentPlayer?.flush()
        currentPlayer?.release()

        apiKey = ""
        resumeHandle = null
        retries = 0
        clearTranscripts()

        if (emitDisconnected && wasActive) {
            emit(
                "disconnected",
                mapOf(
                    "reason" to reason,
                    "willReconnect" to false,
                    "manual" to manual,
                ),
            )
        }
    }

    private fun isCurrent(gen: Long, webSocket: WebSocket): Boolean =
        active && gen == generation && socket === webSocket

    private fun hasMicrophonePermission(): Boolean =
        context.checkSelfPermission(Manifest.permission.RECORD_AUDIO) ==
            PackageManager.PERMISSION_GRANTED

    private fun transcriptSnapshot(): Pair<String, String> = synchronized(transcriptLock) {
        normalizeSpaces(userTranscript.toString()) to
            normalizeSpaces(assistantTranscript.toString())
    }

    private fun clearTranscripts() {
        synchronized(transcriptLock) {
            userTranscript.setLength(0)
            assistantTranscript.setLength(0)
        }
    }

    private fun normalizeSpaces(value: String): String =
        value.replace(SPACES, " ").trim()

    private fun emitError(
        code: String,
        message: String,
        extra: Map<String, Any?> = emptyMap(),
    ) {
        emit(
            "error",
            mapOf(
                "code" to code,
                "message" to message,
            ) + extra,
        )
    }

    /** Always delivers events on the main thread for EventChannel safety. */
    private fun emit(type: String, payload: Map<String, Any?> = emptyMap()) {
        val event = HashMap<String, Any?>()
        event["type"] = type
        event.putAll(payload)
        mainHandler.post {
            runCatching { onEvent(event) }
        }
    }

    private companion object {
        const val TAG = "GeminiLiveEngine"
        const val WS_URL =
            "wss://generativelanguage.googleapis.com/ws/" +
                "google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent"
        const val MAX_RETRIES = 3
        val MODEL_REFUSED = setOf(400, 404)
        val FATAL_CODES = setOf(401, 403, 1007, 1008)
        val SPACES = Regex("""\s+""")
    }
}

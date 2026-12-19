package com.privateagent.private_agent.live

import android.annotation.SuppressLint
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import android.media.audiofx.AcousticEchoCanceler
import android.media.audiofx.AudioEffect
import android.media.audiofx.NoiseSuppressor
import android.util.Log

/**
 * Continuous 16 kHz mono PCM16 microphone capture in ~100 ms chunks.
 * AudioRecord.read runs on its own thread; callers must hold RECORD_AUDIO.
 */
class LiveMicRecorder(private val onChunk: (ByteArray) -> Unit) {
    @Volatile
    private var running = false

    private var record: AudioRecord? = null
    private var effects: List<AudioEffect> = emptyList()
    private var worker: Thread? = null

    @SuppressLint("MissingPermission")
    fun start(): Boolean {
        val oldWorker = synchronized(this) {
            if (running) return true
            worker
        }
        oldWorker?.let { old ->
            if (old.isAlive) {
                try {
                    old.join(220)
                } catch (_: InterruptedException) {
                    Thread.currentThread().interrupt()
                }
            }
        }

        synchronized(this) {
            if (running) return true
            if (worker?.isAlive == true) return false

            val sampleRate = GeminiLiveProtocol.INPUT_SAMPLE_RATE
            val chunkBytes = sampleRate / 10 * 2
            val minBuffer = AudioRecord.getMinBufferSize(
                sampleRate,
                AudioFormat.CHANNEL_IN_MONO,
                AudioFormat.ENCODING_PCM_16BIT,
            )
            if (minBuffer <= 0) {
                Log.w(TAG, "AudioRecord min buffer unavailable")
                return false
            }

            val rec = try {
                AudioRecord(
                    MediaRecorder.AudioSource.VOICE_COMMUNICATION,
                    sampleRate,
                    AudioFormat.CHANNEL_IN_MONO,
                    AudioFormat.ENCODING_PCM_16BIT,
                    maxOf(minBuffer, chunkBytes * 4),
                )
            } catch (e: Exception) {
                Log.w(TAG, "AudioRecord open failed: ${e.javaClass.simpleName}")
                return false
            }

            if (rec.state != AudioRecord.STATE_INITIALIZED) {
                Log.w(TAG, "AudioRecord not initialized")
                runCatching { rec.release() }
                return false
            }

            val echo = if (AcousticEchoCanceler.isAvailable()) {
                runCatching { AcousticEchoCanceler.create(rec.audioSessionId) }.getOrNull()
            } else {
                null
            }
            val noise = if (NoiseSuppressor.isAvailable()) {
                runCatching { NoiseSuppressor.create(rec.audioSessionId) }.getOrNull()
            } else {
                null
            }
            val activeEffects = listOfNotNull(echo, noise)
            activeEffects.forEach { effect ->
                runCatching { effect.enabled = true }
            }

            try {
                rec.startRecording()
            } catch (e: Exception) {
                Log.w(TAG, "AudioRecord start failed: ${e.javaClass.simpleName}")
                activeEffects.forEach { runCatching { it.release() } }
                runCatching { rec.release() }
                return false
            }
            if (rec.recordingState != AudioRecord.RECORDSTATE_RECORDING) {
                activeEffects.forEach { runCatching { it.release() } }
                runCatching { rec.release() }
                return false
            }

            running = true
            record = rec
            effects = activeEffects

            val thread = Thread({
                val buffer = ByteArray(chunkBytes)
                try {
                    while (running) {
                        val read = try {
                            rec.read(buffer, 0, buffer.size)
                        } catch (e: Exception) {
                            Log.w(TAG, "AudioRecord read failed: ${e.javaClass.simpleName}")
                            -1
                        }
                        if (read > 0) {
                            if (running) onChunk(buffer.copyOf(read))
                        } else if (read < 0) {
                            break
                        }
                    }
                } finally {
                    runCatching { rec.stop() }
                    activeEffects.forEach { runCatching { it.release() } }
                    runCatching { rec.release() }
                    synchronized(this@LiveMicRecorder) {
                        if (record === rec) {
                            record = null
                            effects = emptyList()
                        }
                    }
                }
            }, "GeminiLiveMic")
            worker = thread
            thread.start()
            return true
        }
    }

    fun stop() {
        var rec: AudioRecord? = null
        var thread: Thread? = null
        synchronized(this) {
            running = false
            rec = record
            record = null
            effects = emptyList()
            thread = worker
            worker = null
        }
        if (rec != null) {
            runCatching { rec.stop() }
        }
        // Unblocking AudioRecord.read normally exits the worker immediately. Give it
        // a brief chance to finish releasing the AudioRecord before a reconnect opens
        // a new one, without blocking the caller indefinitely if a vendor HAL is slow.
        if (thread != null && thread !== Thread.currentThread()) {
            runCatching { thread.join(300) }
        }
    }

    private companion object {
        const val TAG = "GeminiLiveMic"
    }
}

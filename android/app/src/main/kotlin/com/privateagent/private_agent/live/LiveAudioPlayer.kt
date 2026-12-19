package com.privateagent.private_agent.live

import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException

/** Streams Gemini Live PCM16 mono audio chunks through Android AudioTrack. */
class LiveAudioPlayer {
    private val mainHandler = Handler(Looper.getMainLooper())
    private val writer: ExecutorService =
        Executors.newSingleThreadExecutor { Thread(it, "GeminiLivePlayer") }

    @Volatile
    private var track: AudioTrack? = null

    @Volatile
    private var trackRate: Int = 0

    @Volatile
    private var released: Boolean = false

    /** Bumped by flush/release so queued writes/callbacks from an old reply are dropped. */
    @Volatile
    private var generation: Long = 0L

    /** Estimated wall-clock time when already-queued PCM audio will finish playing. */
    @Volatile
    private var audibleUntilMs: Long = 0L

    private val timingLock = Any()

    fun play(pcm: ByteArray, sampleRate: Int) {
        if (released || pcm.isEmpty() || sampleRate <= 0) return
        val gen = generation
        val durationMs = pcm.size.toLong() * 1000L / (sampleRate.toLong() * 2L)
        val now = SystemClock.elapsedRealtime()
        synchronized(timingLock) {
            audibleUntilMs = maxOf(audibleUntilMs, now) + durationMs
        }
        try {
            writer.execute {
                if (released || gen != generation) return@execute
                val out = ensureTrack(sampleRate)
                if (out == null) return@execute
                try {
                    var offset = 0
                    while (offset < pcm.size && !released && gen == generation) {
                        val written = out.write(
                            pcm,
                            offset,
                            pcm.size - offset,
                            AudioTrack.WRITE_BLOCKING,
                        )
                        if (written < 0) {
                            Log.w(TAG, "AudioTrack write failed: $written")
                            break
                        }
                        if (written == 0) break
                        offset += written
                    }
                } catch (e: Exception) {
                    Log.w(TAG, "AudioTrack playback failed: ${e.javaClass.simpleName}")
                }
            }
        } catch (_: RejectedExecutionException) {
            // Player was released while an old audio callback was in flight.
        }
    }

    /**
     * Invokes [callback] on the main thread after already-queued audio has had time to
     * finish playing. Invalidated by [flush] (barge-in/interrupt) and [release].
     */
    fun afterDrained(callback: () -> Unit) {
        if (released) return
        val gen = generation
        val remaining = synchronized(timingLock) {
            (audibleUntilMs - SystemClock.elapsedRealtime()).coerceAtLeast(0L)
        }
        mainHandler.postDelayed({
            if (!released && gen == generation) callback()
        }, remaining + DRAIN_MARGIN_MS)
    }

    fun flush() {
        if (released) return
        generation++
        synchronized(timingLock) { audibleUntilMs = 0L }
        try {
            writer.execute {
                if (released) return@execute
                val current = track ?: return@execute
                try {
                    current.pause()
                    current.flush()
                    current.play()
                } catch (e: Exception) {
                    Log.w(TAG, "AudioTrack flush failed: ${e.javaClass.simpleName}")
                }
            }
        } catch (_: RejectedExecutionException) {
        }
    }

    fun release() {
        if (released) return
        released = true
        generation++
        synchronized(timingLock) { audibleUntilMs = 0L }
        mainHandler.removeCallbacksAndMessages(null)
        try {
            writer.execute {
                val current = track
                track = null
                trackRate = 0
                if (current != null) {
                    try {
                        current.pause()
                        current.flush()
                    } catch (_: Exception) {
                    }
                    try {
                        current.stop()
                    } catch (_: Exception) {
                    }
                    try {
                        current.release()
                    } catch (_: Exception) {
                    }
                }
            }
        } catch (_: RejectedExecutionException) {
        }
        writer.shutdown()
    }

    private fun ensureTrack(sampleRate: Int): AudioTrack? {
        val existing = track
        if (existing != null && trackRate == sampleRate) return existing
        if (existing != null) {
            try {
                existing.pause()
                existing.flush()
                existing.stop()
                existing.release()
            } catch (_: Exception) {
            }
            track = null
            trackRate = 0
        }

        val minBuffer = AudioTrack.getMinBufferSize(
            sampleRate,
            AudioFormat.CHANNEL_OUT_MONO,
            AudioFormat.ENCODING_PCM_16BIT,
        )
        if (minBuffer <= 0) {
            Log.w(TAG, "AudioTrack min buffer unavailable for rate $sampleRate")
            return null
        }

        val created = try {
            AudioTrack.Builder()
                .setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_ASSISTANT)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                        .build(),
                )
                .setAudioFormat(
                    AudioFormat.Builder()
                        .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                        .setSampleRate(sampleRate)
                        .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                        .build(),
                )
                .setBufferSizeInBytes(maxOf(minBuffer * 4, 8192))
                .setTransferMode(AudioTrack.MODE_STREAM)
                .build()
        } catch (e: Exception) {
            Log.w(TAG, "AudioTrack build failed: ${e.javaClass.simpleName}")
            return null
        }

        if (created.state != AudioTrack.STATE_INITIALIZED) {
            Log.w(TAG, "AudioTrack not initialized")
            runCatching { created.release() }
            return null
        }
        try {
            created.play()
        } catch (e: Exception) {
            Log.w(TAG, "AudioTrack play failed: ${e.javaClass.simpleName}")
            runCatching { created.release() }
            return null
        }
        track = created
        trackRate = sampleRate
        return created
    }

    private companion object {
        const val TAG = "GeminiLivePlayer"
        const val DRAIN_MARGIN_MS = 90L
    }
}

package com.privateagent.private_agent

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import io.flutter.plugin.common.MethodChannel
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * SecureStore — Android Keystore-backed credential storage.
 *
 * Sensitive values (the user's Gemini API key) are encrypted with an
 * AES-256-GCM key that lives in the Android Keystore and never leaves it.
 * Only the ciphertext (IV + tag + bytes) is written to private
 * SharedPreferences. Nothing is logged.
 */
object SecureStore {
    private const val KEY_ALIAS = "jarvis_secure_store_key_v1"
    private const val PREFS_NAME = "jarvis_secure_store"
    private const val GCM_TAG_BITS = 128

    private fun prefs(context: Context) =
        context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

    private fun getOrCreateKey(): SecretKey {
        val keyStore = KeyStore.getInstance("AndroidKeyStore")
        keyStore.load(null)

        val existing = keyStore.getKey(KEY_ALIAS, null)
        if (existing is SecretKey) return existing

        val generator = KeyGenerator.getInstance(
            KeyProperties.KEY_ALGORITHM_AES,
            "AndroidKeyStore"
        )
        val spec = KeyGenParameterSpec.Builder(
            KEY_ALIAS,
            KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT
        )
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
            .build()
        generator.init(spec)
        return generator.generateKey()
    }

    fun save(context: Context, name: String, value: String): Boolean {
        return try {
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.ENCRYPT_MODE, getOrCreateKey())
            val iv = cipher.iv
            val ciphertext = cipher.doFinal(value.toByteArray(Charsets.UTF_8))
            val blob = ByteArray(1 + iv.size + ciphertext.size)
            blob[0] = iv.size.toByte()
            System.arraycopy(iv, 0, blob, 1, iv.size)
            System.arraycopy(ciphertext, 0, blob, 1 + iv.size, ciphertext.size)
            val encoded = Base64.encodeToString(blob, Base64.NO_WRAP)
            prefs(context).edit().putString(name, encoded).commit()
        } catch (_: Exception) {
            false
        }
    }

    fun load(context: Context, name: String): String? {
        return try {
            val encoded = prefs(context).getString(name, null) ?: return null
            val blob = Base64.decode(encoded, Base64.NO_WRAP)
            if (blob.isEmpty()) return null
            val ivSize = blob[0].toInt() and 0xFF
            if (ivSize <= 0 || 1 + ivSize > blob.size) return null
            val iv = ByteArray(ivSize)
            System.arraycopy(blob, 1, iv, 0, ivSize)
            val ciphertext = ByteArray(blob.size - 1 - ivSize)
            System.arraycopy(blob, 1 + ivSize, ciphertext, 0, ciphertext.size)

            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.DECRYPT_MODE, getOrCreateKey(), GCMParameterSpec(GCM_TAG_BITS, iv))
            val plain = cipher.doFinal(ciphertext)
            String(plain, Charsets.UTF_8)
        } catch (_: Exception) {
            null
        }
    }

    fun delete(context: Context, name: String): Boolean {
        return try {
            prefs(context).edit().remove(name).commit()
        } catch (_: Exception) {
            false
        }
    }

    fun handle(context: Context, call: io.flutter.plugin.common.MethodCall, result: MethodChannel.Result) {
        val name = call.argument<String>("name") ?: "gemini_api_key"
        when (call.method) {
            "save" -> {
                val value = call.argument<String>("value")
                if (value == null) {
                    result.error("BAD_ARGS", "মান প্রয়োজন", null)
                    return
                }
                result.success(save(context, name, value))
            }
            "load" -> result.success(load(context, name))
            "delete" -> result.success(delete(context, name))
            else -> result.notImplemented()
        }
    }
}

/**
 * Flutter MethodChannel `com.privateagent/secure`.
 */
object SecureChannel {
    const val CHANNEL = "com.privateagent/secure"
}

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Secure, encrypted storage for sensitive credentials (e.g. Gemini API keys).
///
/// Backed by Android Keystore (AES-256-GCM) via the native
/// `com.privateagent/secure` MethodChannel. Plaintext SharedPreferences
/// fallback is intentionally not used. Legacy plaintext fallback keys are
/// migrated to native storage when possible and removed only after a
/// successful migration.
class SecureStorageService {
  SecureStorageService._();
  static final SecureStorageService instance = SecureStorageService._();

  static const MethodChannel _channel =
      MethodChannel('com.privateagent/secure');
  static const String _fallbackPrefix = 'fallback_secure_';

  /// Last native secure-storage error, for UI reporting. Never contains a key.
  String? lastError;

  Future<bool> save(String key, String value) async {
    lastError = null;
    try {
      final ok = await _channel.invokeMethod<bool>('save', {
        'name': key,
        'value': value,
      });
      if (ok == true) {
        await _removeLegacyFallback(key);
        return true;
      }
      lastError = 'secure_store_save_failed';
    } catch (e) {
      debugPrint('[SecureStorage] native save failed: $e');
      lastError = 'secure_store_unavailable';
    }
    return false;
  }

  Future<String?> load(String key) async {
    lastError = null;
    try {
      final value = await _channel.invokeMethod<String>('load', {'name': key});
      if (value != null && value.isNotEmpty) {
        await _removeLegacyFallback(key);
        return value;
      }
    } catch (e) {
      debugPrint('[SecureStorage] native load failed: $e');
      lastError = 'secure_store_unavailable';
    }

    // Migrate a legacy plaintext fallback only if native storage accepts it.
    final legacy = await _readLegacyFallback(key);
    if (legacy == null || legacy.isEmpty) return null;
    try {
      final ok = await _channel.invokeMethod<bool>('save', {
        'name': key,
        'value': legacy,
      });
      if (ok == true) {
        await _removeLegacyFallback(key);
        lastError = null;
        return legacy;
      }
      lastError = 'secure_store_migration_failed';
    } catch (e) {
      debugPrint('[SecureStorage] native migration failed: $e');
      lastError = 'secure_store_unavailable';
    }
    return null;
  }

  Future<bool> remove(String key) async {
    lastError = null;
    var nativeOk = false;
    try {
      final ok =
          await _channel.invokeMethod<bool>('delete', {'name': key});
      nativeOk = ok == true;
      if (!nativeOk) lastError = 'secure_store_delete_failed';
    } catch (e) {
      debugPrint('[SecureStorage] native delete failed: $e');
      lastError = 'secure_store_unavailable';
    }
    await _removeLegacyFallback(key);
    return nativeOk;
  }

  /// Backward-compatible alias for [remove].
  Future<bool> delete(String key) => remove(key);

  Future<bool> hasKey(String key) async {
    final value = await load(key);
    return value != null && value.isNotEmpty;
  }

  Future<String?> _readLegacyFallback(String key) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final value = prefs.getString('$_fallbackPrefix$key');
      if (value != null && value.isNotEmpty) return value;
    } catch (e) {
      debugPrint('[SecureStorage] legacy fallback read failed: $e');
    }
    return null;
  }

  Future<void> _removeLegacyFallback(String key) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final legacyKey = '$_fallbackPrefix$key';
      if (prefs.containsKey(legacyKey)) {
        await prefs.remove(legacyKey);
      }
    } catch (e) {
      debugPrint('[SecureStorage] legacy fallback cleanup failed: $e');
    }
  }
}

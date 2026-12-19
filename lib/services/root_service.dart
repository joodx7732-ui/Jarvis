import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'app_localization.dart';
import 'jarvis_debug_log_service.dart';

/// Result of one allowlisted root action.
class RootResult {
  final bool success;
  final int exitCode;
  final String stdout;
  final String stderr;
  final String? error;
  final dynamic data;

  const RootResult({
    required this.success,
    required this.exitCode,
    required this.stdout,
    required this.stderr,
    this.error,
    this.data,
  });

  /// Localized message for UI and for the AI tool router.
  String get message {
    if (success) return AppText.t('সফল হয়েছে।', 'Succeeded.');
    if (error == 'root_unavailable') {
      return AppText.t(
        'রুট (su) অ্যাক্সেস পাওয়া যায়নি। ডিভাইসে রুট চালু আছে কিনা যাচাই করুন।',
        'Root (su) access is unavailable. Check that the device is rooted.',
      );
    }
    if (error == 'unsupported_text') {
      return AppText.t('টেক্সট ইনপুট সমর্থিত নয়।', 'Text input is not supported.');
    }
    if (error == 'paste_failed') {
      return AppText.t(
        'ক্লিপবোর্ড পেস্টের মাধ্যমে টেক্সট ইনপুট ব্যর্থ হয়েছে। ফিল্ডে ফোকাস আছে কিনা যাচাই করুন।',
        'Text input via clipboard paste failed. Check that the field is focused.',
      );
    }
    if (error == 'timeout') {
      return AppText.t('রুট কমান্ডের সময়সীমা অতিক্রম করেছে।', 'The root command timed out.');
    }
    if (error == 'unknown_action') {
      return AppText.t('এই অ্যাকশন অনুমোদিত নয়।', 'This action is not allowed.');
    }
    if (error == 'not_found') {
      return AppText.t('ফাইল বা পাথ পাওয়া যায়নি।', 'File or path not found.');
    }
    if (error == 'file_too_large') {
      return AppText.t('ফাইলটি খুব বড়।', 'The file is too large.');
    }
    if (error == 'protected_path') {
      return AppText.t('এই সিস্টেম পাথ পরিবর্তন করা যাবে না।',
          'This system path cannot be changed.');
    }
    if (error == 'install_failed' || error == 'uninstall_failed') {
      return AppText.t('APK/অ্যাপ অপারেশন ব্যর্থ হয়েছে: $stderr',
          'APK/app operation failed: $stderr');
    }
    if (error == 'bad_args') {
      return AppText.t('অ্যাকশনের Arguments সঠিক নয়: $stderr',
          'Invalid action arguments: $stderr');
    }
    if (stderr.isNotEmpty) return stderr;
    return AppText.t('রুট অ্যাকশন ব্যর্থ হয়েছে (exit $exitCode)।',
        'Root action failed (exit $exitCode).');
  }

  factory RootResult.fromMap(Map<dynamic, dynamic>? map) {
    if (map == null) {
      return const RootResult(
        success: false,
        exitCode: -1,
        stdout: '',
        stderr: '',
        error: 'empty_response',
      );
    }
    return RootResult(
      success: map['success'] == true,
      exitCode: (map['exitCode'] as num?)?.toInt() ?? -1,
      stdout: (map['stdout'] ?? '').toString(),
      stderr: (map['stderr'] ?? '').toString(),
      error: map['error']?.toString(),
      data: map['data'],
    );
  }
}

/// Flutter bridge to the native RootBridge (`com.privateagent/root`).
///
/// All privileged device control goes through this service. Actions are
/// allowlisted on the native side (see RootActions.kt); arbitrary shell
/// commands cannot be sent from Dart, the AI, or user prompts.
class RootService extends ChangeNotifier {
  RootService._();
  static final RootService instance = RootService._();

  static const MethodChannel _channel = MethodChannel('com.privateagent/root');

  bool _available = false;
  bool _checked = false;
  Future<bool>? _requestFuture;

  bool get isAvailable => _available;
  bool get hasChecked => _checked;
  bool get isRequesting => _requestFuture != null;

  /// Localized root status line used in settings/home.
  String get statusBangla {
    if (!_checked) {
      return AppText.t('রুট স্ট্যাটাস যাচাই হচ্ছে…', 'Checking root status…');
    }
    if (_available) {
      return AppText.t('রুট সংযোগ সক্রিয়', 'Root connection active');
    }
    return AppText.t('রুট সংযোগ নেই', 'No root connection');
  }

  /// Always asks the native side for a fresh probe. Root access can be revoked
  /// at any time, so a previously successful result must not be cached.
  Future<bool> isRootAvailable({bool force = false}) async {
    try {
      final res = await _channel
          .invokeMethod<bool>('isRootAvailable')
          .timeout(const Duration(seconds: 10));
      _available = res ?? false;
    } catch (e) {
      debugPrint('[RootService] isRootAvailable error: $e');
      _available = false;
    }
    _checked = true;
    notifyListeners();
    return _available;
  }

  /// Triggers the device root manager's authorization prompt and re-checks.
  Future<bool> requestRoot() {
    final pending = _requestFuture;
    if (pending != null) return pending;

    final completer = Completer<bool>();
    final future = completer.future;
    _requestFuture = future;
    unawaited(
      _requestRootInternal().then((result) {
        if (identical(_requestFuture, future)) {
          _requestFuture = null;
          notifyListeners();
        }
        if (!completer.isCompleted) completer.complete(result);
      }).catchError((Object e, StackTrace st) {
        if (identical(_requestFuture, future)) {
          _requestFuture = null;
          notifyListeners();
        }
        if (!completer.isCompleted) completer.complete(false);
      }),
    );
    return future;
  }

  Future<bool> _requestRootInternal() async {
    notifyListeners();
    try {
      final res = await _channel
          .invokeMethod<bool>('requestRoot')
          .timeout(const Duration(seconds: 20));
      _available = res ?? false;
    } catch (e) {
      debugPrint('[RootService] requestRoot error: $e');
      _available = false;
    }
    _checked = true;
    notifyListeners();
    return _available;
  }

  Future<Map<String, dynamic>> getStatus() async {
    try {
      final res = await _channel
          .invokeMapMethod<String, dynamic>('getStatus')
          .timeout(const Duration(seconds: 10));
      if (res != null) {
        _available = res['available'] == true;
        _checked = true;
        notifyListeners();
        return res;
      }
    } catch (e) {
      debugPrint('[RootService] getStatus error: $e');
    }
    return {'available': false, 'mode': 'none'};
  }

  /// Runs one allowlisted native action. See RootActions.kt for the list.
  Future<RootResult> runAction(
    String action, {
    Map<String, dynamic> params = const {},
  }) async {
    final started = DateTime.now();
    final result = await _runActionImpl(action, params: params);
    JarvisDebugLogService.instance.logRoot(
      action: action,
      exitCode: result.exitCode,
      stdout: result.stdout,
      stderr: result.stderr,
      elapsedMs: DateTime.now().difference(started).inMilliseconds,
    );
    return result;
  }

  Future<RootResult> _runActionImpl(
    String action, {
    Map<String, dynamic> params = const {},
  }) async {
    try {
      final res = await _channel.invokeMapMethod<dynamic, dynamic>('runAction', {
        'action': action,
        'params': params,
      });
      if (res != null) {
        final result = RootResult.fromMap(res);
        if (action == 'device_info') {
          // nothing extra
        }
        return result;
      }
    } on PlatformException catch (e) {
      return RootResult(
        success: false,
        exitCode: -1,
        stdout: '',
        stderr: e.message ?? e.code,
        error: e.code,
      );
    } catch (e) {
      return RootResult(
        success: false,
        exitCode: -1,
        stdout: '',
        stderr: '$e',
        error: 'channel_error',
      );
    }
    return RootResult(
      success: false,
      exitCode: -1,
      stdout: '',
      stderr: AppText.t(
        'রুট চ্যানেল থেকে কোনো উত্তর আসেনি।',
        'No response from the root channel.',
      ),
      error: 'no_response',
    );
  }

  Future<List<String>> getAllowedActions() async {
    try {
      final list = await _channel.invokeListMethod<dynamic>('getAllowedActions');
      return (list ?? const []).map((e) => e.toString()).toList();
    } catch (_) {
      return const [];
    }
  }
}

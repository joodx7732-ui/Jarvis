import 'package:flutter/services.dart';

import '../models/screen_node.dart';
import 'app_localization.dart';
import 'root_service.dart';

/// Hybrid screen control backed by the Android Accessibility Service with a
/// root (`su`) fallback.
///
/// MainActivity prefers `AgentAccessibilityService` for UI dumps, gestures,
/// typing, screenshots and macro recording. When accessibility is unavailable
/// it falls back to the native [RootBridge] allowlist (`input`, `uiautomator`,
/// `screencap`). Automation is considered ready when either backend is active.
class ScreenAutomationService {
  ScreenAutomationService._();
  static final ScreenAutomationService instance = ScreenAutomationService._();

  static const MethodChannel _channel =
      MethodChannel('com.privateagent/accessibility');

  List<ScreenNode> _lastNodes = const [];
  String? _lastError;

  /// Nodes from the most recent [dumpScreen] call (used to resolve
  /// `click_text` actions without re-dumping).
  List<ScreenNode> get lastNodes => _lastNodes;

  /// Bangla description of the last limitation/error, when available.
  String? get lastError => _lastError;

  // ------------------------------------------------------------------
  // Root status / settings shortcuts
  // ------------------------------------------------------------------

  /// True when root (su) is available.
  Future<bool> isRootReady() => RootService.instance.isRootAvailable();

  /// Original-repo compatibility: true while AgentAccessibilityService is
  /// bound. This is the strongest signal that screen control is live.
  Future<bool> isServiceEnabled() async {
    try {
      return await _channel.invokeMethod<bool>('isServiceEnabled') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// True when the user has enabled JARVIS in Android accessibility settings.
  Future<bool> isAccessibilityEnabled() async {
    try {
      return await _channel.invokeMethod<bool>('isAccessibilityServiceEnabled') ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// True while AgentAccessibilityService is bound and connected.
  Future<bool> isAccessibilityConnected() async {
    try {
      return await _channel
              .invokeMethod<bool>('isAccessibilityServiceConnected') ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// Opens Android's accessibility settings so the user can enable JARVIS.
  Future<bool> openAccessibilitySettings() async {
    try {
      return await _channel.invokeMethod<bool>('openAccessibilitySettings') ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// True when either accessibility or root can drive the screen.
  Future<bool> isAutomationReady({bool forceRootProbe = false}) async {
    final root = await RootService.instance
        .isRootAvailable(force: forceRootProbe);
    final accessibility =
        await isAccessibilityEnabled() || await isAccessibilityConnected();
    final ready = root || accessibility;
    _lastError = ready
        ? null
        : AppText.t(
            'অ্যাক্সেসিবিলিটি সার্ভিস বা রুট (su) কোনোটিই সক্রিয় নেই। '
            'স্ক্রিন কন্ট্রোলের জন্য অন্তত একটি চালু করুন।',
            'Neither Accessibility Service nor root (su) is active. '
            'Enable at least one for screen control.',
          );
    return ready;
  }

  /// Triggers the root authorization prompt.
  Future<bool> requestRootAccess() => RootService.instance.requestRoot();

  // ------------------------------------------------------------------
  // Macro recording (accessibility only)
  // ------------------------------------------------------------------

  Future<bool> startMacroRecording() async {
    try {
      return await _channel.invokeMethod<bool>('startMacroRecording') ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<List<Map<String, dynamic>>> stopMacroRecording() async {
    try {
      final raw = await _channel.invokeListMethod<dynamic>('stopMacroRecording');
      return (raw ?? const [])
          .whereType<Map>()
          .map((e) => e.map((k, v) => MapEntry('$k', v)))
          .toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  Future<bool> isMacroRecording() async {
    try {
      return await _channel.invokeMethod<bool>('isMacroRecording') ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<void> openAppInfoSettings() =>
      _channel.invokeMethod<void>('openAppInfoSettings');

  Future<Size> getScreenSize() async {
    final map = await _channel
        .invokeMapMethod<String, dynamic>('getScreenSize');
    return Size(
      (map?['width'] as num?)?.toInt() ?? 0,
      (map?['height'] as num?)?.toInt() ?? 0,
    );
  }

  // ------------------------------------------------------------------
  // Screen reading (root: uiautomator dump)
  // ------------------------------------------------------------------

  /// Dumps the current screen hierarchy through accessibility, falling back
  /// to root's `uiautomator`. Returns an empty list on failure.
  Future<List<ScreenNode>> dumpScreen() async {
    try {
      final raw = await _channel.invokeListMethod<dynamic>('dumpScreen');
      if (raw == null) {
        _lastNodes = const [];
        _lastError = AppText.t('স্ক্রিন ট্রি পড়া যায়নি।', 'Could not read the screen tree.');
        return _lastNodes;
      }
      _lastNodes = raw
          .whereType<Map>()
          .map((m) => ScreenNode.fromMap(m))
          .toList(growable: false);
      if (_lastNodes.isEmpty) {
        _lastError = AppText.t('স্ক্রিনে কোনো পাঠযোগ্য এলিমেন্ট পাওয়া যায়নি।',
            'No readable elements found on screen.');
      } else {
        _lastError = null;
      }
      return _lastNodes;
    } catch (e) {
      _lastError = AppText.t('স্ক্রিন ডাম্প ব্যর্থ: $e', 'Screen dump failed: $e');
      _lastNodes = const [];
      return _lastNodes;
    }
  }

  /// Base64-encoded PNG of the screen (accessibility first, root fallback).
  Future<String?> takeScreenshotBase64() async {
    try {
      final res = await _channel.invokeMethod<String>('takeScreenshot');
      if (res == null || res.isEmpty) {
        _lastError = AppText.t(
            'স্ক্রিনশট নেওয়া যায়নি। অ্যাক্সেসিবিলিটি বা রুট যাচাই করুন।',
            'Could not capture the screen. Check accessibility or root.');
        return null;
      }
      _lastError = null;
      return res;
    } catch (e) {
      _lastError = AppText.t('স্ক্রিনশট ব্যর্থ: $e', 'Screenshot failed: $e');
      return null;
    }
  }

  // ------------------------------------------------------------------
  // Actions (root: input tap / swipe / keyevent / text)
  // ------------------------------------------------------------------

  Future<bool> clickAt(int x, int y) async {
    try {
      return await _channel.invokeMethod<bool>('clickAt', {'x': x, 'y': y}) ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> clickNode(ScreenNode node) =>
      clickAt(node.centerX, node.centerY);

  /// Finds a node by label within [nodes] (or the last dump) and taps its
  /// center. Exact matches win over partial matches. Also supports matching
  /// by node index (e.g. "#3", "[3]", "#3 \"Sign in\"") and cleans wrapping quotes.
  Future<bool> clickText(String text, {List<ScreenNode>? nodes}) async {
    final pool = nodes ?? _lastNodes;
    var q = text.trim();
    if (q.isEmpty || pool.isEmpty) return false;

    // 1. Check if model targeted by node index: e.g. "#3", "[3]", "#3 \"Sign in\"" or "3"
    final indexMatch = RegExp(
            r'^(?:#|\[)?(\d+)(?:\])?(?:\s+["\x27]?([^"\x27]+)["\x27]?)?$')
        .firstMatch(q);
    if (indexMatch != null) {
      final idx = int.tryParse(indexMatch.group(1)!);
      if (idx != null) {
        for (final n in pool) {
          if (n.index == idx) {
            return clickNode(n);
          }
        }
      }
      final subLabel = indexMatch.group(2)?.trim();
      if (subLabel != null && subLabel.isNotEmpty) {
        q = subLabel;
      }
    }

    // 2. Clean up wrapping quotes, brackets, and prefixes: e.g. [0] (Button) Search -> Search
    q = q
        .replaceAll(RegExp(r'^\([a-zA-Z]+\)\s*'), '')
        .replaceAll(RegExp(r'^\[\d+\]\s*'), '')
        .replaceAll(RegExp(r'^["\x27\[\(]+|["\x27\]\)]+$'), '')
        .trim()
        .toLowerCase();
    if (q.isEmpty) return false;

    ScreenNode? exact;
    ScreenNode? partial;
    for (final n in pool) {
      if (!n.isEnabled) continue;
      final label = n.label.toLowerCase();
      if (label == q && (n.isClickable || n.isCheckable)) {
        exact ??= n;
      } else if (label == q) {
        exact ??= n;
      } else if (n.matches(q)) {
        partial ??= n;
      }
    }
    final target = exact ?? partial;
    if (target == null) return false;
    return clickNode(target);
  }

  Future<bool> swipe({
    required int startX,
    required int startY,
    required int endX,
    required int endY,
    int durationMs = 350,
  }) async =>
      await _channel.invokeMethod<bool>('swipe', {
            'startX': startX,
            'startY': startY,
            'endX': endX,
            'endY': endY,
            'durationMs': durationMs,
          }) ??
      false;

  Future<bool> scroll(String direction) async =>
      await _channel.invokeMethod<bool>('scroll', {'direction': direction}) ??
      false;

  /// Writes [text] into the focused field.
  ///
  /// Simple printable ASCII is sent with `input text`; Bangla/Unicode,
  /// newlines and literal `%` use the clipboard + PASTE keyevent on the native
  /// side. Clipboard paste requires the target field to remain focused.
  Future<bool> typeText(String text) async {
    if (text.isEmpty) return false;
    try {
      final ok =
          await _channel.invokeMethod<bool>('typeText', {'text': text}) ??
          false;
      if (ok) {
        _lastError = null;
      } else {
        _lastError = AppText.t(
          'টেক্সট ইনপুট ব্যর্থ হয়েছে। টার্গেট ফিল্ডে ফোকাস আছে কিনা যাচাই করুন।',
          'Text input failed. Check that the target field is focused.',
        );
      }
      return ok;
    } catch (e) {
      _lastError = AppText.t('টেক্সট ইনপুট ব্যর্থ: $e', 'Text input failed: $e');
      return false;
    }
  }

  Future<bool> pressKey(String key) async =>
      await _channel.invokeMethod<bool>('pressKey', {'key': key}) ?? false;

  Future<bool> pressBack() => pressKey('back');
  Future<bool> pressHome() => pressKey('home');
  Future<bool> pressEnter() => pressKey('enter');

  // ------------------------------------------------------------------
  // LLM-oriented formatting
  // ------------------------------------------------------------------

  static const int _maxLabelLength = 60;
  static const int _maxNodesInDump = 150;

  static String _truncate(String value, [int max = _maxLabelLength]) {
    final clean = value.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (clean.length <= max) return clean;
    return '${clean.substring(0, max - 1)}…';
  }

  /// Compacts a raw node list into a text dump for the LLM.
  ///
  /// Line format:
  /// `#3 "Sign in" [Button] @(540,1210) clickable`
  String formatNodes(List<ScreenNode> nodes, {int maxNodes = _maxNodesInDump}) {
    final kept = nodes
        .where((n) => n.hasLabel || n.isInteractive)
        .take(maxNodes)
        .toList();
    if (kept.isEmpty) return '(screen is empty or not readable)';

    final buffer = StringBuffer();
    for (final n in kept) {
      buffer.write('#${n.index} ');
      if (n.hasLabel) buffer.write('"${_truncate(n.label)}" ');
      buffer.write('[${n.shortClass}] ');
      buffer.write('@(${n.centerX},${n.centerY})');
      final flags = <String>[
        if (n.isClickable) 'clickable',
        if (n.isEditable) 'editable',
        if (n.isScrollable) 'scrollable',
        if (n.isCheckable) 'checkable',
        if (!n.isEnabled) 'disabled',
      ];
      if (flags.isNotEmpty) buffer.write(' ${flags.join(' ')}');
      buffer.writeln();
    }
    return buffer.toString().trimRight();
  }

  /// Focused variant of [formatNodes]: scores each node by how relevant its
  /// label is to the user's [goal] and keeps the most relevant ones plus all
  /// editable/scrollable nodes, dramatically reducing token usage on busy
  /// screens. Falls back to the plain dump when nothing matches.
  String getCompressedScreenDescription(
    List<ScreenNode> nodes,
    String goal, {
    int maxNodes = 60,
  }) {
    if (nodes.length <= maxNodes) return formatNodes(nodes, maxNodes: maxNodes);

    final goalTokens = _tokenizeGoal(goal);

    int score(ScreenNode n) {
      var s = 0;
      final label = n.label.toLowerCase();
      for (final t in goalTokens) {
        if (t.isEmpty) continue;
        if (label == t) {
          s += 8;
        } else if (label.contains(t)) {
          s += 3;
        }
      }
      if (n.isEditable) s += 4;
      if (n.isScrollable) s += 2;
      if (n.isClickable) s += 1;
      return s;
    }

    final ranked = nodes.where((n) => n.hasLabel || n.isInteractive).toList()
      ..sort((a, b) => score(b).compareTo(score(a)));

    final top = ranked.take(maxNodes).toList()
      ..sort((a, b) => a.index.compareTo(b.index));

    return formatNodes(top, maxNodes: maxNodes);
  }

  /// Cheap tokenizer shared with the relevance scorer above.
  static Set<String> _tokenizeGoal(String text) => text
      .toLowerCase()
      .split(RegExp(r'[^a-z0-9]+'))
      .where((t) => t.length > 2)
      .toSet();
}

/// Simple 2D size holder to avoid importing dart:ui into services.
class Size {
  final int width;
  final int height;
  const Size(this.width, this.height);

  @override
  String toString() => '${width}x$height';
}

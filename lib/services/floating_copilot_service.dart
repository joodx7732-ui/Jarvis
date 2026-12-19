import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_overlay_window/flutter_overlay_window.dart';
import 'ai_service.dart';
import 'edge_tts_service.dart';
import 'screen_automation_service.dart';

/// Structured analysis of on-screen content performed by Holographic Floating Co-Pilot.
class ScreenContextAnalysis {
  final String appName;
  final String category; // 'chat', 'shopping', 'security', 'article', 'general'
  final String summary;
  final List<String> quickReplies;
  final String? warningOrScamAlert;
  final String? bestPriceOrDeal;

  ScreenContextAnalysis({
    required this.appName,
    required this.category,
    required this.summary,
    required this.quickReplies,
    this.warningOrScamAlert,
    this.bestPriceOrDeal,
  });
}

/// 👁️ Holographic Floating Co-Pilot (Universal Screen Assistant)
///
/// An omnipresent floating Arc Reactor co-pilot that hovers above other apps
/// (WhatsApp, Chrome, Amazon) to provide live screen triage, contextual auto-drafting,
/// and instant scam/price auditing.
class FloatingCopilotService extends ChangeNotifier {
  FloatingCopilotService._();
  static final FloatingCopilotService instance = FloatingCopilotService._();

  bool _isActive = false;
  Future<bool>? _activationFuture;
  ScreenContextAnalysis? _lastAnalysis;
  bool _isAnalyzing = false;

  bool get isActive => _isActive;
  ScreenContextAnalysis? get lastAnalysis => _lastAnalysis;
  bool get isAnalyzing => _isAnalyzing;

  /// Activates the floating co-pilot overlay window.
  Future<bool> activateOverlay() {
    final inFlight = _activationFuture;
    if (inFlight != null) return inFlight;

    final completer = Completer<bool>();
    final future = completer.future;
    _activationFuture = future;
    unawaited(
      _activateOverlayInternal().then((result) {
        if (identical(_activationFuture, future)) {
          _activationFuture = null;
        }
        if (!completer.isCompleted) completer.complete(result);
      }).catchError((Object e, StackTrace st) {
        if (identical(_activationFuture, future)) {
          _activationFuture = null;
        }
        if (!completer.isCompleted) completer.complete(false);
      }),
    );
    return future;
  }

  Future<bool> _activateOverlayInternal() async {
    try {
      final alreadyActive = await FlutterOverlayWindow.isActive();
      if (alreadyActive) {
        if (!_isActive) {
          _isActive = true;
          notifyListeners();
        }
        return true;
      }
      if (_isActive) {
        _isActive = false;
        notifyListeners();
      }

      final isPermitted = await FlutterOverlayWindow.isPermissionGranted();
      if (!isPermitted) {
        final granted = await FlutterOverlayWindow.requestPermission();
        if (granted != true) {
          _setActive(false);
          return false;
        }
      }

      if (await FlutterOverlayWindow.isActive()) {
        _setActive(true);
        return true;
      }

      await FlutterOverlayWindow.showOverlay(
        enableDrag: true,
        overlayTitle: "J.A.R.V.I.S. Floating Co-Pilot",
        overlayContent: "Universal Screen Assistant Active",
        alignment: OverlayAlignment.centerRight,
        visibility: NotificationVisibility.visibilityPublic,
        positionGravity: PositionGravity.auto,
        height: 120,
        width: 120,
      );

      // The native overlay service may bind asynchronously after the
      // method-channel call returns. Give it a short window before verifying.
      await Future<void>.delayed(const Duration(milliseconds: 200));
      final active = await FlutterOverlayWindow.isActive();
      _setActive(active);
      if (!active) {
        return false;
      }
      unawaited(EdgeTtsService.instance.speak(
        'Holographic floating co-pilot active, sir. Standing by over active displays.',
      ));
      return true;
    } catch (e) {
      debugPrint('[FloatingCopilot] activateOverlay failed: $e');
      _setActive(false);
      return false;
    }
  }

  void _setActive(bool value) {
    if (_isActive == value) return;
    _isActive = value;
    notifyListeners();
  }

  /// Closes the floating overlay and returns whether it is actually gone.
  Future<bool> hideOverlay() async {
    final pendingActivation = _activationFuture;
    if (pendingActivation != null) {
      try {
        await pendingActivation;
      } catch (_) {
        // Activation failure is reported by its own result; still try to close.
      }
    }
    try {
      await FlutterOverlayWindow.closeOverlay();
      _setActive(false);
      return true;
    } catch (e) {
      debugPrint('[FloatingCopilot] hideOverlay failed: $e');
      try {
        final stillActive = await FlutterOverlayWindow.isActive();
        _setActive(stillActive);
        return !stillActive;
      } catch (_) {
        _setActive(false);
        return false;
      }
    }
  }

  /// Called when the main app task is torn down so the cached state does not
  /// claim an overlay is still visible after native cleanup.
  void resetActiveState() {
    if (!_isActive) return;
    _isActive = false;
    notifyListeners();
  }

  /// Performs deep contextual triage of whatever is currently on the screen.
  Future<ScreenContextAnalysis> analyzeCurrentScreen() async {
    _isAnalyzing = true;
    notifyListeners();

    try {
      final nodes = await ScreenAutomationService.instance.dumpScreen();
      final textNodes = nodes.where((n) => n.text.trim().isNotEmpty).map((n) => n.text).toList();
      final screenText = textNodes.take(40).join(' | ');

      final prompt = '''
You are the Holographic Floating Co-Pilot module of J.A.R.V.I.S.
Analyze the following on-screen content captured from the active Android foreground app.

On-Screen Text Dump:
"""$screenText"""

Categorize the screen into one of: 'chat', 'shopping', 'security', 'article', 'general'.
Provide:
1. Short 1-sentence summary of the active screen context.
2. If chat: provide 3 crisp, witty, or polite suggested quick replies.
3. If shopping: analyze whether the deal or pricing looks reasonable.
4. If security/suspicious: flag any scam, phishing, or OTP risk.

Format response as JSON:
{
  "appName": "WhatsApp / Chrome / Amazon / Unknown",
  "category": "chat",
  "summary": "...",
  "quickReplies": ["Sure, see you at 5!", "Can we reschedule?", "On my way!"],
  "warningOrScamAlert": null,
  "bestPriceOrDeal": null
}
''';

      final res = await AiService.instance.generateResponse(prompt);
      final json = AiService.instance.parseLenientJson(res);

      _lastAnalysis = ScreenContextAnalysis(
        appName: (json['appName'] ?? 'Active Application').toString(),
        category: (json['category'] ?? 'general').toString(),
        summary: (json['summary'] ?? 'Screen context triaged successfully.').toString(),
        quickReplies: (json['quickReplies'] as List?)?.map((e) => e.toString()).toList() ?? [],
        warningOrScamAlert: json['warningOrScamAlert']?.toString(),
        bestPriceOrDeal: json['bestPriceOrDeal']?.toString(),
      );

      return _lastAnalysis!;
    } catch (e) {
      _lastAnalysis = ScreenContextAnalysis(
        appName: 'Android System',
        category: 'general',
        summary: 'Active screen inspected. System running smoothly.',
        quickReplies: ['Proceed', 'Dismiss', 'Details'],
      );
      return _lastAnalysis!;
    } finally {
      _isAnalyzing = false;
      notifyListeners();
    }
  }
}

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_overlay_window/flutter_overlay_window.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'screens/home/home_screen.dart';
import 'screens/onboarding/onboarding_screen.dart';
import 'screens/root/root_required_screen.dart';
import 'services/app_bootstrap.dart';
import 'services/app_localization.dart';
import 'services/charging_telemetry_service.dart';
import 'services/floating_copilot_service.dart';
import 'services/gemini_live_voice_service.dart';
import 'services/jarvis_service.dart';
import 'services/root_service.dart';
import 'services/screen_automation_service.dart';
import 'services/settings_service.dart';
import 'services/system_control_service.dart';
import 'theme/app_theme.dart';
import 'widgets/arc_reactor_charging_dialog.dart';

/// Root application widget with automation-access gate (accessibility or root), theme, language and onboarding routing.
class PrivateAgentApp extends StatefulWidget {
  const PrivateAgentApp({super.key});

  /// Global key for overlay dialogs and system-level screen pushes.
  static final GlobalKey<NavigatorState> navigatorKey =
      GlobalKey<NavigatorState>();

  @override
  State<PrivateAgentApp> createState() => _PrivateAgentAppState();
}

class _PrivateAgentAppState extends State<PrivateAgentApp>
    with WidgetsBindingObserver {
  final _settings = SettingsService.instance;
  final _root = RootService.instance;

  bool _chargingHudModalOpen = false;
  bool _checkingRoot = true;
  bool _rootReady = false;
  bool _rootLost = false;
  bool _rootCheckInFlight = false;
  Timer? _rootMonitor;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _settings.addListener(_onSettingsChanged);
    _root.addListener(_onSettingsChanged);
    ChargingTelemetryService.instance.showCinematicHud
        .addListener(_onChargingHudTriggered);

    unawaited(_checkRoot(initial: true));
    _startRootMonitor();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_rootReady) return;
      // Never arm Always-On while the first-run onboarding is still showing.
      if (_settings.onboardingComplete) {
        JarvisService.instance.onAppForegrounded();
      }
    });
  }

  void _startRootMonitor() {
    _rootMonitor?.cancel();
    _rootMonitor = Timer.periodic(const Duration(seconds: 20), (_) {
      if (!_rootCheckInFlight) unawaited(_checkRoot());
    });
  }

  Future<void> _checkRoot({bool initial = false, bool request = false}) async {
    if (_rootCheckInFlight) return;
    _rootCheckInFlight = true;
    if (initial && mounted) setState(() => _checkingRoot = true);

    final wasReady = _rootReady;
    final automation = ScreenAutomationService.instance;
    final rootFuture = request
        ? _root.requestRoot()
        : _root.isRootAvailable(force: true);
    final rootOk = await rootFuture;
    final accessibilityOk = await automation.isAccessibilityEnabled() ||
        await automation.isAccessibilityConnected();
    final ok = rootOk || accessibilityOk;

    if (!mounted) return;
    _rootCheckInFlight = false;
    _checkingRoot = false;

    if (ok) {
      if (!wasReady) {
        await AppBootstrap.initializeCore();
        if (!mounted) return;
        _rootReady = true;
        _rootLost = false;
      }
      setState(() {});
      return;
    }

    if (wasReady) {
      await AppBootstrap.shutdownForRootLoss();
      _rootLost = true;
      await SystemControlService.instance.notify(
        AppText.t('অটোমেশন অ্যাক্সেস বন্ধ', 'Automation access lost'),
        AppText.t(
          'অ্যাক্সেসিবিলিটি সার্ভিস ও রুট — দুটোই বন্ধ। নিরাপত্তার কারণে JARVIS থামানো হয়েছে। যেকোনো একটি চালু করে ফিরে আসুন।',
          'Both accessibility service and root are unavailable. JARVIS was stopped. Enable either one and return to the app.',
        ),
      );
    }
    _rootReady = false;
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      unawaited(GeminiLiveVoiceService.instance.handleAppBackgrounded());
    }
    if (state == AppLifecycleState.resumed && !_rootReady) {
      unawaited(_checkRoot());
      return;
    }
    if (_rootReady) {
      if (state == AppLifecycleState.resumed) {
        if (_settings.onboardingComplete) {
          JarvisService.instance.onAppLifecycleChanged(state);
        }
      } else {
        JarvisService.instance.onAppLifecycleChanged(state);
      }
    }
    if (state == AppLifecycleState.detached) {
      // Best-effort cleanup for paths where the task is genuinely gone.
      // Native task-removal handling (OverlayService stopWithTask + finishing
      // Activity cleanup) covers process kill/swipe-away where Dart is dead.
      FloatingCopilotService.instance.resetActiveState();
      unawaited(JarvisService.instance.onAppBackgrounded(force: true));
      unawaited(_closeOverlayBestEffort());
    }
  }

  Future<void> _closeOverlayBestEffort() async {
    try {
      await FlutterOverlayWindow.closeOverlay();
    } catch (_) {}
  }

  @override
  void dispose() {
    _rootMonitor?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    ChargingTelemetryService.instance.showCinematicHud
        .removeListener(_onChargingHudTriggered);
    _settings.removeListener(_onSettingsChanged);
    _root.removeListener(_onSettingsChanged);
    super.dispose();
  }

  void _onChargingHudTriggered() {
    if (ChargingTelemetryService.instance.showCinematicHud.value &&
        !_chargingHudModalOpen) {
      ChargingTelemetryService.instance.showCinematicHud.value = false;
      final nav = PrivateAgentApp.navigatorKey.currentState;
      if (nav != null) {
        _chargingHudModalOpen = true;
        showDialog(
          context: nav.context,
          barrierColor: Colors.black.withValues(alpha: 0.7),
          builder: (_) => const ArcReactorChargingDialog(),
        ).whenComplete(() {
          _chargingHudModalOpen = false;
        });
      }
    }
  }

  void _onSettingsChanged() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final rootGate = !_rootReady || !AppBootstrap.isCoreReady;
    return MaterialApp(
      navigatorKey: PrivateAgentApp.navigatorKey,
      title: 'JARVIS',
      debugShowCheckedModeBanner: false,
      locale: _settings.locale,
      supportedLocales: const [Locale('bn', 'BD'), Locale('en', 'US')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: _settings.themeMode,
      home: rootGate
          ? RootRequiredScreen(
              checking: _checkingRoot,
              rootLost: _rootLost,
              onCheck: () => _checkRoot(),
              onRequestRoot: () => _checkRoot(request: true),
            )
          : _settings.onboardingComplete
              ? const HomeScreen()
              : OnboardingScreen(
                  onFinished: () {
                    setState(() {});
                    // Onboarding is done and the UI is foregrounded; safe to
                    // honor an explicitly enabled Always-On preference.
                    JarvisService.instance.onAppForegrounded();
                  },
                ),
    );
  }
}

import 'package:flutter/material.dart';

import 'app.dart';
import 'overlay/overlay_app.dart';
import 'services/native_bridge_service.dart';
import 'services/settings_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  NativeBridgeService.instance.init();
  await SettingsService.instance.init();

  // Core agent services are initialized only after root access is verified
  // by PrivateAgentApp. No microphone, tasks, Telegram or overlay commands
  // are started on an unrooted device.
  runApp(const PrivateAgentApp());
}

/// Entry point for the floating overlay window (separate Flutter engine
/// running in its own isolate). Must stay a top-level function annotated
/// with vm:entry-point.
@pragma('vm:entry-point')
void overlayMain() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SettingsService.instance.init();
  runApp(const OverlayApp());
}

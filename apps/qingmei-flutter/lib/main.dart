import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:window_manager/window_manager.dart';

import 'app.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Initialize native media_kit / libmpv backend outside headless test runs.
  if (!kIsWeb && !Platform.environment.containsKey('FLUTTER_TEST')) {
    try {
      MediaKit.ensureInitialized();
    } catch (_) {}
  }

  // Enable Android Edge-to-Edge layout cleanly.
  if (!kIsWeb && Platform.isAndroid) {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  }

  // Configure Windows custom frameless window (retains native shadow, resize, aero snap).
  if (!kIsWeb && Platform.isWindows) {
    try {
      final window = WindowManager.instance.getCurrent();
      if (window != null) {
        window.title = '青梅';
        window.titleBarStyle = TitleBarStyle.hidden;
        window.setSize(const Size(1280, 840).toNative(), false);
        window.minimumSize = const Size(360, 640).toNative();
        window.center();
        window.show();
      }
    } catch (_) {}
  }

  runApp(const ProviderScope(child: QingMeiApp()));
}

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'core/router/app_router.dart';
import 'core/state/app_providers.dart';
import 'core/theme/qingmei_theme.dart';

/// Root QingMei native Flutter application widget.
class QingMeiApp extends ConsumerStatefulWidget {
  const QingMeiApp({
    super.key,
    this.initialLocation = '/',
    this.skipBootstrap = false,
    this.forceShowWindowsTitleBarForTest = false,
  });

  final String initialLocation;
  final bool skipBootstrap;
  final bool forceShowWindowsTitleBarForTest;

  @override
  ConsumerState<QingMeiApp> createState() => _QingMeiAppState();
}

class _QingMeiAppState extends ConsumerState<QingMeiApp> {
  late final GoRouter _router;

  @override
  void initState() {
    super.initState();
    _router = createQingMeiRouter(
      initialLocation: widget.initialLocation,
      forceShowWindowsTitleBarForTest: widget.forceShowWindowsTitleBarForTest,
    );
  }

  @override
  void dispose() {
    _router.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.skipBootstrap) {
      ref.watch(appBootstrapProvider);
    }
    final prefs = ref.watch(preferencesProvider);

    return MaterialApp.router(
      title: 'QingMei 青梅',
      debugShowCheckedModeBanner: false,
      theme: QingMeiTheme.light(),
      darkTheme: QingMeiTheme.dark(),
      themeMode: QingMeiTheme.toFlutterThemeMode(prefs.uiThemeMode),
      routerConfig: _router,
    );
  }
}

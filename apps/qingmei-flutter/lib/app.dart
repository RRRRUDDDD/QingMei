import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'core/models/common_models.dart';
import 'core/router/app_router.dart';
import 'core/state/app_providers.dart';
import 'core/theme/cupertino_theme.dart';
import 'core/theme/qingmei_theme.dart';

/// Root QingMei native Flutter application widget supporting live switching
/// between Material 3 (`material_ui`) and Apple HIG Cupertino (`cupertino_ui`).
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
  late UiDesignStyle _activeStyle;
  late GoRouter _router;

  @override
  void initState() {
    super.initState();
    _activeStyle = ref.read(preferencesProvider).uiDesignStyle;
    _router = _buildRouter(
      initialLocation: widget.initialLocation,
      designStyle: _activeStyle,
    );
  }

  GoRouter _buildRouter({
    required String initialLocation,
    required UiDesignStyle designStyle,
  }) {
    return createQingMeiRouter(
      initialLocation: initialLocation,
      designStyle: designStyle,
      forceShowWindowsTitleBarForTest: widget.forceShowWindowsTitleBarForTest,
    );
  }

  void _rebuildRouterForStyle(UiDesignStyle nextStyle) {
    if (nextStyle == _activeStyle) return;
    final currentLocation =
        _router.routeInformationProvider.value.uri.toString();
    final safeLocation =
        currentLocation.startsWith('/') ? currentLocation : '/';
    final oldRouter = _router;
    setState(() {
      _activeStyle = nextStyle;
      _router = _buildRouter(
        initialLocation: safeLocation,
        designStyle: nextStyle,
      );
    });
    SchedulerBinding.instance.addPostFrameCallback((_) {
      oldRouter.dispose();
    });
  }

  @override
  void dispose() {
    _router.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.skipBootstrap) {
      // Trigger and keep appBootstrapProvider alive without rebuilding the root
      // MaterialApp/CupertinoApp when initialization resolves.
      ref.listen<AsyncValue<bool>>(appBootstrapProvider, (_, _) {});
    }
    ref.listen<UiDesignStyle>(uiDesignStyleProvider, (_, next) {
      _rebuildRouterForStyle(next);
    });

    final uiThemeMode = ref.watch(
      preferencesProvider.select((p) => p.uiThemeMode),
    );

    if (_activeStyle == UiDesignStyle.cupertino) {
      return CupertinoApp.router(
        key: const ValueKey('qingmei_cupertino_app'),
        title: '青梅',
        debugShowCheckedModeBanner: false,
        theme: QingMeiCupertinoTheme.build(uiThemeMode),
        localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
          DefaultCupertinoLocalizations.delegate,
          DefaultMaterialLocalizations.delegate,
          DefaultWidgetsLocalizations.delegate,
        ],
        routerConfig: _router,
      );
    }

    return MaterialApp.router(
      key: const ValueKey('qingmei_material_app'),
      title: '青梅',
      debugShowCheckedModeBanner: false,
      theme: QingMeiTheme.light(),
      darkTheme: QingMeiTheme.dark(),
      themeMode: QingMeiTheme.toFlutterThemeMode(uiThemeMode),
      themeAnimationDuration: const Duration(milliseconds: 120),
      routerConfig: _router,
    );
  }
}

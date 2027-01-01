import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../ffi/qingmei_api.dart';
import '../ffi/qingmei_ffi.dart';
import '../models/models.dart';

/// Overridable FFI transport provider (real Rust Isolate in production, fake in tests).
final qingMeiTransportProvider = Provider<QingMeiTransport>((ref) {
  final transport = NativeFfiTransport();
  ref.onDispose(() {
    transport.dispose();
  });
  return transport;
});

final qingMeiApiProvider = Provider<QingMeiApi>((ref) {
  return QingMeiApi(ref.watch(qingMeiTransportProvider));
});

/// Global client preferences (persisted in SQLite via `prefs_get` / `prefs_save`).
class PreferencesNotifier extends Notifier<ClientPreferences> {
  int _version = 0;

  @override
  ClientPreferences build() {
    _version = 0;
    return const ClientPreferences();
  }

  Future<void> load() async {
    final loadVersion = _version;
    try {
      final loaded = await ref.read(qingMeiApiProvider).prefsGet();
      // Discard stale load results if an `update()` occurred while loading.
      if (loadVersion == _version) {
        state = loaded;
      }
    } catch (_) {}
  }

  Future<void> update(ClientPreferences next) async {
    _version += 1;
    state = next;
    try {
      await ref.read(qingMeiApiProvider).prefsSave(next);
    } catch (_) {}
  }

  Future<void> setUiThemeMode(UiThemeMode mode) =>
      update(state.copyWith(uiThemeMode: mode));

  Future<void> setUiDesignStyle(UiDesignStyle style) =>
      update(state.copyWith(uiDesignStyle: style));

  Future<void> toggleSidebarCollapsed() =>
      update(state.copyWith(sidebarCollapsed: !state.sidebarCollapsed));

  Future<void> setCbtTheme(CbtTheme theme) =>
      update(state.copyWith(cbtTheme: theme));

  Future<void> setFontScale(double scale) =>
      update(state.copyWith(fontScale: scale.clamp(0.85, 1.45)));

  Future<void> setAutoSyncEnabled(bool enabled) =>
      update(state.copyWith(autoSyncEnabled: enabled));

  Future<void> setDefaultBusinessType(BusinessType biz) =>
      update(state.copyWith(defaultBusinessType: biz));
}

final preferencesProvider =
    NotifierProvider<PreferencesNotifier, ClientPreferences>(PreferencesNotifier.new);

final uiDesignStyleProvider = Provider<UiDesignStyle>((ref) {
  return ref.watch(preferencesProvider.select((p) => p.uiDesignStyle));
});

/// Global authentication & active exam business-type session state.
class SessionNotifier extends Notifier<AuthSessionInfo> {
  @override
  AuthSessionInfo build() => const AuthSessionInfo();

  Future<void> refresh() async {
    try {
      final info = await ref.read(qingMeiApiProvider).authStatus();
      state = info;
    } catch (_) {}
  }

  void setSession(AuthSessionInfo info) {
    state = info;
  }

  /// Hydrates authenticated session state, aligns active exam business type, and refreshes offline sync.
  Future<void> completeLogin(AuthSessionInfo? info) async {
    if (info != null) {
      state = info;
    } else {
      await refresh();
    }
    if (state.isAuthenticated) {
      await ref
          .read(preferencesProvider.notifier)
          .setDefaultBusinessType(state.businessType);
      await ref.read(syncSummaryProvider.notifier).refresh();
      final prefs = ref.read(preferencesProvider);
      final sync = ref.read(syncSummaryProvider);
      if (prefs.autoSyncEnabled &&
          (sync.pendingCount > 0 || sync.failedCount > 0)) {
        unawaited(ref.read(syncSummaryProvider.notifier).flushNow());
      }
    }
  }

  Future<void> switchBusinessType(BusinessType biz) async {
    state = state.copyWith(businessType: biz);
    await ref.read(preferencesProvider.notifier).setDefaultBusinessType(biz);
    try {
      await ref.read(qingMeiApiProvider).sessionSwitchBusinessType(biz);
    } catch (_) {}
  }

  Future<void> logout() async {
    try {
      await ref.read(qingMeiApiProvider).authLogout();
    } catch (_) {}
    state = AuthSessionInfo(
      isAuthenticated: false,
      businessType: state.businessType,
      deviceId: state.deviceId,
    );
  }
}

final sessionProvider =
    NotifierProvider<SessionNotifier, AuthSessionInfo>(SessionNotifier.new);

/// Active exam business type convenience provider.
final activeBusinessTypeProvider = Provider<BusinessType>((ref) {
  return ref.watch(sessionProvider).businessType;
});

/// Offline answer draft sync queue summary.
class SyncSummaryNotifier extends Notifier<SyncQueueSummary> {
  StreamSubscription<SyncQueueSummary>? _sub;

  @override
  SyncQueueSummary build() {
    final api = ref.watch(qingMeiApiProvider);
    _sub?.cancel();
    _sub = api.syncEvents.listen((event) {
      state = event;
    });
    ref.onDispose(() {
      _sub?.cancel();
    });
    return const SyncQueueSummary();
  }

  Future<void> refresh() async {
    try {
      state = await ref.read(qingMeiApiProvider).syncGetSummary();
    } catch (_) {}
  }

  Future<void> flushNow() async {
    state = SyncQueueSummary(
      pendingCount: state.pendingCount,
      failedCount: state.failedCount,
      isSyncing: true,
      lastSyncedAt: state.lastSyncedAt,
      lastError: state.lastError,
    );
    try {
      state = await ref.read(qingMeiApiProvider).syncFlushNow();
    } catch (e) {
      state = SyncQueueSummary(
        pendingCount: state.pendingCount,
        failedCount: state.failedCount,
        isSyncing: false,
        lastSyncedAt: state.lastSyncedAt,
        lastError: e.toString(),
      );
    }
  }
}

final syncSummaryProvider =
    NotifierProvider<SyncSummaryNotifier, SyncQueueSummary>(SyncSummaryNotifier.new);

/// Cached Navbar express banner (countdown / motto) per business type.
final navbarExpressProvider =
    FutureProvider.family<NavbarExpressInfo, BusinessType>((ref, biz) async {
  return ref.read(qingMeiApiProvider).sessionNavbarExpress(biz);
});

/// Tracks whether the embedded lesson/teacher video player is currently in desktop fullscreen mode.
/// When `true`, `QingMeiAppShell` hides the titlebar and navigation chrome without remounting its child.
class PlayerFullscreenNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  void setFullscreen(bool value) {
    if (state != value) {
      state = value;
    }
  }
}

final playerFullscreenProvider =
    NotifierProvider<PlayerFullscreenNotifier, bool>(PlayerFullscreenNotifier.new);

/// Initializes the Rust FFI layer once on app startup and hydrates preferences/session/sync.
final appBootstrapProvider = FutureProvider<bool>((ref) async {
  final transport = ref.read(qingMeiTransportProvider);
  final api = ref.read(qingMeiApiProvider);
  try {
    final dir = await getApplicationSupportDirectory();
    await api.initialize(dir.path);
  } catch (e, st) {
    if (transport is NativeFfiTransport) {
      transport.failInitialization(e, st);
    }
    rethrow;
  }
  await ref.read(preferencesProvider.notifier).load();
  await ref.read(sessionProvider.notifier).refresh();
  await ref.read(syncSummaryProvider.notifier).refresh();
  return true;
});

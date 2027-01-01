import 'package:flutter/foundation.dart';

import '../models/common_models.dart';
import 'request_guard.dart';

/// Immutable snapshot of a paginated list managed by [PaginatedListController].
class PaginatedListState<T> {
  const PaginatedListState({
    this.items = const [],
    this.pageNum = 1,
    this.total = 0,
    this.hasMore = false,
    this.loading = false,
    this.loadingMore = false,
    this.error,
  });

  final List<T> items;
  final int pageNum;
  final int total;
  final bool hasMore;
  final bool loading;
  final bool loadingMore;
  final Object? error;

  PaginatedListState<T> copyWith({
    List<T>? items,
    int? pageNum,
    int? total,
    bool? hasMore,
    bool? loading,
    bool? loadingMore,
    Object? error,
    bool clearError = false,
  }) {
    return PaginatedListState<T>(
      items: items ?? this.items,
      pageNum: pageNum ?? this.pageNum,
      total: total ?? this.total,
      hasMore: hasMore ?? this.hasMore,
      loading: loading ?? this.loading,
      loadingMore: loadingMore ?? this.loadingMore,
      error: clearError ? null : (error ?? this.error),
    );
  }
}

/// UI-agnostic paginated list state machine with:
/// - Generation-based stale response dropping on reset/filter switches
/// - Re-entrancy guard preventing duplicate concurrent `loadMore` calls
/// - Safe mutation helpers for optimistic local updates
class PaginatedListController<T> extends ChangeNotifier {
  PaginatedListController({
    bool initialLoading = true,
  }) : _state = PaginatedListState<T>(loading: initialLoading);

  final RequestGenerationGuard _guard = RequestGenerationGuard();
  PaginatedListState<T> _state;
  bool _disposed = false;

  PaginatedListState<T> get state => _state;
  List<T> get items => _state.items;
  int get pageNum => _state.pageNum;
  int get total => _state.total;
  bool get hasMore => _state.hasMore;
  bool get loading => _state.loading;
  bool get loadingMore => _state.loadingMore;
  Object? get error => _state.error;

  void _emit(PaginatedListState<T> next) {
    if (_disposed) return;
    _state = next;
    notifyListeners();
  }

  /// Loads page 1 when [reset] is `true`, or the next page when [reset] is `false`.
  ///
  /// Returns `true` when the request completed as the latest generation, or `false`
  /// if skipped (e.g. already loading more / no more pages) or superseded.
  Future<bool> load({
    required bool reset,
    required Future<PageResult<T>> Function(int pageNum) fetcher,
    void Function(Object error)? onLoadMoreError,
  }) async {
    if (_disposed) return false;

    late final int token;
    late final int targetPage;

    if (reset) {
      token = _guard.next();
      targetPage = 1;
      _emit(
        _state.copyWith(
          loading: true,
          loadingMore: false,
          pageNum: 1,
          clearError: true,
        ),
      );
    } else {
      if (_state.loading || _state.loadingMore || !_state.hasMore) {
        return false;
      }
      token = _guard.current;
      targetPage = _state.pageNum + 1;
      _emit(_state.copyWith(loadingMore: true));
    }

    try {
      final page = await fetcher(targetPage);
      if (_disposed || !_guard.isCurrent(token)) {
        return false;
      }
      final nextItems = reset
          ? List<T>.unmodifiable(page.records)
          : List<T>.unmodifiable(<T>[..._state.items, ...page.records]);
      _emit(
        PaginatedListState<T>(
          items: nextItems,
          pageNum: page.pageNum,
          total: page.total,
          hasMore: page.hasMore,
          loading: false,
          loadingMore: false,
        ),
      );
      return true;
    } catch (e) {
      if (_disposed || !_guard.isCurrent(token)) {
        return false;
      }
      if (reset) {
        _emit(
          _state.copyWith(
            loading: false,
            loadingMore: false,
            error: e,
          ),
        );
      } else {
        _emit(_state.copyWith(loadingMore: false));
        onLoadMoreError?.call(e);
      }
      return false;
    }
  }

  /// Applies an in-memory update to the loaded items without triggering a reload.
  void updateItems(
    List<T> Function(List<T> current) updater, {
    int? totalDelta,
  }) {
    if (_disposed) return;
    final nextItems = List<T>.unmodifiable(updater(_state.items));
    final nextTotal = totalDelta == null
        ? _state.total
        : (_state.total + totalDelta).clamp(0, 1 << 30);
    _emit(_state.copyWith(items: nextItems, total: nextTotal));
  }

  /// Clears all loaded items and invalidates any in-flight request.
  void clear({bool loading = false}) {
    _guard.invalidate();
    _emit(PaginatedListState<T>(loading: loading));
  }

  @override
  void dispose() {
    _disposed = true;
    _guard.invalidate();
    super.dispose();
  }
}

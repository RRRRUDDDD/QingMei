import 'dart:async';

/// Tracks monotonically increasing request generations so stale asynchronous
/// responses (e.g. after switching exam business type, tabs, or filters) are
/// discarded instead of overwriting newer UI state.
class RequestGenerationGuard {
  int _generation = 0;

  /// Current active request generation.
  int get current => _generation;

  /// Advances the generation and returns the newly issued token.
  int next() => ++_generation;

  /// Returns `true` only when [token] matches the latest issued generation.
  bool isCurrent(int token) => token == _generation;

  /// Invalidates any currently in-flight request tokens.
  void invalidate() {
    _generation += 1;
  }
}

/// Manages independent debounce timers keyed by logical target (e.g. subjective
/// sub-question key `questionId::subId`), preventing edits on one field from
/// cancelling pending saves on another and supporting explicit [flushAll] before
/// form/paper submission.
class KeyedDebounceManager<K> {
  final Map<K, Timer> _timers = <K, Timer>{};
  final Map<K, void Function()> _pendingActions = <K, void Function()>{};

  bool get hasPending => _pendingActions.isNotEmpty;

  /// Schedules [action] for [key] after [delay], replacing any prior pending
  /// timer for the same [key] only.
  void schedule(K key, Duration delay, void Function() action) {
    _timers.remove(key)?.cancel();
    _pendingActions[key] = action;
    _timers[key] = Timer(delay, () {
      _timers.remove(key);
      final fn = _pendingActions.remove(key);
      fn?.call();
    });
  }

  /// Immediately executes and clears any pending debounced action for [key].
  void flush(K key) {
    _timers.remove(key)?.cancel();
    final fn = _pendingActions.remove(key);
    fn?.call();
  }

  /// Immediately executes and clears all pending debounced actions.
  void flushAll() {
    if (_pendingActions.isEmpty) return;
    final keys = _pendingActions.keys.toList(growable: false);
    for (final key in keys) {
      flush(key);
    }
  }

  /// Cancels any pending debounced action for [key] without executing it.
  void cancel(K key) {
    _timers.remove(key)?.cancel();
    _pendingActions.remove(key);
  }

  /// Cancels all pending debounced actions without executing them.
  void cancelAll() {
    for (final timer in _timers.values) {
      timer.cancel();
    }
    _timers.clear();
    _pendingActions.clear();
  }

  /// Disposes all active timers.
  void dispose() => cancelAll();
}

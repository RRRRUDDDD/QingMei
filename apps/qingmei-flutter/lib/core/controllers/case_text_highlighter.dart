import '../utils/formatters.dart';

/// UI-agnostic sentence splitting cache and highlight state manager for
/// subjective exam case materials (shared by Material and Cupertino CBT pages).
///
/// Avoids re-running regex sentence splitting on every `build()` call and
/// automatically clears highlights whenever the underlying HTML changes
/// (e.g. when navigating to another question).
class CaseTextHighlightController {
  static final RegExp _sentencePattern = RegExp(r'[^。！？；\n]+[。！？；\n]*');

  String? _cachedHtml;
  List<String> _sentences = const [];
  final Set<int> _highlighted = <int>{};

  List<String> get sentences => _sentences;
  Set<int> get highlightedIndices => Set<int>.unmodifiable(_highlighted);
  int get highlightedCount => _highlighted.length;
  bool get hasHighlights => _highlighted.isNotEmpty;

  /// Synchronizes [html] against the cached value. When [html] changes,
  /// recomputes the sentence list and clears existing highlights.
  List<String> syncHtml(String html) {
    if (_cachedHtml == html) return _sentences;
    _cachedHtml = html;
    _highlighted.clear();
    _sentences = splitCaseSentences(html);
    return _sentences;
  }

  bool isHighlighted(int index) => _highlighted.contains(index);

  /// Toggles highlight state for sentence [index] and returns the new state.
  bool toggle(int index) {
    if (_highlighted.remove(index)) {
      return false;
    }
    _highlighted.add(index);
    return true;
  }

  void clear() {
    _highlighted.clear();
  }

  /// Splits raw HTML case material into plain-text sentences.
  static List<String> splitCaseSentences(String rawHtml) {
    final plain = stripHtmlTags(rawHtml);
    if (plain.isEmpty) return const [];
    final matches = _sentencePattern
        .allMatches(plain)
        .map((m) => m.group(0)!)
        .toList(growable: false);
    return matches.isEmpty ? <String>[plain] : matches;
  }
}

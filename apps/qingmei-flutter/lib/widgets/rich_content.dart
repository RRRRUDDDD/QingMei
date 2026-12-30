import 'package:material_ui/material_ui.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';

import '../core/utils/formatters.dart';

/// 100% native Flutter HTML renderer (zero WebView), respecting dynamic `fontScale`
/// and active Light/Dark or CBT text colors.
class RichHtmlView extends StatelessWidget {
  const RichHtmlView({
    super.key,
    required this.html,
    this.fontSize = 15,
    this.textColor,
    this.lineHeight = 1.65,
  });

  final String html;
  final double fontSize;
  final Color? textColor;
  final double lineHeight;

  @override
  Widget build(BuildContext context) {
    final trimmed = html.trim();
    if (trimmed.isEmpty) return const SizedBox.shrink();

    final color = textColor ?? Theme.of(context).colorScheme.onSurface;
    return SelectionArea(
      child: HtmlWidget(
        trimmed,
        textStyle: TextStyle(
          fontSize: fontSize,
          height: lineHeight,
          color: color,
        ),
        customStylesBuilder: (element) {
          if (element.localName == 'mark') {
            return {
              'background-color': '#FFEE93',
              'color': '#1A1A1A',
              'padding': '0 2px',
              'border-radius': '3px',
            };
          }
          if (element.localName == 'img') {
            return {'max-width': '100%', 'height': 'auto'};
          }
          return null;
        },
      ),
    );
  }
}

/// Interactive sentence-by-sentence case highlighter for subjective exam materials.
/// Tap or click any sentence to toggle yellow exam marker highlight.
class HighlightableCaseText extends StatefulWidget {
  const HighlightableCaseText({
    super.key,
    required this.html,
    required this.fontSize,
    required this.textColor,
    required this.highlightColor,
    this.mutedColor,
  });

  final String html;
  final double fontSize;
  final Color textColor;
  final Color highlightColor;
  final Color? mutedColor;

  @override
  State<HighlightableCaseText> createState() => _HighlightableCaseTextState();
}

class _HighlightableCaseTextState extends State<HighlightableCaseText> {
  final Set<int> _highlighted = <int>{};

  List<String> _splitSentences(String rawHtml) {
    final plain = stripHtmlTags(rawHtml);
    if (plain.isEmpty) return const [];
    final regex = RegExp(r'[^。！？；\n]+[。！？；\n]*');
    final matches = regex.allMatches(plain).map((m) => m.group(0)!).toList();
    return matches.isEmpty ? [plain] : matches;
  }

  @override
  Widget build(BuildContext context) {
    final sentences = _splitSentences(widget.html);
    if (sentences.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(
              Icons.border_color_rounded,
              size: 15,
              color: widget.mutedColor ?? widget.textColor.withValues(alpha: 0.65),
            ),
            const SizedBox(width: 6),
            Text(
              '点击任意句子可高亮标注（已标注 ${_highlighted.length} 处）',
              style: TextStyle(
                fontSize: 12,
                color: widget.mutedColor ?? widget.textColor.withValues(alpha: 0.65),
              ),
            ),
            const Spacer(),
            if (_highlighted.isNotEmpty)
              TextButton.icon(
                onPressed: () => setState(_highlighted.clear),
                icon: const Icon(Icons.layers_clear_rounded, size: 15),
                label: const Text('清除标注'),
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
              ),
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          runSpacing: 4,
          children: [
            for (int i = 0; i < sentences.length; i++)
              GestureDetector(
                onTap: () {
                  setState(() {
                    if (!_highlighted.remove(i)) {
                      _highlighted.add(i);
                    }
                  });
                },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 140),
                  padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 1),
                  decoration: BoxDecoration(
                    color: _highlighted.contains(i)
                        ? widget.highlightColor
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    sentences[i],
                    style: TextStyle(
                      fontSize: widget.fontSize,
                      height: 1.72,
                      color: widget.textColor,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

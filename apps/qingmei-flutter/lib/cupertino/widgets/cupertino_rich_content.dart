import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';

import '../../core/theme/cupertino_theme.dart';
import '../../core/utils/formatters.dart';

/// Pure Cupertino native Flutter HTML renderer (zero WebView, zero material_ui).
class CupertinoRichHtmlView extends StatelessWidget {
  const CupertinoRichHtmlView({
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

    final color = textColor ?? context.qmCupertino.label;
    return HtmlWidget(
      trimmed,
      textStyle: TextStyle(
        fontSize: fontSize,
        height: lineHeight,
        color: color,
        decoration: TextDecoration.none,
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
    );
  }
}

/// Interactive sentence-by-sentence highlighter for subjective case materials (pure Cupertino).
class CupertinoHighlightableCaseText extends StatefulWidget {
  const CupertinoHighlightableCaseText({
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
  State<CupertinoHighlightableCaseText> createState() =>
      _CupertinoHighlightableCaseTextState();
}

class _CupertinoHighlightableCaseTextState
    extends State<CupertinoHighlightableCaseText> {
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
    final muted = widget.mutedColor ?? widget.textColor.withValues(alpha: 0.65);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(CupertinoIcons.pencil_outline, size: 15, color: muted),
            const SizedBox(width: 6),
            Text(
              '点击句子高亮标注（${_highlighted.length}）',
              style: TextStyle(
                fontSize: 12,
                color: muted,
                decoration: TextDecoration.none,
              ),
            ),
            const Spacer(),
            if (_highlighted.isNotEmpty)
              CupertinoButton(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                minimumSize: Size.zero,
                onPressed: () => setState(_highlighted.clear),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      CupertinoIcons.clear,
                      size: 13,
                      color: context.qmCupertino.accent,
                    ),
                    const SizedBox(width: 3),
                    const Text('清除', style: TextStyle(fontSize: 12.5)),
                  ],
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
                        : CupertinoColors.transparent,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    sentences[i],
                    style: TextStyle(
                      fontSize: widget.fontSize,
                      height: 1.72,
                      color: widget.textColor,
                      decoration: TextDecoration.none,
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

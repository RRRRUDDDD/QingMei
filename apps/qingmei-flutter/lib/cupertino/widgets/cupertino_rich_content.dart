import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/controllers/controllers.dart';
import '../../core/theme/cupertino_theme.dart';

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
      onTapUrl: (url) async {
        final uri = Uri.tryParse(url);
        if (uri != null && (uri.scheme == 'http' || uri.scheme == 'https')) {
          await launchUrl(uri, mode: LaunchMode.externalApplication);
        }
        return true;
      },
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
  final CaseTextHighlightController _highlightController =
      CaseTextHighlightController();

  @override
  void initState() {
    super.initState();
    _highlightController.syncHtml(widget.html);
  }

  @override
  void didUpdateWidget(covariant CupertinoHighlightableCaseText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.html != widget.html) {
      _highlightController.syncHtml(widget.html);
    }
  }

  @override
  Widget build(BuildContext context) {
    final sentences = _highlightController.sentences;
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
              '点击句子高亮标注（${_highlightController.highlightedCount}）',
              style: TextStyle(
                fontSize: 12,
                color: muted,
                decoration: TextDecoration.none,
              ),
            ),
            const Spacer(),
            if (_highlightController.hasHighlights)
              CupertinoButton(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                minimumSize: Size.zero,
                onPressed: () => setState(_highlightController.clear),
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
                    _highlightController.toggle(i);
                  });
                },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 140),
                  padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 1),
                  decoration: BoxDecoration(
                    color: _highlightController.isHighlighted(i)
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

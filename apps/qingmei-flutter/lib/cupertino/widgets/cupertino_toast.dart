import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';

import '../../core/theme/cupertino_theme.dart';

OverlayEntry? _activeToastEntry;

/// Displays an Apple-style floating frosted pill banner near the top of the screen.
void showCupertinoToast(
  BuildContext context,
  String message, {
  bool isError = false,
  Duration duration = const Duration(seconds: 2, milliseconds: 400),
}) {
  if (!context.mounted) return;
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return;

  final prevEntry = _activeToastEntry;
  _activeToastEntry = null;
  if (prevEntry != null && prevEntry.mounted) {
    prevEntry.remove();
  }

  late final OverlayEntry entry;
  entry = OverlayEntry(
    builder: (ctx) => _CupertinoToastBanner(
      entry: entry,
      message: message,
      isError: isError,
      duration: duration,
    ),
  );
  _activeToastEntry = entry;
  overlay.insert(entry);
}

class _CupertinoToastBanner extends StatefulWidget {
  const _CupertinoToastBanner({
    required this.entry,
    required this.message,
    required this.isError,
    required this.duration,
  });

  final OverlayEntry entry;
  final String message;
  final bool isError;
  final Duration duration;

  @override
  State<_CupertinoToastBanner> createState() => _CupertinoToastBannerState();
}

class _CupertinoToastBannerState extends State<_CupertinoToastBanner>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<double> _opacity;
  late final Animation<Offset> _slide;
  Timer? _dismissTimer;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 200),
    );
    _opacity = CurvedAnimation(parent: _ctrl, curve: Curves.easeOut);
    _slide = Tween<Offset>(
      begin: const Offset(0, -0.35),
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: _ctrl, curve: Curves.easeOutCubic));
    _ctrl.forward();

    _dismissTimer = Timer(widget.duration, () {
      if (identical(_activeToastEntry, widget.entry)) {
        _activeToastEntry = null;
      }
      if (widget.entry.mounted) {
        widget.entry.remove();
      }
    });
  }

  @override
  void dispose() {
    _dismissTimer?.cancel();
    _dismissTimer = null;
    if (identical(_activeToastEntry, widget.entry)) {
      _activeToastEntry = null;
    }
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.qmCupertino;
    final topInset = MediaQuery.paddingOf(context).top;

    return Positioned(
      top: topInset + 14,
      left: 16,
      right: 16,
      child: IgnorePointer(
        child: Center(
          child: SlideTransition(
            position: _slide,
            child: FadeTransition(
              opacity: _opacity,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 440),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 11,
                  ),
                  decoration: BoxDecoration(
                    color: p.isDark
                        ? const Color(0xFF2C2C2E)
                        : const Color(0xFFFFFFFF),
                    borderRadius: BorderRadius.circular(22),
                    border: Border.all(
                      color: p.separator,
                      width: QingMeiCupertinoMetrics.hairline,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: CupertinoColors.black
                            .withValues(alpha: p.isDark ? 0.36 : 0.14),
                        blurRadius: 18,
                        offset: const Offset(0, 6),
                      ),
                    ],
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        widget.isError
                            ? CupertinoIcons.exclamationmark_circle_fill
                            : CupertinoIcons.checkmark_circle_fill,
                        size: 18,
                        color: widget.isError ? p.destructive : p.success,
                      ),
                      const SizedBox(width: 9),
                      Flexible(
                        child: Text(
                          widget.message,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w500,
                            color: p.label,
                            decoration: TextDecoration.none,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

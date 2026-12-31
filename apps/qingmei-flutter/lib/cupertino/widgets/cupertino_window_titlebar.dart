import 'dart:ui';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:window_manager/window_manager.dart';

import '../../core/theme/cupertino_theme.dart';
import '../../widgets/window_titlebar.dart' show isWindowsDesktopRuntime;

/// Apple-refined custom frameless Windows titlebar for Cupertino mode.
/// Preserves native window drag, double-click maximize/restore, and caption controls.
class CupertinoWindowTitleBar extends StatefulWidget {
  const CupertinoWindowTitleBar({
    super.key,
    this.leading,
    this.center,
    this.trailing = const [],
    this.backgroundColor,
    this.foregroundColor,
    this.height = QingMeiCupertinoMetrics.desktopTitleBarHeight,
    this.showBottomBorder = true,
    this.forceShowForTest = false,
  });

  final Widget? leading;
  final Widget? center;
  final List<Widget> trailing;
  final Color? backgroundColor;
  final Color? foregroundColor;
  final double height;
  final bool showBottomBorder;
  final bool forceShowForTest;

  @override
  State<CupertinoWindowTitleBar> createState() =>
      _CupertinoWindowTitleBarState();
}

class _CupertinoWindowTitleBarState extends State<CupertinoWindowTitleBar> {
  ListenerId? _listenerId;
  bool _isMaximized = false;

  Window? get _window {
    if (!isWindowsDesktopRuntime) return null;
    try {
      return WindowManager.instance.getCurrent();
    } catch (_) {
      return null;
    }
  }

  @override
  void initState() {
    super.initState();
    if (isWindowsDesktopRuntime) {
      try {
        _isMaximized = _window?.isMaximized ?? false;
        _listenerId = WindowManager.instance.addListener(_onWindowEvent);
      } catch (_) {}
    }
  }

  @override
  void dispose() {
    final id = _listenerId;
    _listenerId = null;
    if (id != null && isWindowsDesktopRuntime) {
      try {
        WindowManager.instance.removeListener(id);
      } catch (_) {}
    }
    super.dispose();
  }

  void _onWindowEvent(WindowEvent event) {
    switch (event) {
      case WindowMaximizedEvent():
      case WindowRestoredEvent():
        final max = _window?.isMaximized ?? false;
        if (mounted && max != _isMaximized) {
          setState(() => _isMaximized = max);
        }
      default:
        break;
    }
  }

  void _toggleMaximize() {
    final win = _window;
    if (win == null) return;
    try {
      if (win.isMaximized) {
        win.unmaximize();
      } else {
        win.maximize();
      }
      if (mounted) {
        setState(() => _isMaximized = win.isMaximized);
      }
    } catch (_) {}
  }

  void _minimize() {
    try {
      _window?.minimize();
    } catch (_) {}
  }

  void _close() {
    try {
      _window?.close();
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final show = widget.forceShowForTest || isWindowsDesktopRuntime;
    if (!show) return const SizedBox.shrink();

    final p = context.qmCupertino;
    final bg = widget.backgroundColor ?? p.barBg;
    final fg = widget.foregroundColor ?? p.label;

    Widget buildDragSpacer() {
      Widget area = GestureDetector(
        behavior: HitTestBehavior.opaque,
        onDoubleTap: _toggleMaximize,
        child: SizedBox(height: widget.height),
      );
      if (isWindowsDesktopRuntime) {
        area = DragToMoveArea(child: area);
      }
      return Expanded(child: area);
    }

    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: Container(
          height: widget.height,
          decoration: BoxDecoration(
            color: bg,
            border: widget.showBottomBorder
                ? Border(
                    bottom: BorderSide(
                      color: p.separator,
                      width: QingMeiCupertinoMetrics.hairline,
                    ),
                  )
                : null,
          ),
          child: Row(
            children: [
              if (widget.leading != null) ...[
                const SizedBox(width: 10),
                widget.leading!,
              ],
              buildDragSpacer(),
              if (widget.center != null) widget.center!,
              buildDragSpacer(),
              ...widget.trailing,
              const SizedBox(width: 6),
              _CupertinoCaptionButton(
                semanticsLabel: '最小化',
                icon: CupertinoIcons.minus,
                color: fg,
                onPressed: _minimize,
              ),
              _CupertinoCaptionButton(
                semanticsLabel: _isMaximized ? '还原' : '最大化',
                icon: _isMaximized
                    ? CupertinoIcons.square_on_square
                    : CupertinoIcons.square,
                iconSize: _isMaximized ? 13 : 13.5,
                color: fg,
                onPressed: _toggleMaximize,
              ),
              _CupertinoCaptionButton(
                semanticsLabel: '关闭',
                icon: CupertinoIcons.xmark,
                iconSize: 14,
                color: fg,
                isClose: true,
                onPressed: _close,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CupertinoCaptionButton extends StatefulWidget {
  const _CupertinoCaptionButton({
    required this.semanticsLabel,
    required this.icon,
    required this.color,
    required this.onPressed,
    this.iconSize = 15,
    this.isClose = false,
  });

  final String semanticsLabel;
  final IconData icon;
  final Color color;
  final VoidCallback onPressed;
  final double iconSize;
  final bool isClose;

  @override
  State<_CupertinoCaptionButton> createState() =>
      _CupertinoCaptionButtonState();
}

class _CupertinoCaptionButtonState extends State<_CupertinoCaptionButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final hoverBg = widget.isClose
        ? const Color(0xFFFF3B30)
        : widget.color.withValues(alpha: 0.08);
    final iconColor =
        widget.isClose && _hovered ? CupertinoColors.white : widget.color;

    return Semantics(
      button: true,
      label: widget.semanticsLabel,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onPressed,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 110),
            width: 42,
            height: double.infinity,
            color: _hovered ? hoverBg : CupertinoColors.transparent,
            alignment: Alignment.center,
            child: Icon(widget.icon, size: widget.iconSize, color: iconColor),
          ),
        ),
      ),
    );
  }
}

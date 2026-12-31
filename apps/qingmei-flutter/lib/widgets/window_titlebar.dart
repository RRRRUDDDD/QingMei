import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:window_manager/window_manager.dart';

import '../core/theme/qingmei_theme.dart';

/// Returns true only when running as a real Windows desktop app (not widget tests).
bool get isWindowsDesktopRuntime {
  if (kIsWeb) return false;
  if (!Platform.isWindows) return false;
  return !Platform.environment.containsKey('FLUTTER_TEST');
}

/// Native custom frameless titlebar for Windows desktop (used on normal shell,
/// login screen, and fullscreen CBT exam view). Supports window drag, double-click
/// maximize/restore, and minimize / maximize / close controls.
class WindowsTitleBar extends StatefulWidget {
  const WindowsTitleBar({
    super.key,
    this.leading,
    this.center,
    this.trailing = const [],
    this.backgroundColor,
    this.foregroundColor,
    this.height = 48,
    this.forceShowForTest = false,
  });

  final Widget? leading;
  final Widget? center;
  final List<Widget> trailing;
  final Color? backgroundColor;
  final Color? foregroundColor;
  final double height;
  final bool forceShowForTest;

  @override
  State<WindowsTitleBar> createState() => _WindowsTitleBarState();
}

class _WindowsTitleBarState extends State<WindowsTitleBar> {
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

    final cs = Theme.of(context).colorScheme;
    final bg = widget.backgroundColor ?? context.qmColors.canvas;
    final fg = widget.foregroundColor ?? cs.onSurface;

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

    return RepaintBoundary(
      child: Material(
        color: bg,
        child: SizedBox(
          height: widget.height,
          child: Row(
            children: [
              if (widget.leading != null) ...[
                const SizedBox(width: 12),
                widget.leading!,
              ],
              buildDragSpacer(),
              if (widget.center != null) widget.center!,
              buildDragSpacer(),
              ...widget.trailing,
              const SizedBox(width: 6),
              _WindowCaptionButton(
                tooltip: '最小化',
                icon: Icons.remove_rounded,
                color: fg,
                onPressed: _minimize,
              ),
              _WindowCaptionButton(
                tooltip: _isMaximized ? '还原' : '最大化',
                icon: _isMaximized
                    ? Icons.filter_none_rounded
                    : Icons.crop_square_rounded,
                iconSize: _isMaximized ? 15 : 16,
                color: fg,
                onPressed: _toggleMaximize,
              ),
              _WindowCaptionButton(
                tooltip: '关闭',
                icon: Icons.close_rounded,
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

class _WindowCaptionButton extends StatefulWidget {
  const _WindowCaptionButton({
    required this.tooltip,
    required this.icon,
    required this.color,
    required this.onPressed,
    this.iconSize = 18,
    this.isClose = false,
  });

  final String tooltip;
  final IconData icon;
  final Color color;
  final VoidCallback onPressed;
  final double iconSize;
  final bool isClose;

  @override
  State<_WindowCaptionButton> createState() => _WindowCaptionButtonState();
}

class _WindowCaptionButtonState extends State<_WindowCaptionButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final hoverBg = widget.isClose
        ? const Color(0xFFD93025)
        : widget.color.withValues(alpha: 0.08);
    final iconColor = widget.isClose && _hovered ? Colors.white : widget.color;

    return Tooltip(
      message: widget.tooltip,
      waitDuration: const Duration(milliseconds: 500),
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: InkWell(
          onTap: widget.onPressed,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            width: 44,
            height: double.infinity,
            color: _hovered ? hoverBg : Colors.transparent,
            alignment: Alignment.center,
            child: Icon(widget.icon, size: widget.iconSize, color: iconColor),
          ),
        ),
      ),
    );
  }
}

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:go_router/go_router.dart';

import '../../core/models/common_models.dart';
import '../../core/theme/cupertino_theme.dart';

/// Pure Cupertino QingMei brand emblem (zero material_ui dependency).
class CupertinoBrandMark extends StatelessWidget {
  const CupertinoBrandMark({
    super.key,
    this.size = 26,
    this.showLabel = false,
  });

  final double size;
  final bool showLabel;

  @override
  Widget build(BuildContext context) {
    final p = context.qmCupertino;
    final iconWidget = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: CupertinoColors.white,
        borderRadius: BorderRadius.circular(size * 0.24),
        border: Border.all(
          color: p.separator,
          width: QingMeiCupertinoMetrics.hairline,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Image.asset(
        'assets/icons/qingmei_icon.png',
        width: size,
        height: size,
        fit: BoxFit.cover,
        filterQuality: FilterQuality.medium,
        errorBuilder: (_, _, _) => ColoredBox(
          color: p.accent,
          child: Icon(
            CupertinoIcons.book_fill,
            size: size * 0.56,
            color: CupertinoColors.white,
          ),
        ),
      ),
    );

    if (!showLabel) return iconWidget;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        iconWidget,
        const SizedBox(width: 8),
        Text(
          '青梅',
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.2,
            color: p.label,
            decoration: TextDecoration.none,
          ),
        ),
      ],
    );
  }
}

/// Apple HIG grouped card surface (`secondarySystemGroupedBackground` + 12pt radius).
class CupertinoGroupedCard extends StatelessWidget {
  const CupertinoGroupedCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.color,
    this.radius = QingMeiCupertinoMetrics.cardRadius,
    this.onTap,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color? color;
  final double radius;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.qmCupertino;
    final box = Container(
      padding: padding,
      decoration: BoxDecoration(
        color: color ?? p.cardBg,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(
          color: p.separator.withValues(alpha: p.isDark ? 0.55 : 0.45),
          width: QingMeiCupertinoMetrics.hairline,
        ),
      ),
      child: child,
    );

    if (onTap == null) return box;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: box,
    );
  }
}

/// Compact Apple-style uppercase/muted section header above grouped cards.
class CupertinoSectionHeader extends StatelessWidget {
  const CupertinoSectionHeader({
    super.key,
    required this.title,
    this.trailing,
    this.padding = const EdgeInsets.fromLTRB(4, 0, 4, 8),
  });

  final String title;
  final Widget? trailing;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final p = context.qmCupertino;
    return Padding(
      padding: padding,
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: p.secondaryLabel,
                letterSpacing: -0.1,
                decoration: TextDecoration.none,
              ),
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

/// Clean Apple HIG page header for desktop/pad non-sliver pages.
class CupertinoPageHeader extends StatelessWidget {
  const CupertinoPageHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.leadingIcon,
    this.actions = const [],
  });

  final String title;
  final String? subtitle;
  final IconData? leadingIcon;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final p = context.qmCupertino;
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 12,
      runSpacing: 10,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (leadingIcon != null) ...[
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: p.accentTint,
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Icon(leadingIcon, color: p.accent, size: 18),
              ),
              const SizedBox(width: 10),
            ],
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 26,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.5,
                      color: p.label,
                      decoration: TextDecoration.none,
                    ),
                  ),
                  if (subtitle != null && subtitle!.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitle!,
                      style: TextStyle(
                        fontSize: 13,
                        color: p.secondaryLabel,
                        decoration: TextDecoration.none,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
        if (actions.isNotEmpty)
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: actions,
          ),
      ],
    );
  }
}

/// Small tinted pill badge matching Apple HIG status capsules.
class CupertinoPillBadge extends StatelessWidget {
  const CupertinoPillBadge({
    super.key,
    required this.label,
    this.icon,
    this.color,
    this.backgroundColor,
  });

  final String label;
  final IconData? icon;
  final Color? color;
  final Color? backgroundColor;

  @override
  Widget build(BuildContext context) {
    final p = context.qmCupertino;
    final fg = color ?? p.accent;
    final bg = backgroundColor ?? fg.withValues(alpha: p.isDark ? 0.22 : 0.12);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 13, color: fg),
            const SizedBox(width: 4),
          ],
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: fg,
              decoration: TextDecoration.none,
            ),
          ),
        ],
      ),
    );
  }
}

/// Pure Cupertino skeleton + `CupertinoActivityIndicator` loading state.
class CupertinoLoadingView extends StatelessWidget {
  const CupertinoLoadingView({super.key, this.message = '加载中...'});

  final String message;

  @override
  Widget build(BuildContext context) {
    final p = context.qmCupertino;
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (int i = 0; i < 3; i++) ...[
            Container(
              height: i == 0 ? 104 : 70,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: p.cardBg,
                borderRadius: BorderRadius.circular(
                  QingMeiCupertinoMetrics.cardRadius,
                ),
                border: Border.all(
                  color: p.separator.withValues(alpha: 0.4),
                  width: QingMeiCupertinoMetrics.hairline,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Container(
                    height: 13,
                    width: i == 0 ? 200 : 140,
                    decoration: BoxDecoration(
                      color: p.secondaryFill,
                      borderRadius: BorderRadius.circular(6),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Container(
                    height: 10,
                    width: double.infinity,
                    decoration: BoxDecoration(
                      color: p.tertiaryFill,
                      borderRadius: BorderRadius.circular(5),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],
          const SizedBox(height: 10),
          Center(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const CupertinoActivityIndicator(radius: 9),
                const SizedBox(width: 8),
                Text(
                  message,
                  style: TextStyle(
                    fontSize: 13,
                    color: p.secondaryLabel,
                    decoration: TextDecoration.none,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Pure Cupertino centered empty-state view.
class CupertinoEmptyView extends StatelessWidget {
  const CupertinoEmptyView({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.action,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final p = context.qmCupertino;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 60,
                height: 60,
                decoration: BoxDecoration(
                  color: p.tertiaryFill,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Icon(icon, size: 28, color: p.accent),
              ),
              const SizedBox(height: 14),
              Text(
                title,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                  color: p.label,
                  decoration: TextDecoration.none,
                ),
              ),
              if (subtitle != null && subtitle!.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  subtitle!,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 13.5,
                    color: p.secondaryLabel,
                    decoration: TextDecoration.none,
                  ),
                ),
              ],
              if (action != null) ...[
                const SizedBox(height: 16),
                action!,
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Pure Cupertino error & session-expired view.
class CupertinoErrorView extends StatelessWidget {
  const CupertinoErrorView({
    super.key,
    required this.error,
    this.onRetry,
  });

  final Object error;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final isSessionExpired =
        error is ApiErrorDto && (error as ApiErrorDto).sessionExpired;
    final message =
        error is ApiErrorDto ? (error as ApiErrorDto).message : error.toString();

    return CupertinoEmptyView(
      icon: isSessionExpired
          ? CupertinoIcons.lock_fill
          : CupertinoIcons.wifi_exclamationmark,
      title: isSessionExpired ? '请先登录' : '加载失败',
      subtitle: message,
      action: Wrap(
        spacing: 10,
        runSpacing: 10,
        alignment: WrapAlignment.center,
        children: [
          if (isSessionExpired)
            CupertinoButton.filled(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
              onPressed: () {
                String target = '/login';
                try {
                  final currentUri = GoRouterState.of(context).uri.toString();
                  if (currentUri.startsWith('/') &&
                      !currentUri.startsWith('/login')) {
                    target = Uri(
                      path: '/login',
                      queryParameters: {'redirect': currentUri},
                    ).toString();
                  }
                } catch (_) {}
                context.go(target);
              },
              child: const Text('登录', style: TextStyle(fontSize: 14)),
            ),
          if (onRetry != null)
            CupertinoButton.tinted(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
              onPressed: onRetry,
              child: const Text('重试', style: TextStyle(fontSize: 14)),
            ),
        ],
      ),
    );
  }
}

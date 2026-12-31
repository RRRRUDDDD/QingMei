import 'package:cupertino_ui/cupertino_ui.dart';

import '../../core/theme/cupertino_theme.dart';
import '../../core/theme/qingmei_theme.dart';

/// Shows an Apple HIG confirmation dialog using native `CupertinoAlertDialog`.
Future<bool> showCupertinoConfirmDialog({
  required BuildContext context,
  required String title,
  required String content,
  String cancelText = '取消',
  String confirmText = '确定',
  bool isDestructive = false,
}) async {
  final result = await showCupertinoDialog<bool>(
    context: context,
    barrierDismissible: true,
    builder: (ctx) => CupertinoAlertDialog(
      title: Text(title),
      content: Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Text(content),
      ),
      actions: [
        CupertinoDialogAction(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: Text(cancelText),
        ),
        CupertinoDialogAction(
          isDestructiveAction: isDestructive,
          isDefaultAction: !isDestructive,
          onPressed: () => Navigator.of(ctx).pop(true),
          child: Text(confirmText),
        ),
      ],
    ),
  );
  return result == true;
}

/// Adaptive Apple HIG modal:
/// - Phone (`< 600dp`): bottom `CupertinoPopupSurface` sheet with grabber and SafeArea.
/// - Pad / Desktop (`>= 600dp`): centered rounded `CupertinoPopupSurface` dialog.
Future<T?> showCupertinoAdaptiveModal<T>({
  required BuildContext context,
  required String title,
  required WidgetBuilder builder,
  List<Widget> Function(BuildContext ctx)? actionsBuilder,
  double maxDialogWidth = 540,
  double maxHeightFactor = 0.84,
}) {
  final width = MediaQuery.sizeOf(context).width;
  final isPhone = QingMeiBreakpoints.isPhone(width);

  if (isPhone) {
    return showCupertinoModalPopup<T>(
      context: context,
      builder: (ctx) {
        final p = ctx.qmCupertino;
        final actions = actionsBuilder?.call(ctx) ?? const <Widget>[];
        return Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.viewInsetsOf(ctx).bottom,
          ),
          child: CupertinoPopupSurface(
            isSurfacePainted: true,
            child: Container(
              color: p.groupedBg,
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(ctx).height * maxHeightFactor,
              ),
              child: SafeArea(
                top: false,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: Container(
                        width: 36,
                        height: 4.5,
                        margin: const EdgeInsets.only(top: 8, bottom: 6),
                        decoration: BoxDecoration(
                          color: p.tertiaryLabel.withValues(alpha: 0.45),
                          borderRadius: BorderRadius.circular(99),
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(18, 4, 12, 10),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              title,
                              style: TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w600,
                                color: p.label,
                                decoration: TextDecoration.none,
                              ),
                            ),
                          ),
                          CupertinoButton(
                            padding: const EdgeInsets.all(6),
                            minimumSize: const Size(32, 32),
                            onPressed: () => Navigator.of(ctx).pop(),
                            child: Icon(
                              CupertinoIcons.xmark_circle_fill,
                              size: 24,
                              color: p.tertiaryLabel,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Container(
                      height: QingMeiCupertinoMetrics.hairline,
                      color: p.separator,
                    ),
                    Flexible(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(18, 14, 18, 16),
                        child: builder(ctx),
                      ),
                    ),
                    if (actions.isNotEmpty) ...[
                      Container(
                        height: QingMeiCupertinoMetrics.hairline,
                        color: p.separator,
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            for (int i = 0; i < actions.length; i++) ...[
                              if (i > 0) const SizedBox(width: 10),
                              actions[i],
                            ],
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  return showCupertinoDialog<T>(
    context: context,
    barrierDismissible: true,
    builder: (ctx) {
      final p = ctx.qmCupertino;
      final actions = actionsBuilder?.call(ctx) ?? const <Widget>[];
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: maxDialogWidth,
              maxHeight: MediaQuery.sizeOf(ctx).height * maxHeightFactor,
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: CupertinoPopupSurface(
                isSurfacePainted: true,
                child: Container(
                  decoration: BoxDecoration(
                    color: p.cardBg,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: p.separator,
                      width: QingMeiCupertinoMetrics.hairline,
                    ),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 14, 12, 12),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                title,
                                style: TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w600,
                                  color: p.label,
                                  decoration: TextDecoration.none,
                                ),
                              ),
                            ),
                            CupertinoButton(
                              padding: const EdgeInsets.all(4),
                              minimumSize: const Size(30, 30),
                              onPressed: () => Navigator.of(ctx).pop(),
                              child: Icon(
                                CupertinoIcons.xmark_circle_fill,
                                size: 22,
                                color: p.tertiaryLabel,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Container(
                        height: QingMeiCupertinoMetrics.hairline,
                        color: p.separator,
                      ),
                      Flexible(
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.all(20),
                          child: builder(ctx),
                        ),
                      ),
                      if (actions.isNotEmpty) ...[
                        Container(
                          height: QingMeiCupertinoMetrics.hairline,
                          color: p.separator,
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(20, 12, 20, 14),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              for (int i = 0; i < actions.length; i++) ...[
                                if (i > 0) const SizedBox(width: 10),
                                actions[i],
                              ],
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}

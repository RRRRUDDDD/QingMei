import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/common_models.dart';
import '../../core/state/app_providers.dart';

/// Native `CupertinoSlidingSegmentedControl` switcher between 法考 (104) and 法硕 (90).
class CupertinoExamSwitcher extends ConsumerWidget {
  const CupertinoExamSwitcher({super.key, this.compact = false});

  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final active = ref.watch(activeBusinessTypeProvider);
    final padH = compact ? 10.0 : 14.0;
    final padV = compact ? 3.0 : 5.0;
    final fontSize = compact ? 12.0 : 13.0;

    return CupertinoSlidingSegmentedControl<BusinessType>(
      groupValue: active,
      padding: const EdgeInsets.all(2),
      children: {
        BusinessType.fakao: Padding(
          padding: EdgeInsets.symmetric(horizontal: padH, vertical: padV),
          child: Text(
            '法考',
            style: TextStyle(fontSize: fontSize, fontWeight: FontWeight.w600),
          ),
        ),
        BusinessType.fashuo: Padding(
          padding: EdgeInsets.symmetric(horizontal: padH, vertical: padV),
          child: Text(
            '法硕',
            style: TextStyle(fontSize: fontSize, fontWeight: FontWeight.w600),
          ),
        ),
      },
      onValueChanged: (value) {
        if (value == null || value == active) return;
        HapticFeedback.selectionClick();
        ref.read(sessionProvider.notifier).switchBusinessType(value);
      },
    );
  }
}

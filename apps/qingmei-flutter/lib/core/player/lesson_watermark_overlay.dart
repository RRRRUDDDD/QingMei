import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../models/course_models.dart';

/// Pure `package:flutter/widgets.dart` watermark overlay shared by both
/// Material 3 (`LessonPlayerWidget`) and Apple HIG (`CupertinoLessonPlayerWidget`).
///
/// Compliance rules:
/// - Renders watermarks ONLY when `playInfo.saleModel != 0` and watermark text
///   (`waterMarkDto.text` or `'用户${waterMarkDto.phone}'`) is non-empty.
/// - `waterSelfMark == true`: static top-right watermark.
/// - `waterThirdMark == true`: smooth gentle floating/drifting watermark across
///   the video viewport.
/// - Wrapped in [IgnorePointer] so gestures on the video stage are never blocked.
class LessonWatermarkOverlay extends StatefulWidget {
  const LessonWatermarkOverlay({
    super.key,
    required this.playInfo,
    this.enableAnimationInTests = false,
  });

  final LessonPlayInfo playInfo;

  /// Under `FLUTTER_TEST`, continuous repeating drift animations are paused at
  /// their initial floating position by default so `tester.pumpAndSettle()`
  /// never times out. Set to `true` in a dedicated animation test if needed.
  final bool enableAnimationInTests;

  /// Resolves the compliant watermark text for [info], or empty string if none.
  static String resolveWatermarkText(LessonPlayInfo info) {
    final dto = info.waterMarkDto;
    if (dto == null) return '';
    final text = dto.text?.trim() ?? '';
    if (text.isNotEmpty) return text;
    final phone = dto.phone?.trim() ?? '';
    if (phone.isNotEmpty) return '用户$phone';
    final userId = dto.userId?.trim() ?? '';
    if (userId.isNotEmpty) return 'UID:$userId';
    return '';
  }

  @override
  State<LessonWatermarkOverlay> createState() => _LessonWatermarkOverlayState();
}

class _LessonWatermarkOverlayState extends State<LessonWatermarkOverlay>
    with SingleTickerProviderStateMixin {
  AnimationController? _driftController;
  late final Animation<Alignment> _driftAlignment;

  static bool get _isFlutterTestEnv =>
      !kIsWeb && Platform.environment.containsKey('FLUTTER_TEST');

  bool get _shouldShowThirdMark {
    final info = widget.playInfo;
    if (info.saleModel == 0) return false;
    if (!(info.waterMarkDto?.waterThirdMark ?? false)) return false;
    return LessonWatermarkOverlay.resolveWatermarkText(info).isNotEmpty;
  }

  bool get _shouldAnimateDrift =>
      _shouldShowThirdMark &&
      (!_isFlutterTestEnv || widget.enableAnimationInTests);

  @override
  void initState() {
    super.initState();
    final ctrl = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 28),
    );
    _driftController = ctrl;
    _driftAlignment = TweenSequence<Alignment>(<TweenSequenceItem<Alignment>>[
      TweenSequenceItem<Alignment>(
        tween: AlignmentTween(
          begin: const Alignment(-0.62, 0.44),
          end: const Alignment(0.58, -0.36),
        ).chain(CurveTween(curve: Curves.easeInOutSine)),
        weight: 1,
      ),
      TweenSequenceItem<Alignment>(
        tween: AlignmentTween(
          begin: const Alignment(0.58, -0.36),
          end: const Alignment(-0.48, -0.52),
        ).chain(CurveTween(curve: Curves.easeInOutSine)),
        weight: 1,
      ),
      TweenSequenceItem<Alignment>(
        tween: AlignmentTween(
          begin: const Alignment(-0.48, -0.52),
          end: const Alignment(0.64, 0.50),
        ).chain(CurveTween(curve: Curves.easeInOutSine)),
        weight: 1,
      ),
      TweenSequenceItem<Alignment>(
        tween: AlignmentTween(
          begin: const Alignment(0.64, 0.50),
          end: const Alignment(-0.62, 0.44),
        ).chain(CurveTween(curve: Curves.easeInOutSine)),
        weight: 1,
      ),
    ]).animate(ctrl);

    _syncDriftAnimation();
  }

  @override
  void didUpdateWidget(covariant LessonWatermarkOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncDriftAnimation();
  }

  void _syncDriftAnimation() {
    final ctrl = _driftController;
    if (ctrl == null) return;
    if (_shouldAnimateDrift) {
      if (!ctrl.isAnimating) {
        ctrl.repeat();
      }
    } else if (ctrl.isAnimating) {
      ctrl.stop();
    }
  }

  @override
  void dispose() {
    _driftController?.dispose();
    _driftController = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final info = widget.playInfo;
    if (info.saleModel == 0) {
      return const SizedBox.shrink();
    }

    final dto = info.waterMarkDto;
    if (dto == null) {
      return const SizedBox.shrink();
    }

    final text = LessonWatermarkOverlay.resolveWatermarkText(info);
    if (text.isEmpty) {
      return const SizedBox.shrink();
    }

    final showSelf = dto.waterSelfMark;
    final showThird = dto.waterThirdMark;
    if (!showSelf && !showThird) {
      return const SizedBox.shrink();
    }

    final baseOpacity = (dto.opacity != null && dto.opacity! > 0)
        ? dto.opacity!.clamp(0.14, 0.60)
        : 0.30;
    final baseFontSize = (dto.fontSize != null && dto.fontSize! > 0)
        ? dto.fontSize!.toDouble().clamp(10.0, 20.0)
        : 12.5;

    return IgnorePointer(
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          if (showSelf)
            Positioned(
              top: 14,
              right: 16,
              child: Text(
                text,
                key: const ValueKey<String>('lesson_watermark_self'),
                style: TextStyle(
                  fontSize: baseFontSize,
                  fontWeight: FontWeight.w500,
                  color: Color.fromRGBO(255, 255, 255, baseOpacity),
                  decoration: TextDecoration.none,
                  shadows: const <Shadow>[
                    Shadow(
                      color: Color(0x55000000),
                      blurRadius: 3,
                      offset: Offset(0, 1),
                    ),
                  ],
                ),
              ),
            ),
          if (showThird)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
              child: AnimatedBuilder(
                animation: _driftAlignment,
                builder: (context, child) => Align(
                  alignment: _driftAlignment.value,
                  child: child,
                ),
                child: Text(
                  text,
                  key: const ValueKey<String>('lesson_watermark_third'),
                  style: TextStyle(
                    fontSize: (baseFontSize + 1.0).clamp(11.0, 20.0),
                    fontWeight: FontWeight.w500,
                    color: Color.fromRGBO(
                      255,
                      255,
                      255,
                      (baseOpacity * 0.9).clamp(0.12, 0.55),
                    ),
                    decoration: TextDecoration.none,
                    shadows: const <Shadow>[
                      Shadow(
                        color: Color(0x55000000),
                        blurRadius: 3,
                        offset: Offset(0, 1),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

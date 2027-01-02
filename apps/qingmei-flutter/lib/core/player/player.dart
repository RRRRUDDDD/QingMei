/// Shared UI-agnostic `media_kit` / `libmpv` player core for QingMei.
///
/// Safe to import from both Material 3 (`lib/widgets/`, `lib/features/`) and
/// pure Apple HIG Cupertino (`lib/cupertino/`) modules (zero `material.dart` /
/// `material_ui` dependencies).
library;

export 'lesson_media_kit_session.dart';
export 'lesson_watermark_overlay.dart';
export 'player_models.dart';
export 'tencent_vod_resolver.dart';

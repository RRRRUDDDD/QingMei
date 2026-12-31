import 'common_models.dart';
import 'question_models.dart';

/// Strongly-typed Dart DTOs mapping 1-to-1 with `crates/qingmei-shared/src/course.rs`.

enum CourseFilterTab {
  all,
  active,
  expired,
  open;

  String toJson() => name;

  String get label {
    switch (this) {
      case CourseFilterTab.all:
        return '全部课程';
      case CourseFilterTab.active:
        return '学习中';
      case CourseFilterTab.expired:
        return '已过期';
      case CourseFilterTab.open:
        return '公开课';
    }
  }
}

class CourseProductType {
  const CourseProductType({
    required this.id,
    required this.name,
    this.count = 0,
  });

  final String id;
  final String name;
  final int count;

  factory CourseProductType.fromJson(Map<String, dynamic> json) =>
      CourseProductType(
        id: json['id']?.toString() ?? '',
        name: json['name']?.toString() ?? '',
        count: (json['count'] as num?)?.toInt() ?? 0,
      );
}

class OpenCourseFilterChoice {
  const OpenCourseFilterChoice({required this.id, required this.name});

  final String id;
  final String name;

  factory OpenCourseFilterChoice.fromJson(Map<String, dynamic> json) =>
      OpenCourseFilterChoice(
        id: json['id']?.toString() ?? '',
        name: json['name']?.toString() ?? '',
      );
}

class OpenCourseFilterOptions {
  const OpenCourseFilterOptions({
    this.categories = const [],
    this.teachers = const [],
  });

  final List<OpenCourseFilterChoice> categories;
  final List<OpenCourseFilterChoice> teachers;

  factory OpenCourseFilterOptions.fromJson(Map<String, dynamic> json) =>
      OpenCourseFilterOptions(
        categories: (json['categories'] as List<dynamic>? ?? const [])
            .whereType<Map>()
            .map((e) =>
                OpenCourseFilterChoice.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        teachers: (json['teachers'] as List<dynamic>? ?? const [])
            .whereType<Map>()
            .map((e) =>
                OpenCourseFilterChoice.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
      );
}

class CourseSummary {
  const CourseSummary({
    required this.courseId,
    required this.packageId,
    this.specId,
    required this.title,
    this.coverUrl,
    this.teacherNames = const [],
    this.businessType = BusinessType.fakao,
    this.categoryName,
    this.totalLessons = 0,
    this.learnedLessons = 0,
    this.progressPercent = 0,
    this.isExpired = false,
    this.isOpenCourse = false,
    this.expireDate,
    this.lastLessonId,
    this.lastLessonTitle,
  });

  final String courseId;
  final String packageId;
  final String? specId;
  final String title;
  final String? coverUrl;
  final List<String> teacherNames;
  final BusinessType businessType;
  final String? categoryName;
  final int totalLessons;
  final int learnedLessons;
  final double progressPercent;
  final bool isExpired;
  final bool isOpenCourse;
  final String? expireDate;
  final String? lastLessonId;
  final String? lastLessonTitle;

  factory CourseSummary.fromJson(Map<String, dynamic> json) => CourseSummary(
        courseId: json['courseId']?.toString() ?? '',
        packageId: json['packageId']?.toString() ?? '',
        specId: json['specId']?.toString(),
        title: json['title']?.toString() ?? '',
        coverUrl: json['coverUrl'] as String?,
        teacherNames: (json['teacherNames'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList(),
        businessType: BusinessType.fromJson(json['businessType']),
        categoryName: json['categoryName'] as String?,
        totalLessons: (json['totalLessons'] as num?)?.toInt() ?? 0,
        learnedLessons: (json['learnedLessons'] as num?)?.toInt() ?? 0,
        progressPercent: (json['progressPercent'] as num?)?.toDouble() ?? 0,
        isExpired: json['isExpired'] as bool? ?? false,
        isOpenCourse: json['isOpenCourse'] as bool? ?? false,
        expireDate: json['expireDate'] as String?,
        lastLessonId: json['lastLessonId']?.toString(),
        lastLessonTitle: json['lastLessonTitle'] as String?,
      );
}

class OpenCourseQuery {
  const OpenCourseQuery({
    required this.businessType,
    this.categoryId,
    this.teacherId,
    this.pageNum = 1,
    this.pageSize = 20,
  });

  final BusinessType businessType;
  final String? categoryId;
  final String? teacherId;
  final int pageNum;
  final int pageSize;

  Map<String, dynamic> toJson() => {
        'businessType': businessType.toJson(),
        'categoryId': categoryId,
        'teacherId': teacherId,
        'pageNum': pageNum,
        'pageSize': pageSize,
      };
}

class CourseTeacherInfo {
  const CourseTeacherInfo({
    required this.id,
    required this.name,
    this.avatarUrl,
    this.title,
    this.bio,
  });

  final String id;
  final String name;
  final String? avatarUrl;
  final String? title;
  final String? bio;

  factory CourseTeacherInfo.fromJson(Map<String, dynamic> json) => CourseTeacherInfo(
        id: json['id']?.toString() ?? '',
        name: json['name']?.toString() ?? '',
        avatarUrl: json['avatarUrl'] as String?,
        title: json['title'] as String?,
        bio: json['bio'] as String?,
      );
}

class CourseLessonNode {
  const CourseLessonNode({
    required this.lessonId,
    this.videoId,
    this.fileId,
    required this.title,
    this.durationSecs = 0,
    this.learnedSecs = 0,
    this.isLearned = false,
    this.studyStatus = 0,
    this.isLive = false,
    this.hasSubVideo = false,
    this.isSubVideo = false,
    this.hasWare = false,
    this.hasExercise = false,
    this.aiKnowledgeCount = 0,
    this.sortOrder = 0,
  });

  final String lessonId;
  final String? videoId;
  final String? fileId;
  final String title;
  final int durationSecs;
  final int learnedSecs;
  final bool isLearned;
  final int studyStatus;
  final bool isLive;
  final bool hasSubVideo;
  final bool isSubVideo;
  final bool hasWare;
  final bool hasExercise;
  final int aiKnowledgeCount;
  final int sortOrder;

  factory CourseLessonNode.fromJson(Map<String, dynamic> json) => CourseLessonNode(
        lessonId: json['lessonId']?.toString() ?? '',
        videoId: json['videoId']?.toString(),
        fileId: json['fileId']?.toString(),
        title: json['title']?.toString() ?? '',
        durationSecs: (json['durationSecs'] as num?)?.toInt() ?? 0,
        learnedSecs: (json['learnedSecs'] as num?)?.toInt() ?? 0,
        isLearned: json['isLearned'] as bool? ?? false,
        studyStatus: (json['studyStatus'] as num?)?.toInt() ?? 0,
        isLive: json['isLive'] as bool? ?? false,
        hasSubVideo: json['hasSubVideo'] as bool? ?? false,
        isSubVideo: json['isSubVideo'] as bool? ?? false,
        hasWare: json['hasWare'] as bool? ?? false,
        hasExercise: json['hasExercise'] as bool? ?? false,
        aiKnowledgeCount: (json['aiKnowledgeCount'] as num?)?.toInt() ?? 0,
        sortOrder: (json['sortOrder'] as num?)?.toInt() ?? 0,
      );
}

class CourseChapterNode {
  const CourseChapterNode({
    required this.id,
    this.parentId,
    required this.title,
    this.lessonCount = 0,
    this.learnedCount = 0,
    this.children = const [],
    this.lessons = const [],
  });

  final String id;
  final String? parentId;
  final String title;
  final int lessonCount;
  final int learnedCount;
  final List<CourseChapterNode> children;
  final List<CourseLessonNode> lessons;

  factory CourseChapterNode.fromJson(Map<String, dynamic> json) => CourseChapterNode(
        id: json['id']?.toString() ?? '',
        parentId: json['parentId']?.toString(),
        title: json['title']?.toString() ?? '',
        lessonCount: (json['lessonCount'] as num?)?.toInt() ?? 0,
        learnedCount: (json['learnedCount'] as num?)?.toInt() ?? 0,
        children: (json['children'] as List<dynamic>? ?? const [])
            .whereType<Map>()
            .map((e) => CourseChapterNode.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        lessons: (json['lessons'] as List<dynamic>? ?? const [])
            .whereType<Map>()
            .map((e) => CourseLessonNode.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
      );
}

class CoursePackageDetail {
  const CoursePackageDetail({
    required this.packageId,
    required this.courseId,
    this.skuId,
    required this.title,
    this.subtitle,
    this.coverUrl,
    this.introHtml,
    this.learnedRuleDesc,
    this.teachers = const [],
    this.totalLessons = 0,
    this.learnedLessons = 0,
    this.chapters = const [],
  });

  final String packageId;
  final String courseId;
  final String? skuId;
  final String title;
  final String? subtitle;
  final String? coverUrl;
  final String? introHtml;
  final String? learnedRuleDesc;
  final List<CourseTeacherInfo> teachers;
  final int totalLessons;
  final int learnedLessons;
  final List<CourseChapterNode> chapters;

  factory CoursePackageDetail.fromJson(Map<String, dynamic> json) => CoursePackageDetail(
        packageId: json['packageId']?.toString() ?? '',
        courseId: json['courseId']?.toString() ?? '',
        skuId: json['skuId']?.toString(),
        title: json['title']?.toString() ?? '',
        subtitle: json['subtitle'] as String?,
        coverUrl: json['coverUrl'] as String?,
        introHtml: json['introHtml'] as String?,
        learnedRuleDesc: json['learnedRuleDesc'] as String?,
        teachers: (json['teachers'] as List<dynamic>? ?? const [])
            .whereType<Map>()
            .map((e) => CourseTeacherInfo.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        totalLessons: (json['totalLessons'] as num?)?.toInt() ?? 0,
        learnedLessons: (json['learnedLessons'] as num?)?.toInt() ?? 0,
        chapters: (json['chapters'] as List<dynamic>? ?? const [])
            .whereType<Map>()
            .map((e) => CourseChapterNode.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
      );
}

bool _flexBool(dynamic v) {
  if (v is bool) return v;
  if (v is num) return v != 0;
  if (v is String) {
    final s = v.trim().toLowerCase();
    return s == '1' || s == 'true' || s == 'yes';
  }
  return false;
}

class WaterMarkDto {
  const WaterMarkDto({
    this.waterSelfMark = false,
    this.waterThirdMark = false,
    this.text,
    this.phone,
    this.userId,
    this.color,
    this.opacity,
    this.fontSize,
  });

  final bool waterSelfMark;
  final bool waterThirdMark;
  final String? text;
  final String? phone;
  final String? userId;
  final String? color;
  final double? opacity;
  final int? fontSize;

  factory WaterMarkDto.fromJson(Map<String, dynamic> json) => WaterMarkDto(
        waterSelfMark: _flexBool(json['waterSelfMark']),
        waterThirdMark: _flexBool(json['waterThirdMark']),
        text: json['text']?.toString(),
        phone: json['phone']?.toString(),
        userId: json['userId']?.toString(),
        color: json['color']?.toString(),
        opacity: (json['opacity'] as num?)?.toDouble(),
        fontSize: (json['fontSize'] as num?)?.toInt(),
      );
}

class TencentVodSign {
  const TencentVodSign({
    this.appId = '',
    this.t = '',
    this.us = '',
    this.sign = '',
  });

  final String appId;
  final String t;
  final String us;
  final String sign;

  factory TencentVodSign.fromJson(Map<String, dynamic> json) => TencentVodSign(
        appId: json['appId']?.toString() ?? '',
        t: json['t']?.toString() ?? '',
        us: json['us']?.toString() ?? '',
        sign: json['sign']?.toString() ?? '',
      );
}

class LessonPlayInfo {
  const LessonPlayInfo({
    required this.lessonId,
    this.title = '',
    this.appId,
    this.fileId,
    this.videoSign,
    this.psign,
    this.audioPsign,
    this.licenseUrl,
    this.playUrl,
    this.audioUrl,
    this.waterMarkDto,
    this.lastPlayPosition = 0,
    this.durationSecs = 0,
    this.hasBuy = false,
    this.audition = false,
    this.saleModel = 0,
    this.supportsAudioOnly = false,
    this.videoMark = 0,
  });

  final String lessonId;
  final String title;
  final String? appId;
  final String? fileId;
  final TencentVodSign? videoSign;
  final String? psign;
  final String? audioPsign;
  final String? licenseUrl;
  final String? playUrl;
  final String? audioUrl;
  final WaterMarkDto? waterMarkDto;
  final int lastPlayPosition;
  final int durationSecs;
  final bool hasBuy;
  final bool audition;
  final int saleModel;
  final bool supportsAudioOnly;
  final int videoMark;

  bool get isDirectStream =>
      (playUrl != null && playUrl!.trim().isNotEmpty) ||
      (audioUrl != null && audioUrl!.trim().isNotEmpty);

  bool get isEncryptedTencentVod =>
      !isDirectStream && fileId != null && fileId!.isNotEmpty;

  bool get isPlayable => isDirectStream || isEncryptedTencentVod;

  /// Adapts a teacher explanation video signature (`office/tencent/sign`) into a
  /// unified [LessonPlayInfo] so `LessonPlayerWidget` can play it directly in-app.
  factory LessonPlayInfo.fromTeacherVideoSign(
    TeacherVideoSignInfo sign, {
    required String questionId,
  }) {
    final trimmedFileId = sign.fileId.trim();
    final trimmedUrl = sign.videoUrl?.trim();
    final effectiveAppId =
        sign.appId.trim().isNotEmpty ? sign.appId.trim() : '1256142582';
    final hasTencentSign = sign.t.isNotEmpty ||
        sign.us.isNotEmpty ||
        sign.sign.isNotEmpty;

    return LessonPlayInfo(
      lessonId: 'teacher_$questionId',
      title: (sign.title != null && sign.title!.trim().isNotEmpty)
          ? sign.title!.trim()
          : '名师视频解析',
      appId: effectiveAppId,
      fileId: trimmedFileId.isNotEmpty ? trimmedFileId : null,
      videoSign: hasTencentSign
          ? TencentVodSign(
              appId: effectiveAppId,
              t: sign.t,
              us: sign.us,
              sign: sign.sign,
            )
          : null,
      psign: (sign.psign != null && sign.psign!.trim().isNotEmpty)
          ? sign.psign!.trim()
          : null,
      licenseUrl: (sign.licenseUrl != null && sign.licenseUrl!.trim().isNotEmpty)
          ? sign.licenseUrl!.trim()
          : 'https://license.vod2.myqcloud.com/license/v2/1256142582_1/v_cube.license',
      playUrl: (trimmedUrl != null && trimmedUrl.isNotEmpty) ? trimmedUrl : null,
      durationSecs: sign.durationSecs ?? 0,
      hasBuy: true,
    );
  }

  factory LessonPlayInfo.fromJson(Map<String, dynamic> json) => LessonPlayInfo(
        lessonId: json['lessonId']?.toString() ?? '',
        title: json['title']?.toString() ?? '',
        appId: json['appId']?.toString(),
        fileId: json['fileId']?.toString(),
        videoSign: json['videoSign'] is Map
            ? TencentVodSign.fromJson(Map<String, dynamic>.from(json['videoSign'] as Map))
            : null,
        psign: json['psign']?.toString(),
        audioPsign: json['audioPsign']?.toString(),
        licenseUrl: json['licenseUrl']?.toString(),
        playUrl: json['playUrl']?.toString(),
        audioUrl: json['audioUrl']?.toString(),
        waterMarkDto: json['waterMarkDto'] is Map
            ? WaterMarkDto.fromJson(Map<String, dynamic>.from(json['waterMarkDto'] as Map))
            : null,
        lastPlayPosition: (json['lastPlayPosition'] as num?)?.toInt() ?? 0,
        durationSecs: (json['durationSecs'] as num?)?.toInt() ?? 0,
        hasBuy: _flexBool(json['hasBuy']),
        audition: _flexBool(json['audition']),
        saleModel: (json['saleModel'] as num?)?.toInt() ?? 0,
        supportsAudioOnly: _flexBool(json['supportsAudioOnly']),
        videoMark: (json['videoMark'] as num?)?.toInt() ?? 0,
      );
}

class LessonWareItem {
  const LessonWareItem({
    required this.id,
    required this.lessonId,
    required this.title,
    required this.fileUrl,
    this.fileType,
    this.fileSizeBytes,
    this.localCachedPath,
    this.productId,
    this.skuId,
  });

  final String id;
  final String lessonId;
  final String title;
  final String fileUrl;
  final String? fileType;
  final int? fileSizeBytes;
  final String? localCachedPath;
  final String? productId;
  final String? skuId;

  factory LessonWareItem.fromJson(Map<String, dynamic> json) => LessonWareItem(
        id: json['id']?.toString() ?? '',
        lessonId: json['lessonId']?.toString() ?? '',
        title: json['title']?.toString() ?? '',
        fileUrl: json['fileUrl']?.toString() ?? '',
        fileType: json['fileType'] as String?,
        fileSizeBytes: (json['fileSizeBytes'] as num?)?.toInt(),
        localCachedPath: json['localCachedPath'] as String?,
        productId: json['productId']?.toString(),
        skuId: json['skuId']?.toString(),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'lessonId': lessonId,
        'title': title,
        'fileUrl': fileUrl,
        'fileType': fileType,
        'fileSizeBytes': fileSizeBytes,
        'localCachedPath': localCachedPath,
        'productId': productId,
        'skuId': skuId,
      };
}

class AiKnowledgeNode {
  const AiKnowledgeNode({
    required this.id,
    required this.title,
    this.startSecs = 0,
    this.endSecs,
    this.summary,
  });

  final String id;
  final String title;
  final int startSecs;
  final int? endSecs;
  final String? summary;

  factory AiKnowledgeNode.fromJson(Map<String, dynamic> json) => AiKnowledgeNode(
        id: json['id']?.toString() ?? '',
        title: json['title']?.toString() ?? '',
        startSecs: (json['startSecs'] as num?)?.toInt() ?? 0,
        endSecs: (json['endSecs'] as num?)?.toInt(),
        summary: json['summary'] as String?,
      );
}

class AiVideoSummary {
  const AiVideoSummary({
    required this.fileId,
    this.summaryText,
    this.outlineHtml,
    this.knowledgeNodes = const [],
  });

  final String fileId;
  final String? summaryText;
  final String? outlineHtml;
  final List<AiKnowledgeNode> knowledgeNodes;

  factory AiVideoSummary.fromJson(Map<String, dynamic> json) => AiVideoSummary(
        fileId: json['fileId']?.toString() ?? '',
        summaryText: json['summaryText'] as String?,
        outlineHtml: json['outlineHtml'] as String?,
        knowledgeNodes: (json['knowledgeNodes'] as List<dynamic>? ?? const [])
            .whereType<Map>()
            .map((e) => AiKnowledgeNode.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
      );
}

class AfterClassExerciseItem {
  const AfterClassExerciseItem({
    required this.exerciseId,
    required this.lessonId,
    required this.paperId,
    required this.title,
    this.questionCount = 0,
    this.doneCount = 0,
    this.accuracy,
    this.questionTypeId,
    this.answerId,
  });

  final String exerciseId;
  final String lessonId;
  final String paperId;
  final String title;
  final int questionCount;
  final int doneCount;
  final double? accuracy;
  final String? questionTypeId;
  final String? answerId;

  factory AfterClassExerciseItem.fromJson(Map<String, dynamic> json) =>
      AfterClassExerciseItem(
        exerciseId: json['exerciseId']?.toString() ?? '',
        lessonId: json['lessonId']?.toString() ?? '',
        paperId: json['paperId']?.toString() ?? '',
        title: json['title']?.toString() ?? '',
        questionCount: (json['questionCount'] as num?)?.toInt() ?? 0,
        doneCount: (json['doneCount'] as num?)?.toInt() ?? 0,
        accuracy: (json['accuracy'] as num?)?.toDouble(),
        questionTypeId: json['questionTypeId']?.toString(),
        answerId: json['answerId']?.toString(),
      );
}

class CourseNoteItem {
  const CourseNoteItem({
    required this.id,
    required this.courseId,
    this.courseTitle,
    this.specId,
    required this.lessonId,
    this.lessonTitle,
    this.videoPositionSecs,
    required this.content,
    this.updatedAt = '',
  });

  final String id;
  final String courseId;
  final String? courseTitle;
  final String? specId;
  final String lessonId;
  final String? lessonTitle;
  final int? videoPositionSecs;
  final String content;
  final String updatedAt;

  factory CourseNoteItem.fromJson(Map<String, dynamic> json) => CourseNoteItem(
        id: json['id']?.toString() ?? '',
        courseId: json['courseId']?.toString() ?? '',
        courseTitle: json['courseTitle'] as String?,
        specId: json['specId']?.toString(),
        lessonId: json['lessonId']?.toString() ?? '',
        lessonTitle: json['lessonTitle'] as String?,
        videoPositionSecs: (json['videoPositionSecs'] as num?)?.toInt(),
        content: json['content']?.toString() ?? '',
        updatedAt: json['updatedAt']?.toString() ?? '',
      );
}

class SaveCourseNoteRequest {
  const SaveCourseNoteRequest({
    this.noteId,
    required this.courseId,
    this.specId,
    required this.lessonId,
    this.videoPositionSecs,
    required this.content,
  });

  final String? noteId;
  final String courseId;
  final String? specId;
  final String lessonId;
  final int? videoPositionSecs;
  final String content;

  Map<String, dynamic> toJson() => {
        'noteId': noteId,
        'courseId': courseId,
        'specId': specId,
        'lessonId': lessonId,
        'videoPositionSecs': videoPositionSecs,
        'content': content,
      };
}

enum RankPeriod {
  daily,
  weekly,
  monthly,
  total;

  String toJson() => name;

  String get label {
    switch (this) {
      case RankPeriod.daily:
        return '日榜';
      case RankPeriod.weekly:
        return '周榜';
      case RankPeriod.monthly:
        return '月榜';
      case RankPeriod.total:
        return '总榜';
    }
  }
}

class CourseDurationRankEntry {
  const CourseDurationRankEntry({
    required this.rank,
    required this.userId,
    required this.nickname,
    this.avatarUrl,
    this.durationSecs = 0,
    this.isMe = false,
  });

  final int rank;
  final String userId;
  final String nickname;
  final String? avatarUrl;
  final int durationSecs;
  final bool isMe;

  factory CourseDurationRankEntry.fromJson(Map<String, dynamic> json) =>
      CourseDurationRankEntry(
        rank: (json['rank'] as num?)?.toInt() ?? 0,
        userId: json['userId']?.toString() ?? '',
        nickname: json['nickname']?.toString() ?? '',
        avatarUrl: json['avatarUrl'] as String?,
        durationSecs: (json['durationSecs'] as num?)?.toInt() ?? 0,
        isMe: json['isMe'] as bool? ?? false,
      );
}

class CourseDurationRankBoard {
  const CourseDurationRankBoard({
    this.period = RankPeriod.daily,
    this.myRank,
    this.entries = const [],
  });

  final RankPeriod period;
  final CourseDurationRankEntry? myRank;
  final List<CourseDurationRankEntry> entries;

  factory CourseDurationRankBoard.fromJson(Map<String, dynamic> json) =>
      CourseDurationRankBoard(
        period: RankPeriod.values.firstWhere(
          (e) => e.name == json['period'],
          orElse: () => RankPeriod.daily,
        ),
        myRank: json['myRank'] is Map
            ? CourseDurationRankEntry.fromJson(
                Map<String, dynamic>.from(json['myRank'] as Map))
            : null,
        entries: (json['entries'] as List<dynamic>? ?? const [])
            .whereType<Map>()
            .map((e) => CourseDurationRankEntry.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
      );
}

class LessonHeartbeatRequest {
  const LessonHeartbeatRequest({
    required this.lessonId,
    required this.productId,
    this.skuId,
    required this.playPosSecs,
    required this.durationSecs,
    this.playbackRate = 1.0,
    this.isPaused = false,
    this.isEnded = false,
    this.isLive = false,
    this.whetherAudition = false,
    this.viewTimeMs = 60000,
    this.tips,
  });

  final String lessonId;
  final String productId;
  final String? skuId;
  final double playPosSecs;
  final double durationSecs;
  final double playbackRate;
  final bool isPaused;
  final bool isEnded;
  final bool isLive;
  final bool whetherAudition;
  final int viewTimeMs;
  final String? tips;

  Map<String, dynamic> toJson() => {
        'lessonId': lessonId,
        'productId': productId,
        'skuId': skuId,
        'playPosSecs': playPosSecs,
        'durationSecs': durationSecs,
        'playbackRate': playbackRate,
        'isPaused': isPaused,
        'isEnded': isEnded,
        'isLive': isLive,
        'whetherAudition': whetherAudition,
        'viewTimeMs': viewTimeMs,
        'tips': tips,
      };
}

class LiveEntryInfo {
  const LiveEntryInfo({
    required this.serial,
    this.domain,
    required this.entryUrl,
  });

  final String serial;
  final String? domain;
  final String entryUrl;

  factory LiveEntryInfo.fromJson(Map<String, dynamic> json) => LiveEntryInfo(
        serial: json['serial']?.toString() ?? '',
        domain: json['domain'] as String?,
        entryUrl: json['entryUrl']?.toString() ?? '',
      );
}

class DailyQuestionCourseHeader {
  const DailyQuestionCourseHeader({
    required this.productId,
    required this.skuId,
    required this.productName,
    this.skuName,
    this.detailPage,
  });

  final String productId;
  final String skuId;
  final String productName;
  final String? skuName;
  final String? detailPage;

  factory DailyQuestionCourseHeader.fromJson(Map<String, dynamic> json) =>
      DailyQuestionCourseHeader(
        productId: json['productId']?.toString() ?? '',
        skuId: json['skuId']?.toString() ?? '',
        productName: json['productName']?.toString() ?? '',
        skuName: json['skuName'] as String?,
        detailPage: json['detailPage'] as String?,
      );
}

class DailyQuestionItem {
  const DailyQuestionItem({
    required this.id,
    this.questionTimeMs,
    this.questionTime,
    this.questionHtml = '',
    this.referenceAnswerHtml,
    this.answerCount = 0,
    this.isAnswered = false,
  });

  final String id;
  final int? questionTimeMs;
  final String? questionTime;
  final String questionHtml;
  final String? referenceAnswerHtml;
  final int answerCount;
  final bool isAnswered;

  factory DailyQuestionItem.fromJson(Map<String, dynamic> json) =>
      DailyQuestionItem(
        id: json['id']?.toString() ?? '',
        questionTimeMs: (json['questionTimeMs'] as num?)?.toInt(),
        questionTime: json['questionTime']?.toString(),
        questionHtml: json['questionHtml']?.toString() ?? '',
        referenceAnswerHtml: json['referenceAnswerHtml'] as String?,
        answerCount: (json['answerCount'] as num?)?.toInt() ?? 0,
        isAnswered: json['isAnswered'] as bool? ?? false,
      );
}

class DailyQuestionPeerAnswer {
  const DailyQuestionPeerAnswer({
    required this.id,
    required this.nickname,
    this.avatarUrl,
    this.answerTimeMs,
    this.answerTime,
    required this.userAnswer,
    this.isMine = false,
  });

  final String id;
  final String nickname;
  final String? avatarUrl;
  final int? answerTimeMs;
  final String? answerTime;
  final String userAnswer;
  final bool isMine;

  factory DailyQuestionPeerAnswer.fromJson(Map<String, dynamic> json) =>
      DailyQuestionPeerAnswer(
        id: json['id']?.toString() ?? '',
        nickname: json['nickname']?.toString() ?? '',
        avatarUrl: json['avatarUrl'] as String?,
        answerTimeMs: (json['answerTimeMs'] as num?)?.toInt(),
        answerTime: json['answerTime']?.toString(),
        userAnswer: json['userAnswer']?.toString() ?? '',
        isMine: json['isMine'] as bool? ?? false,
      );
}

class DailyQuestionPage {
  const DailyQuestionPage({
    this.header,
    this.today,
    this.past = const PageResult<DailyQuestionItem>(
      records: [],
      total: 0,
      pageNum: 1,
      pageSize: 10,
      hasMore: false,
    ),
  });

  final DailyQuestionCourseHeader? header;
  final DailyQuestionItem? today;
  final PageResult<DailyQuestionItem> past;

  factory DailyQuestionPage.fromJson(Map<String, dynamic> json) =>
      DailyQuestionPage(
        header: json['header'] is Map
            ? DailyQuestionCourseHeader.fromJson(
                Map<String, dynamic>.from(json['header'] as Map))
            : null,
        today: json['today'] is Map
            ? DailyQuestionItem.fromJson(
                Map<String, dynamic>.from(json['today'] as Map))
            : null,
        past: json['past'] is Map
            ? PageResult.fromJson(
                Map<String, dynamic>.from(json['past'] as Map),
                DailyQuestionItem.fromJson,
              )
            : const PageResult<DailyQuestionItem>(
                records: [],
                total: 0,
                pageNum: 1,
                pageSize: 10,
                hasMore: false,
              ),
      );
}

class DailyQuestionDetail {
  const DailyQuestionDetail({
    required this.question,
    this.isBanned = false,
    this.bannedMessage,
    this.myAnswer,
    this.otherAnswers = const [],
  });

  final DailyQuestionItem question;
  final bool isBanned;
  final String? bannedMessage;
  final DailyQuestionPeerAnswer? myAnswer;
  final List<DailyQuestionPeerAnswer> otherAnswers;

  factory DailyQuestionDetail.fromJson(Map<String, dynamic> json) =>
      DailyQuestionDetail(
        question: DailyQuestionItem.fromJson(
          Map<String, dynamic>.from(json['question'] as Map? ?? const {}),
        ),
        isBanned: json['isBanned'] as bool? ?? false,
        bannedMessage: json['bannedMessage'] as String?,
        myAnswer: json['myAnswer'] is Map
            ? DailyQuestionPeerAnswer.fromJson(
                Map<String, dynamic>.from(json['myAnswer'] as Map))
            : null,
        otherAnswers: (json['otherAnswers'] as List<dynamic>? ?? const [])
            .whereType<Map>()
            .map((e) =>
                DailyQuestionPeerAnswer.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
      );
}

class DailyQuestionSubmitRequest {
  const DailyQuestionSubmitRequest({
    required this.questionId,
    required this.productId,
    required this.skuId,
    required this.userAnswer,
  });

  final String questionId;
  final String productId;
  final String skuId;
  final String userAnswer;

  Map<String, dynamic> toJson() => {
        'questionId': questionId,
        'productId': productId,
        'skuId': skuId,
        'userAnswer': userAnswer,
      };
}

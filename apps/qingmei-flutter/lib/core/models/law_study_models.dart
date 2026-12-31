import 'common_models.dart';

/// Strongly-typed Dart DTOs mapping 1-to-1 with `law.rs` and `study.rs`.

class LawVersionInfo {
  const LawVersionInfo({
    this.version = '',
    this.updatedAt,
    this.totalLaws = 0,
    this.totalArticles = 0,
  });

  final String version;
  final String? updatedAt;
  final int totalLaws;
  final int totalArticles;

  factory LawVersionInfo.fromJson(Map<String, dynamic> json) => LawVersionInfo(
        version: json['version']?.toString() ?? '',
        updatedAt: json['updatedAt'] as String?,
        totalLaws: (json['totalLaws'] as num?)?.toInt() ?? 0,
        totalArticles: (json['totalArticles'] as num?)?.toInt() ?? 0,
      );
}

class LawSearchQuery {
  const LawSearchQuery({
    required this.keywords,
    this.lawId,
    this.limit = 50,
    this.offset = 0,
  });

  final String keywords;
  final String? lawId;
  final int limit;
  final int offset;

  Map<String, dynamic> toJson() => {
        'keywords': keywords,
        'lawId': lawId,
        'limit': limit,
        'offset': offset,
      };
}

class LawSearchHit {
  const LawSearchHit({
    required this.articleId,
    required this.lawId,
    required this.lawTitle,
    this.chapterTitle,
    required this.articleNo,
    required this.snippetHtml,
    this.contentHtml = '',
    this.matchedTerms = const [],
    this.rank = 0,
  });

  final String articleId;
  final String lawId;
  final String lawTitle;
  final String? chapterTitle;
  final String articleNo;
  final String snippetHtml;
  final String contentHtml;
  final List<String> matchedTerms;
  final double rank;

  factory LawSearchHit.fromJson(Map<String, dynamic> json) => LawSearchHit(
        articleId: json['articleId']?.toString() ?? '',
        lawId: json['lawId']?.toString() ?? '',
        lawTitle: json['lawTitle']?.toString() ?? '',
        chapterTitle: json['chapterTitle'] as String?,
        articleNo: json['articleNo']?.toString() ?? '',
        snippetHtml: json['snippetHtml']?.toString() ?? '',
        contentHtml: json['contentHtml']?.toString() ?? '',
        matchedTerms: (json['matchedTerms'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList(),
        rank: (json['rank'] as num?)?.toDouble() ?? 0,
      );
}

enum ReciteGraspStatus {
  unlearned,
  notGrasped,
  grasped;

  String toJson() => name;

  static ReciteGraspStatus fromJson(dynamic raw) {
    return ReciteGraspStatus.values.firstWhere(
      (e) => e.name == raw,
      orElse: () => ReciteGraspStatus.unlearned,
    );
  }
}

class ReciteGraspStats {
  const ReciteGraspStats({
    this.totalCards = 0,
    this.graspedCount = 0,
    this.notGraspedCount = 0,
    this.unlearnedCount = 0,
    this.importantCount = 0,
    this.todayReviewed = 0,
  });

  final int totalCards;
  final int graspedCount;
  final int notGraspedCount;
  final int unlearnedCount;
  final int importantCount;
  final int todayReviewed;

  factory ReciteGraspStats.fromJson(Map<String, dynamic> json) => ReciteGraspStats(
        totalCards: (json['totalCards'] as num?)?.toInt() ?? 0,
        graspedCount: (json['graspedCount'] as num?)?.toInt() ?? 0,
        notGraspedCount: (json['notGraspedCount'] as num?)?.toInt() ?? 0,
        unlearnedCount: (json['unlearnedCount'] as num?)?.toInt() ?? 0,
        importantCount: (json['importantCount'] as num?)?.toInt() ?? 0,
        todayReviewed: (json['todayReviewed'] as num?)?.toInt() ?? 0,
      );
}

class ReciteSubjectOption {
  const ReciteSubjectOption({
    required this.id,
    required this.name,
    this.totalCards = 0,
    this.graspedCount = 0,
    this.importantCount = 0,
  });

  final String id;
  final String name;
  final int totalCards;
  final int graspedCount;
  final int importantCount;

  factory ReciteSubjectOption.fromJson(Map<String, dynamic> json) =>
      ReciteSubjectOption(
        id: (json['subjectId'] ?? json['id'] ?? '').toString(),
        name: (json['subjectName'] ?? json['name'] ?? '').toString(),
        totalCards: (json['totalCards'] as num?)?.toInt() ?? 0,
        graspedCount: (json['graspedCount'] as num?)?.toInt() ?? 0,
        importantCount: (json['importantCount'] as num?)?.toInt() ?? 0,
      );
}

class ReciteCardItem {
  const ReciteCardItem({
    required this.id,
    this.answerId,
    this.businessType,
    required this.subjectId,
    required this.subjectName,
    this.chapterName,
    required this.title,
    this.frontHtml = '',
    this.backHtml = '',
    this.keyPoints = const [],
    this.graspStatus = ReciteGraspStatus.unlearned,
    this.isImportant = false,
    this.orderIndex = 0,
  });

  final String id;
  final String? answerId;
  final BusinessType? businessType;
  final String subjectId;
  final String subjectName;
  final String? chapterName;
  final String title;
  final String frontHtml;
  final String backHtml;
  final List<String> keyPoints;
  final ReciteGraspStatus graspStatus;
  final bool isImportant;
  final int orderIndex;

  factory ReciteCardItem.fromJson(Map<String, dynamic> json) => ReciteCardItem(
        id: json['id']?.toString() ?? '',
        answerId: json['answerId']?.toString(),
        businessType: json['businessType'] != null
            ? BusinessType.fromJson(json['businessType'])
            : null,
        subjectId: json['subjectId']?.toString() ?? '',
        subjectName: json['subjectName']?.toString() ?? '',
        chapterName: json['chapterName'] as String?,
        title: json['title']?.toString() ?? '',
        frontHtml: json['frontHtml']?.toString() ?? '',
        backHtml: json['backHtml']?.toString() ?? '',
        keyPoints: (json['keyPoints'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList(),
        graspStatus: ReciteGraspStatus.fromJson(json['graspStatus']),
        isImportant: json['isImportant'] as bool? ?? false,
        orderIndex: (json['orderIndex'] as num?)?.toInt() ?? 0,
      );

  ReciteCardItem copyWith({
    ReciteGraspStatus? graspStatus,
    bool? isImportant,
  }) =>
      ReciteCardItem(
        id: id,
        answerId: answerId,
        businessType: businessType,
        subjectId: subjectId,
        subjectName: subjectName,
        chapterName: chapterName,
        title: title,
        frontHtml: frontHtml,
        backHtml: backHtml,
        keyPoints: keyPoints,
        graspStatus: graspStatus ?? this.graspStatus,
        isImportant: isImportant ?? this.isImportant,
        orderIndex: orderIndex,
      );
}

class UpdateReciteCardStatusRequest {
  const UpdateReciteCardStatusRequest({
    required this.cardId,
    this.graspStatus,
    this.isImportant,
  });

  final String cardId;
  final ReciteGraspStatus? graspStatus;
  final bool? isImportant;

  Map<String, dynamic> toJson() => {
        'cardId': cardId,
        'graspStatus': graspStatus?.toJson(),
        'isImportant': isImportant,
      };
}

enum ScheduleViewMode { week, month }

enum ScheduleStatus {
  learned,
  unlearned,
  pending,
  liveUpcoming;

  static ScheduleStatus fromJson(dynamic raw) {
    return ScheduleStatus.values.firstWhere(
      (e) => e.name == raw,
      orElse: () => ScheduleStatus.unlearned,
    );
  }

  String get label {
    switch (this) {
      case ScheduleStatus.learned:
        return '已学完';
      case ScheduleStatus.unlearned:
        return '未学习';
      case ScheduleStatus.pending:
        return '待安排';
      case ScheduleStatus.liveUpcoming:
        return '待直播';
    }
  }
}

class TodayTaskItem {
  const TodayTaskItem({
    required this.id,
    required this.title,
    this.courseId,
    this.skuId,
    this.courseTitle,
    this.lessonId,
    this.paperId,
    this.practiceAnswerId,
    this.taskType,
    this.status = ScheduleStatus.unlearned,
    this.scheduledTime,
    this.durationSecs,
  });

  final String id;
  final String title;
  final String? courseId;
  final String? skuId;
  final String? courseTitle;
  final String? lessonId;
  final String? paperId;
  final String? practiceAnswerId;
  final String? taskType;
  final ScheduleStatus status;
  final String? scheduledTime;
  final int? durationSecs;

  factory TodayTaskItem.fromJson(Map<String, dynamic> json) => TodayTaskItem(
        id: json['id']?.toString() ?? '',
        title: json['title']?.toString() ?? '',
        courseId: json['courseId']?.toString(),
        skuId: json['skuId']?.toString(),
        courseTitle: json['courseTitle'] as String?,
        lessonId: json['lessonId']?.toString(),
        paperId: json['paperId']?.toString(),
        practiceAnswerId: json['practiceAnswerId']?.toString(),
        taskType: json['taskType'] as String?,
        status: ScheduleStatus.fromJson(json['status']),
        scheduledTime: json['scheduledTime'] as String?,
        durationSecs: (json['durationSecs'] as num?)?.toInt(),
      );
}

class TaskCalendarDay {
  const TaskCalendarDay({
    required this.date,
    this.totalTasks = 0,
    this.completedTasks = 0,
    this.hasLive = false,
    this.status = ScheduleStatus.unlearned,
  });

  final String date;
  final int totalTasks;
  final int completedTasks;
  final bool hasLive;
  final ScheduleStatus status;

  factory TaskCalendarDay.fromJson(Map<String, dynamic> json) => TaskCalendarDay(
        date: json['date']?.toString() ?? '',
        totalTasks: (json['totalTasks'] as num?)?.toInt() ?? 0,
        completedTasks: (json['completedTasks'] as num?)?.toInt() ?? 0,
        hasLive: json['hasLive'] as bool? ?? false,
        status: ScheduleStatus.fromJson(json['status']),
      );
}

class ScheduleItem {
  const ScheduleItem({
    required this.id,
    required this.date,
    this.startTime,
    this.endTime,
    required this.courseId,
    required this.courseTitle,
    this.lessonId,
    required this.lessonTitle,
    this.teacherName,
    this.status = ScheduleStatus.unlearned,
  });

  final String id;
  final String date;
  final String? startTime;
  final String? endTime;
  final String courseId;
  final String courseTitle;
  final String? lessonId;
  final String lessonTitle;
  final String? teacherName;
  final ScheduleStatus status;

  factory ScheduleItem.fromJson(Map<String, dynamic> json) => ScheduleItem(
        id: json['id']?.toString() ?? '',
        date: json['date']?.toString() ?? '',
        startTime: json['startTime'] as String?,
        endTime: json['endTime'] as String?,
        courseId: json['courseId']?.toString() ?? '',
        courseTitle: json['courseTitle']?.toString() ?? '',
        lessonId: json['lessonId']?.toString(),
        lessonTitle: json['lessonTitle']?.toString() ?? '',
        teacherName: json['teacherName'] as String?,
        status: ScheduleStatus.fromJson(json['status']),
      );
}

class ScheduleDayCard {
  const ScheduleDayCard({
    required this.date,
    this.statuses = const [],
    this.items = const [],
  });

  final String date;
  final List<ScheduleStatus> statuses;
  final List<ScheduleItem> items;

  factory ScheduleDayCard.fromJson(Map<String, dynamic> json) => ScheduleDayCard(
        date: json['date']?.toString() ?? '',
        statuses: (json['statuses'] as List<dynamic>? ?? const [])
            .map(ScheduleStatus.fromJson)
            .toList(),
        items: (json['items'] as List<dynamic>? ?? const [])
            .whereType<Map>()
            .map((e) => ScheduleItem.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
      );
}

class WatchHistoryItem {
  const WatchHistoryItem({
    required this.id,
    required this.courseId,
    this.specId,
    required this.courseTitle,
    required this.lessonId,
    required this.lessonTitle,
    this.coverUrl,
    this.lastPlayPosition = 0,
    this.durationSecs = 0,
    this.lastStudyRate,
    this.isExpired = false,
    this.watchedAt = '',
  });

  final String id;
  final String courseId;
  final String? specId;
  final String courseTitle;
  final String lessonId;
  final String lessonTitle;
  final String? coverUrl;
  final int lastPlayPosition;
  final int durationSecs;
  final double? lastStudyRate;
  final bool isExpired;
  final String watchedAt;

  factory WatchHistoryItem.fromJson(Map<String, dynamic> json) => WatchHistoryItem(
        id: json['id']?.toString() ?? '',
        courseId: json['courseId']?.toString() ?? '',
        specId: json['specId']?.toString(),
        courseTitle: json['courseTitle']?.toString() ?? '',
        lessonId: json['lessonId']?.toString() ?? '',
        lessonTitle: json['lessonTitle']?.toString() ?? '',
        coverUrl: json['coverUrl'] as String?,
        lastPlayPosition: (json['lastPlayPosition'] as num?)?.toInt() ?? 0,
        durationSecs: (json['durationSecs'] as num?)?.toInt() ?? 0,
        lastStudyRate: (json['lastStudyRate'] as num?)?.toDouble(),
        isExpired: json['isExpired'] as bool? ?? false,
        watchedAt: json['watchedAt']?.toString() ?? '',
      );
}

class DiagnosticOption {
  const DiagnosticOption({required this.value, required this.label});
  final String value;
  final String label;

  factory DiagnosticOption.fromJson(Map<String, dynamic> json) => DiagnosticOption(
        value: json['value']?.toString() ?? '',
        label: json['label']?.toString() ?? '',
      );
}

class DiagnosticQuestion {
  const DiagnosticQuestion({
    required this.id,
    required this.title,
    this.multiSelect = false,
    this.options = const [],
    this.selectedValues = const [],
  });

  final String id;
  final String title;
  final bool multiSelect;
  final List<DiagnosticOption> options;
  final List<String> selectedValues;

  factory DiagnosticQuestion.fromJson(Map<String, dynamic> json) => DiagnosticQuestion(
        id: json['id']?.toString() ?? '',
        title: json['title']?.toString() ?? '',
        multiSelect: json['multiSelect'] as bool? ?? false,
        options: (json['options'] as List<dynamic>? ?? const [])
            .whereType<Map>()
            .map((e) => DiagnosticOption.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        selectedValues: (json['selectedValues'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList(),
      );
}

class DiagnosticAnswerInput {
  const DiagnosticAnswerInput({required this.questionId, required this.selectedValues});
  final String questionId;
  final List<String> selectedValues;

  Map<String, dynamic> toJson() => {
        'questionId': questionId,
        'selectedValues': selectedValues,
      };
}

class StudyPlanStage {
  const StudyPlanStage({
    required this.stageId,
    required this.name,
    this.startDate,
    this.endDate,
    this.description,
    this.progressPercent = 0,
  });

  final String stageId;
  final String name;
  final String? startDate;
  final String? endDate;
  final String? description;
  final double progressPercent;

  factory StudyPlanStage.fromJson(Map<String, dynamic> json) => StudyPlanStage(
        stageId: json['stageId']?.toString() ?? '',
        name: json['name']?.toString() ?? '',
        startDate: json['startDate'] as String?,
        endDate: json['endDate'] as String?,
        description: json['description'] as String?,
        progressPercent: (json['progressPercent'] as num?)?.toDouble() ?? 0,
      );
}

class StudyPlanSummary {
  const StudyPlanSummary({
    this.hasPlan = false,
    this.planId,
    this.title,
    this.businessType = BusinessType.fakao,
    this.dailyHours,
    this.startDate,
    this.endDate,
    this.summaryHtml,
    this.stages = const [],
  });

  final bool hasPlan;
  final String? planId;
  final String? title;
  final BusinessType businessType;
  final double? dailyHours;
  final String? startDate;
  final String? endDate;
  final String? summaryHtml;
  final List<StudyPlanStage> stages;

  factory StudyPlanSummary.fromJson(Map<String, dynamic> json) => StudyPlanSummary(
        hasPlan: json['hasPlan'] as bool? ?? false,
        planId: json['planId']?.toString(),
        title: json['title'] as String?,
        businessType: BusinessType.fromJson(json['businessType']),
        dailyHours: (json['dailyHours'] as num?)?.toDouble(),
        startDate: json['startDate'] as String?,
        endDate: json['endDate'] as String?,
        summaryHtml: json['summaryHtml'] as String?,
        stages: (json['stages'] as List<dynamic>? ?? const [])
            .whereType<Map>()
            .map((e) => StudyPlanStage.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
      );
}

enum QaTab {
  myQuestions,
  myAnswers,
  collected;

  String toJson() => name;

  String get label {
    switch (this) {
      case QaTab.myQuestions:
        return '我的提问';
      case QaTab.myAnswers:
        return '已回复';
      case QaTab.collected:
        return '我的收藏';
    }
  }
}

class QaSubjectFilter {
  const QaSubjectFilter({
    required this.subjectId,
    required this.subjectName,
    this.businessType = BusinessType.fakao,
  });

  final String subjectId;
  final String subjectName;
  final BusinessType businessType;

  factory QaSubjectFilter.fromJson(Map<String, dynamic> json) => QaSubjectFilter(
        subjectId: json['subjectId']?.toString() ?? '',
        subjectName: json['subjectName']?.toString() ?? '',
        businessType: BusinessType.fromJson(json['businessType']),
      );
}

class QaAnswerItem {
  const QaAnswerItem({
    required this.id,
    required this.authorName,
    this.authorRole,
    required this.contentHtml,
    this.createdAt = '',
  });

  final String id;
  final String authorName;
  final String? authorRole;
  final String contentHtml;
  final String createdAt;

  factory QaAnswerItem.fromJson(Map<String, dynamic> json) => QaAnswerItem(
        id: json['id']?.toString() ?? '',
        authorName: json['authorName']?.toString() ?? '',
        authorRole: json['authorRole'] as String?,
        contentHtml: json['contentHtml']?.toString() ?? '',
        createdAt: json['createdAt']?.toString() ?? '',
      );
}

class QaItem {
  const QaItem({
    required this.id,
    required this.title,
    this.contentHtml = '',
    this.businessType = BusinessType.fakao,
    this.subjectId,
    this.subjectName,
    this.authorName,
    this.createdAt = '',
    this.replyCount = 0,
    this.isCollected = false,
    this.isResolved = false,
    this.isUnread = false,
    this.answers = const [],
  });

  final String id;
  final String title;
  final String contentHtml;
  final BusinessType businessType;
  final String? subjectId;
  final String? subjectName;
  final String? authorName;
  final String createdAt;
  final int replyCount;
  final bool isCollected;
  final bool isResolved;
  final bool isUnread;
  final List<QaAnswerItem> answers;

  factory QaItem.fromJson(Map<String, dynamic> json) => QaItem(
        id: json['id']?.toString() ?? '',
        title: json['title']?.toString() ?? '',
        contentHtml: json['contentHtml']?.toString() ?? '',
        businessType: BusinessType.fromJson(json['businessType']),
        subjectId: json['subjectId']?.toString(),
        subjectName: json['subjectName'] as String?,
        authorName: json['authorName'] as String?,
        createdAt: json['createdAt']?.toString() ?? '',
        replyCount: (json['replyCount'] as num?)?.toInt() ?? 0,
        isCollected: json['isCollected'] as bool? ?? false,
        isResolved: json['isResolved'] as bool? ?? false,
        isUnread: json['isUnread'] as bool? ?? false,
        answers: (json['answers'] as List<dynamic>? ?? const [])
            .whereType<Map>()
            .map((e) => QaAnswerItem.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
      );
}

class QaAskRequest {
  const QaAskRequest({
    required this.businessType,
    required this.subjectId,
    required this.title,
    required this.content,
  });

  final BusinessType businessType;
  final String subjectId;
  final String title;
  final String content;

  Map<String, dynamic> toJson() => {
        'businessType': businessType.toJson(),
        'subjectId': subjectId,
        'title': title,
        'content': content,
      };
}

class QaAnswerRequest {
  const QaAnswerRequest({required this.qaId, required this.content});
  final String qaId;
  final String content;

  Map<String, dynamic> toJson() => {'qaId': qaId, 'content': content};
}

class NoticeGroupSummary {
  const NoticeGroupSummary({
    required this.groupId,
    this.groupType = NoticeGroupType.system,
    required this.title,
    this.unreadCount = 0,
    this.latestPreview,
    this.latestTime,
  });

  final String groupId;
  final NoticeGroupType groupType;
  final String title;
  final int unreadCount;
  final String? latestPreview;
  final String? latestTime;

  factory NoticeGroupSummary.fromJson(Map<String, dynamic> json) =>
      NoticeGroupSummary(
        groupId: json['groupId']?.toString() ?? '',
        groupType: NoticeGroupType.fromJson(json['groupType']),
        title: json['title']?.toString() ?? '',
        unreadCount: (json['unreadCount'] as num?)?.toInt() ?? 0,
        latestPreview: json['latestPreview'] as String?,
        latestTime: json['latestTime'] as String?,
      );
}

class QuizTypeOption {
  const QuizTypeOption({required this.id, required this.name});
  final String id;
  final String name;

  factory QuizTypeOption.fromJson(Map<String, dynamic> json) => QuizTypeOption(
        id: json['id']?.toString() ?? '',
        name: json['name']?.toString() ?? '',
      );
}

class QaUnreadStatus {
  const QaUnreadStatus({this.hasUnread = false, this.unreadCount = 0});
  final bool hasUnread;
  final int unreadCount;

  factory QaUnreadStatus.fromJson(Map<String, dynamic> json) => QaUnreadStatus(
        hasUnread: json['hasUnread'] as bool? ?? false,
        unreadCount: (json['unreadCount'] as num?)?.toInt() ?? 0,
      );
}

enum NoticeGroupType {
  system,
  mockContest,
  other;

  static NoticeGroupType fromJson(dynamic raw) {
    return NoticeGroupType.values.firstWhere(
      (e) => e.name == raw,
      orElse: () => NoticeGroupType.system,
    );
  }
}

class NoticeItem {
  const NoticeItem({
    required this.id,
    this.groupType = NoticeGroupType.system,
    required this.title,
    this.contentHtml = '',
    this.createdAt = '',
    this.isRead = false,
  });

  final String id;
  final NoticeGroupType groupType;
  final String title;
  final String contentHtml;
  final String createdAt;
  final bool isRead;

  factory NoticeItem.fromJson(Map<String, dynamic> json) => NoticeItem(
        id: json['id']?.toString() ?? '',
        groupType: NoticeGroupType.fromJson(json['groupType']),
        title: json['title']?.toString() ?? '',
        contentHtml: json['contentHtml']?.toString() ?? '',
        createdAt: json['createdAt']?.toString() ?? '',
        isRead: json['isRead'] as bool? ?? false,
      );
}

enum QuizCategory {
  classroom,
  subject,
  mockExam,
  dailyCheckin;

  String toJson() => name;

  static QuizCategory fromJson(dynamic raw) {
    return QuizCategory.values.firstWhere(
      (e) => e.name == raw,
      orElse: () => QuizCategory.classroom,
    );
  }

  String get label {
    switch (this) {
      case QuizCategory.classroom:
        return '随堂测试';
      case QuizCategory.subject:
        return '分科测试';
      case QuizCategory.mockExam:
        return '模考大赛';
      case QuizCategory.dailyCheckin:
        return '每日打卡';
    }
  }
}

class QuizSkuOption {
  const QuizSkuOption({required this.skuId, required this.name});
  final String skuId;
  final String name;

  factory QuizSkuOption.fromJson(Map<String, dynamic> json) => QuizSkuOption(
        skuId: json['skuId']?.toString() ?? '',
        name: json['name']?.toString() ?? '',
      );
}

class QuizFilterParams {
  const QuizFilterParams({
    required this.businessType,
    this.category = QuizCategory.classroom,
    this.skuId,
    this.subjectId,
    this.status,
    this.completion,
    this.pageNum = 1,
    this.pageSize = 20,
  });

  final BusinessType businessType;
  final QuizCategory category;
  final String? skuId;
  final String? subjectId;
  final String? status;
  final String? completion;
  final int pageNum;
  final int pageSize;

  Map<String, dynamic> toJson() => {
        'businessType': businessType.toJson(),
        'category': category.toJson(),
        'skuId': skuId,
        'subjectId': subjectId,
        'status': status,
        'completion': completion,
        'pageNum': pageNum,
        'pageSize': pageSize,
      };
}

class QuizItem {
  const QuizItem({
    required this.id,
    this.paperId,
    this.practiceAnswerId,
    this.quizType,
    this.category = QuizCategory.classroom,
    required this.title,
    this.skuName,
    this.subjectName,
    this.status = '',
    this.questionCount = 0,
    this.doneCount = 0,
    this.score,
    this.maxScore,
    this.startTime,
    this.endTime,
    this.canExportCheckin = false,
  });

  final String id;
  final String? paperId;
  final String? practiceAnswerId;
  final String? quizType;
  final QuizCategory category;
  final String title;
  final String? skuName;
  final String? subjectName;
  final String status;
  final int questionCount;
  final int doneCount;
  final double? score;
  final double? maxScore;
  final String? startTime;
  final String? endTime;
  final bool canExportCheckin;

  factory QuizItem.fromJson(Map<String, dynamic> json) => QuizItem(
        id: json['id']?.toString() ?? '',
        paperId: json['paperId']?.toString(),
        practiceAnswerId: json['practiceAnswerId']?.toString(),
        quizType: json['quizType']?.toString(),
        category: QuizCategory.fromJson(json['category']),
        title: json['title']?.toString() ?? '',
        skuName: json['skuName'] as String?,
        subjectName: json['subjectName'] as String?,
        status: json['status']?.toString() ?? '',
        questionCount: (json['questionCount'] as num?)?.toInt() ?? 0,
        doneCount: (json['doneCount'] as num?)?.toInt() ?? 0,
        score: (json['score'] as num?)?.toDouble(),
        maxScore: (json['maxScore'] as num?)?.toDouble(),
        startTime: json['startTime'] as String?,
        endTime: json['endTime'] as String?,
        canExportCheckin: json['canExportCheckin'] as bool? ?? false,
      );
}

class ExperienceCategoryTab {
  const ExperienceCategoryTab({
    required this.id,
    required this.name,
    this.code,
    this.sortOrder = 0,
  });

  final String id;
  final String name;
  final String? code;
  final int sortOrder;

  factory ExperienceCategoryTab.fromJson(Map<String, dynamic> json) =>
      ExperienceCategoryTab(
        id: json['id']?.toString() ?? '',
        name: json['name']?.toString() ?? '',
        code: json['code'] as String?,
        sortOrder: (json['sortOrder'] as num?)?.toInt() ?? 0,
      );
}

class ExperiencePostSummary {
  const ExperiencePostSummary({
    required this.id,
    required this.title,
    this.summary,
    this.categoryId,
    this.categoryName,
    this.categoryNames = const [],
    this.authorName,
    this.authorAvatar,
    this.objectiveScore,
    this.subjectiveScore,
    this.scoreBadge,
    this.examYear,
    this.readCount = 0,
    this.likeCount = 0,
    this.viewsDisplay,
    this.likesDisplay,
    this.isLiked = false,
    this.coverUrl,
    this.publishedAt,
  });

  final String id;
  final String title;
  final String? summary;
  final String? categoryId;
  final String? categoryName;
  final List<String> categoryNames;
  final String? authorName;
  final String? authorAvatar;
  final String? objectiveScore;
  final String? subjectiveScore;
  final String? scoreBadge;
  final String? examYear;
  final int readCount;
  final int likeCount;
  final String? viewsDisplay;
  final String? likesDisplay;
  final bool isLiked;
  final String? coverUrl;
  final String? publishedAt;

  factory ExperiencePostSummary.fromJson(Map<String, dynamic> json) =>
      ExperiencePostSummary(
        id: json['id']?.toString() ?? '',
        title: json['title']?.toString() ?? '',
        summary: json['summary'] as String?,
        categoryId: json['categoryId']?.toString(),
        categoryName: json['categoryName'] as String?,
        categoryNames: (json['categoryNames'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList(),
        authorName: json['authorName'] as String?,
        authorAvatar: json['authorAvatar'] as String?,
        objectiveScore: json['objectiveScore'] as String?,
        subjectiveScore: json['subjectiveScore'] as String?,
        scoreBadge: json['scoreBadge'] as String?,
        examYear: json['examYear']?.toString(),
        readCount: (json['readCount'] as num?)?.toInt() ?? 0,
        likeCount: (json['likeCount'] as num?)?.toInt() ?? 0,
        viewsDisplay: json['viewsDisplay'] as String?,
        likesDisplay: json['likesDisplay'] as String?,
        isLiked: json['isLiked'] as bool? ?? false,
        coverUrl: json['coverUrl'] as String?,
        publishedAt: json['publishedAt']?.toString(),
      );
}

class ExperiencePostDetail {
  const ExperiencePostDetail({
    required this.summary,
    this.contentHtml = '',
    this.tags = const [],
  });

  final ExperiencePostSummary summary;
  final String contentHtml;
  final List<String> tags;

  factory ExperiencePostDetail.fromJson(Map<String, dynamic> json) =>
      ExperiencePostDetail(
        summary: ExperiencePostSummary.fromJson(
          Map<String, dynamic>.from(json['summary'] as Map? ?? const {}),
        ),
        contentHtml: json['contentHtml']?.toString() ?? '',
        tags: (json['tags'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList(),
      );
}

class NewsCategory {
  const NewsCategory({required this.id, required this.name, this.sortOrder = 0});
  final String id;
  final String name;
  final int sortOrder;

  factory NewsCategory.fromJson(Map<String, dynamic> json) => NewsCategory(
        id: json['id']?.toString() ?? '',
        name: json['name']?.toString() ?? '',
        sortOrder: (json['sortOrder'] as num?)?.toInt() ?? 0,
      );
}

class NewsSummary {
  const NewsSummary({
    required this.id,
    this.categoryId,
    this.categoryName,
    required this.title,
    this.summary,
    this.coverUrl,
    this.readCount = 0,
    this.publishedAt,
    this.tags = const [],
  });

  final String id;
  final String? categoryId;
  final String? categoryName;
  final String title;
  final String? summary;
  final String? coverUrl;
  final int readCount;
  final String? publishedAt;
  final List<String> tags;

  factory NewsSummary.fromJson(Map<String, dynamic> json) => NewsSummary(
        id: json['id']?.toString() ?? '',
        categoryId: json['categoryId']?.toString(),
        categoryName: json['categoryName'] as String?,
        title: json['title']?.toString() ?? '',
        summary: json['summary'] as String?,
        coverUrl: json['coverUrl'] as String?,
        readCount: (json['readCount'] as num?)?.toInt() ?? 0,
        publishedAt: json['publishedAt']?.toString(),
        tags: (json['tags'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList(),
      );
}

class NewsDetail {
  const NewsDetail({
    required this.summary,
    this.contentHtml = '',
    this.source,
    this.author,
  });

  final NewsSummary summary;
  final String contentHtml;
  final String? source;
  final String? author;

  factory NewsDetail.fromJson(Map<String, dynamic> json) => NewsDetail(
        summary: NewsSummary.fromJson(
          Map<String, dynamic>.from(json['summary'] as Map? ?? const {}),
        ),
        contentHtml: json['contentHtml']?.toString() ?? '',
        source: json['source'] as String?,
        author: json['author'] as String?,
      );
}

class HotTagItem {
  const HotTagItem({this.id, required this.name, this.count});
  final String? id;
  final String name;
  final int? count;

  factory HotTagItem.fromJson(Map<String, dynamic> json) => HotTagItem(
        id: json['id']?.toString(),
        name: json['name']?.toString() ?? '',
        count: (json['count'] as num?)?.toInt(),
      );
}

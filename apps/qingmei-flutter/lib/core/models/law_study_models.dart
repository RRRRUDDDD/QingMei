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

class LawTreeNode {
  const LawTreeNode({
    required this.id,
    this.parentId,
    required this.title,
    this.category,
    this.nodeType = 0,
    this.articleCount = 0,
    this.children = const [],
  });

  final String id;
  final String? parentId;
  final String title;
  final String? category;
  final int nodeType;
  final int articleCount;
  final List<LawTreeNode> children;

  factory LawTreeNode.fromJson(Map<String, dynamic> json) => LawTreeNode(
        id: json['id']?.toString() ?? '',
        parentId: json['parentId']?.toString(),
        title: json['title']?.toString() ?? '',
        category: json['category'] as String?,
        nodeType: (json['nodeType'] as num?)?.toInt() ?? 0,
        articleCount: (json['articleCount'] as num?)?.toInt() ?? 0,
        children: (json['children'] as List<dynamic>? ?? const [])
            .whereType<Map>()
            .map((e) => LawTreeNode.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
      );
}

class LawArticle {
  const LawArticle({
    required this.id,
    required this.lawId,
    required this.lawTitle,
    this.chapterTitle,
    required this.articleNo,
    this.title,
    required this.content,
    this.contentHtml,
    this.sortOrder = 0,
  });

  final String id;
  final String lawId;
  final String lawTitle;
  final String? chapterTitle;
  final String articleNo;
  final String? title;
  final String content;
  final String? contentHtml;
  final int sortOrder;

  factory LawArticle.fromJson(Map<String, dynamic> json) => LawArticle(
        id: json['id']?.toString() ?? '',
        lawId: json['lawId']?.toString() ?? '',
        lawTitle: json['lawTitle']?.toString() ?? '',
        chapterTitle: json['chapterTitle'] as String?,
        articleNo: json['articleNo']?.toString() ?? '',
        title: json['title'] as String?,
        content: json['content']?.toString() ?? '',
        contentHtml: json['contentHtml'] as String?,
        sortOrder: (json['sortOrder'] as num?)?.toInt() ?? 0,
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
    this.weekTrend = const [],
  });

  final int totalCards;
  final int graspedCount;
  final int notGraspedCount;
  final int unlearnedCount;
  final int importantCount;
  final int todayReviewed;
  final List<int> weekTrend;

  factory ReciteGraspStats.fromJson(Map<String, dynamic> json) => ReciteGraspStats(
        totalCards: (json['totalCards'] as num?)?.toInt() ?? 0,
        graspedCount: (json['graspedCount'] as num?)?.toInt() ?? 0,
        notGraspedCount: (json['notGraspedCount'] as num?)?.toInt() ?? 0,
        unlearnedCount: (json['unlearnedCount'] as num?)?.toInt() ?? 0,
        importantCount: (json['importantCount'] as num?)?.toInt() ?? 0,
        todayReviewed: (json['todayReviewed'] as num?)?.toInt() ?? 0,
        weekTrend: (json['weekTrend'] as List<dynamic>? ?? const [])
            .map((e) => (e as num?)?.toInt() ?? 0)
            .toList(),
      );
}

class ReciteSubjectOption {
  const ReciteSubjectOption({
    required this.id,
    required this.name,
    this.questionTypeId,
    this.totalCards = 0,
    this.graspedCount = 0,
    this.importantCount = 0,
    this.children = const [],
  });

  final String id;
  final String name;
  final String? questionTypeId;
  final int totalCards;
  final int graspedCount;
  final int importantCount;
  final List<ReciteSubjectOption> children;

  factory ReciteSubjectOption.fromJson(Map<String, dynamic> json) =>
      ReciteSubjectOption(
        id: (json['subjectId'] ?? json['id'] ?? '').toString(),
        name: (json['subjectName'] ?? json['name'] ?? '').toString(),
        questionTypeId: json['questionTypeId']?.toString(),
        totalCards: (json['totalCards'] as num?)?.toInt() ?? 0,
        graspedCount: (json['graspedCount'] as num?)?.toInt() ?? 0,
        importantCount: (json['importantCount'] as num?)?.toInt() ?? 0,
        children: (json['children'] as List<dynamic>? ?? const [])
            .whereType<Map>()
            .map((e) =>
                ReciteSubjectOption.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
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
    this.taskDateMs,
    this.dayNum = 0,
    this.inCurrentMonth = true,
    this.taskStatus = 0,
    this.totalTasks = 0,
    this.completedTasks = 0,
    this.hasLive = false,
    this.status = ScheduleStatus.unlearned,
  });

  final String date;
  final int? taskDateMs;
  final int dayNum;
  final bool inCurrentMonth;
  /// 1=未开始, 2=未打卡, 3=已打卡, 4=已补卡
  final int taskStatus;
  final int totalTasks;
  final int completedTasks;
  final bool hasLive;
  final ScheduleStatus status;

  String get taskStatusLabel {
    switch (taskStatus) {
      case 1:
        return '未开始';
      case 2:
        return '未打卡';
      case 3:
        return '已打卡';
      case 4:
        return '已补卡';
      default:
        return completedTasks > 0
            ? '已完成'
            : (totalTasks > 0 ? '待完成' : '无任务');
    }
  }

  factory TaskCalendarDay.fromJson(Map<String, dynamic> json) => TaskCalendarDay(
        date: json['date']?.toString() ?? '',
        taskDateMs: (json['taskDateMs'] as num?)?.toInt(),
        dayNum: (json['dayNum'] as num?)?.toInt() ?? 0,
        inCurrentMonth: json['inCurrentMonth'] as bool? ?? true,
        taskStatus: (json['taskStatus'] as num?)?.toInt() ?? 0,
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
    this.parentId,
    required this.authorName,
    this.authorRole,
    this.roleCode = 0,
    this.actionFlag = 0,
    this.teacherId,
    this.isBest = false,
    this.showComment = 3,
    required this.contentHtml,
    this.iconList = const [],
    this.createdAt = '',
  });

  final String id;
  final String? parentId;
  final String authorName;
  final String? authorRole;
  final int roleCode;
  final int actionFlag;
  final String? teacherId;
  final bool isBest;
  final int showComment;
  final String contentHtml;
  final List<String> iconList;
  final String createdAt;

  bool get isTeacher => roleCode == 3 || (authorRole?.contains('师') ?? false);
  bool get isFollowUp => actionFlag == 1;
  bool get canRate => showComment == 0 || showComment == 1;
  bool get alreadyRated => showComment == 2;

  factory QaAnswerItem.fromJson(Map<String, dynamic> json) => QaAnswerItem(
        id: json['id']?.toString() ?? '',
        parentId: json['parentId']?.toString(),
        authorName: json['authorName']?.toString() ?? '',
        authorRole: json['authorRole'] as String?,
        roleCode: (json['roleCode'] as num?)?.toInt() ?? 0,
        actionFlag: (json['actionFlag'] as num?)?.toInt() ?? 0,
        teacherId: json['teacherId']?.toString(),
        isBest: json['isBest'] as bool? ?? false,
        showComment: (json['showComment'] as num?)?.toInt() ?? 3,
        contentHtml: json['contentHtml']?.toString() ?? '',
        iconList: (json['iconList'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList(),
        createdAt: json['createdAt']?.toString() ?? '',
      );
}

class QaItem {
  const QaItem({
    required this.id,
    this.priId,
    this.productId,
    this.skuId,
    this.lessonId,
    this.productName,
    this.categoryId,
    required this.title,
    this.contentHtml = '',
    this.iconList = const [],
    this.businessType = BusinessType.fakao,
    this.subjectId,
    this.subjectName,
    this.authorName,
    this.createdAt = '',
    this.replyCount = 0,
    this.isCollected = false,
    this.isResolved = false,
    this.isClosed = false,
    this.isFeatured = false,
    this.isUnread = false,
    this.answers = const [],
  });

  final String id;
  final String? priId;
  final String? productId;
  final String? skuId;
  final String? lessonId;
  final String? productName;
  final int? categoryId;
  final String title;
  final String contentHtml;
  final List<String> iconList;
  final BusinessType businessType;
  final String? subjectId;
  final String? subjectName;
  final String? authorName;
  final String createdAt;
  final int replyCount;
  final bool isCollected;
  final bool isResolved;
  final bool isClosed;
  final bool isFeatured;
  final bool isUnread;
  final List<QaAnswerItem> answers;

  QaItem copyWith({
    bool? isCollected,
    bool? isClosed,
    bool? isUnread,
    int? replyCount,
    String? contentHtml,
    List<QaAnswerItem>? answers,
  }) =>
      QaItem(
        id: id,
        priId: priId,
        productId: productId,
        skuId: skuId,
        lessonId: lessonId,
        productName: productName,
        categoryId: categoryId,
        title: title,
        contentHtml: contentHtml ?? this.contentHtml,
        iconList: iconList,
        businessType: businessType,
        subjectId: subjectId,
        subjectName: subjectName,
        authorName: authorName,
        createdAt: createdAt,
        replyCount: replyCount ?? this.replyCount,
        isCollected: isCollected ?? this.isCollected,
        isResolved: isResolved,
        isClosed: isClosed ?? this.isClosed,
        isFeatured: isFeatured,
        isUnread: isUnread ?? this.isUnread,
        answers: answers ?? this.answers,
      );

  factory QaItem.fromJson(Map<String, dynamic> json) => QaItem(
        id: json['id']?.toString() ?? '',
        priId: json['priId']?.toString(),
        productId: json['productId']?.toString(),
        skuId: json['skuId']?.toString(),
        lessonId: json['lessonId']?.toString(),
        productName: json['productName'] as String?,
        categoryId: (json['categoryId'] as num?)?.toInt(),
        title: json['title']?.toString() ?? '',
        contentHtml: json['contentHtml']?.toString() ?? '',
        iconList: (json['iconList'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList(),
        businessType: BusinessType.fromJson(json['businessType']),
        subjectId: json['subjectId']?.toString(),
        subjectName: json['subjectName'] as String?,
        authorName: json['authorName'] as String?,
        createdAt: json['createdAt']?.toString() ?? '',
        replyCount: (json['replyCount'] as num?)?.toInt() ?? 0,
        isCollected: json['isCollected'] as bool? ?? false,
        isResolved: json['isResolved'] as bool? ?? false,
        isClosed: json['isClosed'] as bool? ?? false,
        isFeatured: json['isFeatured'] as bool? ?? false,
        isUnread: json['isUnread'] as bool? ?? false,
        answers: (json['answers'] as List<dynamic>? ?? const [])
            .whereType<Map>()
            .map((e) => QaAnswerItem.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
      );
}

class QaThreadDetail {
  const QaThreadDetail({
    required this.parent,
    this.replies = const [],
    this.total = 0,
    this.hasMore = false,
    this.btnStyle = 3,
    this.showButton = true,
    this.isClosed = false,
    this.isBanned = false,
    this.thankMessages = const [],
  });

  final QaItem parent;
  final List<QaAnswerItem> replies;
  final int total;
  final bool hasMore;
  final int btnStyle;
  final bool showButton;
  final bool isClosed;
  final bool isBanned;
  final List<String> thankMessages;

  bool get isFollowUpMode => btnStyle == 3;

  factory QaThreadDetail.fromJson(Map<String, dynamic> json) => QaThreadDetail(
        parent: QaItem.fromJson(
          Map<String, dynamic>.from(json['parent'] as Map? ?? const {}),
        ),
        replies: (json['replies'] as List<dynamic>? ?? const [])
            .whereType<Map>()
            .map((e) => QaAnswerItem.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        total: (json['total'] as num?)?.toInt() ?? 0,
        hasMore: json['hasMore'] as bool? ?? false,
        btnStyle: (json['btnStyle'] as num?)?.toInt() ?? 3,
        showButton: json['showButton'] as bool? ?? true,
        isClosed: json['isClosed'] as bool? ?? false,
        isBanned: json['isBanned'] as bool? ?? false,
        thankMessages: (json['thankMessages'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList(),
      );
}

class QaUnansweredCheck {
  const QaUnansweredCheck({
    this.qaClosed = false,
    this.hasUnanswered = false,
    this.latestUnansweredId,
    this.latestUnansweredText,
    this.latestUnansweredIcons = const [],
    this.isFollowUp = false,
  });

  final bool qaClosed;
  final bool hasUnanswered;
  final String? latestUnansweredId;
  final String? latestUnansweredText;
  final List<String> latestUnansweredIcons;
  final bool isFollowUp;

  factory QaUnansweredCheck.fromJson(Map<String, dynamic> json) =>
      QaUnansweredCheck(
        qaClosed: json['qaClosed'] as bool? ?? false,
        hasUnanswered: json['hasUnanswered'] as bool? ?? false,
        latestUnansweredId: json['latestUnansweredId']?.toString(),
        latestUnansweredText: json['latestUnansweredText'] as String?,
        latestUnansweredIcons:
            (json['latestUnansweredIcons'] as List<dynamic>? ?? const [])
                .map((e) => e.toString())
                .toList(),
        isFollowUp: json['isFollowUp'] as bool? ?? false,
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

class QaModifyRequest {
  const QaModifyRequest({
    required this.qaId,
    this.productId,
    required this.content,
    this.iconList = const [],
  });

  final String qaId;
  final String? productId;
  final String content;
  final List<String> iconList;

  Map<String, dynamic> toJson() => {
        'qaId': qaId,
        'productId': ?productId,
        'content': content,
        'iconList': iconList,
      };
}

class QaReviewConfig {
  const QaReviewConfig({
    this.configId = '',
    this.description,
    this.dimensions = const [],
  });

  final String configId;
  final String? description;
  final List<String> dimensions;

  factory QaReviewConfig.fromJson(Map<String, dynamic> json) => QaReviewConfig(
        configId: json['configId']?.toString() ?? '',
        description: json['description'] as String?,
        dimensions: (json['dimensions'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList(),
      );
}

class QaReviewDimensionScore {
  const QaReviewDimensionScore({required this.key, required this.value});
  final String key;
  final int value;

  Map<String, dynamic> toJson() => {'key': key, 'value': value};
}

class QaReviewSubmitRequest {
  const QaReviewSubmitRequest({
    required this.answerId,
    required this.parentId,
    required this.configId,
    this.teacherId,
    this.productId,
    required this.businessType,
    this.desc = '',
    this.dimensions = const [],
  });

  final String answerId;
  final String parentId;
  final String configId;
  final String? teacherId;
  final String? productId;
  final BusinessType businessType;
  final String desc;
  final List<QaReviewDimensionScore> dimensions;

  Map<String, dynamic> toJson() => {
        'answerId': answerId,
        'parentId': parentId,
        'configId': configId,
        'teacherId': ?teacherId,
        'productId': ?productId,
        'businessType': businessType.toJson(),
        'desc': desc,
        'dimensions': dimensions.map((e) => e.toJson()).toList(),
      };
}

class QaThankCloseRequest {
  const QaThankCloseRequest({
    required this.qaId,
    this.thankTexts = const [],
  });

  final String qaId;
  final List<String> thankTexts;

  Map<String, dynamic> toJson() => {
        'qaId': qaId,
        'thankTexts': thankTexts,
      };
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
  const QuizSkuOption({
    required this.skuId,
    this.productId,
    required this.name,
  });

  final String skuId;
  final String? productId;
  final String name;

  factory QuizSkuOption.fromJson(Map<String, dynamic> json) => QuizSkuOption(
        skuId: json['skuId']?.toString() ?? '',
        productId: json['productId']?.toString(),
        name: json['name']?.toString() ?? '',
      );
}

class QuizSubjectOption {
  const QuizSubjectOption({required this.id, required this.name});
  final String id;
  final String name;

  factory QuizSubjectOption.fromJson(Map<String, dynamic> json) =>
      QuizSubjectOption(
        id: json['id']?.toString() ?? '',
        name: json['name']?.toString() ?? '',
      );
}

class QuizTaskStatusOption {
  const QuizTaskStatusOption({required this.status, required this.label});
  final String status;
  final String label;

  factory QuizTaskStatusOption.fromJson(Map<String, dynamic> json) =>
      QuizTaskStatusOption(
        status: json['status']?.toString() ?? '',
        label: json['label']?.toString() ?? '',
      );
}

class QuizTaskStartResult {
  const QuizTaskStartResult({
    this.code = 1,
    this.message,
    this.answerStatus = 0,
    this.practiceAnswerId,
    this.resultPracticeAnswerId,
    this.questionSetId,
    this.practiceId,
    this.skuId,
    this.businessTypeId,
    this.isContinue = false,
  });

  final int code;
  final String? message;
  final int answerStatus;
  final String? practiceAnswerId;
  final String? resultPracticeAnswerId;
  final String? questionSetId;
  final String? practiceId;
  final String? skuId;
  final int? businessTypeId;
  final bool isContinue;

  factory QuizTaskStartResult.fromJson(Map<String, dynamic> json) =>
      QuizTaskStartResult(
        code: (json['code'] as num?)?.toInt() ?? 1,
        message: json['message'] as String?,
        answerStatus: (json['answerStatus'] as num?)?.toInt() ?? 0,
        practiceAnswerId: json['practiceAnswerId']?.toString(),
        resultPracticeAnswerId: json['resultPracticeAnswerId']?.toString(),
        questionSetId: json['questionSetId']?.toString(),
        practiceId: json['practiceId']?.toString(),
        skuId: json['skuId']?.toString(),
        businessTypeId: (json['businessTypeId'] as num?)?.toInt(),
        isContinue: json['isContinue'] as bool? ?? false,
      );
}

enum QuizBookSection {
  wrong,
  collected,
  notes,
  history;

  String toJson() => name;

  String get label {
    switch (this) {
      case QuizBookSection.wrong:
        return '专属错题';
      case QuizBookSection.collected:
        return '专属收藏';
      case QuizBookSection.notes:
        return '专属笔记';
      case QuizBookSection.history:
        return '做题记录';
    }
  }
}

enum QuizBookGroupMode {
  byTestPaper,
  byDate,
  bySingleQuestion;

  String toJson() => name;

  String get label {
    switch (this) {
      case QuizBookGroupMode.byTestPaper:
        return '按试卷';
      case QuizBookGroupMode.byDate:
        return '按日期';
      case QuizBookGroupMode.bySingleQuestion:
        return '按试题';
    }
  }
}

class QuizBookRecordItem {
  const QuizBookRecordItem({
    required this.id,
    required this.title,
    this.subtitle,
    this.dateLabel,
    this.questionId,
    this.paperId,
    this.practiceAnswerId,
    this.subjectName,
    this.skuName,
    this.questionCount = 0,
    this.wrongCount = 0,
    this.doneCount = 0,
    this.score,
    this.contentHtml,
    this.noteText,
    this.createdAt,
  });

  final String id;
  final String title;
  final String? subtitle;
  final String? dateLabel;
  final String? questionId;
  final String? paperId;
  final String? practiceAnswerId;
  final String? subjectName;
  final String? skuName;
  final int questionCount;
  final int wrongCount;
  final int doneCount;
  final double? score;
  final String? contentHtml;
  final String? noteText;
  final String? createdAt;

  factory QuizBookRecordItem.fromJson(Map<String, dynamic> json) =>
      QuizBookRecordItem(
        id: json['id']?.toString() ?? '',
        title: json['title']?.toString() ?? '',
        subtitle: json['subtitle'] as String?,
        dateLabel: json['dateLabel'] as String?,
        questionId: json['questionId']?.toString(),
        paperId: json['paperId']?.toString(),
        practiceAnswerId: json['practiceAnswerId']?.toString(),
        subjectName: json['subjectName'] as String?,
        skuName: json['skuName'] as String?,
        questionCount: (json['questionCount'] as num?)?.toInt() ?? 0,
        wrongCount: (json['wrongCount'] as num?)?.toInt() ?? 0,
        doneCount: (json['doneCount'] as num?)?.toInt() ?? 0,
        score: (json['score'] as num?)?.toDouble(),
        contentHtml: json['contentHtml'] as String?,
        noteText: json['noteText'] as String?,
        createdAt: json['createdAt'] as String?,
      );
}

class QuizBookPageResult {
  const QuizBookPageResult({
    this.records = const [],
    this.total = 0,
    this.wrongDedupTotal,
    this.pageNum = 1,
    this.pageSize = 20,
    this.hasMore = false,
  });

  final List<QuizBookRecordItem> records;
  final int total;
  final int? wrongDedupTotal;
  final int pageNum;
  final int pageSize;
  final bool hasMore;

  factory QuizBookPageResult.fromJson(Map<String, dynamic> json) =>
      QuizBookPageResult(
        records: (json['records'] as List<dynamic>? ?? const [])
            .whereType<Map>()
            .map((e) => QuizBookRecordItem.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        total: (json['total'] as num?)?.toInt() ?? 0,
        wrongDedupTotal: (json['wrongDedupTotal'] as num?)?.toInt(),
        pageNum: (json['pageNum'] as num?)?.toInt() ?? 1,
        pageSize: (json['pageSize'] as num?)?.toInt() ?? 20,
        hasMore: json['hasMore'] as bool? ?? false,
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
    this.productId,
    this.skuId,
    this.paperId,
    this.questionSetId,
    this.practiceAnswerId,
    this.quizType,
    this.category = QuizCategory.classroom,
    required this.title,
    this.skuName,
    this.subjectName,
    this.status = '',
    this.taskDateMs,
    this.taskStatus,
    this.answerButtonStatus,
    this.viewRankFlag = false,
    this.questionCount = 0,
    this.doneCount = 0,
    this.score,
    this.maxScore,
    this.startTime,
    this.endTime,
    this.canExportCheckin = false,
  });

  final String id;
  final String? productId;
  final String? skuId;
  final String? paperId;
  final String? questionSetId;
  final String? practiceAnswerId;
  final String? quizType;
  final QuizCategory category;
  final String title;
  final String? skuName;
  final String? subjectName;
  final String status;
  final int? taskDateMs;
  final int? taskStatus;
  final int? answerButtonStatus;
  final bool viewRankFlag;
  final int questionCount;
  final int doneCount;
  final double? score;
  final double? maxScore;
  final String? startTime;
  final String? endTime;
  final bool canExportCheckin;

  factory QuizItem.fromJson(Map<String, dynamic> json) => QuizItem(
        id: json['id']?.toString() ?? '',
        productId: json['productId']?.toString(),
        skuId: json['skuId']?.toString(),
        paperId: json['paperId']?.toString(),
        questionSetId: json['questionSetId']?.toString(),
        practiceAnswerId: json['practiceAnswerId']?.toString(),
        quizType: json['quizType']?.toString(),
        category: QuizCategory.fromJson(json['category']),
        title: json['title']?.toString() ?? '',
        skuName: json['skuName'] as String?,
        subjectName: json['subjectName'] as String?,
        status: json['status']?.toString() ?? '',
        taskDateMs: (json['taskDateMs'] as num?)?.toInt(),
        taskStatus: (json['taskStatus'] as num?)?.toInt(),
        answerButtonStatus: (json['answerButtonStatus'] as num?)?.toInt(),
        viewRankFlag: json['viewRankFlag'] as bool? ?? false,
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

class SujiCatalogItem {
  const SujiCatalogItem({
    required this.id,
    this.parentId,
    this.questionTypeId,
    required this.title,
    this.totalCount = 0,
    this.doneCount = 0,
    this.accuracyPercent = 0,
    this.hasChildren = false,
    this.children = const [],
  });

  final String id;
  final String? parentId;
  final String? questionTypeId;
  final String title;
  final int totalCount;
  final int doneCount;
  final double accuracyPercent;
  final bool hasChildren;
  final List<SujiCatalogItem> children;

  factory SujiCatalogItem.fromJson(Map<String, dynamic> json) =>
      SujiCatalogItem(
        id: json['id']?.toString() ?? '',
        parentId: json['parentId']?.toString(),
        questionTypeId: json['questionTypeId']?.toString(),
        title: json['title']?.toString() ?? '',
        totalCount: (json['totalCount'] as num?)?.toInt() ?? 0,
        doneCount: (json['doneCount'] as num?)?.toInt() ?? 0,
        accuracyPercent: (json['accuracyPercent'] as num?)?.toDouble() ?? 0,
        hasChildren: json['hasChildren'] as bool? ?? false,
        children: (json['children'] as List<dynamic>? ?? const [])
            .whereType<Map>()
            .map((e) => SujiCatalogItem.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
      );
}

class SujiKeywordSegment {
  const SujiKeywordSegment({required this.text, this.isKeyword = false});
  final String text;
  final bool isKeyword;

  factory SujiKeywordSegment.fromJson(Map<String, dynamic> json) =>
      SujiKeywordSegment(
        text: json['text']?.toString() ?? '',
        isKeyword: json['isKeyword'] as bool? ?? false,
      );
}

class SujiTestingCentre {
  const SujiTestingCentre({required this.name, this.path, this.frequency});
  final String name;
  final String? path;
  final int? frequency;

  factory SujiTestingCentre.fromJson(Map<String, dynamic> json) =>
      SujiTestingCentre(
        name: json['name']?.toString() ?? '',
        path: json['path'] as String?,
        frequency: (json['frequency'] as num?)?.toInt(),
      );
}

class SujiLastPractice {
  const SujiLastPractice({
    required this.catalogId,
    required this.catalogName,
    this.questionTypeId,
    this.doneCount = 0,
    this.totalCount = 0,
  });

  final String catalogId;
  final String catalogName;
  final String? questionTypeId;
  final int doneCount;
  final int totalCount;

  factory SujiLastPractice.fromJson(Map<String, dynamic> json) =>
      SujiLastPractice(
        catalogId: json['catalogId']?.toString() ?? '',
        catalogName: json['catalogName']?.toString() ?? '',
        questionTypeId: json['questionTypeId']?.toString(),
        doneCount: (json['doneCount'] as num?)?.toInt() ?? 0,
        totalCount: (json['totalCount'] as num?)?.toInt() ?? 0,
      );
}

class SujiOverview {
  const SujiOverview({
    this.sumAnswerNum = 0,
    this.todayAnswerNum = 0,
    this.accuracyPercent = 0,
    this.faultNum = 0,
    this.collectNum = 0,
    this.noteNum = 0,
    this.questionTypeId,
    this.lastPractice,
    this.catalogs = const [],
  });

  final int sumAnswerNum;
  final int todayAnswerNum;
  final double accuracyPercent;
  final int faultNum;
  final int collectNum;
  final int noteNum;
  final String? questionTypeId;
  final SujiLastPractice? lastPractice;
  final List<SujiCatalogItem> catalogs;

  factory SujiOverview.fromJson(Map<String, dynamic> json) => SujiOverview(
        sumAnswerNum: (json['sumAnswerNum'] as num?)?.toInt() ?? 0,
        todayAnswerNum: (json['todayAnswerNum'] as num?)?.toInt() ?? 0,
        accuracyPercent: (json['accuracyPercent'] as num?)?.toDouble() ?? 0,
        faultNum: (json['faultNum'] as num?)?.toInt() ?? 0,
        collectNum: (json['collectNum'] as num?)?.toInt() ?? 0,
        noteNum: (json['noteNum'] as num?)?.toInt() ?? 0,
        questionTypeId: json['questionTypeId']?.toString(),
        lastPractice: json['lastPractice'] is Map
            ? SujiLastPractice.fromJson(
                Map<String, dynamic>.from(json['lastPractice'] as Map))
            : null,
        catalogs: (json['catalogs'] as List<dynamic>? ?? const [])
            .whereType<Map>()
            .map((e) => SujiCatalogItem.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
      );
}

class SujiCardItem {
  const SujiCardItem({
    required this.id,
    required this.catalogId,
    this.catalogName,
    this.answerSessionId,
    this.answerType,
    this.kind,
    this.questionTypeId,
    this.fullMark,
    this.testingCentreOne,
    this.testingCentreTwo,
    this.promptHtml = '',
    this.answerHtml = '',
    this.questionSegments = const [],
    this.rightAnswerSegments = const [],
    this.correctCode = '02',
    this.keywords = const [],
    this.userAnswerCount = 0,
    this.globalAccuracyPercent = 0,
    this.globalAnswerCount = 0,
    this.testingCentres = const [],
    this.isCollected = false,
    this.noteValue,
    this.isGrasped = false,
  });

  final String id;
  final String catalogId;
  final String? catalogName;
  final String? answerSessionId;
  final String? answerType;
  final int? kind;
  final String? questionTypeId;
  final double? fullMark;
  final String? testingCentreOne;
  final String? testingCentreTwo;
  final String promptHtml;
  final String answerHtml;
  final List<SujiKeywordSegment> questionSegments;
  final List<SujiKeywordSegment> rightAnswerSegments;
  final String correctCode;
  final List<String> keywords;
  final int userAnswerCount;
  final double globalAccuracyPercent;
  final int globalAnswerCount;
  final List<SujiTestingCentre> testingCentres;
  final bool isCollected;
  final String? noteValue;
  final bool isGrasped;

  SujiCardItem copyWith({bool? isCollected, String? noteValue}) => SujiCardItem(
        id: id,
        catalogId: catalogId,
        catalogName: catalogName,
        answerSessionId: answerSessionId,
        answerType: answerType,
        kind: kind,
        questionTypeId: questionTypeId,
        fullMark: fullMark,
        testingCentreOne: testingCentreOne,
        testingCentreTwo: testingCentreTwo,
        promptHtml: promptHtml,
        answerHtml: answerHtml,
        questionSegments: questionSegments,
        rightAnswerSegments: rightAnswerSegments,
        correctCode: correctCode,
        keywords: keywords,
        userAnswerCount: userAnswerCount,
        globalAccuracyPercent: globalAccuracyPercent,
        globalAnswerCount: globalAnswerCount,
        testingCentres: testingCentres,
        isCollected: isCollected ?? this.isCollected,
        noteValue: noteValue ?? this.noteValue,
        isGrasped: isGrasped,
      );

  factory SujiCardItem.fromJson(Map<String, dynamic> json) => SujiCardItem(
        id: json['id']?.toString() ?? '',
        catalogId: json['catalogId']?.toString() ?? '',
        catalogName: json['catalogName'] as String?,
        answerSessionId: json['answerSessionId']?.toString(),
        answerType: json['answerType']?.toString(),
        kind: (json['kind'] as num?)?.toInt(),
        questionTypeId: json['questionTypeId']?.toString(),
        fullMark: (json['fullMark'] as num?)?.toDouble(),
        testingCentreOne: json['testingCentreOne'] as String?,
        testingCentreTwo: json['testingCentreTwo'] as String?,
        promptHtml: json['promptHtml']?.toString() ?? '',
        answerHtml: json['answerHtml']?.toString() ?? '',
        questionSegments: (json['questionSegments'] as List<dynamic>? ?? const [])
            .whereType<Map>()
            .map((e) =>
                SujiKeywordSegment.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        rightAnswerSegments:
            (json['rightAnswerSegments'] as List<dynamic>? ?? const [])
                .whereType<Map>()
                .map((e) =>
                    SujiKeywordSegment.fromJson(Map<String, dynamic>.from(e)))
                .toList(),
        correctCode: json['correctCode']?.toString() ?? '02',
        keywords: (json['keywords'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList(),
        userAnswerCount: (json['userAnswerCount'] as num?)?.toInt() ?? 0,
        globalAccuracyPercent:
            (json['globalAccuracyPercent'] as num?)?.toDouble() ?? 0,
        globalAnswerCount: (json['globalAnswerCount'] as num?)?.toInt() ?? 0,
        testingCentres: (json['testingCentres'] as List<dynamic>? ?? const [])
            .whereType<Map>()
            .map((e) =>
                SujiTestingCentre.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        isCollected: json['isCollected'] as bool? ?? false,
        noteValue: json['noteValue'] as String?,
        isGrasped: json['isGrasped'] as bool? ?? false,
      );
}

class SujiQuestionSet {
  const SujiQuestionSet({
    this.sessionId = '',
    this.answerType = '1',
    this.catalogId = '',
    this.catalogName = '',
    this.fullMark = 100,
    this.canRestartPop = false,
    this.restartPopMsg,
    this.cards = const [],
  });

  final String sessionId;
  final String answerType;
  final String catalogId;
  final String catalogName;
  final double fullMark;
  final bool canRestartPop;
  final String? restartPopMsg;
  final List<SujiCardItem> cards;

  factory SujiQuestionSet.fromJson(Map<String, dynamic> json) =>
      SujiQuestionSet(
        sessionId: json['sessionId']?.toString() ?? '',
        answerType: json['answerType']?.toString() ?? '1',
        catalogId: json['catalogId']?.toString() ?? '',
        catalogName: json['catalogName']?.toString() ?? '',
        fullMark: (json['fullMark'] as num?)?.toDouble() ?? 100,
        canRestartPop: json['canRestartPop'] as bool? ?? false,
        restartPopMsg: json['restartPopMsg'] as String?,
        cards: (json['cards'] as List<dynamic>? ?? const [])
            .whereType<Map>()
            .map((e) => SujiCardItem.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
      );
}

class SujiSubmitAnswerItem {
  const SujiSubmitAnswerItem({
    required this.questionId,
    this.kind = 3,
    required this.userAnswer,
    this.elapsedTime = 1,
  });

  final String questionId;
  final int kind;
  final String userAnswer;
  final int elapsedTime;

  Map<String, dynamic> toJson() => {
        'questionId': questionId,
        'kind': kind,
        'userAnswer': userAnswer,
        'elapsedTime': elapsedTime,
      };
}

class SujiSubmitRequest {
  const SujiSubmitRequest({
    required this.sessionId,
    required this.catalogId,
    this.questionTypeId,
    this.answerType = '1',
    this.fullMark = 100,
    required this.businessType,
    required this.answers,
  });

  final String sessionId;
  final String catalogId;
  final String? questionTypeId;
  final String answerType;
  final double fullMark;
  final BusinessType businessType;
  final List<SujiSubmitAnswerItem> answers;

  Map<String, dynamic> toJson() => {
        'sessionId': sessionId,
        'catalogId': catalogId,
        'questionTypeId': ?questionTypeId,
        'answerType': answerType,
        'fullMark': fullMark,
        'businessType': businessType.toJson(),
        'answers': answers.map((e) => e.toJson()).toList(),
      };
}

class SujiCompletionStats {
  const SujiCompletionStats({
    this.isComplete = true,
    this.parentName,
    this.catalogName,
    this.sumAnswerNum = 0,
    this.accuracyPercent = 0,
    this.elapsedTime = 0,
  });

  final bool isComplete;
  final String? parentName;
  final String? catalogName;
  final int sumAnswerNum;
  final double accuracyPercent;
  final int elapsedTime;

  factory SujiCompletionStats.fromJson(Map<String, dynamic> json) =>
      SujiCompletionStats(
        isComplete: json['isComplete'] as bool? ?? true,
        parentName: json['parentName'] as String?,
        catalogName: json['catalogName'] as String?,
        sumAnswerNum: (json['sumAnswerNum'] as num?)?.toInt() ?? 0,
        accuracyPercent: (json['accuracyPercent'] as num?)?.toDouble() ?? 0,
        elapsedTime: (json['elapsedTime'] as num?)?.toInt() ?? 0,
      );
}

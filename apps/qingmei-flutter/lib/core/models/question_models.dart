import 'common_models.dart';

/// Strongly-typed Dart DTOs mapping 1-to-1 with `crates/qingmei-shared/src/question.rs`.

enum QuestionBankTab {
  fakaoObjective1,
  fakaoObjective2,
  fakaoSubjective,
  fashuoObjective,
  fashuoSubjective;

  static QuestionBankTab fromJson(dynamic raw) {
    return QuestionBankTab.values.firstWhere(
      (e) => e.name == raw,
      orElse: () => QuestionBankTab.fakaoObjective1,
    );
  }

  String get label {
    switch (this) {
      case QuestionBankTab.fakaoObjective1:
        return '法考客观卷一';
      case QuestionBankTab.fakaoObjective2:
        return '法考客观卷二';
      case QuestionBankTab.fakaoSubjective:
        return '法考主观题';
      case QuestionBankTab.fashuoObjective:
        return '法硕客观题';
      case QuestionBankTab.fashuoSubjective:
        return '法硕主观题';
    }
  }
}

class QuestionTypeItem {
  const QuestionTypeItem({
    required this.id,
    required this.name,
    this.kindId,
    this.subjectId,
    this.totalCount = 0,
    this.doneCount = 0,
    this.correctCount = 0,
    this.masteryRate = 0,
    this.isSubjective = false,
  });

  final String id;
  final String name;
  final int? kindId;
  final String? subjectId;
  final int totalCount;
  final int doneCount;
  final int correctCount;
  final double masteryRate;
  final bool isSubjective;

  factory QuestionTypeItem.fromJson(Map<String, dynamic> json) => QuestionTypeItem(
        id: json['id']?.toString() ?? '',
        name: json['name']?.toString() ?? '',
        kindId: (json['kindId'] as num?)?.toInt(),
        subjectId: json['subjectId']?.toString(),
        totalCount: (json['totalCount'] as num?)?.toInt() ?? 0,
        doneCount: (json['doneCount'] as num?)?.toInt() ?? 0,
        correctCount: (json['correctCount'] as num?)?.toInt() ?? 0,
        masteryRate: (json['masteryRate'] as num?)?.toDouble() ?? 0,
        isSubjective: json['isSubjective'] as bool? ?? false,
      );
}

class QuestionBankLobby {
  const QuestionBankLobby({
    this.businessType = BusinessType.fakao,
    this.tabs = const [],
    this.subjects = const [],
    this.continuePaperId,
    this.continuePaperTitle,
  });

  final BusinessType businessType;
  final List<QuestionBankTab> tabs;
  final List<QuestionTypeItem> subjects;
  final String? continuePaperId;
  final String? continuePaperTitle;

  factory QuestionBankLobby.fromJson(Map<String, dynamic> json) => QuestionBankLobby(
        businessType: BusinessType.fromJson(json['businessType']),
        tabs: (json['tabs'] as List<dynamic>? ?? const [])
            .map(QuestionBankTab.fromJson)
            .toList(),
        subjects: (json['subjects'] as List<dynamic>? ?? const [])
            .whereType<Map>()
            .map((e) => QuestionTypeItem.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        continuePaperId: json['continuePaperId']?.toString(),
        continuePaperTitle: json['continuePaperTitle'] as String?,
      );
}

enum CatalogMode {
  knowledgeNetwork,
  chapter;

  String toJson() => name;
}

class CatalogNode {
  const CatalogNode({
    required this.id,
    this.parentId,
    this.questionTypeId,
    required this.name,
    this.level = 0,
    this.totalCount = 0,
    this.doneCount = 0,
    this.correctCount = 0,
    this.masteryRate = 0,
    this.hasChildren = false,
    this.children = const [],
  });

  final String id;
  final String? parentId;
  final String? questionTypeId;
  final String name;
  final int level;
  final int totalCount;
  final int doneCount;
  final int correctCount;
  final double masteryRate;
  final bool hasChildren;
  final List<CatalogNode> children;

  factory CatalogNode.fromJson(Map<String, dynamic> json) => CatalogNode(
        id: json['id']?.toString() ?? '',
        parentId: json['parentId']?.toString(),
        questionTypeId: json['questionTypeId']?.toString(),
        name: json['name']?.toString() ?? '',
        level: (json['level'] as num?)?.toInt() ?? 0,
        totalCount: (json['totalCount'] as num?)?.toInt() ?? 0,
        doneCount: (json['doneCount'] as num?)?.toInt() ?? 0,
        correctCount: (json['correctCount'] as num?)?.toInt() ?? 0,
        masteryRate: (json['masteryRate'] as num?)?.toDouble() ?? 0,
        hasChildren: json['hasChildren'] as bool? ?? false,
        children: (json['children'] as List<dynamic>? ?? const [])
            .whereType<Map>()
            .map((e) => CatalogNode.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
      );
}

class PracticeSettings {
  const PracticeSettings({
    this.questionCount = 15,
    this.startYear,
    this.endYear,
    this.difficulty,
    this.excludeDone = false,
    this.onlyWrong = false,
    this.deduplicateKnowledge = false,
    this.kindId,
    this.code,
    this.questionTypeId,
    this.singleQuestionMode = false,
  });

  final int questionCount;
  final int? startYear;
  final int? endYear;
  final String? difficulty;
  final bool excludeDone;
  final bool onlyWrong;
  final bool deduplicateKnowledge;
  final int? kindId;
  final int? code;
  final String? questionTypeId;
  final bool singleQuestionMode;

  Map<String, dynamic> toJson() => {
        'questionCount': questionCount,
        'startYear': startYear,
        'endYear': endYear,
        'difficulty': difficulty,
        'excludeDone': excludeDone,
        'onlyWrong': onlyWrong,
        'deduplicateKnowledge': deduplicateKnowledge,
        if (kindId != null) 'kindId': kindId,
        if (code != null) 'code': code,
        if (questionTypeId != null) 'questionTypeId': questionTypeId,
        'singleQuestionMode': singleQuestionMode,
      };
}

enum ClearRecordScope {
  objective1,
  objective2,
  subjective,
  suji;

  String toJson() => name;
}

class ClearRecordRequest {
  const ClearRecordRequest({
    required this.businessType,
    required this.scope,
    this.catalogIds = const [],
    this.clearAll = false,
  });

  final BusinessType businessType;
  final ClearRecordScope scope;
  final List<String> catalogIds;
  final bool clearAll;

  Map<String, dynamic> toJson() => {
        'businessType': businessType.toJson(),
        'scope': scope.toJson(),
        'catalogIds': catalogIds,
        'clearAll': clearAll,
      };
}

class QuestionSearchRequest {
  const QuestionSearchRequest({
    required this.businessType,
    required this.keyword,
    this.questionIds = const [],
    this.pageNum = 1,
    this.pageSize = 20,
  });

  final BusinessType businessType;
  final String keyword;
  final List<String> questionIds;
  final int pageNum;
  final int pageSize;

  Map<String, dynamic> toJson() => {
        'businessType': businessType.toJson(),
        'keyword': keyword,
        'questionIds': questionIds,
        'pageNum': pageNum,
        'pageSize': pageSize,
      };
}

enum QuestionKind {
  singleChoice,
  multiChoice,
  indefiniteChoice,
  subjective,
  caseAnalysis,
  unknown;

  static QuestionKind fromJson(dynamic raw) {
    return QuestionKind.values.firstWhere(
      (e) => e.name == raw,
      orElse: () => QuestionKind.unknown,
    );
  }

  String get label {
    switch (this) {
      case QuestionKind.singleChoice:
        return '单选题';
      case QuestionKind.multiChoice:
        return '多选题';
      case QuestionKind.indefiniteChoice:
        return '不定项';
      case QuestionKind.subjective:
        return '主观题';
      case QuestionKind.caseAnalysis:
        return '案例分析';
      case QuestionKind.unknown:
        return '题目';
    }
  }

  bool get isMulti =>
      this == QuestionKind.multiChoice || this == QuestionKind.indefiniteChoice;
  bool get isSubjective =>
      this == QuestionKind.subjective || this == QuestionKind.caseAnalysis;
}

class QuestionSearchItem {
  const QuestionSearchItem({
    required this.questionId,
    this.questionNo,
    this.kind = QuestionKind.unknown,
    this.stemSnippetHtml = '',
    this.subjectName,
    this.year,
    this.sourceName,
    this.hasVideoAnalysis = false,
  });

  final String questionId;
  final String? questionNo;
  final QuestionKind kind;
  final String stemSnippetHtml;
  final String? subjectName;
  final String? year;
  final String? sourceName;
  final bool hasVideoAnalysis;

  factory QuestionSearchItem.fromJson(Map<String, dynamic> json) => QuestionSearchItem(
        questionId: json['questionId']?.toString() ?? '',
        questionNo: json['questionNo']?.toString(),
        kind: QuestionKind.fromJson(json['kind']),
        stemSnippetHtml: json['stemSnippetHtml']?.toString() ?? '',
        subjectName: json['subjectName'] as String?,
        year: json['year']?.toString(),
        sourceName: json['sourceName'] as String?,
        hasVideoAnalysis: json['hasVideoAnalysis'] as bool? ?? false,
      );
}

enum SelectedCaseMode {
  comprehensive,
  breakdown;

  String toJson() => name;
}

class SelectedCaseCatalogItem {
  const SelectedCaseCatalogItem({
    required this.id,
    this.parentId,
    this.questionTypeId,
    required this.title,
    this.mode = SelectedCaseMode.comprehensive,
    this.totalCount = 0,
    this.doneCount = 0,
    this.children = const [],
  });

  final String id;
  final String? parentId;
  final String? questionTypeId;
  final String title;
  final SelectedCaseMode mode;
  final int totalCount;
  final int doneCount;
  final List<SelectedCaseCatalogItem> children;

  factory SelectedCaseCatalogItem.fromJson(Map<String, dynamic> json) =>
      SelectedCaseCatalogItem(
        id: json['id']?.toString() ?? '',
        parentId: json['parentId']?.toString(),
        questionTypeId: json['questionTypeId']?.toString(),
        title: json['title']?.toString() ?? '',
        mode: json['mode'] == 'breakdown'
            ? SelectedCaseMode.breakdown
            : SelectedCaseMode.comprehensive,
        totalCount: (json['totalCount'] as num?)?.toInt() ?? 0,
        doneCount: (json['doneCount'] as num?)?.toInt() ?? 0,
        children: (json['children'] as List<dynamic>? ?? const [])
            .whereType<Map>()
            .map((e) => SelectedCaseCatalogItem.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
      );
}

class SmartVolumeFilterOption {
  const SmartVolumeFilterOption({required this.id, required this.label});
  final String id;
  final String label;

  factory SmartVolumeFilterOption.fromJson(Map<String, dynamic> json) =>
      SmartVolumeFilterOption(
        id: json['id']?.toString() ?? '',
        label: json['label']?.toString() ?? '',
      );
}

class SmartVolumeFilterOptions {
  const SmartVolumeFilterOptions({
    this.subjects = const [],
    this.years = const [],
    this.questionTypes = const [],
    this.difficulties = const [],
  });

  final List<SmartVolumeFilterOption> subjects;
  final List<SmartVolumeFilterOption> years;
  final List<SmartVolumeFilterOption> questionTypes;
  final List<SmartVolumeFilterOption> difficulties;

  factory SmartVolumeFilterOptions.fromJson(Map<String, dynamic> json) =>
      SmartVolumeFilterOptions(
        subjects: (json['subjects'] as List<dynamic>? ?? const [])
            .whereType<Map>()
            .map((e) => SmartVolumeFilterOption.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        years: (json['years'] as List<dynamic>? ?? const [])
            .whereType<Map>()
            .map((e) => SmartVolumeFilterOption.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        questionTypes: (json['questionTypes'] as List<dynamic>? ?? const [])
            .whereType<Map>()
            .map((e) => SmartVolumeFilterOption.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        difficulties: (json['difficulties'] as List<dynamic>? ?? const [])
            .whereType<Map>()
            .map((e) => SmartVolumeFilterOption.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
      );
}

class SmartVolumeRequest {
  const SmartVolumeRequest({
    required this.businessType,
    this.subjectIds = const [],
    this.years = const [],
    this.questionTypeIds = const [],
    this.difficulty,
    this.questionCount = 20,
    this.excludeDone = false,
  });

  final BusinessType businessType;
  final List<String> subjectIds;
  final List<String> years;
  final List<String> questionTypeIds;
  final String? difficulty;
  final int questionCount;
  final bool excludeDone;

  Map<String, dynamic> toJson() => {
        'businessType': businessType.toJson(),
        'subjectIds': subjectIds,
        'years': years,
        'questionTypeIds': questionTypeIds,
        'difficulty': difficulty,
        'questionCount': questionCount,
        'excludeDone': excludeDone,
      };
}

class SmartVolumeCatalogItem {
  const SmartVolumeCatalogItem({
    required this.id,
    required this.title,
    this.totalCount = 0,
    this.doneCount = 0,
    this.accuracy,
    this.createdAt,
    this.subjectCode,
    this.children = const [],
  });

  final String id;
  final String title;
  final int totalCount;
  final int doneCount;
  final double? accuracy;
  final String? createdAt;
  final String? subjectCode;
  final List<SmartVolumeCatalogItem> children;

  factory SmartVolumeCatalogItem.fromJson(Map<String, dynamic> json) =>
      SmartVolumeCatalogItem(
        id: json['id']?.toString() ?? '',
        title: json['title']?.toString() ?? '',
        totalCount: (json['totalCount'] as num?)?.toInt() ?? 0,
        doneCount: (json['doneCount'] as num?)?.toInt() ?? 0,
        accuracy: (json['accuracy'] as num?)?.toDouble(),
        createdAt: json['createdAt'] as String?,
        subjectCode: json['subjectCode']?.toString(),
        children: (json['children'] as List<dynamic>? ?? const [])
            .whereType<Map>()
            .map((e) =>
                SmartVolumeCatalogItem.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
      );
}

class PastExamPaperItem {
  const PastExamPaperItem({
    required this.paperId,
    this.questionTypeId,
    required this.title,
    this.year,
    this.subjectName,
    this.isSubjective = false,
    this.totalCount = 0,
    this.doneCount = 0,
    this.score,
  });

  final String paperId;
  final String? questionTypeId;
  final String title;
  final String? year;
  final String? subjectName;
  final bool isSubjective;
  final int totalCount;
  final int doneCount;
  final double? score;

  factory PastExamPaperItem.fromJson(Map<String, dynamic> json) => PastExamPaperItem(
        paperId: json['paperId']?.toString() ?? '',
        questionTypeId: json['questionTypeId']?.toString(),
        title: json['title']?.toString() ?? '',
        year: json['year']?.toString(),
        subjectName: json['subjectName'] as String?,
        isSubjective: json['isSubjective'] as bool? ?? false,
        totalCount: (json['totalCount'] as num?)?.toInt() ?? 0,
        doneCount: (json['doneCount'] as num?)?.toInt() ?? 0,
        score: (json['score'] as num?)?.toDouble(),
      );
}

class PastExamYearGroup {
  const PastExamYearGroup({required this.year, this.papers = const []});
  final String year;
  final List<PastExamPaperItem> papers;

  factory PastExamYearGroup.fromJson(Map<String, dynamic> json) => PastExamYearGroup(
        year: json['year']?.toString() ?? '',
        papers: (json['papers'] as List<dynamic>? ?? const [])
            .whereType<Map>()
            .map((e) => PastExamPaperItem.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
      );
}

class QuestionOption {
  const QuestionOption({required this.key, required this.contentHtml});
  final String key;
  final String contentHtml;

  factory QuestionOption.fromJson(Map<String, dynamic> json) => QuestionOption(
        key: json['key']?.toString() ?? '',
        contentHtml: json['contentHtml']?.toString() ?? '',
      );
}

class SubQuestionItem {
  const SubQuestionItem({
    required this.id,
    this.index = 0,
    this.promptHtml = '',
    this.referenceAnswerHtml,
    this.analysisHtml,
    this.maxScore,
    this.userAnswer,
  });

  final String id;
  final int index;
  final String promptHtml;
  final String? referenceAnswerHtml;
  final String? analysisHtml;
  final double? maxScore;
  final String? userAnswer;

  factory SubQuestionItem.fromJson(Map<String, dynamic> json) => SubQuestionItem(
        id: json['id']?.toString() ?? '',
        index: (json['index'] as num?)?.toInt() ?? 0,
        promptHtml: json['promptHtml']?.toString() ?? '',
        referenceAnswerHtml: json['referenceAnswerHtml'] as String?,
        analysisHtml: json['analysisHtml'] as String?,
        maxScore: (json['maxScore'] as num?)?.toDouble(),
        userAnswer: json['userAnswer'] as String?,
      );
}

class QuestionItem {
  const QuestionItem({
    required this.id,
    this.questionNo,
    this.kind = QuestionKind.singleChoice,
    this.stemHtml = '',
    this.materialHtml,
    this.options = const [],
    this.subQuestions = const [],
    this.correctAnswer,
    this.analysisHtml,
    this.knowledgePoints = const [],
    this.year,
    this.sourceName,
    this.globalAccuracy,
    this.mostWrongOption,
    this.isFavorited = false,
    this.noteContent,
    this.videoId,
    this.hasVideoAnalysis = false,
    this.userAnswer,
    this.isCorrect,
    this.isMarked = false,
  });

  final String id;
  final String? questionNo;
  final QuestionKind kind;
  final String stemHtml;
  final String? materialHtml;
  final List<QuestionOption> options;
  final List<SubQuestionItem> subQuestions;
  final String? correctAnswer;
  final String? analysisHtml;
  final List<String> knowledgePoints;
  final String? year;
  final String? sourceName;
  final double? globalAccuracy;
  final String? mostWrongOption;
  final bool isFavorited;
  final String? noteContent;
  final String? videoId;
  final bool hasVideoAnalysis;
  final String? userAnswer;
  final bool? isCorrect;
  final bool isMarked;

  factory QuestionItem.fromJson(Map<String, dynamic> json) => QuestionItem(
        id: json['id']?.toString() ?? '',
        questionNo: json['questionNo']?.toString(),
        kind: QuestionKind.fromJson(json['kind']),
        stemHtml: json['stemHtml']?.toString() ?? '',
        materialHtml: json['materialHtml'] as String?,
        options: (json['options'] as List<dynamic>? ?? const [])
            .whereType<Map>()
            .map((e) => QuestionOption.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        subQuestions: (json['subQuestions'] as List<dynamic>? ?? const [])
            .whereType<Map>()
            .map((e) => SubQuestionItem.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        correctAnswer: json['correctAnswer']?.toString(),
        analysisHtml: json['analysisHtml'] as String?,
        knowledgePoints: (json['knowledgePoints'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList(),
        year: json['year']?.toString(),
        sourceName: json['sourceName'] as String?,
        globalAccuracy: (json['globalAccuracy'] as num?)?.toDouble(),
        mostWrongOption: json['mostWrongOption']?.toString(),
        isFavorited: json['isFavorited'] as bool? ?? false,
        noteContent: json['noteContent'] as String?,
        videoId: json['videoId']?.toString(),
        hasVideoAnalysis: json['hasVideoAnalysis'] as bool? ?? false,
        userAnswer: json['userAnswer']?.toString(),
        isCorrect: json['isCorrect'] as bool?,
        isMarked: json['isMarked'] as bool? ?? false,
      );
}

class ExercisePaper {
  const ExercisePaper({
    required this.paperId,
    this.recordId,
    this.title = '',
    this.businessType = BusinessType.fakao,
    this.isSubjective = false,
    this.totalCount = 0,
    this.durationSecs = 0,
    this.elapsedSecs = 0,
    this.questions = const [],
    this.isSubmitted = false,
    this.answerType,
    this.uniqueAnswerTerminal,
    this.pendingQuestionIds = const [],
  });

  final String paperId;
  final String? recordId;
  final String title;
  final BusinessType businessType;
  final bool isSubjective;
  final int totalCount;
  final int durationSecs;
  final int elapsedSecs;
  final List<QuestionItem> questions;
  final bool isSubmitted;
  final String? answerType;
  final String? uniqueAnswerTerminal;
  final List<String> pendingQuestionIds;

  factory ExercisePaper.fromJson(Map<String, dynamic> json) => ExercisePaper(
        paperId: json['paperId']?.toString() ?? '',
        recordId: json['recordId']?.toString(),
        title: json['title']?.toString() ?? '',
        businessType: BusinessType.fromJson(json['businessType']),
        isSubjective: json['isSubjective'] as bool? ?? false,
        totalCount: (json['totalCount'] as num?)?.toInt() ?? 0,
        durationSecs: (json['durationSecs'] as num?)?.toInt() ?? 0,
        elapsedSecs: (json['elapsedSecs'] as num?)?.toInt() ?? 0,
        questions: (json['questions'] as List<dynamic>? ?? const [])
            .whereType<Map>()
            .map((e) => QuestionItem.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        isSubmitted: json['isSubmitted'] as bool? ?? false,
        answerType: json['answerType']?.toString(),
        uniqueAnswerTerminal: json['uniqueAnswerTerminal']?.toString(),
        pendingQuestionIds: (json['pendingQuestionIds'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList(),
      );
}

class AnswerItemPayload {
  const AnswerItemPayload({
    required this.questionId,
    this.subQuestionId,
    required this.answer,
    this.elapsedMs = 0,
    this.isMarked = false,
  });

  final String questionId;
  final String? subQuestionId;
  final String answer;
  final int elapsedMs;
  final bool isMarked;

  Map<String, dynamic> toJson() => {
        'questionId': questionId,
        'subQuestionId': subQuestionId,
        'answer': answer,
        'elapsedMs': elapsedMs,
        'isMarked': isMarked,
      };
}

class SaveAnswerRequest {
  const SaveAnswerRequest({
    required this.paperId,
    this.recordId,
    required this.item,
  });

  final String paperId;
  final String? recordId;
  final AnswerItemPayload item;

  Map<String, dynamic> toJson() => {
        'paperId': paperId,
        'recordId': recordId,
        'item': item.toJson(),
      };
}

class SubmitPracticeRequest {
  const SubmitPracticeRequest({
    required this.paperId,
    this.recordId,
    required this.elapsedSecs,
    required this.answers,
  });

  final String paperId;
  final String? recordId;
  final int elapsedSecs;
  final List<AnswerItemPayload> answers;

  Map<String, dynamic> toJson() => {
        'paperId': paperId,
        'recordId': recordId,
        'elapsedSecs': elapsedSecs,
        'answers': answers.map((e) => e.toJson()).toList(),
      };
}

class PracticeReportItem {
  const PracticeReportItem({
    required this.questionId,
    required this.index,
    this.userAnswer,
    this.correctAnswer,
    this.isCorrect,
  });

  final String questionId;
  final int index;
  final String? userAnswer;
  final String? correctAnswer;
  final bool? isCorrect;

  factory PracticeReportItem.fromJson(Map<String, dynamic> json) => PracticeReportItem(
        questionId: json['questionId']?.toString() ?? '',
        index: (json['index'] as num?)?.toInt() ?? 0,
        userAnswer: json['userAnswer'] as String?,
        correctAnswer: json['correctAnswer'] as String?,
        isCorrect: json['isCorrect'] as bool?,
      );
}

class PracticeReport {
  const PracticeReport({
    required this.recordId,
    required this.paperId,
    this.title = '',
    this.totalCount = 0,
    this.answeredCount = 0,
    this.correctCount = 0,
    this.wrongCount = 0,
    this.accuracy = 0,
    this.elapsedSecs = 0,
    this.score,
    this.maxScore,
    this.items = const [],
  });

  final String recordId;
  final String paperId;
  final String title;
  final int totalCount;
  final int answeredCount;
  final int correctCount;
  final int wrongCount;
  final double accuracy;
  final int elapsedSecs;
  final double? score;
  final double? maxScore;
  final List<PracticeReportItem> items;

  factory PracticeReport.fromJson(Map<String, dynamic> json) => PracticeReport(
        recordId: json['recordId']?.toString() ?? '',
        paperId: json['paperId']?.toString() ?? '',
        title: json['title']?.toString() ?? '',
        totalCount: (json['totalCount'] as num?)?.toInt() ?? 0,
        answeredCount: (json['answeredCount'] as num?)?.toInt() ?? 0,
        correctCount: (json['correctCount'] as num?)?.toInt() ?? 0,
        wrongCount: (json['wrongCount'] as num?)?.toInt() ?? 0,
        accuracy: (json['accuracy'] as num?)?.toDouble() ?? 0,
        elapsedSecs: (json['elapsedSecs'] as num?)?.toInt() ?? 0,
        score: (json['score'] as num?)?.toDouble(),
        maxScore: (json['maxScore'] as num?)?.toDouble(),
        items: (json['items'] as List<dynamic>? ?? const [])
            .whereType<Map>()
            .map((e) => PracticeReportItem.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
      );
}

class AiSubjectiveScoreRequest {
  const AiSubjectiveScoreRequest({
    required this.questionId,
    this.subQuestionId,
    required this.userAnswer,
    this.paperId,
    this.recordId,
  });

  final String questionId;
  final String? subQuestionId;
  final String userAnswer;
  final String? paperId;
  final String? recordId;

  Map<String, dynamic> toJson() => {
        'questionId': questionId,
        'subQuestionId': subQuestionId,
        'userAnswer': userAnswer,
        if (paperId != null && paperId!.isNotEmpty) 'paperId': paperId,
        if (recordId != null && recordId!.isNotEmpty) 'recordId': recordId,
      };
}

class AiSubjectivePoint {
  const AiSubjectivePoint({
    required this.point,
    required this.hit,
    required this.earnedScore,
    required this.maxScore,
    this.feedback,
  });

  final String point;
  final bool hit;
  final double earnedScore;
  final double maxScore;
  final String? feedback;

  factory AiSubjectivePoint.fromJson(Map<String, dynamic> json) => AiSubjectivePoint(
        point: json['point']?.toString() ?? '',
        hit: json['hit'] as bool? ?? false,
        earnedScore: (json['earnedScore'] as num?)?.toDouble() ?? 0,
        maxScore: (json['maxScore'] as num?)?.toDouble() ?? 0,
        feedback: json['feedback'] as String?,
      );
}

class AiSubjectiveScoreResult {
  const AiSubjectiveScoreResult({
    required this.questionId,
    this.earnedScore = 0,
    this.maxScore = 0,
    this.overallComment = '',
    this.points = const [],
  });

  final String questionId;
  final double earnedScore;
  final double maxScore;
  final String overallComment;
  final List<AiSubjectivePoint> points;

  factory AiSubjectiveScoreResult.fromJson(Map<String, dynamic> json) =>
      AiSubjectiveScoreResult(
        questionId: json['questionId']?.toString() ?? '',
        earnedScore: (json['earnedScore'] as num?)?.toDouble() ?? 0,
        maxScore: (json['maxScore'] as num?)?.toDouble() ?? 0,
        overallComment: json['overallComment']?.toString() ?? '',
        points: (json['points'] as List<dynamic>? ?? const [])
            .whereType<Map>()
            .map((e) => AiSubjectivePoint.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
      );
}

class PersonalBankStats {
  const PersonalBankStats({
    this.businessType = BusinessType.fakao,
    this.wrongCount = 0,
    this.favoriteCount = 0,
    this.noteCount = 0,
    this.historyCount = 0,
    this.totalDoneCount = 0,
    this.accuracyRate = 0,
    this.wrongRemovalRule = WrongRemovalRule.never,
  });

  final BusinessType businessType;
  final int wrongCount;
  final int favoriteCount;
  final int noteCount;
  final int historyCount;
  final int totalDoneCount;
  final double accuracyRate;
  final WrongRemovalRule wrongRemovalRule;

  factory PersonalBankStats.fromJson(Map<String, dynamic> json) => PersonalBankStats(
        businessType: BusinessType.fromJson(json['businessType']),
        wrongCount: (json['wrongCount'] as num?)?.toInt() ?? 0,
        favoriteCount: (json['favoriteCount'] as num?)?.toInt() ?? 0,
        noteCount: (json['noteCount'] as num?)?.toInt() ?? 0,
        historyCount: (json['historyCount'] as num?)?.toInt() ?? 0,
        totalDoneCount: (json['totalDoneCount'] as num?)?.toInt() ?? 0,
        accuracyRate: (json['accuracyRate'] as num?)?.toDouble() ?? 0,
        wrongRemovalRule: WrongRemovalRule.fromJson(json['wrongRemovalRule']),
      );
}

enum PersonalBankSection {
  wrong,
  favorite,
  note;

  String toJson() => name;
}

enum PersonalBankGroupMode {
  byKnowledgePoint,
  byPaper;

  String toJson() => name;
}

class PersonalBankGroupNode {
  const PersonalBankGroupNode({
    required this.id,
    this.parentId,
    this.questionTypeId,
    required this.name,
    this.count = 0,
    this.children = const [],
  });

  final String id;
  final String? parentId;
  final String? questionTypeId;
  final String name;
  final int count;
  final List<PersonalBankGroupNode> children;

  factory PersonalBankGroupNode.fromJson(Map<String, dynamic> json) =>
      PersonalBankGroupNode(
        id: json['id']?.toString() ?? '',
        parentId: json['parentId']?.toString(),
        questionTypeId: json['questionTypeId']?.toString(),
        name: json['name']?.toString() ?? '',
        count: (json['count'] as num?)?.toInt() ?? 0,
        children: (json['children'] as List<dynamic>? ?? const [])
            .whereType<Map>()
            .map((e) => PersonalBankGroupNode.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
      );
}

class QuestionNote {
  const QuestionNote({
    this.noteId,
    required this.questionId,
    required this.content,
    this.updatedAt,
  });

  final String? noteId;
  final String questionId;
  final String content;
  final String? updatedAt;

  factory QuestionNote.fromJson(Map<String, dynamic> json) => QuestionNote(
        noteId: json['noteId']?.toString(),
        questionId: json['questionId']?.toString() ?? '',
        content: json['content']?.toString() ?? '',
        updatedAt: json['updatedAt'] as String?,
      );
}

class SaveQuestionNoteRequest {
  const SaveQuestionNoteRequest({required this.questionId, required this.content});
  final String questionId;
  final String content;

  Map<String, dynamic> toJson() => {'questionId': questionId, 'content': content};
}

enum PracticeHistoryTab {
  all,
  chapter,
  paper,
  afterClass,
  subjectPastExam,
  selectedCase,
  objective,
  subjective;

  String toJson() => name;

  static PracticeHistoryTab fromJson(dynamic raw) {
    return PracticeHistoryTab.values.firstWhere(
      (e) => e.name == raw,
      orElse: () => PracticeHistoryTab.all,
    );
  }
}

class PracticeHistoryItem {
  const PracticeHistoryItem({
    required this.recordId,
    required this.paperId,
    required this.title,
    this.tab = PracticeHistoryTab.all,
    this.totalCount = 0,
    this.doneCount = 0,
    this.correctCount = 0,
    this.accuracy,
    this.score,
    this.maxScore,
    this.isFinished = false,
    this.updatedAt = '',
  });

  final String recordId;
  final String paperId;
  final String title;
  final PracticeHistoryTab tab;
  final int totalCount;
  final int doneCount;
  final int correctCount;
  final double? accuracy;
  final double? score;
  final double? maxScore;
  final bool isFinished;
  final String updatedAt;

  factory PracticeHistoryItem.fromJson(Map<String, dynamic> json) => PracticeHistoryItem(
        recordId: json['recordId']?.toString() ?? '',
        paperId: json['paperId']?.toString() ?? '',
        title: json['title']?.toString() ?? '',
        tab: PracticeHistoryTab.fromJson(json['tab']),
        totalCount: (json['totalCount'] as num?)?.toInt() ?? 0,
        doneCount: (json['doneCount'] as num?)?.toInt() ?? 0,
        correctCount: (json['correctCount'] as num?)?.toInt() ?? 0,
        accuracy: (json['accuracy'] as num?)?.toDouble(),
        score: (json['score'] as num?)?.toDouble(),
        maxScore: (json['maxScore'] as num?)?.toDouble(),
        isFinished: json['isFinished'] as bool? ?? false,
        updatedAt: json['updatedAt']?.toString() ?? '',
      );
}

enum ExportFormat {
  markdown,
  html;

  String toJson() => name;
}

class ExportQuestionsRequest {
  const ExportQuestionsRequest({
    required this.title,
    required this.questionIds,
    this.includeAnalysis = true,
    this.includeNotes = true,
    this.format = ExportFormat.markdown,
  });

  final String title;
  final List<String> questionIds;
  final bool includeAnalysis;
  final bool includeNotes;
  final ExportFormat format;

  Map<String, dynamic> toJson() => {
        'title': title,
        'questionIds': questionIds,
        'includeAnalysis': includeAnalysis,
        'includeNotes': includeNotes,
        'format': format.toJson(),
      };
}

class ExportQuestionsResult {
  const ExportQuestionsResult({
    required this.suggestedFilename,
    required this.content,
    required this.exportedCount,
  });

  final String suggestedFilename;
  final String content;
  final int exportedCount;

  factory ExportQuestionsResult.fromJson(Map<String, dynamic> json) =>
      ExportQuestionsResult(
        suggestedFilename: json['suggestedFilename']?.toString() ?? 'qingmei-export.md',
        content: json['content']?.toString() ?? '',
        exportedCount: (json['exportedCount'] as num?)?.toInt() ?? 0,
      );
}

class TeacherVideoSignRequest {
  const TeacherVideoSignRequest({required this.questionId, required this.videoId});
  final String questionId;
  final String videoId;

  Map<String, dynamic> toJson() => {'questionId': questionId, 'videoId': videoId};
}

class TeacherVideoSignInfo {
  const TeacherVideoSignInfo({
    this.appId = '',
    this.fileId = '',
    this.t = '',
    this.us = '',
    this.sign = '',
    this.psign,
    this.licenseUrl,
    this.videoUrl,
    this.title,
    this.durationSecs,
  });

  final String appId;
  final String fileId;
  final String t;
  final String us;
  final String sign;
  final String? psign;
  final String? licenseUrl;
  final String? videoUrl;
  final String? title;
  final int? durationSecs;

  factory TeacherVideoSignInfo.fromJson(Map<String, dynamic> json) =>
      TeacherVideoSignInfo(
        appId: json['appId']?.toString() ?? '',
        fileId: json['fileId']?.toString() ?? '',
        t: json['t']?.toString() ?? '',
        us: json['us']?.toString() ?? '',
        sign: json['sign']?.toString() ?? '',
        psign: json['psign'] as String?,
        licenseUrl: json['licenseUrl'] as String?,
        videoUrl: json['videoUrl'] as String?,
        title: json['title'] as String?,
        durationSecs: (json['durationSecs'] as num?)?.toInt(),
      );
}

enum DataReportPeriod {
  today,
  week,
  month;

  String toJson() => name;

  String get label {
    switch (this) {
      case DataReportPeriod.today:
        return '今日数据';
      case DataReportPeriod.week:
        return '本周数据';
      case DataReportPeriod.month:
        return '本月数据';
    }
  }

  static DataReportPeriod fromJson(dynamic raw) {
    return DataReportPeriod.values.firstWhere(
      (e) => e.name == raw,
      orElse: () => DataReportPeriod.today,
    );
  }
}

class DataReportUserSummary {
  const DataReportUserSummary({
    this.userName = '',
    this.avatarUrl,
    this.joinedDays = 0,
    this.masterOrder = 0,
    this.totalUsers = 0,
    this.studyDays = 0,
    this.practiceCount = 0,
    this.totalDurationSecs = 0,
    this.totalAnswered = 0,
    this.masteryPercent = 0,
    this.accuracyPercent = 0,
    this.surpassPercent = 0,
    this.titleName,
  });

  final String userName;
  final String? avatarUrl;
  final int joinedDays;
  final int masterOrder;
  final int totalUsers;
  final int studyDays;
  final int practiceCount;
  final int totalDurationSecs;
  final int totalAnswered;
  final double masteryPercent;
  final double accuracyPercent;
  final double surpassPercent;
  final String? titleName;

  factory DataReportUserSummary.fromJson(Map<String, dynamic> json) =>
      DataReportUserSummary(
        userName: json['userName']?.toString() ?? '',
        avatarUrl: json['avatarUrl'] as String?,
        joinedDays: (json['joinedDays'] as num?)?.toInt() ?? 0,
        masterOrder: (json['masterOrder'] as num?)?.toInt() ?? 0,
        totalUsers: (json['totalUsers'] as num?)?.toInt() ?? 0,
        studyDays: (json['studyDays'] as num?)?.toInt() ?? 0,
        practiceCount: (json['practiceCount'] as num?)?.toInt() ?? 0,
        totalDurationSecs: (json['totalDurationSecs'] as num?)?.toInt() ?? 0,
        totalAnswered: (json['totalAnswered'] as num?)?.toInt() ?? 0,
        masteryPercent: (json['masteryPercent'] as num?)?.toDouble() ?? 0,
        accuracyPercent: (json['accuracyPercent'] as num?)?.toDouble() ?? 0,
        surpassPercent: (json['surpassPercent'] as num?)?.toDouble() ?? 0,
        titleName: json['titleName'] as String?,
      );
}

class DataReportProficiencyItem {
  const DataReportProficiencyItem({
    this.catalogId,
    required this.title,
    this.proficiency = 0,
    this.doneCount = 0,
    this.totalCount = 0,
  });

  final String? catalogId;
  final String title;
  final int proficiency;
  final int doneCount;
  final int totalCount;

  factory DataReportProficiencyItem.fromJson(Map<String, dynamic> json) =>
      DataReportProficiencyItem(
        catalogId: json['catalogId']?.toString(),
        title: json['title']?.toString() ?? '',
        proficiency: (json['proficiency'] as num?)?.toInt() ?? 0,
        doneCount: (json['doneCount'] as num?)?.toInt() ?? 0,
        totalCount: (json['totalCount'] as num?)?.toInt() ?? 0,
      );
}

class DataReportPeriodStats {
  const DataReportPeriodStats({
    this.period = DataReportPeriod.today,
    this.totalAnswered = 0,
    this.correctCount = 0,
    this.wrongCount = 0,
    this.accuracyPercent = 0,
    this.proficiencyTop3 = const [],
  });

  final DataReportPeriod period;
  final int totalAnswered;
  final int correctCount;
  final int wrongCount;
  final double accuracyPercent;
  final List<DataReportProficiencyItem> proficiencyTop3;

  factory DataReportPeriodStats.fromJson(Map<String, dynamic> json) =>
      DataReportPeriodStats(
        period: DataReportPeriod.fromJson(json['period']),
        totalAnswered: (json['totalAnswered'] as num?)?.toInt() ?? 0,
        correctCount: (json['correctCount'] as num?)?.toInt() ?? 0,
        wrongCount: (json['wrongCount'] as num?)?.toInt() ?? 0,
        accuracyPercent: (json['accuracyPercent'] as num?)?.toDouble() ?? 0,
        proficiencyTop3: (json['proficiencyTop3'] as List<dynamic>? ?? const [])
            .whereType<Map>()
            .map((e) =>
                DataReportProficiencyItem.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
      );
}

class DataReportMasteryItem {
  const DataReportMasteryItem({
    required this.catalogName,
    this.masteryPercent = 0,
  });

  final String catalogName;
  final double masteryPercent;

  factory DataReportMasteryItem.fromJson(Map<String, dynamic> json) =>
      DataReportMasteryItem(
        catalogName: json['catalogName']?.toString() ?? '',
        masteryPercent: (json['masteryPercent'] as num?)?.toDouble() ?? 0,
      );
}

class DataReportTopCatalogItem {
  const DataReportTopCatalogItem({
    this.catalogId,
    required this.title,
    this.doneCount = 0,
    this.totalCount = 0,
  });

  final String? catalogId;
  final String title;
  final int doneCount;
  final int totalCount;

  factory DataReportTopCatalogItem.fromJson(Map<String, dynamic> json) =>
      DataReportTopCatalogItem(
        catalogId: json['catalogId']?.toString(),
        title: json['title']?.toString() ?? '',
        doneCount: (json['doneCount'] as num?)?.toInt() ?? 0,
        totalCount: (json['totalCount'] as num?)?.toInt() ?? 0,
      );
}

class DataReportChapterTab {
  const DataReportChapterTab({
    required this.questionTypeId,
    required this.catalogId,
    required this.name,
  });

  final String questionTypeId;
  final String catalogId;
  final String name;

  factory DataReportChapterTab.fromJson(Map<String, dynamic> json) =>
      DataReportChapterTab(
        questionTypeId: json['questionTypeId']?.toString() ?? '',
        catalogId: json['catalogId']?.toString() ?? '',
        name: json['name']?.toString() ?? '',
      );
}

class DataReportChapterItem {
  const DataReportChapterItem({
    required this.catalogId,
    required this.questionTypeId,
    required this.title,
    this.totalAnswered = 0,
    this.masteryPercent = 0,
    this.accuracyPercent = 0,
    this.surpassPercent = 0,
    this.titleName,
  });

  final String catalogId;
  final String questionTypeId;
  final String title;
  final int totalAnswered;
  final double masteryPercent;
  final double accuracyPercent;
  final double surpassPercent;
  final String? titleName;

  factory DataReportChapterItem.fromJson(Map<String, dynamic> json) =>
      DataReportChapterItem(
        catalogId: json['catalogId']?.toString() ?? '',
        questionTypeId: json['questionTypeId']?.toString() ?? '',
        title: json['title']?.toString() ?? '',
        totalAnswered: (json['totalAnswered'] as num?)?.toInt() ?? 0,
        masteryPercent: (json['masteryPercent'] as num?)?.toDouble() ?? 0,
        accuracyPercent: (json['accuracyPercent'] as num?)?.toDouble() ?? 0,
        surpassPercent: (json['surpassPercent'] as num?)?.toDouble() ?? 0,
        titleName: json['titleName'] as String?,
      );
}

class DataReportOverview {
  const DataReportOverview({
    this.businessType = BusinessType.fakao,
    this.user = const DataReportUserSummary(),
    this.periodStats = const DataReportPeriodStats(),
    this.masteryTop10 = const [],
    this.distributionTop3 = const [],
    this.chapterTabs = const [],
  });

  final BusinessType businessType;
  final DataReportUserSummary user;
  final DataReportPeriodStats periodStats;
  final List<DataReportMasteryItem> masteryTop10;
  final List<DataReportTopCatalogItem> distributionTop3;
  final List<DataReportChapterTab> chapterTabs;

  factory DataReportOverview.fromJson(Map<String, dynamic> json) =>
      DataReportOverview(
        businessType: BusinessType.fromJson(json['businessType']),
        user: json['user'] is Map
            ? DataReportUserSummary.fromJson(
                Map<String, dynamic>.from(json['user'] as Map))
            : const DataReportUserSummary(),
        periodStats: json['periodStats'] is Map
            ? DataReportPeriodStats.fromJson(
                Map<String, dynamic>.from(json['periodStats'] as Map))
            : const DataReportPeriodStats(),
        masteryTop10: (json['masteryTop10'] as List<dynamic>? ?? const [])
            .whereType<Map>()
            .map((e) =>
                DataReportMasteryItem.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        distributionTop3:
            (json['distributionTop3'] as List<dynamic>? ?? const [])
                .whereType<Map>()
                .map((e) => DataReportTopCatalogItem.fromJson(
                    Map<String, dynamic>.from(e)))
                .toList(),
        chapterTabs: (json['chapterTabs'] as List<dynamic>? ?? const [])
            .whereType<Map>()
            .map((e) =>
                DataReportChapterTab.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
      );
}

class DataReportChapterDetail {
  const DataReportChapterDetail({
    this.businessType = BusinessType.fakao,
    required this.catalogId,
    this.questionTypeId = '',
    this.catalogName = '',
    this.totalAnswered = 0,
    this.masteryPercent = 0,
    this.accuracyPercent = 0,
    this.surpassPercent = 0,
    this.titleName,
    this.distributionTop3 = const [],
    this.periodStats = const DataReportPeriodStats(),
  });

  final BusinessType businessType;
  final String catalogId;
  final String questionTypeId;
  final String catalogName;
  final int totalAnswered;
  final double masteryPercent;
  final double accuracyPercent;
  final double surpassPercent;
  final String? titleName;
  final List<DataReportTopCatalogItem> distributionTop3;
  final DataReportPeriodStats periodStats;

  factory DataReportChapterDetail.fromJson(Map<String, dynamic> json) =>
      DataReportChapterDetail(
        businessType: BusinessType.fromJson(json['businessType']),
        catalogId: json['catalogId']?.toString() ?? '',
        questionTypeId: json['questionTypeId']?.toString() ?? '',
        catalogName: json['catalogName']?.toString() ?? '',
        totalAnswered: (json['totalAnswered'] as num?)?.toInt() ?? 0,
        masteryPercent: (json['masteryPercent'] as num?)?.toDouble() ?? 0,
        accuracyPercent: (json['accuracyPercent'] as num?)?.toDouble() ?? 0,
        surpassPercent: (json['surpassPercent'] as num?)?.toDouble() ?? 0,
        titleName: json['titleName'] as String?,
        distributionTop3:
            (json['distributionTop3'] as List<dynamic>? ?? const [])
                .whereType<Map>()
                .map((e) => DataReportTopCatalogItem.fromJson(
                    Map<String, dynamic>.from(e)))
                .toList(),
        periodStats: json['periodStats'] is Map
            ? DataReportPeriodStats.fromJson(
                Map<String, dynamic>.from(json['periodStats'] as Map))
            : const DataReportPeriodStats(),
      );
}

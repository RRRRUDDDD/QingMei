import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/controllers/controllers.dart';
import '../../../core/models/models.dart';
import '../../../core/state/app_providers.dart';
import '../../../core/theme/cupertino_theme.dart';
import '../../../core/theme/qingmei_theme.dart'
    show CbtThemePalette, QingMeiBreakpoints;
import '../../../core/utils/formatters.dart';
import '../../../widgets/answer_sheet.dart' show AnswerSheetItemState;
import '../../../widgets/window_titlebar.dart' show isWindowsDesktopRuntime;
import '../../widgets/cupertino_answer_sheet.dart';
import '../../widgets/cupertino_lesson_player.dart';
import '../../widgets/cupertino_modal.dart';
import '../../widgets/cupertino_rich_content.dart';
import '../../widgets/cupertino_state_views.dart';
import '../../widgets/cupertino_sync_badge.dart';
import '../../widgets/cupertino_toast.dart';
import '../../widgets/cupertino_window_titlebar.dart';

/// Pure Apple HIG CBT Exercise page supporting both Objective & Subjective exams,
/// independent 5-theme CBT palettes, offline FTS5 statute lookup, AI grading,
/// keyboard shortcuts, desktop answer-sheet rail, and offline draft persistence.
class CupertinoCbtExercisePage extends ConsumerStatefulWidget {
  const CupertinoCbtExercisePage({
    super.key,
    required this.paperId,
    this.recordId,
    this.title,
    this.isSubjective = false,
    this.questionTypeId,
    this.kindId,
    this.code,
    this.singleQuestionMode = false,
    this.questionCount,
    this.startYear,
    this.endYear,
    this.excludeDone = false,
    this.onlyWrong = false,
    this.deduplicateKnowledge = false,
    this.wrongRedoMode = false,
    this.groupMode,
    this.viewReportOnly = false,
    this.forceShowWindowsTitleBarForTest = false,
  });

  final String paperId;
  final String? recordId;
  final String? title;
  final bool isSubjective;
  final String? questionTypeId;
  final int? kindId;
  final int? code;
  final bool singleQuestionMode;
  final int? questionCount;
  final int? startYear;
  final int? endYear;
  final bool excludeDone;
  final bool onlyWrong;
  final bool deduplicateKnowledge;
  final bool wrongRedoMode;
  final String? groupMode;
  final bool viewReportOnly;
  final bool forceShowWindowsTitleBarForTest;

  @override
  ConsumerState<CupertinoCbtExercisePage> createState() =>
      _CupertinoCbtExercisePageState();
}

class _CupertinoCbtExercisePageState
    extends ConsumerState<CupertinoCbtExercisePage> {
  final FocusNode _keyboardFocusNode = FocusNode();

  bool _loading = true;
  Object? _error;
  ExercisePaper? _paper;
  int _currentIndex = 0;

  // Answer states
  final Map<String, String> _answers = {};
  final Map<String, String> _subAnswers = {};
  final Set<String> _markedIds = {};
  final Set<String> _favoritedIds = {};
  final Map<String, String> _notes = {};
  final Map<String, bool> _revealedAnalysis = {};

  // Subjective editing undo/redo & AI grading
  final Map<String, TextEditingController> _subControllers = {};
  final Map<String, ValueNotifier<int>> _subRevisionNotifiers = {};
  final Map<String, List<String>> _undoStacks = {};
  final Map<String, List<String>> _redoStacks = {};
  final Map<String, AiSubjectiveScoreResult> _aiScores = {};
  final Set<String> _scoringKeys = {};
  bool _applyingHistory = false;
  int _phoneSubTab = 0; // 0: 案情材料, 1: 作答与 AI 批改
  bool _showDesktopSheetRail = true;

  // Timer & submission
  final ValueNotifier<int> _elapsedSecsNotifier = ValueNotifier<int>(0);
  Timer? _timer;
  final KeyedDebounceManager<String> _subSaveDebounce =
      KeyedDebounceManager<String>();
  bool _submitting = false;
  PracticeReport? _report;
  bool _showingReport = false;

  int get _elapsedSecs => _elapsedSecsNotifier.value;

  @override
  void initState() {
    super.initState();
    Future.microtask(_loadPaper);
  }

  void _disposeSubControllers() {
    _subSaveDebounce.cancelAll();
    for (final ctrl in _subControllers.values) {
      ctrl.dispose();
    }
    _subControllers.clear();
    for (final n in _subRevisionNotifiers.values) {
      n.dispose();
    }
    _subRevisionNotifiers.clear();
    _undoStacks.clear();
    _redoStacks.clear();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _subSaveDebounce.dispose();
    _elapsedSecsNotifier.dispose();
    _keyboardFocusNode.dispose();
    _disposeSubControllers();
    super.dispose();
  }

  Future<void> _loadPaper() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final api = ref.read(qingMeiApiProvider);
      final biz = ref.read(activeBusinessTypeProvider);
      final prefs = ref.read(preferencesProvider);
      PracticeReport? initialReport;
      ExercisePaper paper;

      if (widget.viewReportOnly &&
          widget.recordId != null &&
          widget.recordId!.isNotEmpty) {
        final report = await api.exerciseGetReport(widget.recordId!);
        initialReport = report;
        ExercisePaper? fetchedPaper;
        if (widget.paperId.isNotEmpty && widget.paperId != widget.recordId) {
          try {
            fetchedPaper = await api.exerciseGetPaper(
              biz,
              widget.paperId,
              settings: PracticeSettings(
                questionCount: widget.questionCount ?? prefs.defaultQuestionCount,
                startYear: widget.startYear,
                endYear: widget.endYear,
                excludeDone: widget.excludeDone,
                onlyWrong: widget.onlyWrong,
                deduplicateKnowledge: widget.deduplicateKnowledge,
                questionTypeId: widget.questionTypeId,
                kindId: widget.kindId,
                code: widget.code,
                singleQuestionMode: widget.singleQuestionMode,
              ),
            );
          } catch (_) {
            fetchedPaper = null;
          }
        }
        if (fetchedPaper != null && fetchedPaper.questions.isNotEmpty) {
          paper = fetchedPaper;
        } else if (report.items.isNotEmpty) {
          final qIds = report.items
              .map((e) => e.questionId)
              .where((e) => e.isNotEmpty)
              .toList();
          List<QuestionItem> hydrated = const [];
          if (qIds.isNotEmpty) {
            try {
              hydrated =
                  await api.exerciseGetQuestionList(widget.recordId!, qIds);
            } catch (_) {
              hydrated = const [];
            }
          }
          paper = ExercisePaper(
            paperId:
                report.paperId.isNotEmpty ? report.paperId : widget.paperId,
            recordId: report.recordId,
            title:
                report.title.isNotEmpty ? report.title : (widget.title ?? '历史报告'),
            isSubjective: widget.isSubjective,
            elapsedSecs: report.elapsedSecs,
            questions: hydrated.isNotEmpty
                ? hydrated
                : [
                    for (final item in report.items)
                      QuestionItem(
                        id: item.questionId,
                        questionNo: '${item.index}',
                        stemHtml: '第 ${item.index} 题（ID: ${item.questionId}）',
                        correctAnswer: item.correctAnswer,
                        userAnswer: item.userAnswer,
                        isCorrect: item.isCorrect,
                      ),
                  ],
          );
        } else {
          paper = ExercisePaper(
            paperId:
                report.paperId.isNotEmpty ? report.paperId : widget.paperId,
            recordId: report.recordId,
            title:
                report.title.isNotEmpty ? report.title : (widget.title ?? '历史报告'),
            isSubjective: widget.isSubjective,
            elapsedSecs: report.elapsedSecs,
          );
        }
      } else if (widget.wrongRedoMode) {
        final mode = widget.groupMode == PersonalBankGroupMode.byPaper.toJson()
            ? PersonalBankGroupMode.byPaper
            : PersonalBankGroupMode.byKnowledgePoint;
        paper = await api.pbWrongRedoPaper(
          biz,
          widget.paperId,
          mode: mode,
          questionTypeId: widget.questionTypeId,
          isSubjective: widget.isSubjective,
        );
      } else {
        paper = await api.exerciseGetPaper(
          biz,
          widget.paperId,
          settings: PracticeSettings(
            questionCount: widget.questionCount ?? prefs.defaultQuestionCount,
            startYear: widget.startYear,
            endYear: widget.endYear,
            excludeDone: widget.excludeDone,
            onlyWrong: widget.onlyWrong,
            deduplicateKnowledge: widget.deduplicateKnowledge,
            questionTypeId: widget.questionTypeId,
            kindId: widget.kindId,
            code: widget.code,
            singleQuestionMode: widget.singleQuestionMode,
          ),
        );
      }
      if (!mounted) return;
      _disposeSubControllers();
      _answers.clear();
      _subAnswers.clear();
      _markedIds.clear();
      _favoritedIds.clear();
      _notes.clear();
      for (final q in paper.questions) {
        if (q.userAnswer?.isNotEmpty == true) {
          _answers[q.id] = q.userAnswer!;
          if (q.subQuestions.isEmpty) {
            _subAnswers['${q.id}::main'] = q.userAnswer!;
          }
        }
        if (q.isMarked) _markedIds.add(q.id);
        if (q.isFavorited) _favoritedIds.add(q.id);
        if (q.noteContent?.isNotEmpty == true) _notes[q.id] = q.noteContent!;
        for (final sub in q.subQuestions) {
          final key = '${q.id}::${sub.id}';
          if (sub.userAnswer?.isNotEmpty == true) {
            _subAnswers[key] = sub.userAnswer!;
          }
        }
      }
      if (initialReport != null) {
        for (final item in initialReport.items) {
          if (item.userAnswer?.isNotEmpty == true) {
            _answers.putIfAbsent(item.questionId, () => item.userAnswer!);
          }
        }
      }
      _elapsedSecsNotifier.value =
          initialReport?.elapsedSecs ?? paper.elapsedSecs;
      setState(() {
        _paper = paper;
        _report = initialReport;
        _showingReport = initialReport != null;
        _currentIndex = 0;
        _loading = false;
      });
      if (initialReport == null) {
        _startTimer();
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  void _startTimer() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && _report == null) {
        _elapsedSecsNotifier.value = _elapsedSecsNotifier.value + 1;
      }
    });
  }

  void _exitPage() {
    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/question-bank');
    }
  }

  QuestionItem? get _currentQuestion {
    final qs = _paper?.questions;
    if (qs == null || qs.isEmpty) return null;
    return qs[_currentIndex.clamp(0, qs.length - 1)];
  }

  bool get _isCurrentSubjective {
    final q = _currentQuestion;
    if (q == null) return widget.isSubjective || (_paper?.isSubjective ?? false);
    return widget.isSubjective ||
        (_paper?.isSubjective ?? false) ||
        q.kind.isSubjective ||
        q.subQuestions.isNotEmpty;
  }

  Set<String> _parseOptionLetters(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const {};
    return raw
        .toUpperCase()
        .split('')
        .where((c) => RegExp(r'[A-Z]').hasMatch(c))
        .toSet();
  }

  String _resolvedOptionKey(QuestionOption opt, int index) {
    final trimmed = opt.key.trim().toUpperCase();
    if (trimmed.isNotEmpty) return trimmed;
    return String.fromCharCode(65 + index.clamp(0, 25));
  }

  Color _onAccent(CbtThemePalette cbt) {
    return cbt.accent.computeLuminance() > 0.55
        ? const Color(0xFF0E1A18)
        : CupertinoColors.white;
  }

  Color _barSurface(CbtThemePalette cbt) {
    return Color.alphaBlend(
      cbt.accent.withValues(alpha: cbt.isDark ? 0.06 : 0.025),
      cbt.paper,
    );
  }

  ValueNotifier<int> _revisionNotifierForSub(String key) {
    return _subRevisionNotifiers.putIfAbsent(key, () => ValueNotifier<int>(0));
  }

  void _syncSubAnswerValue(String qId, String subId, String value) {
    final key = '$qId::$subId';
    final wasNonEmpty = (_subAnswers[key] ?? '').trim().isNotEmpty;
    _subAnswers[key] = value;
    if (subId == 'main') {
      if (value.isEmpty) {
        _answers.remove(qId);
      } else {
        _answers[qId] = value;
      }
    }
    final rev = _revisionNotifierForSub(key);
    rev.value = rev.value + 1;
    final isNonEmpty = value.trim().isNotEmpty;
    if (wasNonEmpty != isNonEmpty && mounted) {
      setState(() {});
    }
  }

  TextEditingController _controllerForSub(String qId, String subId) {
    final key = '$qId::$subId';
    return _subControllers.putIfAbsent(key, () {
      final initial =
          _subAnswers[key] ?? (subId == 'main' ? (_answers[qId] ?? '') : '');
      if (initial.isNotEmpty) {
        _subAnswers[key] = initial;
        if (subId == 'main') _answers[qId] = initial;
      }
      _undoStacks[key] = [initial];
      _redoStacks[key] = [];
      _revisionNotifierForSub(key);
      final ctrl = TextEditingController(text: initial);
      ctrl.addListener(() {
        if (_applyingHistory) return;
        final next = ctrl.text;
        final stack = _undoStacks.putIfAbsent(key, () => ['']);
        if (stack.isEmpty || stack.last != next) {
          stack.add(next);
          if (stack.length > 60) stack.removeAt(0);
          _redoStacks[key]?.clear();
        }
        _syncSubAnswerValue(qId, subId, next);
        _subSaveDebounce.schedule(
          key,
          const Duration(milliseconds: 650),
          () {
            if (mounted) {
              _saveDraft(
                qId,
                next,
                subQuestionId: subId == 'main' ? null : subId,
              );
            }
          },
        );
      });
      return ctrl;
    });
  }

  void _undoSub(String qId, String subId, TextEditingController ctrl) {
    final key = '$qId::$subId';
    final undo = _undoStacks[key];
    if (undo == null || undo.length <= 1) return;
    final popped = undo.removeLast();
    _redoStacks.putIfAbsent(key, () => []).add(popped);
    _applyingHistory = true;
    ctrl.text = undo.last;
    ctrl.selection = TextSelection.collapsed(offset: ctrl.text.length);
    _applyingHistory = false;
    _syncSubAnswerValue(qId, subId, undo.last);
    _saveDraft(qId, undo.last, subQuestionId: subId == 'main' ? null : subId);
  }

  void _redoSub(String qId, String subId, TextEditingController ctrl) {
    final key = '$qId::$subId';
    final redo = _redoStacks[key];
    if (redo == null || redo.isEmpty) return;
    final next = redo.removeLast();
    _undoStacks.putIfAbsent(key, () => []).add(next);
    _applyingHistory = true;
    ctrl.text = next;
    ctrl.selection = TextSelection.collapsed(offset: ctrl.text.length);
    _applyingHistory = false;
    _syncSubAnswerValue(qId, subId, next);
    _saveDraft(qId, next, subQuestionId: subId == 'main' ? null : subId);
  }

  Future<void> _selectOption(QuestionItem q, String optionKey) async {
    if (_report != null) return;
    final normalized = optionKey.trim().toUpperCase();
    if (normalized.isEmpty) return;
    HapticFeedback.selectionClick();
    String nextAnswer;
    if (q.kind.isMulti) {
      final current = _parseOptionLetters(_answers[q.id]).toSet();
      if (!current.remove(normalized)) {
        current.add(normalized);
      }
      final sorted = current.toList()..sort();
      nextAnswer = sorted.join(',');
    } else {
      nextAnswer = normalized;
    }

    setState(() {
      if (nextAnswer.isEmpty) {
        _answers.remove(q.id);
      } else {
        _answers[q.id] = nextAnswer;
      }
    });

    await _saveDraft(q.id, nextAnswer);
  }

  Future<void> _saveDraft(
    String qId,
    String answer, {
    String? subQuestionId,
  }) async {
    try {
      await ref.read(qingMeiApiProvider).exerciseSaveAnswer(
            SaveAnswerRequest(
              paperId: _paper?.paperId ?? widget.paperId,
              recordId: _paper?.recordId ?? widget.recordId,
              item: AnswerItemPayload(
                questionId: qId,
                subQuestionId: subQuestionId,
                answer: answer,
                elapsedMs: _elapsedSecs * 1000,
                isMarked: _markedIds.contains(qId),
              ),
            ),
          );
      if (mounted) {
        ref.read(syncSummaryProvider.notifier).refresh();
      }
    } catch (_) {}
  }

  Future<void> _toggleMark(QuestionItem q) async {
    HapticFeedback.selectionClick();
    setState(() {
      if (!_markedIds.remove(q.id)) _markedIds.add(q.id);
    });
    await _saveDraft(q.id, _answers[q.id] ?? '');
  }

  Future<void> _toggleFavorite(QuestionItem q) async {
    HapticFeedback.selectionClick();
    final next = !_favoritedIds.contains(q.id);
    setState(() {
      if (next) {
        _favoritedIds.add(q.id);
      } else {
        _favoritedIds.remove(q.id);
      }
    });
    try {
      await ref.read(qingMeiApiProvider).pbToggleFavorite(
            q.id,
            next,
            businessType: ref.read(activeBusinessTypeProvider),
            questionTypeId: widget.questionTypeId,
            kindId: widget.kindId,
          );
      if (mounted) showCupertinoToast(context, next ? '已收藏题目' : '已取消收藏');
    } catch (e) {
      if (!mounted) return;
      setState(() {
        if (next) {
          _favoritedIds.remove(q.id);
        } else {
          _favoritedIds.add(q.id);
        }
      });
      showCupertinoToast(context, '收藏失败：$e', isError: true);
    }
  }

  Future<void> _editNote(QuestionItem q) async {
    final savedText = await showCupertinoAdaptiveModal<String>(
      context: context,
      title: '题目笔记',
      builder: (ctx) => _CbtNoteModalBody(
        initialText: _notes[q.id] ?? '',
        onSave: (text) => ref.read(qingMeiApiProvider).pbSaveNote(
              SaveQuestionNoteRequest(questionId: q.id, content: text),
            ),
      ),
    );
    if (savedText != null && mounted) {
      setState(() => _notes[q.id] = savedText);
      showCupertinoToast(context, '笔记已保存');
    }
  }

  Future<void> _openTeacherVideoDialog(QuestionItem q) async {
    final videoId = q.videoId ?? q.id;
    final videoSignFuture = ref.read(qingMeiApiProvider).pbTeacherVideoSign(
          TeacherVideoSignRequest(questionId: q.id, videoId: videoId),
        );
    await showCupertinoAdaptiveModal<void>(
      context: context,
      title: '名师视频解析',
      maxDialogWidth: 680,
      builder: (ctx) => FutureBuilder<TeacherVideoSignInfo>(
        future: videoSignFuture,
        builder: (ctx, snap) {
          final p = ctx.qmCupertino;
          if (snap.connectionState == ConnectionState.waiting) {
            return const Padding(
              padding: EdgeInsets.symmetric(vertical: 28),
              child: Center(child: CupertinoActivityIndicator()),
            );
          }
          if (snap.hasError || !snap.hasData) {
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Text(
                '获取视频解析失败：${snap.error ?? '暂无视频数据'}',
                style: TextStyle(
                  fontSize: 13.5,
                  color: p.destructive,
                  decoration: TextDecoration.none,
                ),
              ),
            );
          }
          final info = snap.data!;
          final playInfo = LessonPlayInfo.fromTeacherVideoSign(
            info,
            questionId: q.id,
          );
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              CupertinoLessonPlayerWidget(
                playInfo: playInfo,
                compact: true,
              ),
            ],
          );
        },
      ),
      actionsBuilder: (ctx) => [
        CupertinoButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('关闭'),
        ),
      ],
    );
  }

  Future<void> _runAiScore(QuestionItem q, SubQuestionItem sub) async {
    final key = '${q.id}::${sub.id}';
    final userAnswer = (_subAnswers[key] ?? '').trim();
    if (userAnswer.isEmpty) {
      showCupertinoToast(context, '请先输入作答内容再进行 AI 批改', isError: true);
      return;
    }
    setState(() => _scoringKeys.add(key));
    try {
      await _saveDraft(
        q.id,
        userAnswer,
        subQuestionId: sub.id == 'main' ? null : sub.id,
      );
      final res = await ref.read(qingMeiApiProvider).exerciseAiScore(
            AiSubjectiveScoreRequest(
              questionId: q.id,
              subQuestionId: sub.id == 'main' ? null : sub.id,
              userAnswer: userAnswer,
              paperId: _paper?.paperId ?? widget.paperId,
              recordId: _paper?.recordId ?? widget.recordId,
            ),
          );
      if (!mounted) return;
      setState(() {
        _aiScores[key] = res;
        _scoringKeys.remove(key);
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _scoringKeys.remove(key));
      showCupertinoToast(
        context,
        e is ApiErrorDto ? e.message : 'AI 批改失败：$e',
        isError: true,
      );
    }
  }

  Future<void> _submitPaper() async {
    if (_report != null) {
      setState(() => _showingReport = true);
      return;
    }
    final paper = _paper;
    if (paper == null || _submitting) return;
    _subSaveDebounce.flushAll();
    final answeredCount = _countAnswered(paper);
    final confirmed = await showCupertinoConfirmDialog(
      context: context,
      title: '确认交卷',
      content: '已作答 $answeredCount/${paper.questions.length} 题，提交后将生成成绩报告并展示解析。',
      confirmText: '交卷',
    );
    if (!confirmed || !mounted) return;

    setState(() => _submitting = true);
    try {
      final payloads = <AnswerItemPayload>[];
      for (final q in paper.questions) {
        if (q.subQuestions.isNotEmpty) {
          for (final sub in q.subQuestions) {
            final key = '${q.id}::${sub.id}';
            payloads.add(
              AnswerItemPayload(
                questionId: q.id,
                subQuestionId: sub.id,
                answer: _subAnswers[key] ?? '',
                elapsedMs: _elapsedSecs * 1000,
                isMarked: _markedIds.contains(q.id),
              ),
            );
          }
        } else {
          final answer =
              _answers[q.id] ?? _subAnswers['${q.id}::main'] ?? '';
          payloads.add(
            AnswerItemPayload(
              questionId: q.id,
              answer: answer,
              elapsedMs: _elapsedSecs * 1000,
              isMarked: _markedIds.contains(q.id),
            ),
          );
        }
      }
      final report = await ref.read(qingMeiApiProvider).exerciseSubmitPaper(
            SubmitPracticeRequest(
              paperId: paper.paperId,
              recordId: paper.recordId ?? widget.recordId,
              elapsedSecs: _elapsedSecs,
              answers: payloads,
            ),
          );
      if (!mounted) return;
      _timer?.cancel();
      setState(() {
        _report = report;
        _showingReport = true;
        _submitting = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _submitting = false);
      showCupertinoToast(
        context,
        e is ApiErrorDto ? e.message : '交卷失败：$e',
        isError: true,
      );
    }
  }

  Future<void> _openAppearanceModal() async {
    await showCupertinoAdaptiveModal<void>(
      context: context,
      title: '外观与字号',
      maxDialogWidth: 520,
      builder: (ctx) => Consumer(
        builder: (ctx, ref, _) {
          final prefs = ref.watch(preferencesProvider);
          final p = ctx.qmCupertino;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const CupertinoSectionHeader(
                title: '机考纸张与色彩主题（独立于全局明暗模式）',
                padding: EdgeInsets.fromLTRB(2, 0, 2, 10),
              ),
              LayoutBuilder(
                builder: (context, constraints) {
                  final cols = constraints.maxWidth >= 420 ? 3 : 2;
                  const gap = 10.0;
                  final tileW = (constraints.maxWidth - gap * (cols - 1)) / cols;
                  return Wrap(
                    spacing: gap,
                    runSpacing: gap,
                    children: [
                      for (final theme in CbtTheme.values)
                        SizedBox(
                          width: tileW,
                          child: _CbtThemePreviewTile(
                            palette: CbtThemePalette.of(theme),
                            selected: prefs.cbtTheme == theme,
                            onTap: () {
                              HapticFeedback.selectionClick();
                              ref
                                  .read(preferencesProvider.notifier)
                                  .setCbtTheme(theme);
                            },
                          ),
                        ),
                    ],
                  );
                },
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  Text(
                    '题目字号',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: p.label,
                      decoration: TextDecoration.none,
                    ),
                  ),
                  const SizedBox(width: 8),
                  CupertinoPillBadge(
                    label: '${(prefs.fontScale * 100).round()}%',
                    color: p.accent,
                  ),
                  const Spacer(),
                  CupertinoButton.tinted(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    minimumSize: Size.zero,
                    onPressed: prefs.fontScale <= 0.86
                        ? null
                        : () => ref
                            .read(preferencesProvider.notifier)
                            .setFontScale(
                              (prefs.fontScale - 0.1).clamp(0.85, 1.45),
                            ),
                    child: const Text(
                      'A-',
                      style:
                          TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                    ),
                  ),
                  const SizedBox(width: 6),
                  CupertinoButton.tinted(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    minimumSize: Size.zero,
                    onPressed: prefs.fontScale >= 1.44
                        ? null
                        : () => ref
                            .read(preferencesProvider.notifier)
                            .setFontScale(
                              (prefs.fontScale + 0.1).clamp(0.85, 1.45),
                            ),
                    child: const Text(
                      'A+',
                      style:
                          TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                    ),
                  ),
                  if ((prefs.fontScale - 1.0).abs() >= 0.01) ...[
                    const SizedBox(width: 6),
                    CupertinoButton(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      minimumSize: Size.zero,
                      onPressed: () => ref
                          .read(preferencesProvider.notifier)
                          .setFontScale(1.0),
                      child: const Text('重置', style: TextStyle(fontSize: 13)),
                    ),
                  ],
                ],
              ),
              CupertinoSlider(
                value: prefs.fontScale.clamp(0.85, 1.45),
                min: 0.85,
                max: 1.45,
                divisions: 12,
                onChanged: (v) => ref
                    .read(preferencesProvider.notifier)
                    .setFontScale(double.parse(v.toStringAsFixed(2))),
              ),
              const SizedBox(height: 6),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: CbtThemePalette.of(prefs.cbtTheme).paper,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: CbtThemePalette.of(prefs.cbtTheme).border,
                    width: QingMeiCupertinoMetrics.hairline,
                  ),
                ),
                child: Text(
                  '甲将自有房屋出租给乙，租赁期内甲欲出售该房屋，乙在同等条件下享有优先购买权。',
                  style: TextStyle(
                    fontSize: 14.5 * prefs.fontScale,
                    height: 1.65,
                    color: CbtThemePalette.of(prefs.cbtTheme).text,
                    decoration: TextDecoration.none,
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  List<AnswerSheetItemState> _buildSheetItems(ExercisePaper paper) {
    final reportMap = {
      for (final item in _report?.items ?? const <PracticeReportItem>[])
        item.questionId: item.isCorrect,
    };
    return [
      for (int i = 0; i < paper.questions.length; i++)
        AnswerSheetItemState(
          index: i,
          answered: _isAnswered(paper.questions[i]),
          marked: _markedIds.contains(paper.questions[i].id),
          isCorrect:
              reportMap[paper.questions[i].id] ?? paper.questions[i].isCorrect,
        ),
    ];
  }

  Future<void> _openAnswerSheet(CbtThemePalette cbt) async {
    final paper = _paper;
    if (paper == null) return;
    final items = _buildSheetItems(paper);
    final answered = items.where((e) => e.answered).length;
    await showCupertinoAdaptiveModal<void>(
      context: context,
      title: '答题卡（已答 $answered/${paper.questions.length}）',
      builder: (ctx) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildSheetLegend(cbt),
          const SizedBox(height: 14),
          CupertinoAnswerSheetGrid(
            items: items,
            currentIndex: _currentIndex,
            accentColor: cbt.accent,
            textColor: cbt.text,
            borderColor: cbt.border,
            surfaceColor: cbt.paper,
            onSelect: (idx) {
              Navigator.of(ctx).pop();
              setState(() {
                _currentIndex = idx;
                _showingReport = false;
              });
            },
          ),
        ],
      ),
    );
  }

  Future<void> _openStatuteLookup() async {
    final api = ref.read(qingMeiApiProvider);
    await showCupertinoAdaptiveModal<void>(
      context: context,
      title: '离线法条速查（FTS5）',
      maxDialogWidth: 620,
      builder: (ctx) => _CbtStatuteLookupModalBody(
        onSearch: (kw) =>
            api.lawSearchOffline(LawSearchQuery(keywords: kw, limit: 30)),
      ),
    );
  }

  int _countAnswered(ExercisePaper paper) {
    int count = 0;
    for (final q in paper.questions) {
      if (_isAnswered(q)) count++;
    }
    return count;
  }

  bool _isAnswered(QuestionItem q) {
    if (q.subQuestions.isNotEmpty) {
      return q.subQuestions.any(
        (s) => (_subAnswers['${q.id}::${s.id}'] ?? '').trim().isNotEmpty,
      );
    }
    final single = _answers[q.id] ?? _subAnswers['${q.id}::main'] ?? '';
    return single.trim().isNotEmpty;
  }

  void _handleKeyEvent(KeyEvent event) {
    if (event is! KeyDownEvent) return;
    final primaryFocus = FocusManager.instance.primaryFocus;
    if (primaryFocus?.context?.widget is EditableText) return;
    final q = _currentQuestion;
    if (q == null || _isCurrentSubjective || _showingReport) return;

    final key = event.logicalKey;
    final total = _paper?.questions.length ?? 0;
    if (key == LogicalKeyboardKey.arrowLeft && _currentIndex > 0) {
      setState(() => _currentIndex -= 1);
    } else if (key == LogicalKeyboardKey.arrowRight &&
        _currentIndex < total - 1) {
      setState(() => _currentIndex += 1);
    } else if (key == LogicalKeyboardKey.keyM ||
        key == LogicalKeyboardKey.space) {
      _toggleMark(q);
    } else if (_report == null) {
      final keyMap = <LogicalKeyboardKey, String>{
        LogicalKeyboardKey.keyA: 'A',
        LogicalKeyboardKey.digit1: 'A',
        LogicalKeyboardKey.keyB: 'B',
        LogicalKeyboardKey.digit2: 'B',
        LogicalKeyboardKey.keyC: 'C',
        LogicalKeyboardKey.digit3: 'C',
        LogicalKeyboardKey.keyD: 'D',
        LogicalKeyboardKey.digit4: 'D',
        LogicalKeyboardKey.keyE: 'E',
        LogicalKeyboardKey.digit5: 'E',
        LogicalKeyboardKey.keyF: 'F',
        LogicalKeyboardKey.digit6: 'F',
      };
      final mapped = keyMap[key];
      if (mapped != null) {
        final hasOption = q.options.asMap().entries.any(
              (entry) => _resolvedOptionKey(entry.value, entry.key) == mapped,
            );
        if (hasOption) _selectOption(q, mapped);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final prefs = ref.watch(preferencesProvider);
    final cbt = CbtThemePalette.of(prefs.cbtTheme);
    final fontScale = prefs.fontScale;
    final width = MediaQuery.sizeOf(context).width;
    final isPhone = QingMeiBreakpoints.isPhone(width);
    final isDesktop = QingMeiBreakpoints.isDesktop(width);
    final showWinTitleBar =
        widget.forceShowWindowsTitleBarForTest || isWindowsDesktopRuntime;
    final canShowRightRail =
        width >= 1120 && !_isCurrentSubjective && !_showingReport;
    final showRightRail = canShowRightRail && _showDesktopSheetRail;

    final localTheme = QingMeiCupertinoTheme.build(
      cbt.isDark ? UiThemeMode.dark : UiThemeMode.light,
    ).copyWith(
      primaryColor: cbt.accent,
      scaffoldBackgroundColor: cbt.background,
    );

    final overlay = SystemUiOverlayStyle(
      statusBarColor: CupertinoColors.transparent,
      systemNavigationBarColor: CupertinoColors.transparent,
      statusBarIconBrightness: cbt.isDark ? Brightness.light : Brightness.dark,
      systemNavigationBarIconBrightness:
          cbt.isDark ? Brightness.light : Brightness.dark,
    );

    final qs = _paper?.questions ?? const [];
    final progressRatio = qs.isEmpty
        ? 0.0
        : ((_currentIndex + 1) / qs.length).clamp(0.0, 1.0);

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: overlay,
      child: CupertinoTheme(
        data: localTheme,
        child: KeyboardListener(
          focusNode: _keyboardFocusNode,
          autofocus: true,
          onKeyEvent: _handleKeyEvent,
          child: CupertinoPageScaffold(
            backgroundColor: cbt.background,
            child: Column(
              children: [
                if (showWinTitleBar)
                  _buildDesktopTitleBar(
                    cbt: cbt,
                    isDesktop: isDesktop,
                    canShowRightRail: canShowRightRail,
                  )
                else
                  _buildMobilePadHeader(
                    cbt: cbt,
                    isPhone: isPhone,
                    canShowRightRail: canShowRightRail,
                  ),
                // Hairline progress indicator directly below the single unified header
                SizedBox(
                  height: 2.5,
                  child: Stack(
                    children: [
                      Container(
                        color: cbt.border.withValues(alpha: 0.55),
                      ),
                      if (!_loading && _error == null && qs.isNotEmpty)
                        FractionallySizedBox(
                          widthFactor: _showingReport ? 1.0 : progressRatio,
                          child: Container(color: cbt.accent),
                        ),
                    ],
                  ),
                ),
                Expanded(
                  child: _loading
                      ? const CupertinoLoadingView(message: '正在组卷加载...')
                      : _error != null
                          ? CupertinoErrorView(
                              error: _error!,
                              onRetry: _loadPaper,
                            )
                          : (_showingReport && _report != null)
                              ? _buildReportView(_report!, cbt, isPhone)
                              : Row(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    Expanded(
                                      child: _buildQuestionWorkspace(
                                        cbt,
                                        fontScale,
                                        isPhone,
                                      ),
                                    ),
                                    if (showRightRail && _paper != null)
                                      _buildDesktopSheetRail(cbt, _paper!),
                                  ],
                                ),
                ),
                if (!_loading &&
                    _error == null &&
                    !_showingReport &&
                    qs.isNotEmpty)
                  _buildBottomNavBar(
                    cbt: cbt,
                    isPhone: isPhone,
                    showSheetTrigger: !showRightRail,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildDesktopTitleBar({
    required CbtThemePalette cbt,
    required bool isDesktop,
    required bool canShowRightRail,
  }) {
    final qs = _paper?.questions ?? const [];
    final title = _paper?.title.isNotEmpty == true
        ? _paper!.title
        : (widget.title ?? '机考刷题');
    final progress = qs.isEmpty ? '0/0' : '${_currentIndex + 1}/${qs.length}';
    final barBg = _barSurface(cbt);

    return CupertinoWindowTitleBar(
      forceShowForTest: widget.forceShowWindowsTitleBarForTest,
      backgroundColor: barBg,
      foregroundColor: cbt.text,
      showBottomBorder: false,
      leading: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          CupertinoButton(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            minimumSize: const Size(30, 30),
            onPressed: _exitPage,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(CupertinoIcons.back, size: 17, color: cbt.accent),
                const SizedBox(width: 2),
                Text(
                  '返回',
                  style: TextStyle(fontSize: 13.5, color: cbt.accent),
                ),
              ],
            ),
          ),
          Container(
            width: QingMeiCupertinoMetrics.hairline,
            height: 16,
            margin: const EdgeInsets.symmetric(horizontal: 8),
            color: cbt.border,
          ),
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: isDesktop ? 260 : 160),
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
                color: cbt.text,
                decoration: TextDecoration.none,
              ),
            ),
          ),
          if (qs.isNotEmpty) ...[
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: cbt.accentContainer,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                progress,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: cbt.accent,
                  fontFeatures: const [FontFeature.tabularFigures()],
                  decoration: TextDecoration.none,
                ),
              ),
            ),
          ],
        ],
      ),
      center: _buildTimerCapsule(cbt),
      trailing: [
        if (_report != null && !_showingReport) ...[
          _buildToolbarPill(
            cbt: cbt,
            icon: CupertinoIcons.chart_bar_alt_fill,
            label: isDesktop ? '成绩单' : null,
            active: true,
            onPressed: () => setState(() => _showingReport = true),
          ),
          const SizedBox(width: 4),
        ],
        _buildToolbarPill(
          cbt: cbt,
          icon: CupertinoIcons.book,
          label: isDesktop ? '法条' : null,
          onPressed: _openStatuteLookup,
        ),
        const SizedBox(width: 4),
        _buildToolbarPill(
          cbt: cbt,
          icon: CupertinoIcons.textformat_size,
          label: isDesktop ? '外观' : null,
          onPressed: _openAppearanceModal,
        ),
        const SizedBox(width: 4),
        _buildToolbarPill(
          cbt: cbt,
          icon: CupertinoIcons.square_grid_2x2,
          label: isDesktop ? '答题卡' : null,
          active: canShowRightRail && _showDesktopSheetRail,
          onPressed: () {
            if (canShowRightRail) {
              setState(() => _showDesktopSheetRail = !_showDesktopSheetRail);
            } else {
              _openAnswerSheet(cbt);
            }
          },
        ),
        const SizedBox(width: 6),
        const CupertinoSyncBadge(compact: true),
        const SizedBox(width: 4),
      ],
    );
  }

  Widget _buildMobilePadHeader({
    required CbtThemePalette cbt,
    required bool isPhone,
    required bool canShowRightRail,
  }) {
    final qs = _paper?.questions ?? const [];
    final title = _paper?.title.isNotEmpty == true
        ? _paper!.title
        : (widget.title ?? '机考刷题');
    final progress = qs.isEmpty ? '0/0' : '${_currentIndex + 1}/${qs.length}';
    final barBg = _barSurface(cbt);

    return ColoredBox(
      color: barBg,
      child: SafeArea(
        bottom: false,
        child: Container(
          height: 48,
          padding: EdgeInsets.symmetric(horizontal: isPhone ? 8 : 14),
          child: Row(
            children: [
              CupertinoButton(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                minimumSize: const Size(32, 32),
                onPressed: _exitPage,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(CupertinoIcons.back, size: 21, color: cbt.accent),
                    if (!isPhone)
                      Text(
                        '返回',
                        style: TextStyle(fontSize: 15, color: cbt.accent),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: isPhone
                    ? Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w600,
                              color: cbt.text,
                              decoration: TextDecoration.none,
                            ),
                          ),
                          Row(
                            children: [
                              Text(
                                '第 $progress 题',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w500,
                                  color: cbt.accent,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                  decoration: TextDecoration.none,
                                ),
                              ),
                              ValueListenableBuilder<int>(
                                valueListenable: _elapsedSecsNotifier,
                                builder: (_, secs, _) => Text(
                                  ' · ${formatDurationSecs(secs)}',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: cbt.mutedText,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                    decoration: TextDecoration.none,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      )
                    : Row(
                        children: [
                          Flexible(
                            child: Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 15.5,
                                fontWeight: FontWeight.w600,
                                color: cbt.text,
                                decoration: TextDecoration.none,
                              ),
                            ),
                          ),
                          if (qs.isNotEmpty) ...[
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: cbt.accentContainer,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                progress,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: cbt.accent,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                  decoration: TextDecoration.none,
                                ),
                              ),
                            ),
                          ],
                          const SizedBox(width: 8),
                          _buildTimerCapsule(cbt),
                        ],
                      ),
              ),
              const SizedBox(width: 4),
              if (_report != null && !_showingReport) ...[
                _buildToolbarPill(
                  cbt: cbt,
                  icon: CupertinoIcons.chart_bar_alt_fill,
                  label: isPhone ? null : '成绩单',
                  active: true,
                  onPressed: () => setState(() => _showingReport = true),
                ),
                const SizedBox(width: 4),
              ],
              _buildToolbarPill(
                cbt: cbt,
                icon: CupertinoIcons.book,
                label: isPhone ? null : '法条',
                onPressed: _openStatuteLookup,
              ),
              const SizedBox(width: 4),
              _buildToolbarPill(
                cbt: cbt,
                icon: CupertinoIcons.textformat_size,
                label: isPhone ? null : '外观',
                onPressed: _openAppearanceModal,
              ),
              const SizedBox(width: 4),
              _buildToolbarPill(
                cbt: cbt,
                icon: CupertinoIcons.square_grid_2x2,
                label: isPhone ? null : '答题卡',
                active: canShowRightRail && _showDesktopSheetRail,
                onPressed: () {
                  if (canShowRightRail) {
                    setState(
                      () => _showDesktopSheetRail = !_showDesktopSheetRail,
                    );
                  } else {
                    _openAnswerSheet(cbt);
                  }
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTimerCapsule(CbtThemePalette cbt) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: cbt.background,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: cbt.border,
          width: QingMeiCupertinoMetrics.hairline,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            _report != null
                ? CupertinoIcons.checkmark_seal_fill
                : CupertinoIcons.timer,
            size: 13.5,
            color: _report != null ? cbt.accent : cbt.mutedText,
          ),
          const SizedBox(width: 5),
          ValueListenableBuilder<int>(
            valueListenable: _elapsedSecsNotifier,
            builder: (_, secs, _) => Text(
              _report != null
                  ? '已交卷 · ${formatDurationSecs(secs)}'
                  : formatDurationSecs(secs),
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: cbt.text,
                fontFeatures: const [FontFeature.tabularFigures()],
                decoration: TextDecoration.none,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildToolbarPill({
    required CbtThemePalette cbt,
    required IconData icon,
    required VoidCallback onPressed,
    String? label,
    bool active = false,
  }) {
    final fg = active ? cbt.accent : cbt.text.withValues(alpha: 0.78);
    return CupertinoButton(
      padding: EdgeInsets.zero,
      minimumSize: Size.zero,
      onPressed: onPressed,
      child: Container(
        height: 30,
        padding: EdgeInsets.symmetric(horizontal: label != null ? 9 : 7),
        decoration: BoxDecoration(
          color: active ? cbt.accentContainer : cbt.background,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: active ? cbt.accent.withValues(alpha: 0.45) : cbt.border,
            width: QingMeiCupertinoMetrics.hairline,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15.5, color: fg),
            if (label != null) ...[
              const SizedBox(width: 5),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                  color: fg,
                  decoration: TextDecoration.none,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildDesktopSheetRail(CbtThemePalette cbt, ExercisePaper paper) {
    final items = _buildSheetItems(paper);
    final answered = items.where((e) => e.answered).length;
    final marked = items.where((e) => e.marked).length;

    return Container(
      width: 276,
      decoration: BoxDecoration(
        color: cbt.paper,
        border: Border(
          left: BorderSide(
            color: cbt.border,
            width: QingMeiCupertinoMetrics.hairline,
          ),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
            child: Row(
              children: [
                Icon(
                  CupertinoIcons.square_grid_2x2_fill,
                  size: 16,
                  color: cbt.accent,
                ),
                const SizedBox(width: 7),
                Text(
                  '答题卡',
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                    color: cbt.text,
                    decoration: TextDecoration.none,
                  ),
                ),
                const Spacer(),
                Text(
                  '$answered/${paper.questions.length}',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: cbt.accent,
                    fontFeatures: const [FontFeature.tabularFigures()],
                    decoration: TextDecoration.none,
                  ),
                ),
                if (marked > 0) ...[
                  const SizedBox(width: 6),
                  Text(
                    '· $marked 标记',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: CupertinoColors.systemOrange,
                      decoration: TextDecoration.none,
                    ),
                  ),
                ],
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
            child: _buildSheetLegend(cbt),
          ),
          Container(
            height: QingMeiCupertinoMetrics.hairline,
            color: cbt.border,
          ),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: CupertinoAnswerSheetGrid(
                items: items,
                currentIndex: _currentIndex,
                accentColor: cbt.accent,
                textColor: cbt.text,
                borderColor: cbt.border,
                surfaceColor: cbt.background,
                onSelect: (idx) => setState(() => _currentIndex = idx),
              ),
            ),
          ),
          Container(
            height: QingMeiCupertinoMetrics.hairline,
            color: cbt.border,
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    _ShortcutHint(keys: '←/→', label: '切题', cbt: cbt),
                    _ShortcutHint(keys: 'A-D', label: '选项', cbt: cbt),
                    _ShortcutHint(keys: 'M', label: '标记', cbt: cbt),
                  ],
                ),
                const SizedBox(height: 10),
                CupertinoButton(
                  padding: const EdgeInsets.symmetric(vertical: 9),
                  minimumSize: Size.zero,
                  color: cbt.accent,
                  borderRadius: BorderRadius.circular(
                    QingMeiCupertinoMetrics.controlRadius,
                  ),
                  onPressed: _submitting ? null : _submitPaper,
                  child: _submitting
                      ? CupertinoActivityIndicator(
                          color: _onAccent(cbt),
                          radius: 8,
                        )
                      : Text(
                          _report != null ? '查看成绩单' : '交卷并评分',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: _onAccent(cbt),
                          ),
                        ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSheetLegend(CbtThemePalette cbt) {
    Widget dot(Color color, String label, {bool outlined = false}) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 9,
            height: 9,
            decoration: BoxDecoration(
              color: outlined ? CupertinoColors.transparent : color,
              borderRadius: BorderRadius.circular(3),
              border: outlined ? Border.all(color: color, width: 1) : null,
            ),
          ),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              color: cbt.mutedText,
              decoration: TextDecoration.none,
            ),
          ),
        ],
      );
    }

    return Wrap(
      spacing: 12,
      runSpacing: 6,
      children: [
        dot(cbt.accent, '当前'),
        if (_report != null) ...[
          dot(CupertinoColors.systemGreen, '答对'),
          dot(CupertinoColors.systemRed, '答错'),
        ] else ...[
          dot(cbt.accentContainer, '已答'),
          dot(cbt.border, '未答', outlined: true),
        ],
        dot(CupertinoColors.systemOrange, '标记'),
      ],
    );
  }

  Widget _buildQuestionWorkspace(
    CbtThemePalette cbt,
    double fontScale,
    bool isPhone,
  ) {
    final q = _currentQuestion;
    if (q == null) {
      return CupertinoEmptyView(
        icon: CupertinoIcons.doc_text,
        title: '试卷暂无题目',
        action: CupertinoButton.filled(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
          onPressed: _exitPage,
          child: const Text('返回题库', style: TextStyle(fontSize: 14)),
        ),
      );
    }

    if (_isCurrentSubjective) {
      return _buildSubjectiveWorkspace(q, cbt, fontScale, isPhone);
    }
    return _buildObjectiveWorkspace(q, cbt, fontScale, isPhone);
  }

  Widget _buildObjectiveWorkspace(
    QuestionItem q,
    CbtThemePalette cbt,
    double fontScale,
    bool isPhone,
  ) {
    final selectedKeys = _parseOptionLetters(_answers[q.id]);
    final correctKeys = _parseOptionLetters(q.correctAnswer);
    final revealed = _revealedAnalysis[q.id] == true || _report != null;
    final marked = _markedIds.contains(q.id);
    final fav = _favoritedIds.contains(q.id);
    final note = _notes[q.id]?.trim() ?? '';
    final padH = isPhone ? 16.0 : 28.0;

    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(padH, isPhone ? 14 : 22, padH, 32),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 780),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Stem Card
              Container(
                padding: EdgeInsets.all(isPhone ? 16 : 20),
                decoration: BoxDecoration(
                  color: cbt.paper,
                  borderRadius: BorderRadius.circular(
                    QingMeiCupertinoMetrics.cardRadius,
                  ),
                  border: Border.all(
                    color: cbt.border,
                    width: QingMeiCupertinoMetrics.hairline,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          '第 ${_currentIndex + 1} 题',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: cbt.accent,
                            fontFeatures: const [FontFeature.tabularFigures()],
                            decoration: TextDecoration.none,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2.5,
                          ),
                          decoration: BoxDecoration(
                            color: cbt.accentContainer,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            q.kind.label,
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: cbt.accent,
                              decoration: TextDecoration.none,
                            ),
                          ),
                        ),
                        if (q.sourceName?.isNotEmpty == true) ...[
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              q.sourceName!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                color: cbt.mutedText,
                                decoration: TextDecoration.none,
                              ),
                            ),
                          ),
                        ] else
                          const Spacer(),
                        _QuestionActionChip(
                          icon: marked
                              ? CupertinoIcons.flag_fill
                              : CupertinoIcons.flag,
                          label: isPhone ? null : '标记',
                          active: marked,
                          activeColor: CupertinoColors.systemOrange,
                          cbt: cbt,
                          onTap: () => _toggleMark(q),
                        ),
                        const SizedBox(width: 6),
                        _QuestionActionChip(
                          icon: fav
                              ? CupertinoIcons.star_fill
                              : CupertinoIcons.star,
                          label: isPhone ? null : '收藏',
                          active: fav,
                          activeColor: CupertinoColors.systemOrange,
                          cbt: cbt,
                          onTap: () => _toggleFavorite(q),
                        ),
                        if (q.videoId?.isNotEmpty == true) ...[
                          const SizedBox(width: 6),
                          _QuestionActionChip(
                            icon: CupertinoIcons.play_circle,
                            label: isPhone ? null : '视频解析',
                            active: false,
                            activeColor: cbt.accent,
                            cbt: cbt,
                            onTap: () => _openTeacherVideoDialog(q),
                          ),
                        ],
                        const SizedBox(width: 6),
                        _QuestionActionChip(
                          icon: CupertinoIcons.square_pencil,
                          label: isPhone ? null : '笔记',
                          active: note.isNotEmpty,
                          activeColor: cbt.accent,
                          cbt: cbt,
                          onTap: () => _editNote(q),
                        ),
                      ],
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Container(
                        height: QingMeiCupertinoMetrics.hairline,
                        color: cbt.border.withValues(alpha: 0.7),
                      ),
                    ),
                    CupertinoRichHtmlView(
                      html: q.stemHtml,
                      fontSize: 15.5 * fontScale,
                      lineHeight: 1.7,
                      textColor: cbt.text,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              // Options
              for (int i = 0; i < q.options.length; i++) ...[
                _buildOptionTile(
                  q: q,
                  opt: q.options[i],
                  optKey: _resolvedOptionKey(q.options[i], i),
                  selected: selectedKeys
                      .contains(_resolvedOptionKey(q.options[i], i)),
                  revealed: revealed,
                  isCorrectOption: correctKeys
                      .contains(_resolvedOptionKey(q.options[i], i)),
                  cbt: cbt,
                  fontScale: fontScale,
                ),
                const SizedBox(height: 9),
              ],
              const SizedBox(height: 6),
              // Actions row
              Row(
                children: [
                  if (_report == null)
                    CupertinoButton(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 13,
                        vertical: 8,
                      ),
                      minimumSize: Size.zero,
                      color: revealed ? cbt.accentContainer : cbt.paper,
                      borderRadius: BorderRadius.circular(
                        QingMeiCupertinoMetrics.controlRadius,
                      ),
                      onPressed: () {
                        HapticFeedback.selectionClick();
                        setState(() => _revealedAnalysis[q.id] = !revealed);
                      },
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            revealed
                                ? CupertinoIcons.eye_slash
                                : CupertinoIcons.lightbulb,
                            size: 15,
                            color: cbt.accent,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            revealed ? '隐藏解析' : '查看解析',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              color: cbt.accent,
                            ),
                          ),
                        ],
                      ),
                    ),
                  if (q.kind.isMulti) ...[
                    const SizedBox(width: 10),
                    Text(
                      '多选 / 不定项，点击选项可多选或取消',
                      style: TextStyle(
                        fontSize: 12,
                        color: cbt.mutedText,
                        decoration: TextDecoration.none,
                      ),
                    ),
                  ],
                ],
              ),
              if (note.isNotEmpty) ...[
                const SizedBox(height: 12),
                _buildInlineNoteCard(q, note, cbt),
              ],
              if (revealed) ...[
                const SizedBox(height: 14),
                _buildAnalysisCard(
                  q: q,
                  selectedKeys: selectedKeys,
                  correctKeys: correctKeys,
                  cbt: cbt,
                  fontScale: fontScale,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildOptionTile({
    required QuestionItem q,
    required QuestionOption opt,
    required String optKey,
    required bool selected,
    required bool revealed,
    required bool isCorrectOption,
    required CbtThemePalette cbt,
    required double fontScale,
  }) {
    final success = CupertinoColors.systemGreen;
    final destructive = CupertinoColors.systemRed;

    Color tileBg = cbt.paper;
    Color borderClr = cbt.border;
    double borderWidth = QingMeiCupertinoMetrics.hairline;
    Color badgeBg = CupertinoColors.transparent;
    Color badgeBorder = cbt.mutedText.withValues(alpha: 0.65);
    Color badgeText = cbt.text;
    IconData? statusIcon;
    Color? statusColor;

    if (revealed && isCorrectOption) {
      tileBg = success.withValues(alpha: cbt.isDark ? 0.16 : 0.09);
      borderClr = success.withValues(alpha: 0.8);
      borderWidth = 1.4;
      badgeBg = success;
      badgeBorder = success;
      badgeText = CupertinoColors.white;
      statusIcon = CupertinoIcons.checkmark_circle_fill;
      statusColor = success;
    } else if (revealed && selected && !isCorrectOption) {
      tileBg = destructive.withValues(alpha: cbt.isDark ? 0.18 : 0.09);
      borderClr = destructive.withValues(alpha: 0.8);
      borderWidth = 1.4;
      badgeBg = destructive;
      badgeBorder = destructive;
      badgeText = CupertinoColors.white;
      statusIcon = CupertinoIcons.xmark_circle_fill;
      statusColor = destructive;
    } else if (selected) {
      tileBg = cbt.accentContainer.withValues(alpha: cbt.isDark ? 0.55 : 0.65);
      borderClr = cbt.accent;
      borderWidth = 1.5;
      badgeBg = cbt.accent;
      badgeBorder = cbt.accent;
      badgeText = _onAccent(cbt);
    }

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _selectOption(q, optKey),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 13),
        decoration: BoxDecoration(
          color: tileBg,
          borderRadius: BorderRadius.circular(
            QingMeiCupertinoMetrics.cardRadius,
          ),
          border: Border.all(color: borderClr, width: borderWidth),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 26,
              height: 26,
              margin: const EdgeInsets.only(top: 1),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: badgeBg,
                shape: q.kind.isMulti ? BoxShape.rectangle : BoxShape.circle,
                borderRadius:
                    q.kind.isMulti ? BorderRadius.circular(7) : null,
                border: Border.all(color: badgeBorder, width: 1.2),
              ),
              child: Text(
                optKey,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: badgeText,
                  decoration: TextDecoration.none,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: CupertinoRichHtmlView(
                html: opt.contentHtml,
                fontSize: 14.5 * fontScale,
                lineHeight: 1.62,
                textColor: cbt.text,
              ),
            ),
            if (statusIcon != null) ...[
              const SizedBox(width: 10),
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Icon(statusIcon, size: 19, color: statusColor),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildInlineNoteCard(
    QuestionItem q,
    String note,
    CbtThemePalette cbt,
  ) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: cbt.paper,
        borderRadius: BorderRadius.circular(QingMeiCupertinoMetrics.cardRadius),
        border: Border.all(
          color: cbt.border,
          width: QingMeiCupertinoMetrics.hairline,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                CupertinoIcons.square_pencil,
                size: 15,
                color: cbt.accent,
              ),
              const SizedBox(width: 6),
              Text(
                '我的笔记',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: cbt.text,
                  decoration: TextDecoration.none,
                ),
              ),
              const Spacer(),
              CupertinoButton(
                padding: EdgeInsets.zero,
                minimumSize: Size.zero,
                onPressed: () => _editNote(q),
                child: Text(
                  '编辑',
                  style: TextStyle(fontSize: 12.5, color: cbt.accent),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            note,
            style: TextStyle(
              fontSize: 13.5,
              height: 1.55,
              color: cbt.text,
              decoration: TextDecoration.none,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAnalysisCard({
    required QuestionItem q,
    required Set<String> selectedKeys,
    required Set<String> correctKeys,
    required CbtThemePalette cbt,
    required double fontScale,
  }) {
    final userStr = selectedKeys.isEmpty
        ? '未作答'
        : (selectedKeys.toList()..sort()).join();
    final correctStr = correctKeys.isEmpty
        ? (q.correctAnswer ?? '--')
        : (correctKeys.toList()..sort()).join();
    final isRight = selectedKeys.isNotEmpty &&
        correctKeys.isNotEmpty &&
        selectedKeys.length == correctKeys.length &&
        selectedKeys.containsAll(correctKeys);

    final statusColor = selectedKeys.isEmpty
        ? cbt.mutedText
        : (isRight ? CupertinoColors.systemGreen : CupertinoColors.systemRed);
    final statusLabel = selectedKeys.isEmpty
        ? '未作答'
        : (isRight ? '回答正确' : '回答有误');

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: cbt.paper,
        borderRadius: BorderRadius.circular(QingMeiCupertinoMetrics.cardRadius),
        border: Border.all(
          color: cbt.border,
          width: QingMeiCupertinoMetrics.hairline,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: cbt.background,
              borderRadius: BorderRadius.circular(
                QingMeiCupertinoMetrics.controlRadius,
              ),
            ),
            child: Wrap(
              spacing: 14,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '参考答案 ',
                      style: TextStyle(
                        fontSize: 13,
                        color: cbt.mutedText,
                        decoration: TextDecoration.none,
                      ),
                    ),
                    Text(
                      correctStr,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: CupertinoColors.systemGreen,
                        decoration: TextDecoration.none,
                      ),
                    ),
                  ],
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '你的答案 ',
                      style: TextStyle(
                        fontSize: 13,
                        color: cbt.mutedText,
                        decoration: TextDecoration.none,
                      ),
                    ),
                    Text(
                      userStr,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: statusColor,
                        decoration: TextDecoration.none,
                      ),
                    ),
                  ],
                ),
                CupertinoPillBadge(label: statusLabel, color: statusColor),
                if (q.globalAccuracy != null)
                  Text(
                    '全站正确率 ${q.globalAccuracy!.toStringAsFixed(0)}%',
                    style: TextStyle(
                      fontSize: 12,
                      color: cbt.mutedText,
                      decoration: TextDecoration.none,
                    ),
                  ),
                if (q.mostWrongOption?.isNotEmpty == true)
                  Text(
                    '易错项 ${q.mostWrongOption}',
                    style: TextStyle(
                      fontSize: 12,
                      color: cbt.mutedText,
                      decoration: TextDecoration.none,
                    ),
                  ),
              ],
            ),
          ),
          if (q.knowledgePoints.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final kp in q.knowledgePoints)
                  CupertinoPillBadge(label: kp, color: cbt.accent),
              ],
            ),
          ],
          if (q.analysisHtml?.isNotEmpty == true) ...[
            const SizedBox(height: 12),
            Text(
              '试题解析',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: cbt.mutedText,
                decoration: TextDecoration.none,
              ),
            ),
            const SizedBox(height: 6),
            CupertinoRichHtmlView(
              html: q.analysisHtml!,
              fontSize: 14 * fontScale,
              lineHeight: 1.68,
              textColor: cbt.text,
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSubjectiveWorkspace(
    QuestionItem q,
    CbtThemePalette cbt,
    double fontScale,
    bool isPhone,
  ) {
    final width = MediaQuery.sizeOf(context).width;
    final isWide = QingMeiBreakpoints.supportsMasterDetail(width);
    final pad = isPhone ? 14.0 : 18.0;
    final marked = _markedIds.contains(q.id);
    final fav = _favoritedIds.contains(q.id);
    final note = _notes[q.id] ?? '';
    final revealed = _report != null || (_revealedAnalysis[q.id] ?? false);

    final actionBar = Wrap(
      spacing: 6,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        _QuestionActionChip(
          icon: marked ? CupertinoIcons.flag_fill : CupertinoIcons.flag,
          label: isPhone ? null : '标记',
          active: marked,
          activeColor: CupertinoColors.systemOrange,
          cbt: cbt,
          onTap: () => _toggleMark(q),
        ),
        _QuestionActionChip(
          icon: fav ? CupertinoIcons.star_fill : CupertinoIcons.star,
          label: isPhone ? null : '收藏',
          active: fav,
          activeColor: CupertinoColors.systemOrange,
          cbt: cbt,
          onTap: () => _toggleFavorite(q),
        ),
        _QuestionActionChip(
          icon: CupertinoIcons.square_pencil,
          label: isPhone ? null : '笔记',
          active: note.isNotEmpty,
          activeColor: cbt.accent,
          cbt: cbt,
          onTap: () => _editNote(q),
        ),
        if (q.videoId?.isNotEmpty == true)
          _QuestionActionChip(
            icon: CupertinoIcons.play_circle,
            label: isPhone ? null : '视频解析',
            active: false,
            activeColor: cbt.accent,
            cbt: cbt,
            onTap: () => _openTeacherVideoDialog(q),
          ),
        if (_report == null)
          _QuestionActionChip(
            icon: revealed
                ? CupertinoIcons.eye_slash
                : CupertinoIcons.lightbulb,
            label: revealed ? '隐藏解析' : '看解析',
            active: revealed,
            activeColor: cbt.accent,
            cbt: cbt,
            onTap: () {
              HapticFeedback.selectionClick();
              setState(() => _revealedAnalysis[q.id] = !revealed);
            },
          ),
      ],
    );

    final materialPane = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (isWide)
          _buildPaneHeader(
            icon: CupertinoIcons.doc_text,
            title: '案情材料',
            cbt: cbt,
            trailing: actionBar,
          ),
        Expanded(
          child: SingleChildScrollView(
            padding: EdgeInsets.all(pad),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!isWide) ...[
                  actionBar,
                  const SizedBox(height: 10),
                ],
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: cbt.paper,
                    borderRadius: BorderRadius.circular(
                      QingMeiCupertinoMetrics.cardRadius,
                    ),
                    border: Border.all(
                      color: cbt.border,
                      width: QingMeiCupertinoMetrics.hairline,
                    ),
                  ),
                  child: CupertinoHighlightableCaseText(
                    key: ValueKey('case_${q.id}'),
                    html: (q.materialHtml?.isNotEmpty == true)
                        ? q.materialHtml!
                        : q.stemHtml,
                    fontSize: 15 * fontScale,
                    textColor: cbt.text,
                    mutedColor: cbt.mutedText,
                    highlightColor: cbt.highlightYellow,
                  ),
                ),
                if (note.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: cbt.accentContainer.withValues(alpha: 0.45),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: cbt.accent.withValues(alpha: 0.35),
                        width: QingMeiCupertinoMetrics.hairline,
                      ),
                    ),
                    child: Text(
                      '我的笔记：$note',
                      style: TextStyle(
                        fontSize: 13,
                        color: cbt.text,
                        decoration: TextDecoration.none,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );

    final subs = q.subQuestions.isNotEmpty
        ? q.subQuestions
        : [
            SubQuestionItem(
              id: 'main',
              index: 1,
              promptHtml: q.stemHtml,
              referenceAnswerHtml: q.correctAnswer,
              analysisHtml: q.analysisHtml,
            ),
          ];

    final answerPane = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (isWide)
          _buildPaneHeader(
            icon: CupertinoIcons.pencil,
            title: '作答与 AI 批改（共 ${subs.length} 问）',
            cbt: cbt,
          ),
        Expanded(
          child: SingleChildScrollView(
            padding: EdgeInsets.all(pad),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (int i = 0; i < subs.length; i++) ...[
                  _buildSubQuestionCard(
                    q,
                    subs[i],
                    i + 1,
                    cbt,
                    fontScale,
                    revealed: revealed,
                  ),
                  const SizedBox(height: 14),
                ],
                if (revealed &&
                    q.subQuestions.isNotEmpty &&
                    q.analysisHtml?.isNotEmpty == true) ...[
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: cbt.paper,
                      borderRadius: BorderRadius.circular(
                        QingMeiCupertinoMetrics.cardRadius,
                      ),
                      border: Border.all(
                        color: cbt.border,
                        width: QingMeiCupertinoMetrics.hairline,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '整题解析',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: cbt.accent,
                            decoration: TextDecoration.none,
                          ),
                        ),
                        const SizedBox(height: 6),
                        CupertinoRichHtmlView(
                          html: q.analysisHtml!,
                          fontSize: 14 * fontScale,
                          lineHeight: 1.65,
                          textColor: cbt.text,
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );

    if (isWide) {
      return Row(
        children: [
          Expanded(flex: 5, child: materialPane),
          Container(
            width: QingMeiCupertinoMetrics.hairline,
            color: cbt.border,
          ),
          Expanded(flex: 5, child: answerPane),
        ],
      );
    }

    return Column(
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
          decoration: BoxDecoration(
            color: _barSurface(cbt),
            border: Border(
              bottom: BorderSide(
                color: cbt.border,
                width: QingMeiCupertinoMetrics.hairline,
              ),
            ),
          ),
          child: CupertinoSlidingSegmentedControl<int>(
            groupValue: _phoneSubTab,
            children: const {
              0: Padding(
                padding: EdgeInsets.symmetric(vertical: 5),
                child: Text('案情材料', style: TextStyle(fontSize: 13)),
              ),
              1: Padding(
                padding: EdgeInsets.symmetric(vertical: 5),
                child: Text('作答与 AI 批改', style: TextStyle(fontSize: 13)),
              ),
            },
            onValueChanged: (v) {
              if (v != null) {
                HapticFeedback.selectionClick();
                setState(() => _phoneSubTab = v);
              }
            },
          ),
        ),
        Expanded(child: _phoneSubTab == 0 ? materialPane : answerPane),
      ],
    );
  }

  Widget _buildPaneHeader({
    required IconData icon,
    required String title,
    required CbtThemePalette cbt,
    Widget? trailing,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
      decoration: BoxDecoration(
        color: _barSurface(cbt),
        border: Border(
          bottom: BorderSide(
            color: cbt.border,
            width: QingMeiCupertinoMetrics.hairline,
          ),
        ),
      ),
      child: Row(
        children: [
          Icon(icon, size: 15, color: cbt.accent),
          const SizedBox(width: 7),
          Expanded(
            child: Text(
              title,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: cbt.text,
                decoration: TextDecoration.none,
              ),
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }

  Widget _buildSubQuestionCard(
    QuestionItem q,
    SubQuestionItem sub,
    int orderIndex,
    CbtThemePalette cbt,
    double fontScale, {
    required bool revealed,
  }) {
    final key = '${q.id}::${sub.id}';
    final ctrl = _controllerForSub(q.id, sub.id);
    final revNotifier = _revisionNotifierForSub(key);
    final scoring = _scoringKeys.contains(key);
    final score = _aiScores[key];

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: cbt.paper,
        borderRadius: BorderRadius.circular(QingMeiCupertinoMetrics.cardRadius),
        border: Border.all(
          color: cbt.border,
          width: QingMeiCupertinoMetrics.hairline,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CupertinoPillBadge(
                label: '第 ${sub.index > 0 ? sub.index : orderIndex} 问',
                color: cbt.accent,
              ),
              if (sub.maxScore != null) ...[
                const SizedBox(width: 8),
                Text(
                  '${sub.maxScore!.toStringAsFixed(0)} 分',
                  style: TextStyle(
                    fontSize: 12,
                    color: cbt.mutedText,
                    decoration: TextDecoration.none,
                  ),
                ),
              ],
              const Spacer(),
              ValueListenableBuilder<int>(
                valueListenable: revNotifier,
                builder: (_, _, _) => Text(
                  '${ctrl.text.length} 字',
                  style: TextStyle(
                    fontSize: 12,
                    color: cbt.mutedText,
                    fontFeatures: const [FontFeature.tabularFigures()],
                    decoration: TextDecoration.none,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          CupertinoRichHtmlView(
            html: sub.promptHtml,
            fontSize: 14.5 * fontScale,
            lineHeight: 1.65,
            textColor: cbt.text,
          ),
          const SizedBox(height: 12),
          ValueListenableBuilder<int>(
            valueListenable: revNotifier,
            builder: (_, _, _) {
              final canUndo = (_undoStacks[key]?.length ?? 0) > 1;
              final canRedo = _redoStacks[key]?.isNotEmpty ?? false;
              return Row(
                children: [
                  CupertinoButton(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
                    minimumSize: Size.zero,
                    onPressed:
                        canUndo ? () => _undoSub(q.id, sub.id, ctrl) : null,
                    child: Icon(
                      CupertinoIcons.arrow_uturn_left,
                      size: 16,
                      color: canUndo
                          ? cbt.text.withValues(alpha: 0.78)
                          : cbt.mutedText.withValues(alpha: 0.4),
                    ),
                  ),
                  CupertinoButton(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
                    minimumSize: Size.zero,
                    onPressed:
                        canRedo ? () => _redoSub(q.id, sub.id, ctrl) : null,
                    child: Icon(
                      CupertinoIcons.arrow_uturn_right,
                      size: 16,
                      color: canRedo
                          ? cbt.text.withValues(alpha: 0.78)
                          : cbt.mutedText.withValues(alpha: 0.4),
                    ),
                  ),
                  const Spacer(),
                  CupertinoButton(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                    minimumSize: Size.zero,
                    color: cbt.accentContainer,
                    borderRadius: BorderRadius.circular(8),
                    onPressed: scoring ? null : () => _runAiScore(q, sub),
                    child: scoring
                        ? const CupertinoActivityIndicator(radius: 7)
                        : Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                CupertinoIcons.sparkles,
                                size: 14,
                                color: cbt.accent,
                              ),
                              const SizedBox(width: 5),
                              Text(
                                'AI 批改',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                  color: cbt.accent,
                                ),
                              ),
                            ],
                          ),
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 8),
          CupertinoTextField(
            controller: ctrl,
            minLines: 5,
            maxLines: 12,
            placeholder: '在此输入你的法律分析、法条依据与结论...',
            placeholderStyle: TextStyle(
              fontSize: 14 * fontScale,
              color: cbt.mutedText.withValues(alpha: 0.75),
            ),
            style: TextStyle(
              fontSize: 14 * fontScale,
              height: 1.6,
              color: cbt.text,
            ),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: cbt.background,
              borderRadius: BorderRadius.circular(
                QingMeiCupertinoMetrics.controlRadius,
              ),
              border: Border.all(
                color: cbt.border,
                width: QingMeiCupertinoMetrics.hairline,
              ),
            ),
          ),
          if (revealed &&
              ((sub.referenceAnswerHtml?.isNotEmpty == true) ||
                  (sub.analysisHtml?.isNotEmpty == true))) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: cbt.background,
                borderRadius: BorderRadius.circular(
                  QingMeiCupertinoMetrics.controlRadius,
                ),
                border: Border.all(
                  color: cbt.border,
                  width: QingMeiCupertinoMetrics.hairline,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (sub.referenceAnswerHtml?.isNotEmpty == true) ...[
                    Text(
                      '参考答案',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: CupertinoColors.systemGreen,
                        decoration: TextDecoration.none,
                      ),
                    ),
                    const SizedBox(height: 5),
                    CupertinoRichHtmlView(
                      html: sub.referenceAnswerHtml!,
                      fontSize: 13.5 * fontScale,
                      lineHeight: 1.65,
                      textColor: cbt.text,
                    ),
                  ],
                  if (sub.analysisHtml?.isNotEmpty == true) ...[
                    if (sub.referenceAnswerHtml?.isNotEmpty == true)
                      const SizedBox(height: 10),
                    Text(
                      '解析',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: cbt.accent,
                        decoration: TextDecoration.none,
                      ),
                    ),
                    const SizedBox(height: 5),
                    CupertinoRichHtmlView(
                      html: sub.analysisHtml!,
                      fontSize: 13.5 * fontScale,
                      lineHeight: 1.65,
                      textColor: cbt.text,
                    ),
                  ],
                ],
              ),
            ),
          ],
          if (score != null) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(13),
              decoration: BoxDecoration(
                color: cbt.accentContainer.withValues(
                  alpha: cbt.isDark ? 0.35 : 0.5,
                ),
                borderRadius: BorderRadius.circular(
                  QingMeiCupertinoMetrics.controlRadius,
                ),
                border: Border.all(
                  color: cbt.accent.withValues(alpha: 0.3),
                  width: QingMeiCupertinoMetrics.hairline,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        CupertinoIcons.sparkles,
                        size: 15,
                        color: cbt.accent,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        'AI 评分：${score.earnedScore.toStringAsFixed(1)} / ${score.maxScore.toStringAsFixed(1)}',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: cbt.accent,
                          fontFeatures: const [FontFeature.tabularFigures()],
                          decoration: TextDecoration.none,
                        ),
                      ),
                    ],
                  ),
                  if (score.overallComment.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      score.overallComment,
                      style: TextStyle(
                        fontSize: 13,
                        height: 1.55,
                        color: cbt.text,
                        decoration: TextDecoration.none,
                      ),
                    ),
                  ],
                  if (score.points.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    for (final pt in score.points)
                      Padding(
                        padding: const EdgeInsets.only(top: 5),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              pt.hit
                                  ? CupertinoIcons.checkmark_circle_fill
                                  : CupertinoIcons.xmark_circle_fill,
                              size: 15,
                              color: pt.hit
                                  ? CupertinoColors.systemGreen
                                  : CupertinoColors.systemRed,
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                '${pt.point}（${pt.earnedScore.toStringAsFixed(1)}/${pt.maxScore.toStringAsFixed(1)}）',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: cbt.text,
                                  decoration: TextDecoration.none,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildBottomNavBar({
    required CbtThemePalette cbt,
    required bool isPhone,
    required bool showSheetTrigger,
  }) {
    final paper = _paper;
    final total = paper?.questions.length ?? 0;
    final answered = paper != null ? _countAnswered(paper) : 0;
    final hasPrev = _currentIndex > 0;
    final hasNext = _currentIndex < total - 1;

    return Container(
      decoration: BoxDecoration(
        color: _barSurface(cbt),
        border: Border(
          top: BorderSide(
            color: cbt.border,
            width: QingMeiCupertinoMetrics.hairline,
          ),
        ),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: isPhone ? 12 : 24,
            vertical: 9,
          ),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 860),
              child: Row(
                children: [
                  CupertinoButton(
                    padding: EdgeInsets.symmetric(
                      horizontal: isPhone ? 12 : 14,
                      vertical: 8,
                    ),
                    minimumSize: Size.zero,
                    color: hasPrev ? cbt.accentContainer : cbt.background,
                    borderRadius: BorderRadius.circular(
                      QingMeiCupertinoMetrics.controlRadius,
                    ),
                    onPressed: hasPrev
                        ? () {
                            HapticFeedback.selectionClick();
                            setState(() => _currentIndex -= 1);
                          }
                        : null,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          CupertinoIcons.chevron_left,
                          size: 15,
                          color: hasPrev ? cbt.accent : cbt.mutedText,
                        ),
                        const SizedBox(width: 3),
                        Text(
                          '上一题',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: hasPrev ? cbt.accent : cbt.mutedText,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const Spacer(),
                  if (showSheetTrigger && !isPhone) ...[
                    CupertinoButton(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 11,
                        vertical: 8,
                      ),
                      minimumSize: Size.zero,
                      color: cbt.background,
                      borderRadius: BorderRadius.circular(
                        QingMeiCupertinoMetrics.controlRadius,
                      ),
                      onPressed: () => _openAnswerSheet(cbt),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            CupertinoIcons.square_grid_2x2,
                            size: 14.5,
                            color: cbt.text,
                          ),
                          const SizedBox(width: 5),
                          Text(
                            '已答 $answered/$total',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                              color: cbt.text,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  CupertinoButton(
                    padding: EdgeInsets.symmetric(
                      horizontal: isPhone ? 18 : 20,
                      vertical: 8,
                    ),
                    minimumSize: Size.zero,
                    color: cbt.accent,
                    borderRadius: BorderRadius.circular(
                      QingMeiCupertinoMetrics.controlRadius,
                    ),
                    onPressed: _submitting ? null : _submitPaper,
                    child: _submitting
                        ? CupertinoActivityIndicator(
                            color: _onAccent(cbt),
                            radius: 8,
                          )
                        : Text(
                            _report != null ? '查看成绩单' : '交卷',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              color: _onAccent(cbt),
                            ),
                          ),
                  ),
                  const Spacer(),
                  CupertinoButton(
                    padding: EdgeInsets.symmetric(
                      horizontal: isPhone ? 12 : 14,
                      vertical: 8,
                    ),
                    minimumSize: Size.zero,
                    color: hasNext ? cbt.accentContainer : cbt.background,
                    borderRadius: BorderRadius.circular(
                      QingMeiCupertinoMetrics.controlRadius,
                    ),
                    onPressed: hasNext
                        ? () {
                            HapticFeedback.selectionClick();
                            setState(() => _currentIndex += 1);
                          }
                        : null,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '下一题',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: hasNext ? cbt.accent : cbt.mutedText,
                          ),
                        ),
                        const SizedBox(width: 3),
                        Icon(
                          CupertinoIcons.chevron_right,
                          size: 15,
                          color: hasNext ? cbt.accent : cbt.mutedText,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildReportView(
    PracticeReport report,
    CbtThemePalette cbt,
    bool isPhone,
  ) {
    final paper = _paper;
    final hasQuestions = paper != null && paper.questions.isNotEmpty;
    final headline = report.score != null
        ? '${report.score!.toStringAsFixed(1)} 分'
        : '${report.accuracy.toStringAsFixed(1)}%';

    return SingleChildScrollView(
      padding: EdgeInsets.symmetric(
        horizontal: isPhone ? 16 : 28,
        vertical: isPhone ? 18 : 28,
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Summary Hero Card
              Container(
                padding: EdgeInsets.all(isPhone ? 20 : 26),
                decoration: BoxDecoration(
                  color: cbt.paper,
                  borderRadius: BorderRadius.circular(
                    QingMeiCupertinoMetrics.sheetRadius,
                  ),
                  border: Border.all(
                    color: cbt.border,
                    width: QingMeiCupertinoMetrics.hairline,
                  ),
                ),
                child: Column(
                  children: [
                    Container(
                      width: 52,
                      height: 52,
                      decoration: BoxDecoration(
                        color: cbt.accentContainer,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Icon(
                        CupertinoIcons.checkmark_seal_fill,
                        size: 28,
                        color: cbt.accent,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      headline,
                      style: TextStyle(
                        fontSize: 34,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.6,
                        color: cbt.accent,
                        fontFeatures: const [FontFeature.tabularFigures()],
                        decoration: TextDecoration.none,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      report.title.isNotEmpty
                          ? report.title
                          : (_paper?.title.isNotEmpty == true
                              ? _paper!.title
                              : (widget.title ?? '练习成绩报告')),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: cbt.text,
                        decoration: TextDecoration.none,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '正确率 ${report.accuracy.toStringAsFixed(1)}% · 用时 ${formatDurationSecs(report.elapsedSecs)}',
                      style: TextStyle(
                        fontSize: 13,
                        color: cbt.mutedText,
                        fontFeatures: const [FontFeature.tabularFigures()],
                        decoration: TextDecoration.none,
                      ),
                    ),
                    const SizedBox(height: 20),
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final cols = constraints.maxWidth >= 420 ? 4 : 2;
                        const gap = 10.0;
                        final w = (constraints.maxWidth - gap * (cols - 1)) /
                            cols;
                        final stats = [
                          ('总题数', '${report.totalCount}', cbt.text),
                          ('已作答', '${report.answeredCount}', cbt.accent),
                          (
                            '答对',
                            '${report.correctCount}',
                            CupertinoColors.systemGreen,
                          ),
                          (
                            '答错',
                            '${report.wrongCount}',
                            CupertinoColors.systemRed,
                          ),
                        ];
                        return Wrap(
                          spacing: gap,
                          runSpacing: gap,
                          children: [
                            for (final s in stats)
                              SizedBox(
                                width: w,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 12,
                                    horizontal: 10,
                                  ),
                                  decoration: BoxDecoration(
                                    color: cbt.background,
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(
                                      color: cbt.border,
                                      width: QingMeiCupertinoMetrics.hairline,
                                    ),
                                  ),
                                  child: _ReportStat(s.$1, s.$2, s.$3, cbt),
                                ),
                              ),
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 20),
                    Row(
                      children: [
                        if (hasQuestions) ...[
                          Expanded(
                            child: CupertinoButton(
                              padding: const EdgeInsets.symmetric(vertical: 11),
                              minimumSize: Size.zero,
                              color: cbt.accentContainer,
                              borderRadius: BorderRadius.circular(
                                QingMeiCupertinoMetrics.controlRadius,
                              ),
                              onPressed: () =>
                                  setState(() => _showingReport = false),
                              child: Text(
                                '查看题目解析',
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: cbt.accent,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                        ],
                        Expanded(
                          child: CupertinoButton(
                            padding: const EdgeInsets.symmetric(vertical: 11),
                            minimumSize: Size.zero,
                            color: cbt.accent,
                            borderRadius: BorderRadius.circular(
                              QingMeiCupertinoMetrics.controlRadius,
                            ),
                            onPressed: _exitPage,
                            child: Text(
                              '返回题库',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: _onAccent(cbt),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              if (hasQuestions) ...[
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    color: cbt.paper,
                    borderRadius: BorderRadius.circular(
                      QingMeiCupertinoMetrics.cardRadius,
                    ),
                    border: Border.all(
                      color: cbt.border,
                      width: QingMeiCupertinoMetrics.hairline,
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Text(
                            '答题详情',
                            style: TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w600,
                              color: cbt.text,
                              decoration: TextDecoration.none,
                            ),
                          ),
                          const Spacer(),
                          _buildSheetLegend(cbt),
                        ],
                      ),
                      const SizedBox(height: 12),
                      CupertinoAnswerSheetGrid(
                        items: _buildSheetItems(paper),
                        currentIndex: -1,
                        accentColor: cbt.accent,
                        textColor: cbt.text,
                        borderColor: cbt.border,
                        surfaceColor: cbt.background,
                        onSelect: (idx) {
                          setState(() {
                            _currentIndex = idx;
                            _showingReport = false;
                          });
                        },
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _QuestionActionChip extends StatelessWidget {
  const _QuestionActionChip({
    required this.icon,
    required this.active,
    required this.activeColor,
    required this.cbt,
    required this.onTap,
    this.label,
  });

  final IconData icon;
  final String? label;
  final bool active;
  final Color activeColor;
  final CbtThemePalette cbt;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fg = active ? activeColor : cbt.mutedText;
    final bg = active
        ? activeColor.withValues(alpha: cbt.isDark ? 0.22 : 0.12)
        : cbt.background;

    return CupertinoButton(
      padding: EdgeInsets.zero,
      minimumSize: Size.zero,
      onPressed: onTap,
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: label != null ? 9 : 7,
          vertical: 5,
        ),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: active ? activeColor.withValues(alpha: 0.4) : cbt.border,
            width: QingMeiCupertinoMetrics.hairline,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: fg),
            if (label != null) ...[
              const SizedBox(width: 4),
              Text(
                label!,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                  color: fg,
                  decoration: TextDecoration.none,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ShortcutHint extends StatelessWidget {
  const _ShortcutHint({
    required this.keys,
    required this.label,
    required this.cbt,
  });

  final String keys;
  final String label;
  final CbtThemePalette cbt;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
          decoration: BoxDecoration(
            color: cbt.background,
            borderRadius: BorderRadius.circular(5),
            border: Border.all(
              color: cbt.border,
              width: QingMeiCupertinoMetrics.hairline,
            ),
          ),
          child: Text(
            keys,
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
              color: cbt.mutedText,
              decoration: TextDecoration.none,
            ),
          ),
        ),
        const SizedBox(width: 4),
        Text(
          label,
          style: TextStyle(
            fontSize: 11,
            color: cbt.mutedText,
            decoration: TextDecoration.none,
          ),
        ),
      ],
    );
  }
}

class _CbtThemePreviewTile extends StatelessWidget {
  const _CbtThemePreviewTile({
    required this.palette,
    required this.selected,
    required this.onTap,
  });

  final CbtThemePalette palette;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.qmCupertino;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 130),
        padding: const EdgeInsets.all(9),
        decoration: BoxDecoration(
          color: palette.background,
          borderRadius: BorderRadius.circular(11),
          border: Border.all(
            color: selected ? p.accent : palette.border,
            width: selected ? 1.8 : QingMeiCupertinoMetrics.hairline,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              height: 15,
              padding: const EdgeInsets.symmetric(horizontal: 5),
              decoration: BoxDecoration(
                color: palette.paper,
                borderRadius: BorderRadius.circular(4),
                border: Border.all(
                  color: palette.border,
                  width: QingMeiCupertinoMetrics.hairline,
                ),
              ),
              child: Row(
                children: [
                  Container(
                    width: 18,
                    height: 3.5,
                    decoration: BoxDecoration(
                      color: palette.accent,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const Spacer(),
                  if (selected)
                    Icon(
                      CupertinoIcons.checkmark_circle_fill,
                      size: 11,
                      color: palette.accent,
                    ),
                ],
              ),
            ),
            const SizedBox(height: 5),
            Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: palette.paper,
                borderRadius: BorderRadius.circular(5),
                border: Border.all(
                  color: palette.border,
                  width: QingMeiCupertinoMetrics.hairline,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    height: 3.5,
                    width: 52,
                    decoration: BoxDecoration(
                      color: palette.text.withValues(alpha: 0.7),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Container(
                        height: 4.5,
                        width: 24,
                        decoration: BoxDecoration(
                          color: palette.highlightYellow,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Container(
                        height: 4.5,
                        width: 18,
                        decoration: BoxDecoration(
                          color: palette.accentContainer,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            Text(
              palette.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: palette.text,
                decoration: TextDecoration.none,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ReportStat extends StatelessWidget {
  const _ReportStat(this.label, this.value, this.valueColor, this.cbt);
  final String label;
  final String value;
  final Color valueColor;
  final CbtThemePalette cbt;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Text(
          value,
          style: TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w700,
            color: valueColor,
            fontFeatures: const [FontFeature.tabularFigures()],
            decoration: TextDecoration.none,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: TextStyle(
            fontSize: 12,
            color: cbt.mutedText,
            decoration: TextDecoration.none,
          ),
        ),
      ],
    );
  }
}

class _CbtNoteModalBody extends StatefulWidget {
  const _CbtNoteModalBody({
    required this.initialText,
    required this.onSave,
  });

  final String initialText;
  final Future<void> Function(String text) onSave;

  @override
  State<_CbtNoteModalBody> createState() => _CbtNoteModalBodyState();
}

class _CbtNoteModalBodyState extends State<_CbtNoteModalBody> {
  late final TextEditingController _ctrl;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.initialText);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final text = _ctrl.text.trim();
    setState(() => _saving = true);
    try {
      await widget.onSave(text);
      if (!mounted) return;
      Navigator.of(context).pop(text);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      showCupertinoToast(context, '保存失败：$e', isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.qmCupertino;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CupertinoTextField(
          controller: _ctrl,
          minLines: 4,
          maxLines: 7,
          placeholder: '记录本题解题思路、考点辨析或法条依据...',
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: p.groupedBg,
            borderRadius: BorderRadius.circular(
              QingMeiCupertinoMetrics.controlRadius,
            ),
            border: Border.all(
              color: p.separator,
              width: QingMeiCupertinoMetrics.hairline,
            ),
          ),
        ),
        const SizedBox(height: 16),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            CupertinoButton(
              onPressed: _saving ? null : () => Navigator.of(context).pop(),
              child: const Text('取消'),
            ),
            const SizedBox(width: 8),
            CupertinoButton.filled(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
              onPressed: _saving ? null : _save,
              child: _saving
                  ? const CupertinoActivityIndicator(
                      color: CupertinoColors.white,
                    )
                  : const Text('保存', style: TextStyle(fontSize: 14)),
            ),
          ],
        ),
      ],
    );
  }
}

class _CbtStatuteLookupModalBody extends StatefulWidget {
  const _CbtStatuteLookupModalBody({required this.onSearch});

  final Future<List<LawSearchHit>> Function(String keywords) onSearch;

  @override
  State<_CbtStatuteLookupModalBody> createState() =>
      _CbtStatuteLookupModalBodyState();
}

class _CbtStatuteLookupModalBodyState
    extends State<_CbtStatuteLookupModalBody> {
  final _searchCtrl = TextEditingController();
  final _searchGuard = RequestGenerationGuard();
  List<LawSearchHit> _hits = const [];
  bool _searching = false;
  String? _err;

  @override
  void dispose() {
    _searchGuard.invalidate();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _runSearch(String kw) async {
    final q = kw.trim();
    final token = _searchGuard.next();
    if (q.isEmpty) {
      setState(() {
        _hits = const [];
        _err = null;
        _searching = false;
      });
      return;
    }
    setState(() {
      _searching = true;
      _err = null;
    });
    try {
      final res = await widget.onSearch(q);
      if (!mounted || !_searchGuard.isCurrent(token)) return;
      setState(() {
        _hits = res;
        _searching = false;
      });
    } catch (e) {
      if (!mounted || !_searchGuard.isCurrent(token)) return;
      setState(() {
        _err = e is ApiErrorDto ? e.message : e.toString();
        _searching = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.qmCupertino;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CupertinoSearchTextField(
          controller: _searchCtrl,
          autofocus: true,
          placeholder: '输入法条关键词，如：优先购买权 / 正当防卫',
          onSubmitted: _runSearch,
          onSuffixTap: () {
            _searchCtrl.clear();
            _searchGuard.invalidate();
            setState(() {
              _hits = const [];
              _err = null;
              _searching = false;
            });
          },
        ),
        const SizedBox(height: 12),
        if (_searching)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: CupertinoActivityIndicator()),
          )
        else if (_err != null)
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: p.destructiveTint,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              _err!,
              style: TextStyle(
                fontSize: 13,
                color: p.destructive,
                decoration: TextDecoration.none,
              ),
            ),
          )
        else if (_hits.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 28),
            child: Column(
              children: [
                Icon(
                  CupertinoIcons.book,
                  size: 30,
                  color: p.tertiaryLabel,
                ),
                const SizedBox(height: 8),
                Text(
                  '输入关键词后按回车检索离线法条库',
                  style: TextStyle(
                    fontSize: 13,
                    color: p.secondaryLabel,
                    decoration: TextDecoration.none,
                  ),
                ),
              ],
            ),
          )
        else
          for (final hit in _hits) ...[
            CupertinoGroupedCard(
              padding: const EdgeInsets.all(13),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${hit.lawTitle} · ${hit.articleNo}',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: p.accent,
                            decoration: TextDecoration.none,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  CupertinoRichHtmlView(
                    html: hit.contentHtml.isNotEmpty
                        ? hit.contentHtml
                        : hit.snippetHtml,
                    fontSize: 13.5,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
          ],
      ],
    );
  }
}

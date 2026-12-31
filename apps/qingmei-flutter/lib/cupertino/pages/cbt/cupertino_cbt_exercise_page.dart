import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/models/models.dart';
import '../../../core/state/app_providers.dart';
import '../../../core/theme/cupertino_theme.dart';
import '../../../core/theme/qingmei_theme.dart'
    show CbtThemePalette, QingMeiBreakpoints;
import '../../../core/utils/formatters.dart';
import '../../../widgets/answer_sheet.dart' show AnswerSheetItemState;
import '../../widgets/cupertino_answer_sheet.dart';
import '../../widgets/cupertino_modal.dart';
import '../../widgets/cupertino_rich_content.dart';
import '../../widgets/cupertino_state_views.dart';
import '../../widgets/cupertino_sync_badge.dart';
import '../../widgets/cupertino_toast.dart';
import '../../widgets/cupertino_window_titlebar.dart';

/// Pure Apple HIG CBT Exercise page supporting both Objective & Subjective exams,
/// independent 5-theme CBT palettes, offline FTS5 statute lookup, AI grading,
/// keyboard shortcuts, and offline draft persistence.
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
  final Map<String, List<String>> _undoStacks = {};
  final Map<String, List<String>> _redoStacks = {};
  final Map<String, AiSubjectiveScoreResult> _aiScores = {};
  final Set<String> _scoringKeys = {};
  bool _applyingHistory = false;
  int _phoneSubTab = 0; // 0: 案情材料, 1: 作答区

  // Timer & submission
  int _elapsedSecs = 0;
  Timer? _timer;
  bool _submitting = false;
  PracticeReport? _report;

  @override
  void initState() {
    super.initState();
    Future.microtask(_loadPaper);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _keyboardFocusNode.dispose();
    for (final ctrl in _subControllers.values) {
      ctrl.dispose();
    }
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
        initialReport = await api.exerciseGetReport(widget.recordId!);
        paper = ExercisePaper(
          paperId: initialReport.paperId.isNotEmpty
              ? initialReport.paperId
              : widget.paperId,
          recordId: initialReport.recordId,
          title: initialReport.title.isNotEmpty
              ? initialReport.title
              : (widget.title ?? '历史报告'),
          isSubjective: widget.isSubjective,
          elapsedSecs: initialReport.elapsedSecs,
        );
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
      _answers.clear();
      _subAnswers.clear();
      _markedIds.clear();
      _favoritedIds.clear();
      _notes.clear();
      for (final q in paper.questions) {
        if (q.userAnswer?.isNotEmpty == true) _answers[q.id] = q.userAnswer!;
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
      setState(() {
        _paper = paper;
        _report = initialReport;
        _elapsedSecs = initialReport?.elapsedSecs ?? paper.elapsedSecs;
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
        setState(() => _elapsedSecs += 1);
      }
    });
  }

  QuestionItem? get _currentQuestion {
    final qs = _paper?.questions;
    if (qs == null || qs.isEmpty) return null;
    return qs[_currentIndex.clamp(0, qs.length - 1)];
  }

  TextEditingController _controllerForSub(String qId, String subId) {
    final key = '$qId::$subId';
    return _subControllers.putIfAbsent(key, () {
      final initial = _subAnswers[key] ?? '';
      _undoStacks[key] = [initial];
      _redoStacks[key] = [];
      final ctrl = TextEditingController(text: initial);
      ctrl.addListener(() {
        if (_applyingHistory) return;
        final next = ctrl.text;
        _subAnswers[key] = next;
        final stack = _undoStacks.putIfAbsent(key, () => ['']);
        if (stack.isEmpty || stack.last != next) {
          stack.add(next);
          if (stack.length > 60) stack.removeAt(0);
          _redoStacks[key]?.clear();
        }
      });
      return ctrl;
    });
  }

  void _undoSub(String key, TextEditingController ctrl) {
    final undo = _undoStacks[key];
    if (undo == null || undo.length <= 1) return;
    final popped = undo.removeLast();
    _redoStacks.putIfAbsent(key, () => []).add(popped);
    _applyingHistory = true;
    ctrl.text = undo.last;
    ctrl.selection = TextSelection.collapsed(offset: ctrl.text.length);
    _subAnswers[key] = undo.last;
    _applyingHistory = false;
    setState(() {});
  }

  void _redoSub(String key, TextEditingController ctrl) {
    final redo = _redoStacks[key];
    if (redo == null || redo.isEmpty) return;
    final next = redo.removeLast();
    _undoStacks.putIfAbsent(key, () => []).add(next);
    _applyingHistory = true;
    ctrl.text = next;
    ctrl.selection = TextSelection.collapsed(offset: ctrl.text.length);
    _subAnswers[key] = next;
    _applyingHistory = false;
    setState(() {});
  }

  Future<void> _selectOption(QuestionItem q, String optionKey) async {
    HapticFeedback.selectionClick();
    String nextAnswer;
    if (q.kind.isMulti) {
      final current = (_answers[q.id] ?? '')
          .split(',')
          .where((e) => e.isNotEmpty)
          .toSet();
      if (!current.remove(optionKey)) {
        current.add(optionKey);
      }
      final sorted = current.toList()..sort();
      nextAnswer = sorted.join(',');
    } else {
      nextAnswer = optionKey;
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
    final next = !_favoritedIds.contains(q.id);
    setState(() {
      if (next) {
        _favoritedIds.add(q.id);
      } else {
        _favoritedIds.remove(q.id);
      }
    });
    try {
      await ref.read(qingMeiApiProvider).pbToggleFavorite(q.id, next);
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
    final ctrl = TextEditingController(text: _notes[q.id] ?? '');
    await showCupertinoAdaptiveModal<void>(
      context: context,
      title: '题目笔记',
      builder: (ctx) => CupertinoTextField(
        controller: ctrl,
        minLines: 4,
        maxLines: 7,
        placeholder: '记录本题解题思路或法条依据...',
        padding: const EdgeInsets.all(12),
      ),
      actionsBuilder: (ctx) => [
        CupertinoButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('取消'),
        ),
        CupertinoButton.filled(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          onPressed: () async {
            final text = ctrl.text.trim();
            Navigator.of(ctx).pop();
            try {
              await ref.read(qingMeiApiProvider).pbSaveNote(
                    SaveQuestionNoteRequest(questionId: q.id, content: text),
                  );
              if (!mounted) return;
              setState(() => _notes[q.id] = text);
              showCupertinoToast(context, '笔记已保存');
            } catch (e) {
              if (mounted) showCupertinoToast(context, '保存失败：$e', isError: true);
            }
          },
          child: const Text('保存', style: TextStyle(fontSize: 14)),
        ),
      ],
    );
    ctrl.dispose();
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
      await _saveDraft(q.id, userAnswer, subQuestionId: sub.id);
      final res = await ref.read(qingMeiApiProvider).exerciseAiScore(
            AiSubjectiveScoreRequest(
              questionId: q.id,
              subQuestionId: sub.id,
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
    if (_report != null) return;
    final paper = _paper;
    if (paper == null || _submitting) return;
    final confirmed = await showCupertinoConfirmDialog(
      context: context,
      title: '确认交卷',
      content: '已作答 ${_answers.length}/${paper.questions.length} 题，提交后将生成成绩报告。',
      confirmText: '交卷',
    );
    if (!confirmed) return;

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
          payloads.add(
            AnswerItemPayload(
              questionId: q.id,
              answer: _answers[q.id] ?? '',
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

  Future<void> _openThemePicker() async {
    final current = ref.read(preferencesProvider).cbtTheme;
    final picked = await showCupertinoModalPopup<CbtTheme>(
      context: context,
      builder: (ctx) => CupertinoActionSheet(
        title: const Text('机考色彩主题'),
        message: const Text('5 套官方机考色板独立于全局浅色/深色模式'),
        actions: [
          for (final t in CbtTheme.values)
            CupertinoActionSheetAction(
              isDefaultAction: t == current,
              onPressed: () => Navigator.of(ctx).pop(t),
              child: Text(t.label),
            ),
        ],
        cancelButton: CupertinoActionSheetAction(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('取消'),
        ),
      ),
    );
    if (picked != null) {
      ref.read(preferencesProvider.notifier).setCbtTheme(picked);
    }
  }

  Future<void> _openAnswerSheet(CbtThemePalette cbt) async {
    final qs = _paper?.questions ?? const [];
    final items = [
      for (int i = 0; i < qs.length; i++)
        AnswerSheetItemState(
          index: i,
          answered: _isAnswered(qs[i]),
          marked: _markedIds.contains(qs[i].id),
        ),
    ];
    await showCupertinoAdaptiveModal<void>(
      context: context,
      title: '答题卡（${items.where((e) => e.answered).length}/${qs.length}）',
      builder: (ctx) => CupertinoAnswerSheetGrid(
        items: items,
        currentIndex: _currentIndex,
        accentColor: cbt.accent,
        onSelect: (idx) {
          Navigator.of(ctx).pop();
          setState(() => _currentIndex = idx);
        },
      ),
    );
  }

  Future<void> _openStatuteLookup() async {
    final searchCtrl = TextEditingController();
    List<LawSearchHit> hits = const [];
    bool searching = false;
    String? err;

    await showCupertinoAdaptiveModal<void>(
      context: context,
      title: '离线法条速查（FTS5）',
      maxDialogWidth: 620,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          final p = ctx.qmCupertino;
          Future<void> runSearch(String kw) async {
            final q = kw.trim();
            if (q.isEmpty) return;
            setModalState(() {
              searching = true;
              err = null;
            });
            try {
              final res = await ref
                  .read(qingMeiApiProvider)
                  .lawSearchOffline(LawSearchQuery(keywords: q, limit: 30));
              setModalState(() {
                hits = res;
                searching = false;
              });
            } catch (e) {
              setModalState(() {
                err = e.toString();
                searching = false;
              });
            }
          }

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              CupertinoSearchTextField(
                controller: searchCtrl,
                autofocus: true,
                placeholder: '输入法条关键词，如：优先购买权 / 正当防卫',
                onSubmitted: runSearch,
              ),
              const SizedBox(height: 12),
              if (searching)
                const Padding(
                  padding: EdgeInsets.all(20),
                  child: Center(child: CupertinoActivityIndicator()),
                )
              else if (err != null)
                Text(
                  err!,
                  style: TextStyle(fontSize: 13, color: p.destructive),
                )
              else if (hits.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 20),
                  child: Center(
                    child: Text(
                      '输入关键词后按回车检索离线法条',
                      style: TextStyle(fontSize: 13, color: p.secondaryLabel),
                    ),
                  ),
                )
              else
                for (final hit in hits) ...[
                  CupertinoGroupedCard(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${hit.lawTitle} · ${hit.articleNo}',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: p.accent,
                            decoration: TextDecoration.none,
                          ),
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
        },
      ),
    );
    searchCtrl.dispose();
  }

  bool _isAnswered(QuestionItem q) {
    if (q.subQuestions.isNotEmpty) {
      return q.subQuestions
          .any((s) => (_subAnswers['${q.id}::${s.id}'] ?? '').trim().isNotEmpty);
    }
    return (_answers[q.id] ?? '').isNotEmpty;
  }

  void _handleKeyEvent(KeyEvent event) {
    if (event is! KeyDownEvent) return;
    final q = _currentQuestion;
    if (q == null || q.kind.isSubjective || _report != null) return;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowLeft && _currentIndex > 0) {
      setState(() => _currentIndex -= 1);
    } else if (key == LogicalKeyboardKey.arrowRight &&
        _currentIndex < (_paper?.questions.length ?? 1) - 1) {
      setState(() => _currentIndex += 1);
    } else if (key == LogicalKeyboardKey.keyM) {
      _toggleMark(q);
    } else if (key == LogicalKeyboardKey.keyA && q.options.isNotEmpty) {
      _selectOption(q, 'A');
    } else if (key == LogicalKeyboardKey.keyB && q.options.length > 1) {
      _selectOption(q, 'B');
    } else if (key == LogicalKeyboardKey.keyC && q.options.length > 2) {
      _selectOption(q, 'C');
    } else if (key == LogicalKeyboardKey.keyD && q.options.length > 3) {
      _selectOption(q, 'D');
    }
  }

  @override
  Widget build(BuildContext context) {
    final prefs = ref.watch(preferencesProvider);
    final cbt = CbtThemePalette.of(prefs.cbtTheme);
    final fontScale = prefs.fontScale;

    return KeyboardListener(
      focusNode: _keyboardFocusNode,
      autofocus: true,
      onKeyEvent: _handleKeyEvent,
      child: CupertinoPageScaffold(
        backgroundColor: cbt.background,
        child: Column(
          children: [
            CupertinoWindowTitleBar(
              backgroundColor: cbt.headerBg,
              foregroundColor: CupertinoColors.white,
              showBottomBorder: false,
              leading: CupertinoButton(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                minimumSize: const Size(30, 30),
                onPressed: () {
                  if (context.canPop()) {
                    context.pop();
                  } else {
                    context.go('/question-bank');
                  }
                },
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(CupertinoIcons.back,
                        size: 18, color: CupertinoColors.white),
                    Text('退出',
                        style: TextStyle(
                            fontSize: 13.5, color: CupertinoColors.white)),
                  ],
                ),
              ),
              center: Text(
                _paper?.title.isNotEmpty == true
                    ? _paper!.title
                    : (widget.title ?? '机考刷题'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: CupertinoColors.white,
                  decoration: TextDecoration.none,
                ),
              ),
              trailing: [
                const CupertinoSyncBadge(compact: true),
                const SizedBox(width: 6),
              ],
            ),
            _buildExamHeaderBar(cbt),
            Expanded(
              child: _loading
                  ? const CupertinoLoadingView(message: '正在组卷加载...')
                  : _error != null
                      ? CupertinoErrorView(error: _error!, onRetry: _loadPaper)
                      : _report != null
                          ? _buildReportView(_report!, cbt)
                          : _buildQuestionWorkspace(cbt, fontScale),
            ),
            if (!_loading && _error == null && _report == null)
              _buildBottomNavBar(cbt),
          ],
        ),
      ),
    );
  }

  Widget _buildExamHeaderBar(CbtThemePalette cbt) {
    final qs = _paper?.questions ?? const [];
    final progress = qs.isEmpty ? '0/0' : '${_currentIndex + 1}/${qs.length}';
    return SafeArea(
      bottom: false,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: cbt.headerBg,
          border: Border(
            bottom: BorderSide(color: cbt.border.withValues(alpha: 0.4)),
          ),
        ),
        child: Row(
          children: [
            CupertinoButton(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              minimumSize: Size.zero,
              onPressed: () {
                if (context.canPop()) {
                  context.pop();
                } else {
                  context.go('/question-bank');
                }
              },
              child: const Icon(
                CupertinoIcons.chevron_left,
                size: 20,
                color: CupertinoColors.white,
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                '${_paper?.title.isNotEmpty == true ? _paper!.title : (widget.title ?? '练习')} · $progress',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w600,
                  color: CupertinoColors.white,
                  decoration: TextDecoration.none,
                ),
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
              decoration: BoxDecoration(
                color: CupertinoColors.white.withValues(alpha: 0.18),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                formatDurationSecs(_elapsedSecs),
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: CupertinoColors.white,
                  fontFeatures: [FontFeature.tabularFigures()],
                  decoration: TextDecoration.none,
                ),
              ),
            ),
            const SizedBox(width: 6),
            CupertinoButton(
              padding: const EdgeInsets.all(6),
              minimumSize: Size.zero,
              onPressed: _openStatuteLookup,
              child: const Icon(
                CupertinoIcons.book,
                size: 18,
                color: CupertinoColors.white,
              ),
            ),
            CupertinoButton(
              padding: const EdgeInsets.all(6),
              minimumSize: Size.zero,
              onPressed: _openThemePicker,
              child: const Icon(
                CupertinoIcons.paintbrush,
                size: 18,
                color: CupertinoColors.white,
              ),
            ),
            CupertinoButton(
              padding: const EdgeInsets.all(6),
              minimumSize: Size.zero,
              onPressed: () => _openAnswerSheet(cbt),
              child: const Icon(
                CupertinoIcons.square_grid_2x2,
                size: 18,
                color: CupertinoColors.white,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildQuestionWorkspace(CbtThemePalette cbt, double fontScale) {
    final q = _currentQuestion;
    if (q == null) {
      return const CupertinoEmptyView(
        icon: CupertinoIcons.doc_text,
        title: '试卷暂无题目',
      );
    }

    final isSubjective =
        widget.isSubjective || q.kind.isSubjective || q.subQuestions.isNotEmpty;
    if (isSubjective) {
      return _buildSubjectiveWorkspace(q, cbt, fontScale);
    }
    return _buildObjectiveWorkspace(q, cbt, fontScale);
  }

  Widget _buildObjectiveWorkspace(
    QuestionItem q,
    CbtThemePalette cbt,
    double fontScale,
  ) {
    final selectedKeys = (_answers[q.id] ?? '')
        .split(',')
        .where((e) => e.isNotEmpty)
        .toSet();
    final revealed = _revealedAnalysis[q.id] == true;
    final marked = _markedIds.contains(q.id);
    final fav = _favoritedIds.contains(q.id);

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 820),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: cbt.paper,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: cbt.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: cbt.accentContainer,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            q.kind.label,
                            style: TextStyle(
                              fontSize: 12,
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
                        CupertinoButton(
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          minimumSize: Size.zero,
                          onPressed: () => _toggleMark(q),
                          child: Icon(
                            marked
                                ? CupertinoIcons.flag_fill
                                : CupertinoIcons.flag,
                            size: 18,
                            color: marked
                                ? CupertinoColors.systemOrange
                                : cbt.mutedText,
                          ),
                        ),
                        CupertinoButton(
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          minimumSize: Size.zero,
                          onPressed: () => _toggleFavorite(q),
                          child: Icon(
                            fav
                                ? CupertinoIcons.star_fill
                                : CupertinoIcons.star,
                            size: 18,
                            color: fav
                                ? CupertinoColors.systemOrange
                                : cbt.mutedText,
                          ),
                        ),
                        CupertinoButton(
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          minimumSize: Size.zero,
                          onPressed: () => _editNote(q),
                          child: Icon(
                            CupertinoIcons.square_pencil,
                            size: 18,
                            color: _notes[q.id]?.isNotEmpty == true
                                ? cbt.accent
                                : cbt.mutedText,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    CupertinoRichHtmlView(
                      html: q.stemHtml,
                      fontSize: 15.5 * fontScale,
                      textColor: cbt.text,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              for (final opt in q.options) ...[
                _buildOptionTile(
                  q: q,
                  opt: opt,
                  selected: selectedKeys.contains(opt.key),
                  cbt: cbt,
                  fontScale: fontScale,
                ),
                const SizedBox(height: 9),
              ],
              const SizedBox(height: 6),
              Row(
                children: [
                  CupertinoButton(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 7,
                    ),
                    minimumSize: Size.zero,
                    color: cbt.accentContainer,
                    borderRadius: BorderRadius.circular(10),
                    onPressed: () => setState(
                      () => _revealedAnalysis[q.id] = !revealed,
                    ),
                    child: Text(
                      revealed ? '隐藏解析' : '查看解析',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: cbt.accent,
                      ),
                    ),
                  ),
                ],
              ),
              if (revealed) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: cbt.paper,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: cbt.border),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '参考答案：${q.correctAnswer ?? '--'}',
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                          color: cbt.accent,
                          decoration: TextDecoration.none,
                        ),
                      ),
                      if (q.analysisHtml?.isNotEmpty == true) ...[
                        const SizedBox(height: 10),
                        CupertinoRichHtmlView(
                          html: q.analysisHtml!,
                          fontSize: 14 * fontScale,
                          textColor: cbt.text,
                        ),
                      ],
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

  Widget _buildOptionTile({
    required QuestionItem q,
    required QuestionOption opt,
    required bool selected,
    required CbtThemePalette cbt,
    required double fontScale,
  }) {
    return GestureDetector(
      onTap: () => _selectOption(q, opt.key),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: selected ? cbt.accentContainer : cbt.paper,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? cbt.accent : cbt.border,
            width: selected ? 1.5 : 0.9,
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 26,
              height: 26,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: selected ? cbt.accent : CupertinoColors.transparent,
                shape: BoxShape.circle,
                border: Border.all(
                  color: selected ? cbt.accent : cbt.mutedText,
                  width: 1.2,
                ),
              ),
              child: Text(
                opt.key,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: selected ? CupertinoColors.white : cbt.text,
                  decoration: TextDecoration.none,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: CupertinoRichHtmlView(
                html: opt.contentHtml,
                fontSize: 14.5 * fontScale,
                textColor: cbt.text,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSubjectiveWorkspace(
    QuestionItem q,
    CbtThemePalette cbt,
    double fontScale,
  ) {
    final width = MediaQuery.sizeOf(context).width;
    final isWide = QingMeiBreakpoints.supportsMasterDetail(width);

    final materialPane = SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: cbt.paper,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: cbt.border),
        ),
        child: CupertinoHighlightableCaseText(
          html: (q.materialHtml?.isNotEmpty == true)
              ? q.materialHtml!
              : q.stemHtml,
          fontSize: 15 * fontScale,
          textColor: cbt.text,
          mutedColor: cbt.mutedText,
          highlightColor: cbt.highlightYellow,
        ),
      ),
    );

    final subs = q.subQuestions.isNotEmpty
        ? q.subQuestions
        : [SubQuestionItem(id: 'main', index: 1, promptHtml: q.stemHtml)];

    final answerPane = SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final sub in subs) ...[
            _buildSubQuestionCard(q, sub, cbt, fontScale),
            const SizedBox(height: 14),
          ],
        ],
      ),
    );

    if (isWide) {
      return Row(
        children: [
          Expanded(flex: 5, child: materialPane),
          Container(width: 1, color: cbt.border),
          Expanded(flex: 5, child: answerPane),
        ],
      );
    }

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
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
              if (v != null) setState(() => _phoneSubTab = v);
            },
          ),
        ),
        Expanded(child: _phoneSubTab == 0 ? materialPane : answerPane),
      ],
    );
  }

  Widget _buildSubQuestionCard(
    QuestionItem q,
    SubQuestionItem sub,
    CbtThemePalette cbt,
    double fontScale,
  ) {
    final key = '${q.id}::${sub.id}';
    final ctrl = _controllerForSub(q.id, sub.id);
    final scoring = _scoringKeys.contains(key);
    final score = _aiScores[key];

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: cbt.paper,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: cbt.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CupertinoRichHtmlView(
            html: sub.promptHtml,
            fontSize: 14.5 * fontScale,
            textColor: cbt.text,
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              CupertinoButton(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                minimumSize: Size.zero,
                onPressed: () => _undoSub(key, ctrl),
                child: Icon(
                  CupertinoIcons.arrow_uturn_left,
                  size: 16,
                  color: cbt.mutedText,
                ),
              ),
              CupertinoButton(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                minimumSize: Size.zero,
                onPressed: () => _redoSub(key, ctrl),
                child: Icon(
                  CupertinoIcons.arrow_uturn_right,
                  size: 16,
                  color: cbt.mutedText,
                ),
              ),
              const Spacer(),
              CupertinoButton(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                minimumSize: Size.zero,
                color: cbt.accentContainer,
                borderRadius: BorderRadius.circular(8),
                onPressed: scoring ? null : () => _runAiScore(q, sub),
                child: scoring
                    ? const CupertinoActivityIndicator(radius: 7)
                    : Text(
                        'AI 批改',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: cbt.accent,
                        ),
                      ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          CupertinoTextField(
            controller: ctrl,
            minLines: 5,
            maxLines: 10,
            placeholder: '在此输入你的法律分析与结论...',
            style: TextStyle(
              fontSize: 14 * fontScale,
              color: cbt.text,
            ),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: cbt.background,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: cbt.border),
            ),
          ),
          if (score != null) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: cbt.accentContainer.withValues(alpha: 0.55),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'AI 评分：${score.earnedScore.toStringAsFixed(1)} / ${score.maxScore.toStringAsFixed(1)}',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: cbt.accent,
                      decoration: TextDecoration.none,
                    ),
                  ),
                  if (score.overallComment.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      score.overallComment,
                      style: TextStyle(
                        fontSize: 13,
                        color: cbt.text,
                        decoration: TextDecoration.none,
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

  Widget _buildBottomNavBar(CbtThemePalette cbt) {
    final total = _paper?.questions.length ?? 0;
    final hasPrev = _currentIndex > 0;
    final hasNext = _currentIndex < total - 1;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: cbt.paper,
        border: Border(top: BorderSide(color: cbt.border)),
      ),
      child: SafeArea(
        top: false,
        child: Row(
          children: [
            CupertinoButton(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              minimumSize: Size.zero,
              color: hasPrev ? cbt.accentContainer : cbt.background,
              borderRadius: BorderRadius.circular(10),
              onPressed:
                  hasPrev ? () => setState(() => _currentIndex -= 1) : null,
              child: Text(
                '上一题',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: hasPrev ? cbt.accent : cbt.mutedText,
                ),
              ),
            ),
            const Spacer(),
            CupertinoButton(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              minimumSize: Size.zero,
              color: cbt.accent,
              borderRadius: BorderRadius.circular(10),
              onPressed: _submitting ? null : _submitPaper,
              child: _submitting
                  ? const CupertinoActivityIndicator(
                      color: CupertinoColors.white,
                      radius: 8,
                    )
                  : const Text(
                      '交卷',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: CupertinoColors.white,
                      ),
                    ),
            ),
            const Spacer(),
            CupertinoButton(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              minimumSize: Size.zero,
              color: hasNext ? cbt.accentContainer : cbt.background,
              borderRadius: BorderRadius.circular(10),
              onPressed:
                  hasNext ? () => setState(() => _currentIndex += 1) : null,
              child: Text(
                '下一题',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: hasNext ? cbt.accent : cbt.mutedText,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildReportView(PracticeReport report, CbtThemePalette cbt) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: Container(
            padding: const EdgeInsets.all(22),
            decoration: BoxDecoration(
              color: cbt.paper,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: cbt.border),
            ),
            child: Column(
              children: [
                Icon(
                  CupertinoIcons.checkmark_seal_fill,
                  size: 46,
                  color: cbt.accent,
                ),
                const SizedBox(height: 10),
                Text(
                  '练习完成',
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                    color: cbt.text,
                    decoration: TextDecoration.none,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  '正确率 ${report.accuracy.toStringAsFixed(1)}% · 用时 ${formatDurationSecs(report.elapsedSecs)}',
                  style: TextStyle(
                    fontSize: 14,
                    color: cbt.mutedText,
                    decoration: TextDecoration.none,
                  ),
                ),
                const SizedBox(height: 18),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    _ReportStat('总题数', '${report.totalCount}', cbt.text, cbt),
                    _ReportStat(
                      '答对',
                      '${report.correctCount}',
                      CupertinoColors.systemGreen,
                      cbt,
                    ),
                    _ReportStat(
                      '答错',
                      '${report.wrongCount}',
                      CupertinoColors.systemRed,
                      cbt,
                    ),
                  ],
                ),
                const SizedBox(height: 22),
                CupertinoButton.filled(
                  onPressed: () {
                    if (context.canPop()) {
                      context.pop();
                    } else {
                      context.go('/question-bank');
                    }
                  },
                  child: const Text('返回题库'),
                ),
              ],
            ),
          ),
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
            fontSize: 24,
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
            fontSize: 12.5,
            color: cbt.mutedText,
            decoration: TextDecoration.none,
          ),
        ),
      ],
    );
  }
}

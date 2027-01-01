import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/controllers/controllers.dart';
import '../../core/models/models.dart';
import '../../core/state/app_providers.dart';
import '../../core/theme/qingmei_theme.dart';
import '../../core/utils/formatters.dart';
import '../../widgets/adaptive_modal.dart';
import '../../widgets/answer_sheet.dart';
import '../../widgets/lesson_player_widget.dart';
import '../../widgets/rich_content.dart';
import '../../widgets/state_views.dart';
import '../../widgets/sync_badge.dart';
import '../../widgets/window_titlebar.dart';

class CbtExercisePage extends ConsumerStatefulWidget {
  const CbtExercisePage({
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
  ConsumerState<CbtExercisePage> createState() => _CbtExercisePageState();
}

class _CbtExercisePageState extends ConsumerState<CbtExercisePage>
    with SingleTickerProviderStateMixin {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  final FocusNode _keyboardFocusNode = FocusNode();

  bool _loading = true;
  Object? _error;
  ExercisePaper? _paper;
  int _currentIndex = 0;

  // Answer state
  final Map<String, String> _answers = {};
  final Map<String, String> _subAnswers = {}; // key: '$qId::$subId'
  final Set<String> _markedIds = {};
  final Set<String> _favoritedIds = {};
  final Map<String, String> _notes = {};
  final Map<String, bool> _revealedAnalysis = {};

  // Subjective editing undo/redo stacks & AI grading
  final Map<String, TextEditingController> _subControllers = {};
  final Map<String, List<String>> _undoStacks = {};
  final Map<String, List<String>> _redoStacks = {};
  final Map<String, AiSubjectiveScoreResult> _aiScores = {};
  final Set<String> _scoringKeys = {};
  bool _applyingHistory = false;
  late final TabController _phoneSubjectiveTabs;

  // Timer & Submission
  final ValueNotifier<int> _elapsedSecsNotifier = ValueNotifier<int>(0);
  Timer? _timer;
  final KeyedDebounceManager<String> _subSaveDebouncer =
      KeyedDebounceManager<String>();
  bool _submitting = false;
  PracticeReport? _report;

  int get _elapsedSecs => _elapsedSecsNotifier.value;

  // Statute drawer state
  final _statuteSearchCtrl = TextEditingController();
  bool _searchingStatutes = false;
  List<LawSearchHit> _statuteHits = const [];
  String? _statuteError;
  Timer? _statuteDebounce;

  @override
  void initState() {
    super.initState();
    _phoneSubjectiveTabs = TabController(length: 2, vsync: this);
    Future.microtask(_loadPaper);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _subSaveDebouncer.dispose();
    _statuteDebounce?.cancel();
    _keyboardFocusNode.dispose();
    _statuteSearchCtrl.dispose();
    _phoneSubjectiveTabs.dispose();
    _elapsedSecsNotifier.dispose();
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
              hydrated = await api.exerciseGetQuestionList(widget.recordId!, qIds);
            } catch (_) {
              hydrated = const [];
            }
          }
          paper = ExercisePaper(
            paperId: report.paperId.isNotEmpty ? report.paperId : widget.paperId,
            recordId: report.recordId,
            title: report.title.isNotEmpty ? report.title : (widget.title ?? '历史报告'),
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
            paperId: report.paperId.isNotEmpty ? report.paperId : widget.paperId,
            recordId: report.recordId,
            title: report.title.isNotEmpty ? report.title : (widget.title ?? '历史报告'),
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

      _subSaveDebouncer.cancelAll();
      for (final ctrl in _subControllers.values) {
        ctrl.dispose();
      }
      _subControllers.clear();
      _undoStacks.clear();
      _redoStacks.clear();
      _answers.clear();
      _subAnswers.clear();
      _markedIds.clear();
      _favoritedIds.clear();
      _notes.clear();
      for (final q in paper.questions) {
        if (q.userAnswer != null && q.userAnswer!.isNotEmpty) {
          _answers[q.id] = q.userAnswer!;
        }
        if (q.isMarked) _markedIds.add(q.id);
        if (q.isFavorited) _favoritedIds.add(q.id);
        if (q.noteContent != null && q.noteContent!.isNotEmpty) {
          _notes[q.id] = q.noteContent!;
        }
        for (final sub in q.subQuestions) {
          final key = _subKey(q.id, sub.id);
          final initText = sub.userAnswer ?? '';
          if (initText.isNotEmpty) _subAnswers[key] = initText;
          _ensureSubController(key, initText);
        }
        if (q.subQuestions.isEmpty && (widget.isSubjective || q.kind.isSubjective)) {
          final key = _subKey(q.id, 'main');
          final initText = q.userAnswer ?? '';
          if (initText.isNotEmpty) _subAnswers[key] = initText;
          _ensureSubController(key, initText);
        }
      }
      if (initialReport != null) {
        for (final item in initialReport.items) {
          if (item.userAnswer != null && item.userAnswer!.isNotEmpty) {
            _answers.putIfAbsent(item.questionId, () => item.userAnswer!);
          }
        }
      }

      _elapsedSecsNotifier.value = initialReport?.elapsedSecs ?? paper.elapsedSecs;
      setState(() {
        _paper = paper;
        _report = initialReport;
        _currentIndex = 0;
        _loading = false;
      });

      _timer?.cancel();
      if (initialReport == null) {
        _timer = Timer.periodic(const Duration(seconds: 1), (_) {
          if (mounted && _report == null) {
            _elapsedSecsNotifier.value += 1;
          }
        });
      } else {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _report != null) {
            _showReportModal(_report!);
          }
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  String _subKey(String qId, String subId) => '$qId::$subId';

  TextEditingController _ensureSubController(String key, String initialText) {
    return _subControllers.putIfAbsent(key, () {
      _undoStacks[key] = [initialText];
      _redoStacks[key] = [];
      return TextEditingController(text: initialText);
    });
  }

  void _onSubAnswerChanged(QuestionItem q, String? subId, String value) {
    final key = _subKey(q.id, subId ?? 'main');
    _subAnswers[key] = value;
    if (subId == null) {
      _answers[q.id] = value;
    }

    if (!_applyingHistory) {
      final stack = _undoStacks.putIfAbsent(key, () => ['']);
      if (stack.isEmpty || stack.last != value) {
        stack.add(value);
        if (stack.length > 50) stack.removeAt(0);
      }
      _redoStacks[key]?.clear();
    }
    setState(() {});
    _subSaveDebouncer.schedule(key, const Duration(milliseconds: 600), () {
      if (mounted) {
        _autoSaveAnswer(q.id, value, subQuestionId: subId);
      }
    });
  }

  void _undoSub(QuestionItem q, String? subId) {
    final key = _subKey(q.id, subId ?? 'main');
    final undo = _undoStacks[key];
    if (undo == null || undo.length <= 1) return;
    final current = undo.removeLast();
    _redoStacks.putIfAbsent(key, () => []).add(current);
    final prev = undo.last;
    _applySubText(q, subId, key, prev);
  }

  void _redoSub(QuestionItem q, String? subId) {
    final key = _subKey(q.id, subId ?? 'main');
    final redo = _redoStacks[key];
    if (redo == null || redo.isEmpty) return;
    final next = redo.removeLast();
    _undoStacks.putIfAbsent(key, () => []).add(next);
    _applySubText(q, subId, key, next);
  }

  void _applySubText(QuestionItem q, String? subId, String key, String text) {
    final ctrl = _subControllers[key];
    if (ctrl == null) return;
    _applyingHistory = true;
    ctrl.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    _applyingHistory = false;
    _subAnswers[key] = text;
    if (subId == null) _answers[q.id] = text;
    setState(() {});
    _autoSaveAnswer(q.id, text, subQuestionId: subId);
  }

  Future<void> _autoSaveAnswer(
    String questionId,
    String answer, {
    String? subQuestionId,
  }) async {
    try {
      await ref.read(qingMeiApiProvider).exerciseSaveAnswer(
            SaveAnswerRequest(
              paperId: _paper?.paperId ?? widget.paperId,
              recordId: _paper?.recordId ?? widget.recordId,
              item: AnswerItemPayload(
                questionId: questionId,
                subQuestionId: subQuestionId,
                answer: answer,
                elapsedMs: _elapsedSecs * 1000,
                isMarked: _markedIds.contains(questionId),
              ),
            ),
          );
      if (mounted) {
        ref.read(syncSummaryProvider.notifier).refresh();
      }
    } catch (_) {
      // Offline drafts are queued by the Rust backend automatically.
    }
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

  void _selectOption(QuestionItem q, String optionKey) {
    final normalized = optionKey.trim().toUpperCase();
    if (normalized.isEmpty) return;
    String nextAnswer;
    if (q.kind.isMulti) {
      final current = _parseOptionLetters(_answers[q.id]).toSet();
      if (!current.remove(normalized)) {
        current.add(normalized);
      }
      final sorted = current.toList()..sort();
      nextAnswer = sorted.join();
    } else {
      nextAnswer = normalized;
    }
    setState(() {
      _answers[q.id] = nextAnswer;
    });
    _autoSaveAnswer(q.id, nextAnswer);
  }

  void _toggleMark(QuestionItem q) {
    setState(() {
      if (!_markedIds.remove(q.id)) {
        _markedIds.add(q.id);
      }
    });
    _autoSaveAnswer(q.id, _answers[q.id] ?? '');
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
      await ref.read(qingMeiApiProvider).pbToggleFavorite(
            q.id,
            next,
            businessType: ref.read(activeBusinessTypeProvider),
            questionTypeId: widget.questionTypeId,
            kindId: widget.kindId,
          );
      if (mounted) {
        showQingMeiSnackBar(context, next ? '已收藏' : '已取消收藏');
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        if (next) {
          _favoritedIds.remove(q.id);
        } else {
          _favoritedIds.add(q.id);
        }
      });
      showQingMeiSnackBar(
        context,
        e is ApiErrorDto ? e.message : '收藏失败：$e',
        isError: true,
      );
    }
  }

  Future<void> _openNoteModal(QuestionItem q) async {
    await showAdaptiveDialogOrSheet<void>(
      context: context,
      title: '题目笔记',
      builder: (ctx) => _CbtNoteModalBody(
        initialContent: _notes[q.id] ?? '',
        onSave: (content) async {
          final isUpdate = (_notes[q.id]?.trim().isNotEmpty == true);
          final saved = await ref.read(qingMeiApiProvider).pbSaveNote(
                SaveQuestionNoteRequest(
                  questionId: q.id,
                  content: content,
                ),
                businessType: ref.read(activeBusinessTypeProvider),
                catalogId: _paper?.paperId ?? widget.paperId,
                kindId: widget.kindId,
                answerId: _paper?.recordId ?? widget.recordId,
                isUpdate: isUpdate,
              );
          if (mounted) {
            setState(() => _notes[q.id] = saved.content);
            showQingMeiSnackBar(context, '笔记已保存');
          }
        },
        onError: (e) {
          if (mounted) {
            showQingMeiSnackBar(
              context,
              e is ApiErrorDto ? e.message : '保存失败：$e',
              isError: true,
            );
          }
        },
      ),
    );
  }

  Future<void> _openTeacherVideoDialog(QuestionItem q) async {
    final videoId = q.videoId ?? q.id;
    final videoSignFuture = ref.read(qingMeiApiProvider).pbTeacherVideoSign(
          TeacherVideoSignRequest(questionId: q.id, videoId: videoId),
        );
    await showAdaptiveDialogOrSheet<void>(
      context: context,
      title: '视频解析',
      builder: (ctx) {
        return FutureBuilder<TeacherVideoSignInfo>(
          future: videoSignFuture,
          builder: (ctx, snap) {
            if (snap.connectionState == ConnectionState.waiting) {
              return const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Center(child: CircularProgressIndicator()),
              );
            }
            if (snap.hasError) {
              return Text('获取视频失败：${snap.error}');
            }
            final info = snap.data!;
            final playInfo = LessonPlayInfo.fromTeacherVideoSign(
              info,
              questionId: q.id,
            );
            return ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          playInfo.title,
                          style: Theme.of(ctx)
                              .textTheme
                              .titleMedium
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                      ),
                      if (info.durationSecs != null && info.durationSecs! > 0)
                        Text(
                          formatDurationSecs(info.durationSecs!),
                          style: Theme.of(ctx).textTheme.labelMedium?.copyWith(
                                color: Theme.of(ctx).colorScheme.onSurfaceVariant,
                                fontFeatures: const [FontFeature.tabularFigures()],
                              ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (playInfo.isPlayable) ...[
                    LessonPlayerWidget(
                      playInfo: playInfo,
                      compact: true,
                    ),
                    if (info.videoUrl != null && info.videoUrl!.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton.icon(
                          onPressed: () async {
                            final uri = Uri.tryParse(info.videoUrl!);
                            if (uri != null) {
                              await launchUrl(
                                uri,
                                mode: LaunchMode.externalApplication,
                              );
                            }
                          },
                          icon: const Icon(Icons.open_in_new_rounded, size: 16),
                          label: const Text('外部打开'),
                        ),
                      ),
                    ],
                  ] else
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 16),
                      child: Text('暂无可播放的视频地址'),
                    ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _requestAiGrading(QuestionItem q, String? subId) async {
    final key = _subKey(q.id, subId ?? 'main');
    final answerText = _subAnswers[key]?.trim() ?? '';
    if (answerText.isEmpty) {
      showQingMeiSnackBar(context, '请先输入答案', isError: true);
      return;
    }

    setState(() => _scoringKeys.add(key));
    try {
      final result = await ref.read(qingMeiApiProvider).exerciseAiScore(
            AiSubjectiveScoreRequest(
              questionId: q.id,
              subQuestionId: subId,
              userAnswer: answerText,
              paperId: _paper?.paperId ?? widget.paperId,
              recordId: _paper?.recordId ?? widget.recordId,
            ),
          );
      if (!mounted) return;
      setState(() {
        _aiScores[key] = result;
        _scoringKeys.remove(key);
      });
      showQingMeiSnackBar(
        context,
        '批改完成：${result.earnedScore.toStringAsFixed(1)} / ${result.maxScore.toStringAsFixed(1)} 分',
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _scoringKeys.remove(key));
      showQingMeiSnackBar(
        context,
        e is ApiErrorDto ? e.message : '批改失败：$e',
        isError: true,
      );
    }
  }

  Future<void> _submitPaper() async {
    if (_report != null) {
      await _showReportModal(_report!);
      return;
    }
    final paper = _paper;
    if (paper == null || _submitting) return;

    final confirm = await showAdaptiveDialogOrSheet<bool>(
      context: context,
      title: '确认交卷',
      builder: (ctx) {
        final answered = _countAnswered(paper);
        return Text(
          '已作答 $answered / ${paper.questions.length} 题，用时 ${formatDurationSecs(_elapsedSecs)}，确定交卷吗？',
        );
      },
      actionsBuilder: (ctx) => [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text('继续作答'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          child: const Text('确认交卷'),
        ),
      ],
    );
    if (confirm != true || !mounted) return;

    setState(() => _submitting = true);
    try {
      final payloads = <AnswerItemPayload>[];
      for (final q in paper.questions) {
        if (q.subQuestions.isNotEmpty) {
          for (final sub in q.subQuestions) {
            final key = _subKey(q.id, sub.id);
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

      _subSaveDebouncer.flushAll();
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
      ref.read(syncSummaryProvider.notifier).refresh();
      _showReportModal(report);
    } catch (e) {
      if (!mounted) return;
      setState(() => _submitting = false);
      ref.read(syncSummaryProvider.notifier).refresh();
      showQingMeiSnackBar(
        context,
        e is ApiErrorDto
            ? '网络异常，答案已暂存，联网后自动提交（${e.message}）'
            : '网络异常，答案已暂存，联网后自动提交',
      );
    }
  }

  Future<void> _showReportModal(PracticeReport report) async {
    await showAdaptiveDialogOrSheet<void>(
      context: context,
      title: '成绩报告',
      builder: (ctx) {
        final cs = Theme.of(ctx).colorScheme;
        final ext = ctx.qmColors;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: cs.primaryContainer.withValues(alpha: 0.45),
                borderRadius: BorderRadius.circular(18),
              ),
              child: Column(
                children: [
                  Text(
                    report.score != null
                        ? '${report.score!.toStringAsFixed(1)} 分'
                        : '${report.accuracy.toStringAsFixed(1)}%',
                    style: Theme.of(ctx).textTheme.displaySmall?.copyWith(
                          fontWeight: FontWeight.w800,
                          color: cs.primary,
                        ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    report.title.isNotEmpty
                        ? report.title
                        : (widget.title ?? '本次成绩'),
                    textAlign: TextAlign.center,
                    style: Theme.of(ctx).textTheme.bodyMedium,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                _ReportStatChip(label: '总题数', value: '${report.totalCount}'),
                _ReportStatChip(label: '已作答', value: '${report.answeredCount}'),
                _ReportStatChip(
                  label: '答对',
                  value: '${report.correctCount}',
                  tint: ext.success,
                ),
                _ReportStatChip(
                  label: '答错',
                  value: '${report.wrongCount}',
                  tint: cs.error,
                ),
                _ReportStatChip(
                  label: '用时',
                  value: formatDurationSecs(report.elapsedSecs),
                ),
              ],
            ),
          ],
        );
      },
      actionsBuilder: (ctx) => [
        OutlinedButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('查看解析'),
        ),
        FilledButton(
          onPressed: () {
            Navigator.of(ctx).pop();
            context.go('/question-bank');
          },
          child: const Text('返回题库'),
        ),
      ],
    );
  }

  int _countAnswered(ExercisePaper paper) {
    int count = 0;
    for (final q in paper.questions) {
      if (_isQuestionAnswered(q)) count++;
    }
    return count;
  }

  bool _isQuestionAnswered(QuestionItem q) {
    if (q.subQuestions.isNotEmpty) {
      return q.subQuestions.any(
        (sub) => (_subAnswers[_subKey(q.id, sub.id)] ?? '').trim().isNotEmpty,
      );
    }
    return (_answers[q.id] ?? '').trim().isNotEmpty;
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
          answered: _isQuestionAnswered(paper.questions[i]),
          marked: _markedIds.contains(paper.questions[i].id),
          isCorrect: reportMap[paper.questions[i].id] ??
              paper.questions[i].isCorrect,
        ),
    ];
  }

  void _openAnswerSheetModal(CbtThemePalette palette) {
    final paper = _paper;
    if (paper == null) return;
    showAdaptiveDialogOrSheet<void>(
      context: context,
      title: '答题卡（已答 ${_countAnswered(paper)}/${paper.questions.length}）',
      builder: (ctx) {
        return AnswerSheetGrid(
          items: _buildSheetItems(paper),
          currentIndex: _currentIndex,
          accentColor: palette.accent,
          onSelect: (idx) {
            setState(() => _currentIndex = idx);
            Navigator.of(ctx).pop();
          },
        );
      },
    );
  }

  void _openThemeAndFontModal() {
    showAdaptiveDialogOrSheet<void>(
      context: context,
      title: '配色与字号',
      builder: (ctx) {
        return Consumer(
          builder: (ctx, ref, _) {
            final prefs = ref.watch(preferencesProvider);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '主题配色',
                  style: Theme.of(ctx)
                      .textTheme
                      .titleSmall
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final theme in CbtTheme.values)
                      Builder(
                        builder: (_) {
                          final pal = CbtThemePalette.of(theme);
                          final selected = prefs.cbtTheme == theme;
                          return InkWell(
                            borderRadius: BorderRadius.circular(14),
                            onTap: () => ref
                                .read(preferencesProvider.notifier)
                                .setCbtTheme(theme),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 9,
                              ),
                              decoration: BoxDecoration(
                                color: pal.paper,
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                  color: selected ? pal.accent : pal.border,
                                  width: selected ? 2.2 : 1,
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Container(
                                    width: 14,
                                    height: 14,
                                    decoration: BoxDecoration(
                                      color: pal.headerBg,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    pal.label,
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: selected
                                          ? FontWeight.w700
                                          : FontWeight.w500,
                                      color: pal.text,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 18),
                Row(
                  children: [
                    Text(
                      '字号：${(prefs.fontScale * 100).round()}%',
                      style: Theme.of(ctx)
                          .textTheme
                          .titleSmall
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    const Spacer(),
                    IconButton.outlined(
                      tooltip: '缩小字号',
                      onPressed: () => ref
                          .read(preferencesProvider.notifier)
                          .setFontScale(prefs.fontScale - 0.1),
                      icon: const Icon(Icons.text_decrease_rounded, size: 18),
                    ),
                    const SizedBox(width: 6),
                    IconButton.outlined(
                      tooltip: '放大字号',
                      onPressed: () => ref
                          .read(preferencesProvider.notifier)
                          .setFontScale(prefs.fontScale + 0.1),
                      icon: const Icon(Icons.text_increase_rounded, size: 18),
                    ),
                  ],
                ),
                Slider(
                  value: prefs.fontScale.clamp(0.85, 1.45),
                  min: 0.85,
                  max: 1.45,
                  divisions: 12,
                  label: '${(prefs.fontScale * 100).round()}%',
                  onChanged: (v) =>
                      ref.read(preferencesProvider.notifier).setFontScale(v),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _onStatuteKeywordChanged(String value) {
    _statuteDebounce?.cancel();
    _statuteDebounce = Timer(const Duration(milliseconds: 260), () {
      _searchStatutes(value);
    });
  }

  Future<void> _searchStatutes(String raw) async {
    final kw = raw.trim();
    if (kw.isEmpty) {
      setState(() {
        _statuteHits = const [];
        _statuteError = null;
      });
      return;
    }
    setState(() {
      _searchingStatutes = true;
      _statuteError = null;
    });
    try {
      final hits = await ref.read(qingMeiApiProvider).lawSearchOffline(
            LawSearchQuery(keywords: kw, limit: 30),
          );
      if (!mounted) return;
      setState(() {
        _statuteHits = hits;
        _searchingStatutes = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _statuteError = e is ApiErrorDto ? e.message : e.toString();
        _searchingStatutes = false;
      });
    }
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    // Do not intercept typing when a TextField has focus!
    final primaryFocus = FocusManager.instance.primaryFocus;
    if (primaryFocus?.context?.widget is EditableText) {
      return KeyEventResult.ignored;
    }
    final paper = _paper;
    if (paper == null || paper.questions.isEmpty) return KeyEventResult.ignored;
    final currentQ = paper.questions[_currentIndex];
    final isSubjectiveMode =
        widget.isSubjective || paper.isSubjective || currentQ.kind.isSubjective;

    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowLeft) {
      if (_currentIndex > 0) setState(() => _currentIndex -= 1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      if (_currentIndex < paper.questions.length - 1) {
        setState(() => _currentIndex += 1);
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.space && !isSubjectiveMode) {
      _toggleMark(currentQ);
      return KeyEventResult.handled;
    }
    if (!isSubjectiveMode) {
      final keyMap = <LogicalKeyboardKey, String>{
        LogicalKeyboardKey.digit1: 'A',
        LogicalKeyboardKey.keyA: 'A',
        LogicalKeyboardKey.digit2: 'B',
        LogicalKeyboardKey.keyB: 'B',
        LogicalKeyboardKey.digit3: 'C',
        LogicalKeyboardKey.keyC: 'C',
        LogicalKeyboardKey.digit4: 'D',
        LogicalKeyboardKey.keyD: 'D',
        LogicalKeyboardKey.digit5: 'E',
        LogicalKeyboardKey.keyE: 'E',
        LogicalKeyboardKey.digit6: 'F',
        LogicalKeyboardKey.keyF: 'F',
      };
      final mapped = keyMap[key];
      if (mapped != null) {
        final hasOption = currentQ.options.asMap().entries.any(
              (entry) => _resolvedOptionKey(entry.value, entry.key) == mapped,
            );
        if (hasOption) {
          _selectOption(currentQ, mapped);
          return KeyEventResult.handled;
        }
      }
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final prefs = ref.watch(preferencesProvider);
    final palette = CbtThemePalette.of(prefs.cbtTheme);
    final width = MediaQuery.sizeOf(context).width;
    final isPhone = QingMeiBreakpoints.isPhone(width);
    final isDualPane = QingMeiBreakpoints.supportsMasterDetail(width);
    final showRightSheetRail = width >= 1120 && !_isCurrentSubjective();

    final examTitle = (_paper?.title.isNotEmpty == true)
        ? _paper!.title
        : (widget.title?.isNotEmpty == true ? widget.title! : '机考练习');

    return Focus(
      focusNode: _keyboardFocusNode,
      autofocus: true,
      onKeyEvent: _handleKeyEvent,
      child: Scaffold(
        key: _scaffoldKey,
        backgroundColor: palette.background,
        endDrawer: _buildStatuteDrawer(palette, prefs.fontScale),
        body: Column(
          children: [
            WindowsTitleBar(
              backgroundColor: palette.headerBg,
              foregroundColor: Colors.white,
              leading: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: '退出',
                    onPressed: () {
                      if (Navigator.of(context).canPop()) {
                        Navigator.of(context).pop();
                      } else {
                        context.go('/question-bank');
                      }
                    },
                    icon: const Icon(
                      Icons.arrow_back_rounded,
                      color: Colors.white,
                      size: 19,
                    ),
                  ),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 260),
                    child: Text(
                      examTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                        fontSize: 13.5,
                      ),
                    ),
                  ),
                ],
              ),
              center: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.timer_outlined, size: 15, color: Colors.white),
                    const SizedBox(width: 5),
                    ValueListenableBuilder<int>(
                      valueListenable: _elapsedSecsNotifier,
                      builder: (_, secs, _) => Text(
                        formatDurationSecs(secs),
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w700,
                          fontSize: 12.5,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              trailing: [
                const SyncBadge(compact: true),
                const SizedBox(width: 6),
                IconButton(
                  tooltip: '查法条',
                  onPressed: () => _scaffoldKey.currentState?.openEndDrawer(),
                  icon: const Icon(
                    Icons.gavel_rounded,
                    color: Colors.white,
                    size: 18,
                  ),
                ),
                IconButton(
                  tooltip: '配色与字号',
                  onPressed: _openThemeAndFontModal,
                  icon: const Icon(
                    Icons.palette_outlined,
                    color: Colors.white,
                    size: 18,
                  ),
                ),
              ],
            ),
            // CBT Toolbar (shows on all platforms; on mobile carries back/timer/actions)
            _buildCbtToolbar(palette, prefs, examTitle, isPhone),
            Expanded(
              child: _loading
                  ? const QingMeiLoadingView(message: '加载试卷中...')
                  : _error != null
                      ? QingMeiErrorView(error: _error!, onRetry: _loadPaper)
                      : (_paper == null || _paper!.questions.isEmpty)
                          ? QingMeiEmptyView(
                              icon: Icons.quiz_outlined,
                              title: '暂无题目',
                              action: FilledButton(
                                onPressed: () => context.go('/question-bank'),
                                child: const Text('返回题库'),
                              ),
                            )
                          : Row(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Expanded(
                                  child: _buildCurrentQuestionWorkspace(
                                    palette: palette,
                                    fontScale: prefs.fontScale,
                                    isDualPane: isDualPane,
                                    isPhone: isPhone,
                                  ),
                                ),
                                if (showRightSheetRail)
                                  Container(
                                    width: 272,
                                    decoration: BoxDecoration(
                                      color: palette.paper,
                                      border: Border(
                                        left: BorderSide(color: palette.border),
                                      ),
                                    ),
                                    padding: const EdgeInsets.all(16),
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.stretch,
                                      children: [
                                        Row(
                                          children: [
                                            Icon(
                                              Icons.grid_on_rounded,
                                              size: 18,
                                              color: palette.accent,
                                            ),
                                            const SizedBox(width: 8),
                                            Text(
                                              '答题卡',
                                              style: TextStyle(
                                                fontWeight: FontWeight.w700,
                                                color: palette.text,
                                              ),
                                            ),
                                            const Spacer(),
                                            Text(
                                              '${_countAnswered(_paper!)}/${_paper!.questions.length}',
                                              style: TextStyle(
                                                fontSize: 12.5,
                                                color: palette.mutedText,
                                              ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 12),
                                        Expanded(
                                          child: SingleChildScrollView(
                                            child: AnswerSheetGrid(
                                              items: _buildSheetItems(_paper!),
                                              currentIndex: _currentIndex,
                                              accentColor: palette.accent,
                                              textColor: palette.text,
                                              borderColor: palette.border,
                                              onSelect: (i) => setState(
                                                () => _currentIndex = i,
                                              ),
                                            ),
                                          ),
                                        ),
                                        const SizedBox(height: 12),
                                        Text(
                                          '←/→ 切题 · A-D 选答案 · 空格 标记',
                                          style: TextStyle(
                                            fontSize: 11,
                                            color: palette.mutedText,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                              ],
                            ),
            ),
            if (!_loading && _paper != null && _paper!.questions.isNotEmpty)
              _buildBottomActionBar(palette, isPhone),
          ],
        ),
      ),
    );
  }

  bool _isCurrentSubjective() {
    final paper = _paper;
    if (paper == null || paper.questions.isEmpty) return widget.isSubjective;
    final q = paper.questions[_currentIndex];
    return widget.isSubjective || paper.isSubjective || q.kind.isSubjective;
  }

  Widget _buildCbtToolbar(
    CbtThemePalette palette,
    ClientPreferences prefs,
    String examTitle,
    bool isPhone,
  ) {
    final showTopSafe = !isWindowsDesktopRuntime;
    return Container(
      color: showTopSafe ? palette.headerBg : palette.paper,
      child: SafeArea(
        top: showTopSafe,
        bottom: false,
        child: Container(
          padding: EdgeInsets.symmetric(
            horizontal: isPhone ? 10 : 18,
            vertical: 8,
          ),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: palette.border)),
          ),
          child: Row(
            children: [
              if (showTopSafe) ...[
                IconButton(
                  tooltip: '返回题库',
                  onPressed: () => context.go('/question-bank'),
                  icon: const Icon(Icons.arrow_back_rounded, color: Colors.white),
                  visualDensity: VisualDensity.compact,
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        examTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w700,
                          fontSize: 14,
                        ),
                      ),
                      ValueListenableBuilder<int>(
                        valueListenable: _elapsedSecsNotifier,
                        builder: (_, secs, _) => Text(
                          '已用时 ${formatDurationSecs(secs)}',
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.85),
                            fontSize: 11.5,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ] else ...[
                // Desktop secondary compact bar: font A-/A+, quick 5-theme swatches
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (final theme in CbtTheme.values)
                          Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: _ThemeDotChip(
                              palette: CbtThemePalette.of(theme),
                              selected: prefs.cbtTheme == theme,
                              onTap: () => ref
                                  .read(preferencesProvider.notifier)
                                  .setCbtTheme(theme),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
              if (!isPhone) ...[
                TextButton(
                  onPressed: () => ref
                      .read(preferencesProvider.notifier)
                      .setFontScale(prefs.fontScale - 0.1),
                  style: TextButton.styleFrom(
                    foregroundColor: showTopSafe ? Colors.white : palette.text,
                    visualDensity: VisualDensity.compact,
                  ),
                  child: const Text('A-'),
                ),
                TextButton(
                  onPressed: () => ref
                      .read(preferencesProvider.notifier)
                      .setFontScale(prefs.fontScale + 0.1),
                  style: TextButton.styleFrom(
                    foregroundColor: showTopSafe ? Colors.white : palette.text,
                    visualDensity: VisualDensity.compact,
                  ),
                  child: const Text('A+'),
                ),
              ],
              if (showTopSafe)
                IconButton(
                  tooltip: '配色与字号',
                  onPressed: _openThemeAndFontModal,
                  icon: const Icon(Icons.palette_outlined, color: Colors.white),
                  visualDensity: VisualDensity.compact,
                ),
              IconButton(
                tooltip: '查法条',
                onPressed: () => _scaffoldKey.currentState?.openEndDrawer(),
                icon: Icon(
                  Icons.gavel_rounded,
                  color: showTopSafe ? Colors.white : palette.accent,
                ),
                visualDensity: VisualDensity.compact,
              ),
              IconButton(
                tooltip: '答题卡',
                onPressed: () => _openAnswerSheetModal(palette),
                icon: Icon(
                  Icons.grid_view_rounded,
                  color: showTopSafe ? Colors.white : palette.accent,
                ),
                visualDensity: VisualDensity.compact,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCurrentQuestionWorkspace({
    required CbtThemePalette palette,
    required double fontScale,
    required bool isDualPane,
    required bool isPhone,
  }) {
    final paper = _paper!;
    final q = paper.questions[_currentIndex];
    final isSubjective =
        widget.isSubjective || paper.isSubjective || q.kind.isSubjective;

    if (isSubjective) {
      return _buildSubjectiveWorkspace(
        q: q,
        palette: palette,
        fontScale: fontScale,
        isDualPane: isDualPane,
        isPhone: isPhone,
      );
    }

    return _buildObjectiveWorkspace(
      q: q,
      palette: palette,
      fontScale: fontScale,
      isPhone: isPhone,
    );
  }

  Widget _buildObjectiveWorkspace({
    required QuestionItem q,
    required CbtThemePalette palette,
    required double fontScale,
    required bool isPhone,
  }) {
    final selectedRaw = _answers[q.id] ?? '';
    final selectedLetters = _parseOptionLetters(selectedRaw);
    final correctLetters = _parseOptionLetters(q.correctAnswer);
    final isMarked = _markedIds.contains(q.id);
    final isFav = _favoritedIds.contains(q.id);
    final showAnalysis = _revealedAnalysis[q.id] == true || _report != null;
    final baseFont = 16.5 * fontScale;

    return SingleChildScrollView(
      padding: EdgeInsets.symmetric(
        horizontal: isPhone ? 14 : 32,
        vertical: isPhone ? 14 : 24,
      ),
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1080),
          child: Container(
            padding: EdgeInsets.all(isPhone ? 18 : 30),
            decoration: BoxDecoration(
              color: palette.paper,
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: palette.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Question Header Row
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: palette.accentContainer,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        '第 ${_currentIndex + 1} / ${_paper!.questions.length} 题 · ${q.kind.label}',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: palette.accent,
                        ),
                      ),
                    ),
                    if (q.year != null && q.year!.isNotEmpty)
                      Text(
                        '${q.year}年',
                        style: TextStyle(fontSize: 12.5, color: palette.mutedText),
                      ),
                    if (q.sourceName != null && q.sourceName!.isNotEmpty)
                      Text(
                        q.sourceName!,
                        style: TextStyle(fontSize: 12.5, color: palette.mutedText),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                // Tool strip: mark, favorite, note, video, analysis
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    _CbtActionPill(
                      icon: isMarked
                          ? Icons.flag_rounded
                          : Icons.outlined_flag_rounded,
                      label: isMarked ? '已标记' : '标记',
                      active: isMarked,
                      palette: palette,
                      onTap: () => _toggleMark(q),
                    ),
                    _CbtActionPill(
                      icon: isFav
                          ? Icons.bookmark_rounded
                          : Icons.bookmark_border_rounded,
                      label: isFav ? '已收藏' : '收藏',
                      active: isFav,
                      palette: palette,
                      onTap: () => _toggleFavorite(q),
                    ),
                    _CbtActionPill(
                      icon: Icons.edit_note_rounded,
                      label: (_notes[q.id]?.isNotEmpty == true) ? '编辑笔记' : '记笔记',
                      active: _notes[q.id]?.isNotEmpty == true,
                      palette: palette,
                      onTap: () => _openNoteModal(q),
                    ),
                    if (q.hasVideoAnalysis || q.videoId != null)
                      _CbtActionPill(
                        icon: Icons.play_circle_outline_rounded,
                        label: '视频解析',
                        active: false,
                        palette: palette,
                        onTap: () => _openTeacherVideoDialog(q),
                      ),
                    _CbtActionPill(
                      icon: showAnalysis
                          ? Icons.visibility_off_outlined
                          : Icons.lightbulb_outline_rounded,
                      label: showAnalysis ? '隐藏解析' : '查看解析',
                      active: showAnalysis,
                      palette: palette,
                      onTap: () => setState(
                        () => _revealedAnalysis[q.id] = !showAnalysis,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                if (q.materialHtml != null && q.materialHtml!.trim().isNotEmpty) ...[
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: palette.background.withValues(alpha: 0.7),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: palette.border),
                    ),
                    child: RichHtmlView(
                      html: q.materialHtml!,
                      fontSize: baseFont * 0.95,
                      textColor: palette.text,
                    ),
                  ),
                  const SizedBox(height: 14),
                ],
                RichHtmlView(
                  html: q.stemHtml,
                  fontSize: baseFont,
                  textColor: palette.text,
                ),
                const SizedBox(height: 20),
                for (int i = 0; i < q.options.length; i++) ...[
                  Builder(
                    builder: (_) {
                      final opt = q.options[i];
                      final optKey = _resolvedOptionKey(opt, i);
                      final isSelected =
                          optKey.isNotEmpty && selectedLetters.contains(optKey);
                      final isCorrectOption = showAnalysis &&
                          optKey.isNotEmpty &&
                          correctLetters.contains(optKey);
                      final isWrongSelected =
                          showAnalysis && isSelected && !isCorrectOption;
                      return _ObjectiveOptionTile(
                        displayKey: optKey,
                        option: opt,
                        selected: isSelected,
                        isCorrectOption: isCorrectOption,
                        isWrongSelected: isWrongSelected,
                        palette: palette,
                        fontSize: baseFont * 0.96,
                        onTap: () => _selectOption(q, optKey),
                      );
                    },
                  ),
                  const SizedBox(height: 12),
                ],
                if (showAnalysis) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: palette.background,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: palette.border),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 12,
                          runSpacing: 6,
                          children: [
                            Text(
                              '参考答案：${q.correctAnswer ?? "暂无"}',
                              style: TextStyle(
                                fontWeight: FontWeight.w800,
                                color: palette.accent,
                                fontSize: 14.5,
                              ),
                            ),
                            if (selectedRaw.isNotEmpty)
                              Text(
                                '你的答案：$selectedRaw',
                                style: TextStyle(
                                  fontWeight: FontWeight.w600,
                                  color: palette.text,
                                  fontSize: 14,
                                ),
                              ),
                            if (q.globalAccuracy != null)
                              Text(
                                '全站正确率 ${q.globalAccuracy!.toStringAsFixed(1)}%',
                                style: TextStyle(
                                  fontSize: 13,
                                  color: palette.mutedText,
                                ),
                              ),
                            if (q.mostWrongOption != null &&
                                q.mostWrongOption!.isNotEmpty)
                              Text(
                                '易错项 ${q.mostWrongOption}',
                                style: TextStyle(
                                  fontSize: 13,
                                  color: palette.mutedText,
                                ),
                              ),
                          ],
                        ),
                        if (q.knowledgePoints.isNotEmpty) ...[
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [
                              for (final kp in q.knowledgePoints)
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: palette.accentContainer,
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Text(
                                    kp,
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: palette.accent,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ],
                        if (q.analysisHtml != null &&
                            q.analysisHtml!.trim().isNotEmpty) ...[
                          const SizedBox(height: 12),
                          RichHtmlView(
                            html: q.analysisHtml!,
                            fontSize: baseFont * 0.92,
                            textColor: palette.text,
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
                if (_notes[q.id]?.isNotEmpty == true) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: palette.accentContainer.withValues(alpha: 0.45),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: palette.border),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '我的笔记',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: palette.accent,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          _notes[q.id]!,
                          style: TextStyle(
                            fontSize: baseFont * 0.9,
                            color: palette.text,
                            height: 1.5,
                          ),
                        ),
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
  }

  Widget _buildSubjectiveWorkspace({
    required QuestionItem q,
    required CbtThemePalette palette,
    required double fontScale,
    required bool isDualPane,
    required bool isPhone,
  }) {
    final caseHtml = (q.materialHtml != null && q.materialHtml!.trim().isNotEmpty)
        ? q.materialHtml!
        : q.stemHtml;
    final baseFont = 15.0 * fontScale;

    final casePane = SingleChildScrollView(
      padding: EdgeInsets.all(isPhone ? 14 : 20),
      child: Container(
        padding: EdgeInsets.all(isPhone ? 14 : 20),
        decoration: BoxDecoration(
          color: palette.paper,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: palette.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.article_rounded, size: 18, color: palette.accent),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '第 ${_currentIndex + 1} 题 · 案情材料',
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 15,
                      color: palette.text,
                    ),
                  ),
                ),
                TextButton.icon(
                  onPressed: () => _scaffoldKey.currentState?.openEndDrawer(),
                  icon: Icon(Icons.gavel_rounded, size: 16, color: palette.accent),
                  label: Text('查法条', style: TextStyle(color: palette.accent)),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                ActionChip(
                  avatar: Icon(
                    _markedIds.contains(q.id)
                        ? Icons.flag_rounded
                        : Icons.outlined_flag_rounded,
                    size: 15,
                    color: _markedIds.contains(q.id)
                        ? palette.accent
                        : palette.mutedText,
                  ),
                  label: Text(_markedIds.contains(q.id) ? '已标记' : '标记'),
                  onPressed: () => _toggleMark(q),
                ),
                ActionChip(
                  avatar: Icon(
                    _favoritedIds.contains(q.id)
                        ? Icons.star_rounded
                        : Icons.star_border_rounded,
                    size: 15,
                    color: _favoritedIds.contains(q.id)
                        ? Colors.amber.shade700
                        : palette.mutedText,
                  ),
                  label: Text(_favoritedIds.contains(q.id) ? '已收藏' : '收藏'),
                  onPressed: () => _toggleFavorite(q),
                ),
                ActionChip(
                  avatar: Icon(
                    Icons.edit_note_rounded,
                    size: 15,
                    color: (_notes[q.id]?.isNotEmpty == true)
                        ? palette.accent
                        : palette.mutedText,
                  ),
                  label: Text((_notes[q.id]?.isNotEmpty == true) ? '编辑笔记' : '笔记'),
                  onPressed: () => _openNoteModal(q),
                ),
                if (q.hasVideoAnalysis || (q.videoId?.isNotEmpty == true))
                  ActionChip(
                    avatar: Icon(
                      Icons.play_circle_outline_rounded,
                      size: 15,
                      color: palette.accent,
                    ),
                    label: const Text('视频解析'),
                    onPressed: () => _openTeacherVideoDialog(q),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            HighlightableCaseText(
              key: ValueKey('case_${q.id}'),
              html: caseHtml,
              fontSize: baseFont,
              textColor: palette.text,
              highlightColor: palette.highlightYellow,
              mutedColor: palette.mutedText,
            ),
          ],
        ),
      ),
    );

    final subItems = q.subQuestions.isNotEmpty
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

    final editorPane = SingleChildScrollView(
      padding: EdgeInsets.all(isPhone ? 14 : 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (int i = 0; i < subItems.length; i++) ...[
            if (i > 0) const SizedBox(height: 14),
            _buildSubQuestionCard(
              q: q,
              sub: subItems[i],
              isSingleMain: q.subQuestions.isEmpty,
              palette: palette,
              baseFont: baseFont,
            ),
          ],
        ],
      ),
    );

    if (isDualPane) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(flex: 5, child: casePane),
          VerticalDivider(width: 1, color: palette.border),
          Expanded(flex: 6, child: editorPane),
        ],
      );
    }

    // Stacked tabs on Phone (<840dp)
    return Column(
      children: [
        Material(
          color: palette.paper,
          child: TabBar(
            controller: _phoneSubjectiveTabs,
            labelColor: palette.accent,
            unselectedLabelColor: palette.mutedText,
            indicatorColor: palette.accent,
            tabs: const [
              Tab(text: '案情材料'),
              Tab(text: '作答'),
            ],
          ),
        ),
        Expanded(
          child: TabBarView(
            controller: _phoneSubjectiveTabs,
            children: [casePane, editorPane],
          ),
        ),
      ],
    );
  }

  Widget _buildSubQuestionCard({
    required QuestionItem q,
    required SubQuestionItem sub,
    required bool isSingleMain,
    required CbtThemePalette palette,
    required double baseFont,
  }) {
    final subId = isSingleMain ? null : sub.id;
    final key = _subKey(q.id, sub.id);
    final ctrl = _ensureSubController(key, _subAnswers[key] ?? '');
    final canUndo = (_undoStacks[key]?.length ?? 0) > 1;
    final canRedo = _redoStacks[key]?.isNotEmpty == true;
    final isScoring = _scoringKeys.contains(key);
    final aiResult = _aiScores[key];

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: palette.paper,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: palette.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                decoration: BoxDecoration(
                  color: palette.accentContainer,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '问题 ${sub.index > 0 ? sub.index : 1}${sub.maxScore != null && sub.maxScore! > 0 ? "（${sub.maxScore!.toStringAsFixed(0)}分）" : ""}',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: palette.accent,
                  ),
                ),
              ),
              const Spacer(),
              IconButton(
                tooltip: '撤销',
                onPressed: canUndo ? () => _undoSub(q, subId) : null,
                icon: Icon(Icons.undo_rounded, size: 18, color: palette.text),
                visualDensity: VisualDensity.compact,
              ),
              IconButton(
                tooltip: '重做',
                onPressed: canRedo ? () => _redoSub(q, subId) : null,
                icon: Icon(Icons.redo_rounded, size: 18, color: palette.text),
                visualDensity: VisualDensity.compact,
              ),
            ],
          ),
          if (sub.promptHtml.trim().isNotEmpty) ...[
            const SizedBox(height: 8),
            RichHtmlView(
              html: sub.promptHtml,
              fontSize: baseFont * 0.95,
              textColor: palette.text,
            ),
          ],
          const SizedBox(height: 12),
          TextField(
            controller: ctrl,
            minLines: 5,
            maxLines: 10,
            style: TextStyle(
              color: palette.text,
              fontSize: baseFont * 0.95,
              height: 1.6,
            ),
            decoration: InputDecoration(
              filled: true,
              fillColor: palette.background,
              hintText: '输入作答内容...',
              hintStyle: TextStyle(color: palette.mutedText),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide(color: palette.border),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide(color: palette.accent, width: 1.5),
              ),
            ),
            onChanged: (v) => _onSubAnswerChanged(q, subId, v),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Text(
                '字数：${ctrl.text.length}',
                style: TextStyle(fontSize: 12, color: palette.mutedText),
              ),
              const Spacer(),
              if (sub.referenceAnswerHtml?.isNotEmpty == true ||
                  sub.analysisHtml?.isNotEmpty == true) ...[
                TextButton.icon(
                  onPressed: () => setState(() {
                    _revealedAnalysis[q.id] = !(_revealedAnalysis[q.id] == true);
                  }),
                  icon: Icon(
                    _revealedAnalysis[q.id] == true
                        ? Icons.visibility_off_outlined
                        : Icons.lightbulb_outline_rounded,
                    size: 16,
                  ),
                  label: Text(
                    _revealedAnalysis[q.id] == true ? '隐藏解析' : '看解析',
                  ),
                ),
                const SizedBox(width: 6),
              ],
              FilledButton.tonalIcon(
                onPressed: isScoring ? null : () => _requestAiGrading(q, subId),
                icon: isScoring
                    ? const SizedBox(
                        width: 15,
                        height: 15,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.auto_awesome_rounded, size: 17),
                label: Text(isScoring ? 'AI 语义批改中...' : 'AI 采分点批改'),
              ),
            ],
          ),
          if (aiResult != null) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: palette.background,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: palette.accent.withValues(alpha: 0.45)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.verified_rounded, size: 18, color: palette.accent),
                      const SizedBox(width: 6),
                      Text(
                        '得分：${aiResult.earnedScore.toStringAsFixed(1)} / ${aiResult.maxScore.toStringAsFixed(1)}',
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          color: palette.accent,
                        ),
                      ),
                    ],
                  ),
                  if (aiResult.overallComment.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      aiResult.overallComment,
                      style: TextStyle(
                        fontSize: 13.5,
                        color: palette.text,
                        height: 1.5,
                      ),
                    ),
                  ],
                  if (aiResult.points.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    for (final pt in aiResult.points)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              pt.hit
                                  ? Icons.check_circle_rounded
                                  : Icons.cancel_outlined,
                              size: 16,
                              color: pt.hit
                                  ? context.qmColors.success
                                  : Theme.of(context).colorScheme.error,
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '${pt.point}（+${pt.earnedScore.toStringAsFixed(1)}/${pt.maxScore.toStringAsFixed(1)}）',
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                      color: palette.text,
                                    ),
                                  ),
                                  if (pt.feedback != null &&
                                      pt.feedback!.isNotEmpty)
                                    Text(
                                      pt.feedback!,
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: palette.mutedText,
                                      ),
                                    ),
                                ],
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
          if ((_report != null || _revealedAnalysis[q.id] == true) &&
              (sub.referenceAnswerHtml?.isNotEmpty == true ||
                  sub.analysisHtml?.isNotEmpty == true)) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: palette.accentContainer.withValues(alpha: 0.35),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '参考答案与解析',
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: palette.accent,
                    ),
                  ),
                  if (sub.referenceAnswerHtml?.isNotEmpty == true) ...[
                    const SizedBox(height: 6),
                    RichHtmlView(
                      html: sub.referenceAnswerHtml!,
                      fontSize: baseFont * 0.9,
                      textColor: palette.text,
                    ),
                  ],
                  if (sub.analysisHtml?.isNotEmpty == true) ...[
                    const SizedBox(height: 6),
                    RichHtmlView(
                      html: sub.analysisHtml!,
                      fontSize: baseFont * 0.9,
                      textColor: palette.text,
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

  Widget _buildBottomActionBar(CbtThemePalette palette, bool isPhone) {
    final total = _paper!.questions.length;
    final hasPrev = _currentIndex > 0;
    final hasNext = _currentIndex < total - 1;

    return Container(
      decoration: BoxDecoration(
        color: palette.paper,
        border: Border(top: BorderSide(color: palette.border)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: isPhone ? 12 : 20,
            vertical: 10,
          ),
          child: Row(
            children: [
              OutlinedButton.icon(
                onPressed: hasPrev
                    ? () => setState(() => _currentIndex -= 1)
                    : null,
                icon: const Icon(Icons.chevron_left_rounded, size: 19),
                label: const Text('上一题'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: palette.text,
                  side: BorderSide(color: palette.border),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: hasNext
                    ? () => setState(() => _currentIndex += 1)
                    : null,
                icon: const Icon(Icons.chevron_right_rounded, size: 19),
                label: const Text('下一题'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: palette.text,
                  side: BorderSide(color: palette.border),
                ),
              ),
              const Spacer(),
              FilledButton.icon(
                onPressed: _submitting
                    ? null
                    : (_report != null
                        ? () => _showReportModal(_report!)
                        : _submitPaper),
                style: FilledButton.styleFrom(
                  backgroundColor: palette.accent,
                  foregroundColor: palette.isDark ? Colors.black : Colors.white,
                ),
                icon: _submitting
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : Icon(
                        _report != null
                            ? Icons.assessment_rounded
                            : Icons.send_rounded,
                        size: 17,
                      ),
                label: Text(_report != null ? '查看报告' : '交卷'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildStatuteDrawer(CbtThemePalette palette, double fontScale) {
    final width = MediaQuery.sizeOf(context).width;
    return Drawer(
      width: width < 500 ? width * 0.88 : 420,
      backgroundColor: palette.paper,
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 8, 10),
              child: Row(
                children: [
                  Icon(Icons.gavel_rounded, color: palette.accent, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '查法条',
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 15.5,
                        color: palette.text,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: Icon(Icons.close_rounded, color: palette.text),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: TextField(
                controller: _statuteSearchCtrl,
                style: TextStyle(color: palette.text),
                decoration: InputDecoration(
                  hintText: '输入法条关键词，空格分隔',
                  hintStyle: TextStyle(color: palette.mutedText, fontSize: 13),
                  prefixIcon: Icon(Icons.search_rounded, color: palette.accent),
                  suffixIcon: _statuteSearchCtrl.text.isNotEmpty
                      ? IconButton(
                          icon: Icon(Icons.clear_rounded, color: palette.mutedText),
                          onPressed: () {
                            _statuteSearchCtrl.clear();
                            _searchStatutes('');
                          },
                        )
                      : null,
                  filled: true,
                  fillColor: palette.background,
                ),
                onChanged: _onStatuteKeywordChanged,
                onSubmitted: _searchStatutes,
              ),
            ),
            const SizedBox(height: 10),
            const Divider(height: 1),
            Expanded(
              child: _searchingStatutes
                  ? const Center(child: CircularProgressIndicator())
                  : _statuteError != null
                      ? Padding(
                          padding: const EdgeInsets.all(20),
                          child: Text(
                            '搜索失败：$_statuteError',
                            style: TextStyle(color: palette.mutedText),
                          ),
                        )
                      : _statuteHits.isEmpty
                          ? Center(
                              child: Padding(
                                padding: const EdgeInsets.all(24),
                                child: Text(
                                  _statuteSearchCtrl.text.trim().isEmpty
                                      ? '输入关键词搜索法条'
                                      : '未找到相关法条',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(color: palette.mutedText),
                                ),
                              ),
                            )
                          : ListView.separated(
                              padding: const EdgeInsets.all(14),
                              itemCount: _statuteHits.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(height: 10),
                              itemBuilder: (ctx, idx) {
                                final hit = _statuteHits[idx];
                                return InkWell(
                                  borderRadius: BorderRadius.circular(14),
                                  onTap: () => showAdaptiveDialogOrSheet<void>(
                                    context: context,
                                    title: '${hit.lawTitle} · ${hit.articleNo}',
                                    builder: (_) => ConstrainedBox(
                                      constraints: const BoxConstraints(
                                        maxHeight: 520,
                                      ),
                                      child: SingleChildScrollView(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            if (hit.chapterTitle != null &&
                                                hit.chapterTitle!.isNotEmpty) ...[
                                              Text(
                                                hit.chapterTitle!,
                                                style: TextStyle(
                                                  fontSize: 12.5,
                                                  color: palette.mutedText,
                                                ),
                                              ),
                                              const SizedBox(height: 10),
                                            ],
                                            RichHtmlView(
                                              html: hit.contentHtml.isNotEmpty
                                                  ? hit.contentHtml
                                                  : hit.snippetHtml,
                                              fontSize: 15 * fontScale,
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                  child: Container(
                                    padding: const EdgeInsets.all(12),
                                    decoration: BoxDecoration(
                                      color: palette.background,
                                      borderRadius: BorderRadius.circular(14),
                                      border: Border.all(color: palette.border),
                                    ),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Expanded(
                                              child: Text(
                                                '${hit.lawTitle} · ${hit.articleNo}',
                                                style: TextStyle(
                                                  fontWeight: FontWeight.w700,
                                                  fontSize: 13.5,
                                                  color: palette.accent,
                                                ),
                                              ),
                                            ),
                                            Icon(
                                              Icons.open_in_full_rounded,
                                              size: 14,
                                              color: palette.mutedText,
                                            ),
                                          ],
                                        ),
                                        if (hit.chapterTitle != null &&
                                            hit.chapterTitle!.isNotEmpty) ...[
                                          const SizedBox(height: 2),
                                          Text(
                                            hit.chapterTitle!,
                                            style: TextStyle(
                                              fontSize: 11.5,
                                              color: palette.mutedText,
                                            ),
                                          ),
                                        ],
                                        const SizedBox(height: 6),
                                        RichHtmlView(
                                          html: hit.snippetHtml,
                                          fontSize: 13.5 * fontScale,
                                          textColor: palette.text,
                                        ),
                                      ],
                                    ),
                                  ),
                                );
                              },
                            ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ThemeDotChip extends StatelessWidget {
  const _ThemeDotChip({
    required this.palette,
    required this.selected,
    required this.onTap,
  });

  final CbtThemePalette palette;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(999),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: selected ? palette.accentContainer : Colors.transparent,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected ? palette.accent : palette.border,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 11,
              height: 11,
              decoration: BoxDecoration(
                color: palette.headerBg,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 6),
            Text(
              palette.label.split('（').first,
              style: TextStyle(
                fontSize: 12,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: selected ? palette.accent : palette.mutedText,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CbtActionPill extends StatelessWidget {
  const _CbtActionPill({
    required this.icon,
    required this.label,
    required this.active,
    required this.palette,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool active;
  final CbtThemePalette palette;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(999),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: active ? palette.accentContainer : palette.background,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: active ? palette.accent : palette.border,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 15,
              color: active ? palette.accent : palette.mutedText,
            ),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                color: active ? palette.accent : palette.text,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ObjectiveOptionTile extends StatelessWidget {
  const _ObjectiveOptionTile({
    required this.displayKey,
    required this.option,
    required this.selected,
    required this.isCorrectOption,
    required this.isWrongSelected,
    required this.palette,
    required this.fontSize,
    required this.onTap,
  });

  final String displayKey;
  final QuestionOption option;
  final bool selected;
  final bool isCorrectOption;
  final bool isWrongSelected;
  final CbtThemePalette palette;
  final double fontSize;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ext = context.qmColors;
    final cs = Theme.of(context).colorScheme;

    Color bg = palette.background.withValues(alpha: 0.55);
    Color border = palette.border;
    Color badgeBg = palette.paper;
    Color badgeFg = palette.text;

    if (isCorrectOption) {
      bg = ext.success.withValues(alpha: 0.14);
      border = ext.success;
      badgeBg = ext.success;
      badgeFg = Colors.white;
    } else if (isWrongSelected) {
      bg = cs.error.withValues(alpha: 0.14);
      border = cs.error;
      badgeBg = cs.error;
      badgeFg = Colors.white;
    } else if (selected) {
      bg = palette.accentContainer;
      border = palette.accent;
      badgeBg = palette.accent;
      badgeFg = palette.isDark ? Colors.black : Colors.white;
    }

    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: border, width: selected ? 1.6 : 1),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 34,
              height: 34,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: badgeBg,
                shape: BoxShape.circle,
                border: Border.all(color: border),
              ),
              child: Text(
                displayKey,
                style: TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 14.5,
                  color: badgeFg,
                ),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(top: 4),
                child: RichHtmlView(
                  html: option.contentHtml,
                  fontSize: fontSize,
                  textColor: palette.text,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ReportStatChip extends StatelessWidget {
  const _ReportStatChip({
    required this.label,
    required this.value,
    this.tint,
  });

  final String label;
  final String value;
  final Color? tint;

  @override
  Widget build(BuildContext context) {
    final ext = context.qmColors;
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: ext.surfaceContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: Theme.of(context)
                .textTheme
                .labelSmall
                ?.copyWith(color: cs.onSurfaceVariant),
          ),
          const SizedBox(height: 2),
          Text(
            value,
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w800,
                  color: tint ?? cs.onSurface,
                ),
          ),
        ],
      ),
    );
  }
}

class _CbtNoteModalBody extends StatefulWidget {
  const _CbtNoteModalBody({
    required this.initialContent,
    required this.onSave,
    required this.onError,
  });

  final String initialContent;
  final Future<void> Function(String content) onSave;
  final void Function(Object error) onError;

  @override
  State<_CbtNoteModalBody> createState() => _CbtNoteModalBodyState();
}

class _CbtNoteModalBodyState extends State<_CbtNoteModalBody> {
  late final TextEditingController _ctrl;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.initialContent);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _handleSave() async {
    setState(() => _saving = true);
    try {
      await widget.onSave(_ctrl.text.trim());
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
      }
      widget.onError(e);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        TextField(
          controller: _ctrl,
          maxLines: 6,
          minLines: 4,
          maxLength: 1000,
          enabled: !_saving,
          decoration: const InputDecoration(
            hintText: '写下解题思路或笔记...',
          ),
        ),
        const SizedBox(height: 16),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            TextButton(
              onPressed: _saving ? null : () => Navigator.of(context).pop(),
              child: const Text('取消'),
            ),
            const SizedBox(width: 10),
            FilledButton(
              onPressed: _saving ? null : _handleSave,
              child: _saving
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Text('保存'),
            ),
          ],
        ),
      ],
    );
  }
}

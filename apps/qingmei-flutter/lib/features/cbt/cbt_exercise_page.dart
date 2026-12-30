import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/models/models.dart';
import '../../core/state/app_providers.dart';
import '../../core/theme/qingmei_theme.dart';
import '../../core/utils/formatters.dart';
import '../../widgets/adaptive_modal.dart';
import '../../widgets/answer_sheet.dart';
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
  });

  final String paperId;
  final String? recordId;
  final String? title;
  final bool isSubjective;
  final String? questionTypeId;
  final int? kindId;
  final int? code;
  final bool singleQuestionMode;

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
  int _elapsedSecs = 0;
  Timer? _timer;
  bool _submitting = false;
  PracticeReport? _report;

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
    _statuteDebounce?.cancel();
    _keyboardFocusNode.dispose();
    _statuteSearchCtrl.dispose();
    _phoneSubjectiveTabs.dispose();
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
      final biz = ref.read(activeBusinessTypeProvider);
      final prefs = ref.read(preferencesProvider);
      final paper = await ref.read(qingMeiApiProvider).exerciseGetPaper(
            biz,
            widget.paperId,
            settings: PracticeSettings(
              questionCount: prefs.defaultQuestionCount,
              questionTypeId: widget.questionTypeId,
              kindId: widget.kindId,
              code: widget.code,
              singleQuestionMode: widget.singleQuestionMode,
            ),
          );
      if (!mounted) return;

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

      setState(() {
        _paper = paper;
        _elapsedSecs = paper.elapsedSecs;
        _currentIndex = 0;
        _loading = false;
      });

      _timer?.cancel();
      _timer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted && _report == null) {
          setState(() => _elapsedSecs += 1);
        }
      });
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
    _autoSaveAnswer(q.id, value, subQuestionId: subId);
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

  void _selectOption(QuestionItem q, String optionKey) {
    final normalized = optionKey.trim().toUpperCase();
    String nextAnswer;
    if (q.kind.isMulti) {
      final current = (_answers[q.id] ?? '')
          .split('')
          .where((c) => RegExp(r'[A-Z]').hasMatch(c))
          .toSet();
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
      await ref.read(qingMeiApiProvider).pbToggleFavorite(q.id, next);
      if (mounted) {
        showQingMeiSnackBar(context, next ? '已加入收藏夹' : '已取消收藏');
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
        e is ApiErrorDto ? e.message : '收藏操作失败：$e',
        isError: true,
      );
    }
  }

  Future<void> _openNoteModal(QuestionItem q) async {
    final ctrl = TextEditingController(text: _notes[q.id] ?? '');
    bool saving = false;

    await showAdaptiveDialogOrSheet<void>(
      context: context,
      title: '题目笔记',
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: ctrl,
                  maxLines: 6,
                  minLines: 4,
                  decoration: const InputDecoration(
                    hintText: '记录易错陷阱、核心法条或解题口诀...',
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: saving ? null : () => Navigator.of(ctx).pop(),
                      child: const Text('取消'),
                    ),
                    const SizedBox(width: 10),
                    FilledButton(
                      onPressed: saving
                          ? null
                          : () async {
                              setModalState(() => saving = true);
                              try {
                                final saved = await ref
                                    .read(qingMeiApiProvider)
                                    .pbSaveNote(
                                      SaveQuestionNoteRequest(
                                        questionId: q.id,
                                        content: ctrl.text.trim(),
                                      ),
                                    );
                                if (mounted) {
                                  setState(() => _notes[q.id] = saved.content);
                                }
                                if (ctx.mounted) Navigator.of(ctx).pop();
                                if (mounted) {
                                  showQingMeiSnackBar(context, '笔记已保存');
                                }
                              } catch (e) {
                                setModalState(() => saving = false);
                                if (mounted) {
                                  showQingMeiSnackBar(
                                    context,
                                    e is ApiErrorDto ? e.message : '保存笔记失败：$e',
                                    isError: true,
                                  );
                                }
                              }
                            },
                      child: saving
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Text('保存笔记'),
                    ),
                  ],
                ),
              ],
            );
          },
        );
      },
    );
    ctrl.dispose();
  }

  Future<void> _openTeacherVideoDialog(QuestionItem q) async {
    final videoId = q.videoId ?? q.id;
    await showAdaptiveDialogOrSheet<void>(
      context: context,
      title: '名师视频解析',
      builder: (ctx) {
        return FutureBuilder<TeacherVideoSignInfo>(
          future: ref.read(qingMeiApiProvider).pbTeacherVideoSign(
                TeacherVideoSignRequest(questionId: q.id, videoId: videoId),
              ),
          builder: (ctx, snap) {
            if (snap.connectionState == ConnectionState.waiting) {
              return const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Center(child: CircularProgressIndicator()),
              );
            }
            if (snap.hasError) {
              return Text('获取视频解析签名失败：${snap.error}');
            }
            final info = snap.data!;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  info.title?.isNotEmpty == true ? info.title! : '本题名师精讲解析',
                  style: Theme.of(ctx)
                      .textTheme
                      .titleMedium
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                if (info.durationSecs != null)
                  Text('视频时长：${formatDurationSecs(info.durationSecs!)}'),
                if (info.fileId.isNotEmpty)
                  Text('腾讯云 FileID：${info.fileId}'),
                const SizedBox(height: 14),
                if (info.videoUrl != null && info.videoUrl!.isNotEmpty)
                  FilledButton.icon(
                    onPressed: () async {
                      final uri = Uri.tryParse(info.videoUrl!);
                      if (uri != null) {
                        await launchUrl(uri, mode: LaunchMode.externalApplication);
                      }
                    },
                    icon: const Icon(Icons.play_circle_outline_rounded),
                    label: const Text('打开视频解析'),
                  )
                else
                  const Text('已获取视频签名凭证，暂未返回直接播放地址。'),
              ],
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
      showQingMeiSnackBar(context, '请先填写作答内容再发起 AI 批改', isError: true);
      return;
    }

    setState(() => _scoringKeys.add(key));
    try {
      final result = await ref.read(qingMeiApiProvider).exerciseAiScore(
            AiSubjectiveScoreRequest(
              questionId: q.id,
              subQuestionId: subId,
              userAnswer: answerText,
            ),
          );
      if (!mounted) return;
      setState(() {
        _aiScores[key] = result;
        _scoringKeys.remove(key);
      });
      showQingMeiSnackBar(
        context,
        'AI 语义批改完成：${result.earnedScore.toStringAsFixed(1)} / ${result.maxScore.toStringAsFixed(1)} 分',
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _scoringKeys.remove(key));
      showQingMeiSnackBar(
        context,
        e is ApiErrorDto ? e.message : 'AI 批改失败：$e',
        isError: true,
      );
    }
  }

  Future<void> _submitPaper() async {
    final paper = _paper;
    if (paper == null || _submitting) return;

    final confirm = await showAdaptiveDialogOrSheet<bool>(
      context: context,
      title: '确认交卷',
      builder: (ctx) {
        final answered = _countAnswered(paper);
        return Text(
          '当前已作答 $answered / ${paper.questions.length} 题，用时 ${formatDurationSecs(_elapsedSecs)}。确认提交试卷并查看成绩报告吗？',
        );
      },
      actionsBuilder: (ctx) => [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text('继续检查'),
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

      final report = await ref.read(qingMeiApiProvider).exerciseSubmitPaper(
            SubmitPracticeRequest(
              paperId: paper.paperId,
              recordId: paper.recordId ?? widget.recordId,
              elapsedSecs: _elapsedSecs,
              answers: payloads,
            ),
          );
      if (!mounted) return;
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
            ? '当前网络异常，交卷请求已加入离线队列稍后自动同步（${e.message}）'
            : '离线队列已保存您的作答草稿，恢复网络后将自动同步交卷',
      );
    }
  }

  Future<void> _showReportModal(PracticeReport report) async {
    await showAdaptiveDialogOrSheet<void>(
      context: context,
      title: '交卷成绩报告',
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
                        : (widget.title ?? '本次模考成绩'),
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
          child: const Text('留在本页看解析'),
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
      title: '机考配色与字号设置',
      builder: (ctx) {
        return Consumer(
          builder: (ctx, ref, _) {
            final prefs = ref.watch(preferencesProvider);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '官方 5 套机考风格（独立于全局深浅模式）',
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
                      '题干字号缩放：${(prefs.fontScale * 100).round()}%',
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
      };
      final mapped = keyMap[key];
      if (mapped != null &&
          currentQ.options.any((o) => o.key.toUpperCase() == mapped)) {
        _selectOption(currentQ, mapped);
        return KeyEventResult.handled;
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
        : (widget.title?.isNotEmpty == true ? widget.title! : '沉浸式机考练习');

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
                    tooltip: '退出机考',
                    onPressed: () => context.go('/question-bank'),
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
                    Text(
                      formatDurationSecs(_elapsedSecs),
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                        fontSize: 12.5,
                      ),
                    ),
                  ],
                ),
              ),
              trailing: [
                const SyncBadge(compact: true),
                const SizedBox(width: 6),
                IconButton(
                  tooltip: '离线法条速查',
                  onPressed: () => _scaffoldKey.currentState?.openEndDrawer(),
                  icon: const Icon(
                    Icons.gavel_rounded,
                    color: Colors.white,
                    size: 18,
                  ),
                ),
                IconButton(
                  tooltip: '机考风格与字号',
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
                  ? const QingMeiLoadingView(message: '正在加载机考试卷...')
                  : _error != null
                      ? QingMeiErrorView(error: _error!, onRetry: _loadPaper)
                      : (_paper == null || _paper!.questions.isEmpty)
                          ? QingMeiEmptyView(
                              icon: Icons.quiz_outlined,
                              title: '试卷暂无题目',
                              subtitle: '请返回题库选择其他考点或真题试卷',
                              action: FilledButton(
                                onPressed: () => context.go('/question-bank'),
                                child: const Text('返回题库'),
                              ),
                            )
                          : Row(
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
                                          '快捷键：←/→ 切题 · A-D/1-4 选答案 · Space 标记',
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
                      Text(
                        '已用时 ${formatDurationSecs(_elapsedSecs)}',
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.85),
                          fontSize: 11.5,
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
                  tooltip: '机考风格与字号',
                  onPressed: _openThemeAndFontModal,
                  icon: const Icon(Icons.palette_outlined, color: Colors.white),
                  visualDensity: VisualDensity.compact,
                ),
              IconButton(
                tooltip: '离线法条速查',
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
    final isMarked = _markedIds.contains(q.id);
    final isFav = _favoritedIds.contains(q.id);
    final showAnalysis = _revealedAnalysis[q.id] == true || _report != null;
    final baseFont = 15.5 * fontScale;

    return SingleChildScrollView(
      padding: EdgeInsets.all(isPhone ? 14 : 24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 820),
          child: Container(
            padding: EdgeInsets.all(isPhone ? 16 : 24),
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
                for (final opt in q.options) ...[
                  _ObjectiveOptionTile(
                    option: opt,
                    selected: selectedRaw.contains(opt.key.toUpperCase()),
                    isCorrectOption: showAnalysis &&
                        (q.correctAnswer?.toUpperCase().contains(opt.key.toUpperCase()) ??
                            false),
                    isWrongSelected: showAnalysis &&
                        selectedRaw.contains(opt.key.toUpperCase()) &&
                        !(q.correctAnswer?.toUpperCase().contains(opt.key.toUpperCase()) ??
                            false),
                    palette: palette,
                    fontSize: baseFont * 0.95,
                    onTap: () => _selectOption(q, opt.key),
                  ),
                  const SizedBox(height: 10),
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
              Tab(text: '案情材料（可高亮）'),
              Tab(text: '作答与 AI 批改'),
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
                  '问题 ${sub.index > 0 ? sub.index : 1}${sub.maxScore != null ? "（${sub.maxScore!.toStringAsFixed(0)}分）" : ""}',
                  style: TextStyle(
                    fontSize: 12,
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
              hintText: '请分点作答：结论 + 法律依据 + 结合案情分析...',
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
                        'AI 得分：${aiResult.earnedScore.toStringAsFixed(1)} / ${aiResult.maxScore.toStringAsFixed(1)}',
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
                onPressed: _submitting ? null : _submitPaper,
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
                    : const Icon(Icons.send_rounded, size: 17),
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
                      '电子法条速查（离线 FTS5）',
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
                  hintText: '输入多关键词，空格分隔（如：民法典 善意取得）',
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
                            '法条检索失败：$_statuteError',
                            style: TextStyle(color: palette.mutedText),
                          ),
                        )
                      : _statuteHits.isEmpty
                          ? Center(
                              child: Padding(
                                padding: const EdgeInsets.all(24),
                                child: Text(
                                  _statuteSearchCtrl.text.trim().isEmpty
                                      ? '支持空格多词组合极速检索本地离线法条库'
                                      : '未命中相关法条，请尝试精简关键词或前往法条页同步离线库',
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
                                return Container(
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color: palette.background,
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(color: palette.border),
                                  ),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        '${hit.lawTitle} · ${hit.articleNo}',
                                        style: TextStyle(
                                          fontWeight: FontWeight.w700,
                                          fontSize: 13.5,
                                          color: palette.accent,
                                        ),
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
    required this.option,
    required this.selected,
    required this.isCorrectOption,
    required this.isWrongSelected,
    required this.palette,
    required this.fontSize,
    required this.onTap,
  });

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
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: border, width: selected ? 1.6 : 1),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 30,
              height: 30,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: badgeBg,
                shape: BoxShape.circle,
                border: Border.all(color: border),
              ),
              child: Text(
                option.key,
                style: TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 13.5,
                  color: badgeFg,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(top: 3),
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

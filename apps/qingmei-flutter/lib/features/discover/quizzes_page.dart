import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/models/models.dart';
import '../../core/state/app_providers.dart';
import '../../core/theme/qingmei_theme.dart';
import '../../core/utils/formatters.dart';
import '../../widgets/adaptive_modal.dart';
import '../../widgets/state_views.dart';

/// 学习效果测试页：
/// - 动态分类（随堂测试 / 分科测试 / 模考大赛 / 每日打卡）
/// - 学科 / 状态 / 完成度 / 班次 SKU / 关键词多维筛选
/// - 交互式打卡日历（按月切换、四态徽标、点击日期加载任务并支持开始打卡/补卡）
/// - 专属错题 / 收藏 / 笔记 / 做题记录四本弹窗（按试卷 / 按日期 / 按试题 + 客主观切换 + 去重错题数）
class QuizzesPage extends ConsumerStatefulWidget {
  const QuizzesPage({super.key});

  @override
  ConsumerState<QuizzesPage> createState() => _QuizzesPageState();
}

class _QuizzesPageState extends ConsumerState<QuizzesPage> {
  static const int _pageSize = 20;

  QuizCategory _category = QuizCategory.classroom;
  List<QuizTypeOption> _quizTypes = const [];
  String? _selectedTestType;
  List<QuizSubjectOption> _subjects = const [];
  String? _selectedSubjectId;
  List<QuizTaskStatusOption> _taskStatuses = const [];
  String? _selectedStatus;
  int? _completedStatus; // 0: 未完成, 1: 已完成
  String? _selectedSkuId;
  List<QuizSkuOption> _skus = const [];
  final TextEditingController _searchCtrl = TextEditingController();

  final List<QuizItem> _items = [];
  bool _loading = true;
  bool _loadingMore = false;
  Object? _error;
  int _pageNum = 1;
  bool _hasMore = false;
  int _total = 0;

  bool get _isMockExam =>
      _selectedTestType == 'mokao' ||
      (_selectedTestType == null && _category == QuizCategory.mockExam);

  bool get _isDaily =>
      _selectedTestType == 'daily' ||
      (_selectedTestType == null && _category == QuizCategory.dailyCheckin);

  QuizSkuOption? get _activeSku {
    if (_selectedSkuId == null) return _skus.isNotEmpty ? _skus.first : null;
    for (final s in _skus) {
      if (s.skuId == _selectedSkuId) return s;
    }
    return null;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final biz = ref.read(activeBusinessTypeProvider);
      _loadFilters(biz);
      _loadQuizzes(biz, reset: true);
    });
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadFilters(BusinessType biz) async {
    final api = ref.read(qingMeiApiProvider);
    try {
      final results = await Future.wait([
        api.quizTypes(biz),
        api.quizSubjects(biz),
        api.quizTaskStatuses(biz),
      ]);
      if (!mounted) return;
      final types = results[0] as List<QuizTypeOption>;
      final subjects = results[1] as List<QuizSubjectOption>;
      final taskStatuses = results[2] as List<QuizTaskStatusOption>;
      setState(() {
        _quizTypes = types;
        _subjects = subjects;
        _taskStatuses = taskStatuses;
        if (types.isNotEmpty &&
            (_selectedTestType == null ||
                !types.any((e) => e.id == _selectedTestType))) {
          _selectedTestType = types.first.id;
        }
        if (_selectedSubjectId != null &&
            !subjects.any((s) => s.id == _selectedSubjectId)) {
          _selectedSubjectId = null;
        }
      });
    } catch (_) {}
    await _loadSkus(biz);
  }

  Future<void> _loadSkus(BusinessType biz) async {
    try {
      final list = await ref
          .read(qingMeiApiProvider)
          .quizSkuList(biz, testType: _selectedTestType);
      if (!mounted) return;
      setState(() {
        _skus = list;
        if (_selectedSkuId != null &&
            !list.any((e) => e.skuId == _selectedSkuId)) {
          _selectedSkuId = null;
        }
      });
    } catch (_) {}
  }

  Future<void> _loadQuizzes(BusinessType biz, {required bool reset}) async {
    if (reset) {
      setState(() {
        _loading = true;
        _error = null;
        _pageNum = 1;
      });
    } else {
      if (_loadingMore || !_hasMore) return;
      setState(() => _loadingMore = true);
    }

    final targetPage = reset ? 1 : _pageNum + 1;
    try {
      final kw = _searchCtrl.text.trim();
      final res = await ref.read(qingMeiApiProvider).quizList(
            QuizFilterParams(
              businessType: biz,
              category: _category,
              skuId: _selectedSkuId,
              subjectId: _isMockExam ? null : _selectedSubjectId,
              status: _selectedStatus,
              completion: _isDaily ? null : _completedStatus?.toString(),
              pageNum: targetPage,
              pageSize: _pageSize,
            ),
            explicitTypeId: _selectedTestType,
            keyword: kw.isEmpty ? null : kw,
          );
      if (!mounted) return;
      setState(() {
        if (reset) {
          _items
            ..clear()
            ..addAll(res.records);
        } else {
          _items.addAll(res.records);
        }
        _pageNum = res.pageNum;
        _hasMore = res.hasMore;
        _total = res.total;
        _loading = false;
        _loadingMore = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadingMore = false;
        if (reset) {
          _error = e;
        }
      });
      if (!reset) {
        showQingMeiSnackBar(context, '加载失败：$e', isError: true);
      }
    }
  }

  void _openExerciseRoute({
    required String targetId,
    required String title,
    String? recordId,
    bool viewReport = false,
  }) {
    final params = <String, String>{
      'title': title,
      if (recordId != null && recordId.isNotEmpty) 'recordId': recordId,
      if (viewReport && recordId != null && recordId.isNotEmpty)
        'viewReport': 'true',
    };
    context.push(
      '/exercise/${Uri.encodeComponent(targetId)}?${Uri(queryParameters: params).query}',
    );
  }

  Future<void> _openQuizPaper(QuizItem item) async {
    final targetId = (item.paperId != null && item.paperId!.trim().isNotEmpty)
        ? item.paperId!
        : item.id;
    final isDailyItem =
        _isDaily || item.category == QuizCategory.dailyCheckin || item.canExportCheckin;
    final isCompleted =
        (item.questionCount > 0 && item.doneCount >= item.questionCount) ||
            item.answerButtonStatus == 3;

    if (isDailyItem && !isCompleted && item.taskDateMs != null) {
      await _startOrMakeupTask(
        taskDateMs: item.taskDateMs!,
        practiceId: targetId,
        practiceName: item.title,
        skuId: item.skuId ?? _selectedSkuId,
      );
      return;
    }

    _openExerciseRoute(
      targetId: targetId,
      title: item.title,
      recordId: item.practiceAnswerId,
      viewReport: isCompleted && (item.practiceAnswerId?.isNotEmpty ?? false),
    );
  }

  Future<void> _startOrMakeupTask({
    required int taskDateMs,
    required String practiceId,
    required String practiceName,
    String? skuId,
  }) async {
    try {
      final res = await ref.read(qingMeiApiProvider).quizTaskStart(
            taskDateMs: taskDateMs,
            practiceId: practiceId,
            practiceName: practiceName,
            skuId: skuId,
          );
      if (!mounted) return;
      if (res.code == 0) {
        showQingMeiSnackBar(
          context,
          res.message?.isNotEmpty == true ? res.message! : '补卡次数已用完或当前不可打卡',
          isError: true,
        );
        return;
      }
      final target = res.questionSetId?.isNotEmpty == true
          ? res.questionSetId!
          : (res.practiceId?.isNotEmpty == true ? res.practiceId! : practiceId);
      final recId = res.resultPracticeAnswerId?.isNotEmpty == true
          ? res.resultPracticeAnswerId
          : res.practiceAnswerId;
      _openExerciseRoute(
        targetId: target,
        title: practiceName.isNotEmpty ? practiceName : '每日打卡',
        recordId: recId,
      );
    } catch (e) {
      if (mounted) {
        showQingMeiSnackBar(context, '启动打卡失败：$e', isError: true);
      }
    }
  }

  Future<void> _openCheckInCalendar() async {
    final api = ref.read(qingMeiApiProvider);
    final sku = _activeSku;
    DateTime activeMonth = DateTime(DateTime.now().year, DateTime.now().month);
    List<TaskCalendarDay> days = const [];
    bool loadingMonth = true;
    Object? monthError;

    TaskCalendarDay? selectedDay;
    List<TodayTaskItem> dayTasks = const [];
    bool loadingDay = false;
    Object? dayError;

    String fmtMonth(DateTime dt) =>
        '${dt.year}-${dt.month.toString().padLeft(2, '0')}';

    Future<void> fetchDayTasks(
      BuildContext modalCtx,
      TaskCalendarDay day,
      StateSetter setModalState,
    ) async {
      selectedDay = day;
      loadingDay = true;
      dayError = null;
      if (modalCtx.mounted) setModalState(() {});
      try {
        final list = await api.studyTodayTasks(
          date: day.date,
          productId: sku?.productId,
          skuId: sku?.skuId ?? _selectedSkuId,
        );
        if (!modalCtx.mounted) return;
        dayTasks = list;
        loadingDay = false;
        setModalState(() {});
      } catch (e) {
        if (!modalCtx.mounted) return;
        dayError = e;
        loadingDay = false;
        setModalState(() {});
      }
    }

    Future<void> fetchMonth(
      BuildContext modalCtx,
      StateSetter setModalState,
    ) async {
      loadingMonth = true;
      monthError = null;
      if (modalCtx.mounted) setModalState(() {});
      try {
        final list = await api.studyTaskCalendar(
          fmtMonth(activeMonth),
          productId: sku?.productId,
          skuId: sku?.skuId ?? _selectedSkuId,
          calendarType: 2,
        );
        if (!modalCtx.mounted) return;
        days = list;
        loadingMonth = false;
        setModalState(() {});
        if (list.isNotEmpty) {
          final todayStr =
              '${DateTime.now().year}-${DateTime.now().month.toString().padLeft(2, '0')}-${DateTime.now().day.toString().padLeft(2, '0')}';
          final pick = list.firstWhere(
            (d) => d.date == todayStr,
            orElse: () => list.firstWhere(
              (d) => d.inCurrentMonth,
              orElse: () => list.first,
            ),
          );
          await fetchDayTasks(modalCtx, pick, setModalState);
        }
      } catch (e) {
        if (!modalCtx.mounted) return;
        monthError = e;
        loadingMonth = false;
        setModalState(() {});
      }
    }

    bool initialized = false;
    await showAdaptiveDialogOrSheet<void>(
      context: context,
      title: '学习打卡日历',
      maxDialogWidth: 660,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          if (!initialized) {
            initialized = true;
            Future.microtask(() {
              if (ctx.mounted) fetchMonth(ctx, setModalState);
            });
          }
          final cs = Theme.of(ctx).colorScheme;
          final ext = ctx.qmColors;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  IconButton(
                    tooltip: '上个月',
                    onPressed: loadingMonth
                        ? null
                        : () {
                            activeMonth = DateTime(
                                activeMonth.year, activeMonth.month - 1);
                            fetchMonth(ctx, setModalState);
                          },
                    icon: const Icon(Icons.chevron_left_rounded),
                  ),
                  Expanded(
                    child: Center(
                      child: Text(
                        fmtMonth(activeMonth),
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: loadingMonth
                        ? null
                        : () {
                            final now = DateTime.now();
                            activeMonth = DateTime(now.year, now.month);
                            fetchMonth(ctx, setModalState);
                          },
                    child: const Text('本月'),
                  ),
                  IconButton(
                    tooltip: '下个月',
                    onPressed: loadingMonth
                        ? null
                        : () {
                            activeMonth = DateTime(
                                activeMonth.year, activeMonth.month + 1);
                            fetchMonth(ctx, setModalState);
                          },
                    icon: const Icon(Icons.chevron_right_rounded),
                  ),
                ],
              ),
              Wrap(
                spacing: 12,
                runSpacing: 6,
                alignment: WrapAlignment.center,
                children: [
                  _LegendDot(color: ext.success, label: '已打卡'),
                  _LegendDot(color: cs.tertiary, label: '已补卡'),
                  _LegendDot(color: ext.warning, label: '未打卡'),
                  _LegendDot(color: cs.outlineVariant, label: '未开始'),
                ],
              ),
              const SizedBox(height: 10),
              if (loadingMonth)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 28),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (monthError != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  child: Text('加载失败：$monthError'),
                )
              else if (days.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: Center(child: Text('本月暂无打卡数据')),
                )
              else
                GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 7,
                    mainAxisSpacing: 6,
                    crossAxisSpacing: 6,
                    childAspectRatio: 1.05,
                  ),
                  itemCount: days.length,
                  itemBuilder: (ctx, i) {
                    final d = days[i];
                    final isSel = selectedDay?.date == d.date;
                    final Color dotColor;
                    switch (d.taskStatus) {
                      case 3:
                        dotColor = ext.success;
                      case 4:
                        dotColor = cs.tertiary;
                      case 2:
                        dotColor = ext.warning;
                      default:
                        dotColor = d.completedTasks > 0
                            ? ext.success
                            : (d.totalTasks > 0
                                ? ext.warning
                                : cs.outlineVariant);
                    }
                    final dayText = d.dayNum > 0
                        ? '${d.dayNum}'
                        : (d.date.length >= 10
                            ? d.date.substring(8)
                            : d.date);
                    return InkWell(
                      onTap: () => fetchDayTasks(ctx, d, setModalState),
                      borderRadius: BorderRadius.circular(10),
                      child: Container(
                        decoration: BoxDecoration(
                          color: isSel
                              ? cs.primaryContainer
                              : (d.inCurrentMonth
                                  ? ext.surfaceContainer
                                  : ext.surfaceContainer.withValues(alpha: 0.35)),
                          borderRadius: BorderRadius.circular(10),
                          border: isSel
                              ? Border.all(color: cs.primary, width: 1.5)
                              : null,
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              dayText,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight:
                                    isSel ? FontWeight.w700 : FontWeight.w600,
                                color: d.inCurrentMonth
                                    ? cs.onSurface
                                    : cs.onSurfaceVariant
                                        .withValues(alpha: 0.5),
                              ),
                            ),
                            const SizedBox(height: 4),
                            Container(
                              width: 7,
                              height: 7,
                              decoration: BoxDecoration(
                                color: dotColor,
                                shape: BoxShape.circle,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              const SizedBox(height: 14),
              const Divider(height: 1),
              const SizedBox(height: 10),
              if (selectedDay != null) ...[
                Row(
                  children: [
                    Text(
                      '${selectedDay!.date} · ${selectedDay!.taskStatusLabel}',
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const Spacer(),
                    if (loadingDay)
                      const SizedBox(
                        width: 15,
                        height: 15,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                if (dayError != null)
                  Text('加载当日任务失败：$dayError',
                      style: TextStyle(color: cs.error, fontSize: 12.5))
                else if (!loadingDay && dayTasks.isEmpty)
                  Text('当日无打卡学习任务',
                      style:
                          TextStyle(color: cs.onSurfaceVariant, fontSize: 13))
                else
                  for (final t in dayTasks)
                    Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: ext.surfaceContainer,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  t.title,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                    fontSize: 13.5,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  t.status.label,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: cs.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (t.status == ScheduleStatus.learned &&
                              (t.practiceAnswerId?.isNotEmpty ?? false))
                            OutlinedButton(
                              onPressed: () {
                                Navigator.of(ctx).pop();
                                _openExerciseRoute(
                                  targetId: t.paperId ?? t.id,
                                  title: t.title,
                                  recordId: t.practiceAnswerId,
                                  viewReport: true,
                                );
                              },
                              child: const Text('查看答案'),
                            )
                          else if (t.paperId != null || t.id.isNotEmpty)
                            FilledButton(
                              onPressed: () async {
                                Navigator.of(ctx).pop();
                                await _startOrMakeupTask(
                                  taskDateMs: selectedDay!.taskDateMs ??
                                      DateTime.now().millisecondsSinceEpoch,
                                  practiceId: t.paperId ?? t.id,
                                  practiceName: t.title,
                                  skuId: t.skuId ?? sku?.skuId ?? _selectedSkuId,
                                );
                              },
                              child: Text(
                                selectedDay!.taskStatus == 2 ? '去补卡' : '去打卡',
                              ),
                            ),
                        ],
                      ),
                    ),
              ],
            ],
          );
        },
      ),
      actionsBuilder: (ctx) => [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('关闭'),
        ),
      ],
    );
  }

  Future<void> _openExclusiveBooks(BusinessType biz) async {
    final api = ref.read(qingMeiApiProvider);
    QuizBookSection section = QuizBookSection.wrong;
    QuizBookGroupMode groupMode = QuizBookGroupMode.byTestPaper;
    int legalQuestionType = 0; // 0=客观题, 1=主观题
    String? bookSubjectId = _selectedSubjectId;
    bool wrongOnlyHistory = false;
    final List<QuizBookRecordItem> records = [];
    int pageNum = 1;
    bool hasMore = false;
    int? wrongDedupTotal;
    bool loading = true;
    Object? loadErr;

    Future<void> fetchBook(
      BuildContext modalCtx,
      StateSetter setModalState, {
      required bool reset,
    }) async {
      final targetPage = reset ? 1 : pageNum + 1;
      if (reset) {
        loading = true;
        loadErr = null;
      }
      if (modalCtx.mounted) setModalState(() {});
      try {
        final res = await api.quizBookRecords(
          businessType: biz,
          section: section,
          groupMode: groupMode,
          legalQuestionType: legalQuestionType,
          subjectId: bookSubjectId,
          skuId: _selectedSkuId,
          quizType: _selectedTestType,
          wrongQuestionHistory: wrongOnlyHistory,
          pageNum: targetPage,
          pageSize: 20,
        );
        if (!modalCtx.mounted) return;
        if (reset) {
          records
            ..clear()
            ..addAll(res.records);
        } else {
          records.addAll(res.records);
        }
        pageNum = res.pageNum;
        hasMore = res.hasMore;
        wrongDedupTotal = res.wrongDedupTotal;
        loading = false;
        loadErr = null;
        setModalState(() {});
      } catch (e) {
        if (!modalCtx.mounted) return;
        loading = false;
        loadErr = e;
        setModalState(() {});
      }
    }

    bool initialized = false;
    await showAdaptiveDialogOrSheet<void>(
      context: context,
      title: '测试专属题本',
      maxDialogWidth: 720,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          if (!initialized) {
            initialized = true;
            Future.microtask(() {
              if (ctx.mounted) fetchBook(ctx, setModalState, reset: true);
            });
          }
          final cs = Theme.of(ctx).colorScheme;
          final ext = ctx.qmColors;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SegmentedButton<QuizBookSection>(
                  showSelectedIcon: false,
                  selected: {section},
                  onSelectionChanged: (sel) {
                    section = sel.first;
                    fetchBook(ctx, setModalState, reset: true);
                  },
                  segments: [
                    for (final s in QuizBookSection.values)
                      ButtonSegment(value: s, label: Text(s.label)),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              if (section != QuizBookSection.history) ...[
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    for (final m in QuizBookGroupMode.values)
                      ChoiceChip(
                        label: Text(m.label),
                        selected: groupMode == m,
                        onSelected: (_) {
                          if (groupMode != m) {
                            groupMode = m;
                            fetchBook(ctx, setModalState, reset: true);
                          }
                        },
                      ),
                    ChoiceChip(
                      label: const Text('客观题'),
                      selected: legalQuestionType == 0,
                      onSelected: (_) {
                        if (legalQuestionType != 0) {
                          legalQuestionType = 0;
                          fetchBook(ctx, setModalState, reset: true);
                        }
                      },
                    ),
                    ChoiceChip(
                      label: const Text('主观题'),
                      selected: legalQuestionType == 1,
                      onSelected: (_) {
                        if (legalQuestionType != 1) {
                          legalQuestionType = 1;
                          fetchBook(ctx, setModalState, reset: true);
                        }
                      },
                    ),
                    if (section == QuizBookSection.wrong &&
                        wrongDedupTotal != null)
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: cs.errorContainer,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          '去重错题共 $wrongDedupTotal 题',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: cs.onErrorContainer,
                          ),
                        ),
                      ),
                  ],
                ),
                if (_subjects.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        ChoiceChip(
                          label: const Text('全部学科'),
                          selected: bookSubjectId == null,
                          onSelected: (_) {
                            if (bookSubjectId != null) {
                              bookSubjectId = null;
                              fetchBook(ctx, setModalState, reset: true);
                            }
                          },
                        ),
                        const SizedBox(width: 6),
                        for (final sub in _subjects) ...[
                          ChoiceChip(
                            label: Text(sub.name),
                            selected: bookSubjectId == sub.id,
                            onSelected: (sel) {
                              bookSubjectId = sel ? sub.id : null;
                              fetchBook(ctx, setModalState, reset: true);
                            },
                          ),
                          const SizedBox(width: 6),
                        ],
                      ],
                    ),
                  ),
                ],
              ] else ...[
                SwitchListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('仅看错题重做记录'),
                  value: wrongOnlyHistory,
                  onChanged: (v) {
                    wrongOnlyHistory = v;
                    fetchBook(ctx, setModalState, reset: true);
                  },
                ),
              ],
              const SizedBox(height: 12),
              if (loading)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 28),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (loadErr != null)
                Text('加载失败：$loadErr', style: TextStyle(color: cs.error))
              else if (records.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 24),
                  child: Center(child: Text('暂无记录')),
                )
              else ...[
                for (final rec in records)
                  Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: ext.surfaceContainer,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: ext.borderSubtle),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                stripHtmlTags(rec.title),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 13.5,
                                ),
                              ),
                            ),
                            if (rec.paperId?.isNotEmpty == true)
                              TextButton(
                                onPressed: () {
                                  Navigator.of(ctx).pop();
                                  _openExerciseRoute(
                                    targetId: rec.paperId!,
                                    title: stripHtmlTags(rec.title),
                                    recordId: rec.practiceAnswerId,
                                    viewReport: section == QuizBookSection.history &&
                                        (rec.practiceAnswerId?.isNotEmpty ??
                                            false),
                                  );
                                },
                                child: Text(
                                  section == QuizBookSection.history
                                      ? '查看报告'
                                      : '去练习',
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Wrap(
                          spacing: 10,
                          runSpacing: 4,
                          children: [
                            if (rec.subjectName?.isNotEmpty == true)
                              Text(rec.subjectName!,
                                  style: TextStyle(
                                      fontSize: 12, color: cs.primary)),
                            if (rec.wrongCount > 0)
                              Text('错题 ${rec.wrongCount} 题',
                                  style: TextStyle(
                                      fontSize: 12, color: cs.error)),
                            if (rec.questionCount > 0)
                              Text('共 ${rec.questionCount} 题',
                                  style: TextStyle(
                                      fontSize: 12,
                                      color: cs.onSurfaceVariant)),
                            if (rec.score != null)
                              Text('得分 ${rec.score!.toStringAsFixed(1)}',
                                  style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: ext.success)),
                            if (rec.dateLabel?.isNotEmpty == true)
                              Text(formatTimestamp(rec.dateLabel),
                                  style: TextStyle(
                                      fontSize: 11.5,
                                      color: cs.onSurfaceVariant)),
                          ],
                        ),
                        if (rec.noteText?.isNotEmpty == true) ...[
                          const SizedBox(height: 6),
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: ext.surfacePaper,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              '笔记：${rec.noteText!}',
                              style: const TextStyle(fontSize: 12.5),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                if (hasMore)
                  Center(
                    child: OutlinedButton(
                      onPressed: () =>
                          fetchBook(ctx, setModalState, reset: false),
                      child: const Text('加载更多'),
                    ),
                  ),
              ],
            ],
          );
        },
      ),
      actionsBuilder: (ctx) => [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('关闭'),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final biz = ref.watch(activeBusinessTypeProvider);
    ref.listen<BusinessType>(activeBusinessTypeProvider, (prev, next) {
      if (prev != next) {
        setState(() {
          _selectedSkuId = null;
          _selectedTestType = null;
          _selectedSubjectId = null;
          _selectedStatus = null;
          _completedStatus = null;
        });
        _loadFilters(next);
        _loadQuizzes(next, reset: true);
      }
    });

    final width = MediaQuery.sizeOf(context).width;
    final isPhone = QingMeiBreakpoints.isPhone(width);
    final hPad = isPhone ? 14.0 : 24.0;

    return RefreshIndicator(
      onRefresh: () async {
        await Future.wait([
          _loadFilters(biz),
          _loadQuizzes(biz, reset: true),
        ]);
      },
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverPadding(
            padding: EdgeInsets.fromLTRB(hPad, isPhone ? 14 : 22, hPad, 12),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  QingMeiPageHeader(
                    title: '学习效果测试',
                    subtitle: _total > 0 ? '共 $_total 场' : null,
                    icon: Icons.fact_check_rounded,
                    actions: [
                      FilledButton.tonalIcon(
                        onPressed: () => _openExclusiveBooks(biz),
                        icon: const Icon(Icons.collections_bookmark_rounded,
                            size: 18),
                        label: const Text('错题/收藏/笔记'),
                      ),
                      OutlinedButton.icon(
                        onPressed: _openCheckInCalendar,
                        icon: const Icon(Icons.calendar_month_rounded, size: 18),
                        label: const Text('打卡日历'),
                      ),
                      OutlinedButton.icon(
                        onPressed: _loading
                            ? null
                            : () => _loadQuizzes(biz, reset: true),
                        icon: const Icon(Icons.refresh_rounded, size: 18),
                        label: const Text('刷新'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  if (_quizTypes.isNotEmpty)
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          for (final qt in _quizTypes) ...[
                            ChoiceChip(
                              label: Text(qt.name),
                              selected: _selectedTestType == qt.id,
                              onSelected: (_) {
                                if (_selectedTestType != qt.id) {
                                  setState(() {
                                    _selectedTestType = qt.id;
                                    _selectedStatus = null;
                                    if (qt.id == 'mokao') {
                                      _selectedSubjectId = null;
                                    }
                                  });
                                  _loadSkus(biz);
                                  _loadQuizzes(biz, reset: true);
                                }
                              },
                            ),
                            const SizedBox(width: 8),
                          ],
                        ],
                      ),
                    )
                  else
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: SegmentedButton<QuizCategory>(
                        showSelectedIcon: false,
                        selected: {_category},
                        onSelectionChanged: (selection) {
                          final next = selection.first;
                          if (next != _category) {
                            setState(() {
                              _category = next;
                              _selectedStatus = null;
                              if (next == QuizCategory.mockExam) {
                                _selectedSubjectId = null;
                              }
                            });
                            _loadQuizzes(biz, reset: true);
                          }
                        },
                        segments: [
                          for (final cat in QuizCategory.values)
                            ButtonSegment<QuizCategory>(
                              value: cat,
                              label: Text(cat.label),
                            ),
                        ],
                      ),
                    ),
                  if (!_isMockExam && _subjects.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          ChoiceChip(
                            label: const Text('全部学科'),
                            selected: _selectedSubjectId == null,
                            onSelected: (_) {
                              if (_selectedSubjectId != null) {
                                setState(() => _selectedSubjectId = null);
                                _loadQuizzes(biz, reset: true);
                              }
                            },
                          ),
                          const SizedBox(width: 8),
                          for (final sub in _subjects) ...[
                            ChoiceChip(
                              label: Text(sub.name),
                              selected: _selectedSubjectId == sub.id,
                              onSelected: (selected) {
                                final next = selected ? sub.id : null;
                                if (next != _selectedSubjectId) {
                                  setState(() => _selectedSubjectId = next);
                                  _loadQuizzes(biz, reset: true);
                                }
                              },
                            ),
                            const SizedBox(width: 8),
                          ],
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (_isDaily && _taskStatuses.isNotEmpty) ...[
                        ChoiceChip(
                          label: const Text('全部打卡状态'),
                          selected: _selectedStatus == null,
                          onSelected: (_) {
                            if (_selectedStatus != null) {
                              setState(() => _selectedStatus = null);
                              _loadQuizzes(biz, reset: true);
                            }
                          },
                        ),
                        for (final ts in _taskStatuses)
                          ChoiceChip(
                            label: Text(ts.label),
                            selected: _selectedStatus == ts.status,
                            onSelected: (_) {
                              final next =
                                  _selectedStatus == ts.status ? null : ts.status;
                              setState(() => _selectedStatus = next);
                              _loadQuizzes(biz, reset: true);
                            },
                          ),
                      ] else ...[
                        for (final st in const [
                          (null, '全部状态'),
                          ('2', '进行中'),
                          ('1', '未开始'),
                          ('3', '已结束'),
                        ])
                          ChoiceChip(
                            label: Text(st.$2),
                            selected: _selectedStatus == st.$1,
                            onSelected: (_) {
                              if (_selectedStatus != st.$1) {
                                setState(() => _selectedStatus = st.$1);
                                _loadQuizzes(biz, reset: true);
                              }
                            },
                          ),
                        for (final cp in const [
                          (null, '全部完成度'),
                          (0, '未完成'),
                          (1, '已完成'),
                        ])
                          ChoiceChip(
                            label: Text(cp.$2),
                            selected: _completedStatus == cp.$1,
                            onSelected: (_) {
                              if (_completedStatus != cp.$1) {
                                setState(() => _completedStatus = cp.$1);
                                _loadQuizzes(biz, reset: true);
                              }
                            },
                          ),
                      ],
                      SizedBox(
                        width: isPhone ? double.infinity : 220,
                        child: TextField(
                          controller: _searchCtrl,
                          textInputAction: TextInputAction.search,
                          onSubmitted: (_) => _loadQuizzes(biz, reset: true),
                          decoration: InputDecoration(
                            hintText: '搜索测试标题...',
                            isDense: true,
                            prefixIcon:
                                const Icon(Icons.search_rounded, size: 18),
                            suffixIcon: _searchCtrl.text.isNotEmpty
                                ? IconButton(
                                    icon: const Icon(Icons.close_rounded,
                                        size: 16),
                                    onPressed: () {
                                      _searchCtrl.clear();
                                      _loadQuizzes(biz, reset: true);
                                    },
                                  )
                                : null,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (_skus.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          ChoiceChip(
                            label: const Text('全部班次'),
                            selected: _selectedSkuId == null,
                            onSelected: (_) {
                              if (_selectedSkuId != null) {
                                setState(() => _selectedSkuId = null);
                                _loadQuizzes(biz, reset: true);
                              }
                            },
                          ),
                          const SizedBox(width: 8),
                          for (final sku in _skus) ...[
                            ChoiceChip(
                              label: Text(sku.name),
                              selected: _selectedSkuId == sku.skuId,
                              onSelected: (selected) {
                                final nextId = selected ? sku.skuId : null;
                                if (nextId != _selectedSkuId) {
                                  setState(() => _selectedSkuId = nextId);
                                  _loadQuizzes(biz, reset: true);
                                }
                              },
                            ),
                            const SizedBox(width: 8),
                          ],
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          if (_loading)
            const SliverFillRemaining(
              hasScrollBody: false,
              child: QingMeiLoadingView(message: '加载中...'),
            )
          else if (_error != null)
            SliverFillRemaining(
              hasScrollBody: false,
              child: QingMeiErrorView(
                error: _error!,
                onRetry: () => _loadQuizzes(biz, reset: true),
              ),
            )
          else if (_items.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: QingMeiEmptyView(
                icon: Icons.fact_check_outlined,
                title: '暂无${_category.label}',
                action: (_selectedSkuId != null ||
                        _selectedSubjectId != null ||
                        _selectedStatus != null)
                    ? OutlinedButton.icon(
                        onPressed: () {
                          setState(() {
                            _selectedSkuId = null;
                            _selectedSubjectId = null;
                            _selectedStatus = null;
                            _completedStatus = null;
                          });
                          _loadQuizzes(biz, reset: true);
                        },
                        icon: const Icon(Icons.clear_all_rounded, size: 18),
                        label: const Text('重置筛选'),
                      )
                    : null,
              ),
            )
          else
            SliverPadding(
              padding: EdgeInsets.fromLTRB(hPad, 4, hPad, 28),
              sliver: SliverList.separated(
                itemCount: _items.length + (_hasMore ? 1 : 0),
                separatorBuilder: (_, _) => const SizedBox(height: 12),
                itemBuilder: (context, index) {
                  if (index == _items.length) {
                    return Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Center(
                        child: OutlinedButton.icon(
                          onPressed: _loadingMore
                              ? null
                              : () => _loadQuizzes(biz, reset: false),
                          icon: _loadingMore
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                      strokeWidth: 2),
                                )
                              : const Icon(Icons.expand_more_rounded),
                          label: Text(_loadingMore ? '加载中...' : '加载更多'),
                        ),
                      ),
                    );
                  }
                  final item = _items[index];
                  return _QuizItemCard(
                    item: item,
                    onStartOrReview: () => _openQuizPaper(item),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

class _LegendDot extends StatelessWidget {
  const _LegendDot({required this.color, required this.label});
  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 4),
        Text(label, style: const TextStyle(fontSize: 12)),
      ],
    );
  }
}

class _QuizItemCard extends StatelessWidget {
  const _QuizItemCard({
    required this.item,
    required this.onStartOrReview,
  });

  final QuizItem item;
  final VoidCallback onStartOrReview;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ext = context.qmColors;

    final ratio = item.questionCount > 0
        ? (item.doneCount / item.questionCount).clamp(0.0, 1.0)
        : 0.0;
    final isCompleted =
        (item.questionCount > 0 && item.doneCount >= item.questionCount) ||
            item.answerButtonStatus == 3;
    final hasStarted = item.doneCount > 0 || item.score != null;

    final startStr = formatTimestamp(item.startTime);
    final endStr = formatTimestamp(item.endTime);
    final timeWindow = [
      if (startStr.isNotEmpty) startStr,
      if (endStr.isNotEmpty) endStr,
    ].join(' ~ ');

    final scoreText = item.score != null
        ? (item.maxScore != null && item.maxScore! > 0
            ? '${_fmtScore(item.score!)} / ${_fmtScore(item.maxScore!)} 分'
            : '${_fmtScore(item.score!)} 分')
        : null;

    return QingMeiSectionCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                decoration: BoxDecoration(
                  color: cs.primaryContainer,
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Text(
                  item.category.label,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: cs.onPrimaryContainer,
                  ),
                ),
              ),
              if (item.subjectName != null &&
                  item.subjectName!.trim().isNotEmpty)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                  decoration: BoxDecoration(
                    color: ext.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Text(
                    item.subjectName!,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ),
              if (item.skuName != null && item.skuName!.trim().isNotEmpty)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                  decoration: BoxDecoration(
                    color: cs.tertiaryContainer,
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Text(
                    item.skuName!,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: cs.onTertiaryContainer,
                    ),
                  ),
                ),
              if (item.status.trim().isNotEmpty)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                  decoration: BoxDecoration(
                    color: isCompleted
                        ? ext.successContainer
                        : ext.warningContainer,
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Text(
                    item.status,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: isCompleted ? ext.success : ext.warning,
                    ),
                  ),
                ),
              if (scoreText != null)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                  decoration: BoxDecoration(
                    color: ext.successContainer,
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.workspace_premium_rounded,
                          size: 14, color: ext.success),
                      const SizedBox(width: 4),
                      Text(
                        scoreText,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: ext.success,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            item.title,
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
          ),
          if (timeWindow.isNotEmpty) ...[
            const SizedBox(height: 6),
            Row(
              children: [
                Icon(Icons.schedule_rounded,
                    size: 14, color: cs.onSurfaceVariant),
                const SizedBox(width: 5),
                Expanded(
                  child: Text(
                    timeWindow,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 12),
          Row(
            children: [
              Icon(Icons.assignment_turned_in_outlined,
                  size: 15, color: cs.onSurfaceVariant),
              const SizedBox(width: 5),
              Text(
                item.questionCount > 0
                    ? '已做 ${item.doneCount}/${item.questionCount} 题'
                    : '共 ${item.questionCount} 题',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: cs.onSurfaceVariant,
                ),
              ),
              const Spacer(),
              if (item.questionCount > 0)
                Text(
                  '${(ratio * 100).toStringAsFixed(0)}%',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: cs.primary,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(99),
            child: LinearProgressIndicator(
              value: ratio,
              minHeight: 6,
              backgroundColor: ext.surfaceContainerHigh,
              valueColor: AlwaysStoppedAnimation<Color>(
                isCompleted ? ext.success : cs.primary,
              ),
            ),
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            alignment: WrapAlignment.end,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (item.canExportCheckin)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                  decoration: BoxDecoration(
                    color: ext.surfaceContainer,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.verified_outlined,
                          size: 15, color: cs.primary),
                      const SizedBox(width: 4),
                      Text(
                        item.taskStatus == 2 ? '可补卡' : '可打卡',
                        style: TextStyle(
                          fontSize: 12,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              FilledButton.icon(
                onPressed: onStartOrReview,
                icon: Icon(
                  hasStarted
                      ? Icons.description_outlined
                      : Icons.play_arrow_rounded,
                  size: 18,
                ),
                label: Text(
                  isCompleted || item.score != null
                      ? '查看试卷'
                      : (item.taskStatus == 2 ? '补卡答题' : '开始测试'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  String _fmtScore(double v) {
    return v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(1);
  }
}

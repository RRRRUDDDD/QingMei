import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/models/models.dart';
import '../../../core/state/app_providers.dart';
import '../../../core/theme/cupertino_theme.dart';
import '../../../core/theme/qingmei_theme.dart' show QingMeiBreakpoints;
import '../../../core/utils/formatters.dart';
import '../../widgets/cupertino_modal.dart';
import '../../widgets/cupertino_state_views.dart';
import '../../widgets/cupertino_toast.dart';

/// Pure Apple HIG Learning Effect Quizzes page with subject/status/completion filters,
/// interactive check-in calendar + makeup start, and exclusive 4-books modal.
class CupertinoQuizzesPage extends ConsumerStatefulWidget {
  const CupertinoQuizzesPage({super.key});

  @override
  ConsumerState<CupertinoQuizzesPage> createState() =>
      _CupertinoQuizzesPageState();
}

class _CupertinoQuizzesPageState extends ConsumerState<CupertinoQuizzesPage> {
  BusinessType? _loadedBiz;
  QuizCategory _category = QuizCategory.classroom;
  List<QuizSubjectOption> _subjects = const [];
  String? _selectedSubjectId;
  List<QuizTaskStatusOption> _taskStatuses = const [];
  String? _selectedStatus;
  int? _completedStatus;
  List<QuizSkuOption> _skus = const [];
  String? _selectedSkuId;
  final List<QuizItem> _items = [];
  bool _loading = true;
  Object? _error;
  int _pageNum = 1;
  bool _hasMore = false;

  bool get _isMockExam => _category == QuizCategory.mockExam;
  bool get _isDaily => _category == QuizCategory.dailyCheckin;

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
    Future.microtask(_loadAll);
  }

  Future<void> _loadAll() async {
    final biz = ref.read(activeBusinessTypeProvider);
    _loadedBiz = biz;
    final api = ref.read(qingMeiApiProvider);
    try {
      final res = await Future.wait([
        api.quizSkuList(biz),
        api.quizSubjects(biz),
        api.quizTaskStatuses(biz),
      ]);
      if (mounted) {
        setState(() {
          _skus = res[0] as List<QuizSkuOption>;
          _subjects = res[1] as List<QuizSubjectOption>;
          _taskStatuses = res[2] as List<QuizTaskStatusOption>;
        });
      }
    } catch (_) {}
    await _load(reset: true);
  }

  Future<void> _load({required bool reset}) async {
    final biz = ref.read(activeBusinessTypeProvider);
    if (reset) {
      setState(() {
        _loading = true;
        _error = null;
        _pageNum = 1;
      });
    }
    try {
      final next = reset ? 1 : _pageNum + 1;
      final res = await ref.read(qingMeiApiProvider).quizList(
            QuizFilterParams(
              businessType: biz,
              category: _category,
              skuId: _selectedSkuId,
              subjectId: _isMockExam ? null : _selectedSubjectId,
              status: _selectedStatus,
              completion: _isDaily ? null : _completedStatus?.toString(),
              pageNum: next,
              pageSize: 20,
            ),
          );
      if (!mounted) return;
      setState(() {
        if (reset) _items.clear();
        _items.addAll(res.records);
        _pageNum = next;
        _hasMore = res.hasMore;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  void _openExercise({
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
        showCupertinoToast(
          context,
          res.message?.isNotEmpty == true ? res.message! : '补卡次数已用完或不可打卡',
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
      _openExercise(
        targetId: target,
        title: practiceName.isNotEmpty ? practiceName : '每日打卡',
        recordId: recId,
      );
    } catch (e) {
      if (mounted) showCupertinoToast(context, '启动打卡失败：$e', isError: true);
    }
  }

  Future<void> _openCheckInCalendar() async {
    final api = ref.read(qingMeiApiProvider);
    final sku = _activeSku;
    DateTime activeMonth = DateTime(DateTime.now().year, DateTime.now().month);
    List<TaskCalendarDay> days = const [];
    bool loadingMonth = true;
    TaskCalendarDay? selectedDay;
    List<TodayTaskItem> dayTasks = const [];
    bool loadingDay = false;

    String fmtMonth(DateTime dt) =>
        '${dt.year}-${dt.month.toString().padLeft(2, '0')}';

    Future<void> fetchDay(TaskCalendarDay d, StateSetter setModal) async {
      selectedDay = d;
      loadingDay = true;
      setModal(() {});
      try {
        dayTasks = await api.studyTodayTasks(
          date: d.date,
          productId: sku?.productId,
          skuId: sku?.skuId ?? _selectedSkuId,
        );
      } catch (_) {
        dayTasks = const [];
      }
      loadingDay = false;
      setModal(() {});
    }

    Future<void> fetchMonth(StateSetter setModal) async {
      loadingMonth = true;
      setModal(() {});
      try {
        days = await api.studyTaskCalendar(
          fmtMonth(activeMonth),
          productId: sku?.productId,
          skuId: sku?.skuId ?? _selectedSkuId,
        );
      } catch (_) {
        days = const [];
      }
      loadingMonth = false;
      setModal(() {});
      if (days.isNotEmpty) {
        await fetchDay(days.first, setModal);
      }
    }

    bool init = false;
    await showCupertinoAdaptiveModal<void>(
      context: context,
      title: '学习打卡日历',
      maxDialogWidth: 620,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) {
          if (!init) {
            init = true;
            Future.microtask(() => fetchMonth(setModal));
          }
          final p = ctx.qmCupertino;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  CupertinoButton(
                    padding: const EdgeInsets.all(6),
                    minimumSize: Size.zero,
                    onPressed: () {
                      activeMonth =
                          DateTime(activeMonth.year, activeMonth.month - 1);
                      fetchMonth(setModal);
                    },
                    child: const Icon(CupertinoIcons.chevron_left, size: 18),
                  ),
                  Expanded(
                    child: Center(
                      child: Text(
                        fmtMonth(activeMonth),
                        style: TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w600,
                          color: p.label,
                          decoration: TextDecoration.none,
                        ),
                      ),
                    ),
                  ),
                  CupertinoButton(
                    padding: const EdgeInsets.all(6),
                    minimumSize: Size.zero,
                    onPressed: () {
                      activeMonth =
                          DateTime(activeMonth.year, activeMonth.month + 1);
                      fetchMonth(setModal);
                    },
                    child: const Icon(CupertinoIcons.chevron_right, size: 18),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (loadingMonth)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 24),
                  child: Center(child: CupertinoActivityIndicator()),
                )
              else if (days.isEmpty)
                Center(
                  child: Text(
                    '本月暂无打卡记录',
                    style: TextStyle(
                      fontSize: 13,
                      color: p.secondaryLabel,
                      decoration: TextDecoration.none,
                    ),
                  ),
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
                    final dot = switch (d.taskStatus) {
                      3 => p.success,
                      4 => p.accent,
                      2 => p.warning,
                      _ => p.tertiaryLabel,
                    };
                    final label = d.dayNum > 0
                        ? '${d.dayNum}'
                        : (d.date.length >= 10
                            ? d.date.substring(8)
                            : d.date);
                    return GestureDetector(
                      onTap: () => fetchDay(d, setModal),
                      child: Container(
                        decoration: BoxDecoration(
                          color: isSel
                              ? p.accent.withValues(alpha: 0.16)
                              : p.cardBg,
                          borderRadius: BorderRadius.circular(9),
                          border: Border.all(
                            color: isSel ? p.accent : p.separator,
                            width: isSel ? 1.4 : QingMeiCupertinoMetrics.hairline,
                          ),
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              label,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: d.inCurrentMonth
                                    ? p.label
                                    : p.tertiaryLabel,
                                decoration: TextDecoration.none,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Container(
                              width: 6,
                              height: 6,
                              decoration: BoxDecoration(
                                color: dot,
                                shape: BoxShape.circle,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              if (selectedDay != null) ...[
                const SizedBox(height: 14),
                Text(
                  '${selectedDay!.date} · ${selectedDay!.taskStatusLabel}',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: p.label,
                    decoration: TextDecoration.none,
                  ),
                ),
                const SizedBox(height: 8),
                if (loadingDay)
                  const Center(child: CupertinoActivityIndicator(radius: 8))
                else if (dayTasks.isEmpty)
                  Text(
                    '当日无打卡任务',
                    style: TextStyle(
                      fontSize: 13,
                      color: p.secondaryLabel,
                      decoration: TextDecoration.none,
                    ),
                  )
                else
                  for (final t in dayTasks)
                    Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.all(11),
                      decoration: BoxDecoration(
                        color: p.cardBg,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              t.title,
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                                color: p.label,
                                decoration: TextDecoration.none,
                              ),
                            ),
                          ),
                          CupertinoButton.filled(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 5,
                            ),
                            minimumSize: Size.zero,
                            onPressed: () async {
                              Navigator.of(ctx).pop();
                              if (t.status == ScheduleStatus.learned &&
                                  (t.practiceAnswerId?.isNotEmpty ?? false)) {
                                _openExercise(
                                  targetId: t.paperId ?? t.id,
                                  title: t.title,
                                  recordId: t.practiceAnswerId,
                                  viewReport: true,
                                );
                              } else {
                                await _startOrMakeupTask(
                                  taskDateMs: selectedDay!.taskDateMs ??
                                      DateTime.now().millisecondsSinceEpoch,
                                  practiceId: t.paperId ?? t.id,
                                  practiceName: t.title,
                                  skuId: t.skuId ?? sku?.skuId ?? _selectedSkuId,
                                );
                              }
                            },
                            child: Text(
                              t.status == ScheduleStatus.learned
                                  ? '看答案'
                                  : (selectedDay!.taskStatus == 2
                                      ? '去补卡'
                                      : '去打卡'),
                              style: const TextStyle(fontSize: 12),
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
        CupertinoButton(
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
    int legalType = 0;
    final List<QuizBookRecordItem> records = [];
    int? wrongDedup;
    bool loading = true;

    Future<void> fetch(StateSetter setModal) async {
      loading = true;
      setModal(() {});
      try {
        final res = await api.quizBookRecords(
          businessType: biz,
          section: section,
          groupMode: groupMode,
          legalQuestionType: legalType,
          subjectId: _selectedSubjectId,
          skuId: _selectedSkuId,
          pageNum: 1,
          pageSize: 30,
        );
        records
          ..clear()
          ..addAll(res.records);
        wrongDedup = res.wrongDedupTotal;
      } catch (_) {
        records.clear();
      }
      loading = false;
      setModal(() {});
    }

    bool init = false;
    await showCupertinoAdaptiveModal<void>(
      context: context,
      title: '测试专属题本',
      maxDialogWidth: 660,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) {
          if (!init) {
            init = true;
            Future.microtask(() => fetch(setModal));
          }
          final p = ctx.qmCupertino;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              CupertinoSlidingSegmentedControl<QuizBookSection>(
                groupValue: section,
                children: const {
                  QuizBookSection.wrong: Padding(
                    padding: EdgeInsets.symmetric(vertical: 5),
                    child: Text('错题', style: TextStyle(fontSize: 12.5)),
                  ),
                  QuizBookSection.collected: Padding(
                    padding: EdgeInsets.symmetric(vertical: 5),
                    child: Text('收藏', style: TextStyle(fontSize: 12.5)),
                  ),
                  QuizBookSection.notes: Padding(
                    padding: EdgeInsets.symmetric(vertical: 5),
                    child: Text('笔记', style: TextStyle(fontSize: 12.5)),
                  ),
                  QuizBookSection.history: Padding(
                    padding: EdgeInsets.symmetric(vertical: 5),
                    child: Text('历史', style: TextStyle(fontSize: 12.5)),
                  ),
                },
                onValueChanged: (v) {
                  if (v == null) return;
                  section = v;
                  fetch(setModal);
                },
              ),
              if (section != QuizBookSection.history) ...[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final m in QuizBookGroupMode.values)
                      _skuChip(m.label, groupMode == m, () {
                        groupMode = m;
                        fetch(setModal);
                      }, p),
                    _skuChip('客观题', legalType == 0, () {
                      legalType = 0;
                      fetch(setModal);
                    }, p),
                    _skuChip('主观题', legalType == 1, () {
                      legalType = 1;
                      fetch(setModal);
                    }, p),
                    if (section == QuizBookSection.wrong && wrongDedup != null)
                      CupertinoPillBadge(
                        label: '去重 $wrongDedup 题',
                        color: p.destructive,
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 12),
              if (loading)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 24),
                  child: Center(child: CupertinoActivityIndicator()),
                )
              else if (records.isEmpty)
                Center(
                  child: Text(
                    '暂无记录',
                    style: TextStyle(
                      fontSize: 13,
                      color: p.secondaryLabel,
                      decoration: TextDecoration.none,
                    ),
                  ),
                )
              else
                for (final r in records)
                  Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.all(11),
                    decoration: BoxDecoration(
                      color: p.cardBg,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                stripHtmlTags(r.title),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w600,
                                  color: p.label,
                                  decoration: TextDecoration.none,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                [
                                  if (r.subjectName?.isNotEmpty == true)
                                    r.subjectName!,
                                  if (r.wrongCount > 0) '错 ${r.wrongCount} 题',
                                  if (r.score != null)
                                    '得分 ${r.score!.toStringAsFixed(1)}',
                                  if (r.dateLabel?.isNotEmpty == true)
                                    formatTimestamp(r.dateLabel),
                                ].join(' · '),
                                style: TextStyle(
                                  fontSize: 12,
                                  color: p.secondaryLabel,
                                  decoration: TextDecoration.none,
                                ),
                              ),
                              if (r.noteText?.isNotEmpty == true) ...[
                                const SizedBox(height: 4),
                                Text(
                                  '笔记：${r.noteText!}',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: p.accent,
                                    decoration: TextDecoration.none,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        if (r.paperId?.isNotEmpty == true)
                          CupertinoButton(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                            minimumSize: Size.zero,
                            onPressed: () {
                              Navigator.of(ctx).pop();
                              _openExercise(
                                targetId: r.paperId!,
                                title: stripHtmlTags(r.title),
                                recordId: r.practiceAnswerId,
                                viewReport: section == QuizBookSection.history &&
                                    (r.practiceAnswerId?.isNotEmpty ?? false),
                              );
                            },
                            child: Text(
                              section == QuizBookSection.history ? '报告' : '练习',
                              style: const TextStyle(fontSize: 12.5),
                            ),
                          ),
                      ],
                    ),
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

  @override
  Widget build(BuildContext context) {
    final biz = ref.watch(activeBusinessTypeProvider);
    if (_loadedBiz != null && _loadedBiz != biz) {
      Future.microtask(_loadAll);
    }

    final p = context.qmCupertino;
    final width = MediaQuery.sizeOf(context).width;
    final isPhone = QingMeiBreakpoints.isPhone(width);
    final padH = isPhone ? 16.0 : 28.0;

    return CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        CupertinoSliverRefreshControl(onRefresh: () => _load(reset: true)),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(padH, isPhone ? 12 : 22, padH, 32),
          sliver: SliverList(
            delegate: SliverChildListDelegate([
              CupertinoPageHeader(
                title: '效果测试',
                subtitle: '随堂测试、分科测试、模考大赛与每日打卡',
                leadingIcon: CupertinoIcons.checkmark_shield_fill,
                actions: [
                  CupertinoButton.tinted(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    minimumSize: Size.zero,
                    onPressed: () => _openExclusiveBooks(biz),
                    child: const Text('专属题本', style: TextStyle(fontSize: 12.5)),
                  ),
                  CupertinoButton.tinted(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    minimumSize: Size.zero,
                    onPressed: _openCheckInCalendar,
                    child: const Text('打卡日历', style: TextStyle(fontSize: 12.5)),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              CupertinoSlidingSegmentedControl<QuizCategory>(
                groupValue: _category,
                children: const {
                  QuizCategory.classroom: Padding(
                    padding: EdgeInsets.symmetric(vertical: 6),
                    child: Text('随堂', style: TextStyle(fontSize: 13)),
                  ),
                  QuizCategory.subject: Padding(
                    padding: EdgeInsets.symmetric(vertical: 6),
                    child: Text('分科', style: TextStyle(fontSize: 13)),
                  ),
                  QuizCategory.mockExam: Padding(
                    padding: EdgeInsets.symmetric(vertical: 6),
                    child: Text('模考', style: TextStyle(fontSize: 13)),
                  ),
                  QuizCategory.dailyCheckin: Padding(
                    padding: EdgeInsets.symmetric(vertical: 6),
                    child: Text('打卡', style: TextStyle(fontSize: 13)),
                  ),
                },
                onValueChanged: (c) {
                  if (c == null || c == _category) return;
                  HapticFeedback.selectionClick();
                  setState(() {
                    _category = c;
                    _selectedStatus = null;
                    if (c == QuizCategory.mockExam) {
                      _selectedSubjectId = null;
                    }
                  });
                  _load(reset: true);
                },
              ),
              if (!_isMockExam && _subjects.isNotEmpty) ...[
                const SizedBox(height: 10),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      _skuChip('全部学科', _selectedSubjectId == null, () {
                        setState(() => _selectedSubjectId = null);
                        _load(reset: true);
                      }, p),
                      const SizedBox(width: 6),
                      for (final s in _subjects) ...[
                        _skuChip(s.name, _selectedSubjectId == s.id, () {
                          setState(() => _selectedSubjectId = s.id);
                          _load(reset: true);
                        }, p),
                        const SizedBox(width: 6),
                      ],
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 8),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    if (_isDaily && _taskStatuses.isNotEmpty) ...[
                      _skuChip('全部状态', _selectedStatus == null, () {
                        setState(() => _selectedStatus = null);
                        _load(reset: true);
                      }, p),
                      const SizedBox(width: 6),
                      for (final ts in _taskStatuses) ...[
                        _skuChip(ts.label, _selectedStatus == ts.status, () {
                          setState(() => _selectedStatus = ts.status);
                          _load(reset: true);
                        }, p),
                        const SizedBox(width: 6),
                      ],
                    ] else ...[
                      for (final st in const [
                        (null, '全部状态'),
                        ('2', '进行中'),
                        ('1', '未开始'),
                        ('3', '已结束'),
                      ]) ...[
                        _skuChip(st.$2, _selectedStatus == st.$1, () {
                          setState(() => _selectedStatus = st.$1);
                          _load(reset: true);
                        }, p),
                        const SizedBox(width: 6),
                      ],
                      for (final cp in const [
                        (null, '全部完成度'),
                        (0, '未完成'),
                        (1, '已完成'),
                      ]) ...[
                        _skuChip(cp.$2, _completedStatus == cp.$1, () {
                          setState(() => _completedStatus = cp.$1);
                          _load(reset: true);
                        }, p),
                        const SizedBox(width: 6),
                      ],
                    ],
                  ],
                ),
              ),
              if (_skus.isNotEmpty) ...[
                const SizedBox(height: 8),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      _skuChip('全部班型', _selectedSkuId == null, () {
                        setState(() => _selectedSkuId = null);
                        _load(reset: true);
                      }, p),
                      const SizedBox(width: 8),
                      for (final sku in _skus) ...[
                        _skuChip(sku.name, _selectedSkuId == sku.skuId, () {
                          setState(() => _selectedSkuId = sku.skuId);
                          _load(reset: true);
                        }, p),
                        const SizedBox(width: 8),
                      ],
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 14),
              if (_loading)
                const CupertinoLoadingView()
              else if (_error != null)
                CupertinoErrorView(
                  error: _error!,
                  onRetry: () => _load(reset: true),
                )
              else if (_items.isEmpty)
                const CupertinoEmptyView(
                  icon: CupertinoIcons.checkmark_shield,
                  title: '暂无测试项目',
                )
              else ...[
                CupertinoListSection.insetGrouped(
                  margin: EdgeInsets.zero,
                  backgroundColor: CupertinoColors.transparent,
                  children: [
                    for (final item in _items)
                      CupertinoListTile.notched(
                        title: Text(
                          item.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 14.5),
                        ),
                        subtitle: Text(
                          [
                            if (item.subjectName?.isNotEmpty == true)
                              item.subjectName!,
                            '${item.doneCount}/${item.questionCount} 题',
                            if (item.score != null)
                              '得分 ${item.score!.toStringAsFixed(1)}',
                            if (item.status.isNotEmpty) item.status,
                          ].join(' · '),
                        ),
                        trailing: const CupertinoListTileChevron(),
                        onTap: () async {
                          final pid = item.paperId?.isNotEmpty == true
                              ? item.paperId!
                              : item.id;
                          final done = (item.questionCount > 0 &&
                                  item.doneCount >= item.questionCount) ||
                              item.answerButtonStatus == 3;
                          if (_isDaily && !done && item.taskDateMs != null) {
                            await _startOrMakeupTask(
                              taskDateMs: item.taskDateMs!,
                              practiceId: pid,
                              practiceName: item.title,
                              skuId: item.skuId ?? _selectedSkuId,
                            );
                          } else {
                            _openExercise(
                              targetId: pid,
                              title: item.title,
                              recordId: item.practiceAnswerId,
                              viewReport: done &&
                                  (item.practiceAnswerId?.isNotEmpty ?? false),
                            );
                          }
                        },
                      ),
                  ],
                ),
                if (_hasMore) ...[
                  const SizedBox(height: 14),
                  Center(
                    child: CupertinoButton.tinted(
                      onPressed: () => _load(reset: false),
                      child: const Text('加载更多', style: TextStyle(fontSize: 13.5)),
                    ),
                  ),
                ],
              ],
            ]),
          ),
        ),
      ],
    );
  }

  Widget _skuChip(
    String label,
    bool selected,
    VoidCallback onTap,
    QingMeiCupertinoPalette p,
  ) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? p.accent : p.tertiaryFill,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w500,
            color: selected ? CupertinoColors.white : p.label,
            decoration: TextDecoration.none,
          ),
        ),
      ),
    );
  }
}

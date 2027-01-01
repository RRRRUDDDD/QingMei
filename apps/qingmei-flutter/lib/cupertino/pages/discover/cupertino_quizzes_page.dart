import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/controllers/controllers.dart';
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
  final PaginatedListController<QuizItem> _listCtrl =
      PaginatedListController<QuizItem>();
  final RequestGenerationGuard _metaGuard = RequestGenerationGuard();

  QuizCategory _category = QuizCategory.classroom;
  List<QuizSubjectOption> _subjects = const [];
  String? _selectedSubjectId;
  List<QuizTaskStatusOption> _taskStatuses = const [];
  String? _selectedStatus;
  int? _completedStatus;
  List<QuizSkuOption> _skus = const [];
  String? _selectedSkuId;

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

  @override
  void dispose() {
    _metaGuard.invalidate();
    _listCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadAll() async {
    final token = _metaGuard.next();
    final biz = ref.read(activeBusinessTypeProvider);
    final api = ref.read(qingMeiApiProvider);
    try {
      final res = await Future.wait([
        api.quizSkuList(biz),
        api.quizSubjects(biz),
        api.quizTaskStatuses(biz),
      ]);
      if (!mounted || !_metaGuard.isCurrent(token)) return;
      setState(() {
        _skus = res[0] as List<QuizSkuOption>;
        _subjects = res[1] as List<QuizSubjectOption>;
        _taskStatuses = res[2] as List<QuizTaskStatusOption>;
      });
    } catch (_) {}
    if (!mounted || !_metaGuard.isCurrent(token)) return;
    await _load(reset: true);
  }

  Future<void> _load({required bool reset}) async {
    final biz = ref.read(activeBusinessTypeProvider);
    final category = _category;
    final skuId = _selectedSkuId;
    final subjectId = _isMockExam ? null : _selectedSubjectId;
    final status = _selectedStatus;
    final completion = _isDaily ? null : _completedStatus?.toString();
    await _listCtrl.load(
      reset: reset,
      fetcher: (next) => ref.read(qingMeiApiProvider).quizList(
            QuizFilterParams(
              businessType: biz,
              category: category,
              skuId: skuId,
              subjectId: subjectId,
              status: status,
              completion: completion,
              pageNum: next,
              pageSize: 20,
            ),
          ),
      onLoadMoreError: (e) {
        if (mounted) showCupertinoToast(context, '加载更多失败：$e', isError: true);
      },
    );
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
    await showCupertinoAdaptiveModal<void>(
      context: context,
      title: '学习打卡日历',
      maxDialogWidth: 620,
      builder: (ctx) => _CheckInCalendarModalBody(
        fetchMonth: (monthStr) => api.studyTaskCalendar(
          monthStr,
          productId: sku?.productId,
          skuId: sku?.skuId ?? _selectedSkuId,
        ),
        fetchDayTasks: (date) => api.studyTodayTasks(
          date: date,
          productId: sku?.productId,
          skuId: sku?.skuId ?? _selectedSkuId,
        ),
        onSelectTask: (selectedDay, t) async {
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
              taskDateMs: selectedDay.taskDateMs ??
                  DateTime.now().millisecondsSinceEpoch,
              practiceId: t.paperId ?? t.id,
              practiceName: t.title,
              skuId: t.skuId ?? sku?.skuId ?? _selectedSkuId,
            );
          }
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
    await showCupertinoAdaptiveModal<void>(
      context: context,
      title: '测试专属题本',
      maxDialogWidth: 660,
      builder: (ctx) => _ExclusiveBooksModalBody(
        fetchRecords: ({
          required QuizBookSection section,
          required QuizBookGroupMode groupMode,
          required int legalType,
        }) =>
            api.quizBookRecords(
          businessType: biz,
          section: section,
          groupMode: groupMode,
          legalQuestionType: legalType,
          subjectId: _selectedSubjectId,
          skuId: _selectedSkuId,
          pageNum: 1,
          pageSize: 30,
        ),
        onOpenRecord: (section, r) {
          Navigator.of(ctx).pop();
          _openExercise(
            targetId: r.paperId!,
            title: stripHtmlTags(r.title),
            recordId: r.practiceAnswerId,
            viewReport: section == QuizBookSection.history &&
                (r.practiceAnswerId?.isNotEmpty ?? false),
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
    ref.listen<BusinessType>(activeBusinessTypeProvider, (prev, next) {
      if (prev != null && prev != next) {
        setState(() {
          _selectedSubjectId = null;
          _selectedStatus = null;
          _selectedSkuId = null;
        });
        _loadAll();
      }
    });
    final biz = ref.watch(activeBusinessTypeProvider);
    final p = context.qmCupertino;
    final width = MediaQuery.sizeOf(context).width;
    final isPhone = QingMeiBreakpoints.isPhone(width);
    final padH = isPhone ? 16.0 : 28.0;

    return ListenableBuilder(
      listenable: _listCtrl,
      builder: (context, _) {
        final state = _listCtrl.state;
        return CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            CupertinoSliverRefreshControl(onRefresh: () => _load(reset: true)),
            SliverPadding(
              padding: EdgeInsets.fromLTRB(padH, isPhone ? 12 : 22, padH, 0),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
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
                          child: const Text('专属题本',
                              style: TextStyle(fontSize: 12.5)),
                        ),
                        CupertinoButton.tinted(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          minimumSize: Size.zero,
                          onPressed: _openCheckInCalendar,
                          child: const Text('打卡日历',
                              style: TextStyle(fontSize: 12.5)),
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
                            _quizPill('全部学科', _selectedSubjectId == null, () {
                              setState(() => _selectedSubjectId = null);
                              _load(reset: true);
                            }, p),
                            const SizedBox(width: 6),
                            for (final s in _subjects) ...[
                              _quizPill(s.name, _selectedSubjectId == s.id, () {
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
                            _quizPill('全部状态', _selectedStatus == null, () {
                              setState(() => _selectedStatus = null);
                              _load(reset: true);
                            }, p),
                            const SizedBox(width: 6),
                            for (final ts in _taskStatuses) ...[
                              _quizPill(
                                  ts.label, _selectedStatus == ts.status, () {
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
                              _quizPill(st.$2, _selectedStatus == st.$1, () {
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
                              _quizPill(cp.$2, _completedStatus == cp.$1, () {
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
                            _quizPill('全部班型', _selectedSkuId == null, () {
                              setState(() => _selectedSkuId = null);
                              _load(reset: true);
                            }, p),
                            const SizedBox(width: 8),
                            for (final sku in _skus) ...[
                              _quizPill(
                                  sku.name, _selectedSkuId == sku.skuId, () {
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
                  ],
                ),
              ),
            ),
            if (state.loading)
              const SliverFillRemaining(
                hasScrollBody: false,
                child: CupertinoLoadingView(),
              )
            else if (state.error != null)
              SliverFillRemaining(
                hasScrollBody: false,
                child: CupertinoErrorView(
                  error: state.error!,
                  onRetry: () => _load(reset: true),
                ),
              )
            else if (state.items.isEmpty)
              const SliverFillRemaining(
                hasScrollBody: false,
                child: CupertinoEmptyView(
                  icon: CupertinoIcons.checkmark_shield,
                  title: '暂无测试项目',
                ),
              )
            else
              SliverPadding(
                padding: EdgeInsets.fromLTRB(padH, 0, padH, 32),
                sliver: SliverList.builder(
                  itemCount: state.items.length + (state.hasMore ? 1 : 0),
                  itemBuilder: (ctx, i) {
                    if (i == state.items.length) {
                      return Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: Center(
                          child: CupertinoButton.tinted(
                            onPressed: state.loadingMore
                                ? null
                                : () => _load(reset: false),
                            child: state.loadingMore
                                ? const CupertinoActivityIndicator(radius: 8)
                                : const Text('加载更多',
                                    style: TextStyle(fontSize: 13.5)),
                          ),
                        ),
                      );
                    }
                    final item = state.items[i];
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: CupertinoGroupedCard(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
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
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    item.title,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 14.5,
                                      fontWeight: FontWeight.w500,
                                      color: p.label,
                                      decoration: TextDecoration.none,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    [
                                      if (item.subjectName?.isNotEmpty == true)
                                        item.subjectName!,
                                      '${item.doneCount}/${item.questionCount} 题',
                                      if (item.score != null)
                                        '得分 ${item.score!.toStringAsFixed(1)}',
                                      if (item.status.isNotEmpty) item.status,
                                    ].join(' · '),
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: p.secondaryLabel,
                                      decoration: TextDecoration.none,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            const CupertinoListTileChevron(),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
          ],
        );
      },
    );
  }
}

Widget _quizPill(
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

class _CheckInCalendarModalBody extends StatefulWidget {
  const _CheckInCalendarModalBody({
    required this.fetchMonth,
    required this.fetchDayTasks,
    required this.onSelectTask,
  });

  final Future<List<TaskCalendarDay>> Function(String monthStr) fetchMonth;
  final Future<List<TodayTaskItem>> Function(String date) fetchDayTasks;
  final Future<void> Function(TaskCalendarDay selectedDay, TodayTaskItem task)
      onSelectTask;

  @override
  State<_CheckInCalendarModalBody> createState() =>
      _CheckInCalendarModalBodyState();
}

class _CheckInCalendarModalBodyState extends State<_CheckInCalendarModalBody> {
  final RequestGenerationGuard _monthGuard = RequestGenerationGuard();
  final RequestGenerationGuard _dayGuard = RequestGenerationGuard();

  late DateTime _activeMonth;
  List<TaskCalendarDay> _days = const [];
  bool _loadingMonth = true;
  TaskCalendarDay? _selectedDay;
  List<TodayTaskItem> _dayTasks = const [];
  bool _loadingDay = false;

  @override
  void initState() {
    super.initState();
    _activeMonth = DateTime(DateTime.now().year, DateTime.now().month);
    _fetchMonth();
  }

  @override
  void dispose() {
    _monthGuard.invalidate();
    _dayGuard.invalidate();
    super.dispose();
  }

  String _fmtMonth(DateTime dt) =>
      '${dt.year}-${dt.month.toString().padLeft(2, '0')}';

  Future<void> _fetchDay(TaskCalendarDay d) async {
    final token = _dayGuard.next();
    if (!mounted) return;
    setState(() {
      _selectedDay = d;
      _loadingDay = true;
    });
    try {
      final tasks = await widget.fetchDayTasks(d.date);
      if (!mounted || !_dayGuard.isCurrent(token)) return;
      setState(() {
        _dayTasks = tasks;
        _loadingDay = false;
      });
    } catch (_) {
      if (!mounted || !_dayGuard.isCurrent(token)) return;
      setState(() {
        _dayTasks = const [];
        _loadingDay = false;
      });
    }
  }

  Future<void> _fetchMonth() async {
    final token = _monthGuard.next();
    if (!mounted) return;
    setState(() => _loadingMonth = true);
    try {
      final days = await widget.fetchMonth(_fmtMonth(_activeMonth));
      if (!mounted || !_monthGuard.isCurrent(token)) return;
      setState(() {
        _days = days;
        _loadingMonth = false;
      });
      if (days.isNotEmpty) {
        await _fetchDay(days.first);
      }
    } catch (_) {
      if (!mounted || !_monthGuard.isCurrent(token)) return;
      setState(() {
        _days = const [];
        _loadingMonth = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.qmCupertino;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            CupertinoButton(
              padding: const EdgeInsets.all(6),
              minimumSize: Size.zero,
              onPressed: () {
                _activeMonth =
                    DateTime(_activeMonth.year, _activeMonth.month - 1);
                _fetchMonth();
              },
              child: const Icon(CupertinoIcons.chevron_left, size: 18),
            ),
            Expanded(
              child: Center(
                child: Text(
                  _fmtMonth(_activeMonth),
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
                _activeMonth =
                    DateTime(_activeMonth.year, _activeMonth.month + 1);
                _fetchMonth();
              },
              child: const Icon(CupertinoIcons.chevron_right, size: 18),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (_loadingMonth)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: Center(child: CupertinoActivityIndicator()),
          )
        else if (_days.isEmpty)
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
            itemCount: _days.length,
            itemBuilder: (ctx, i) {
              final d = _days[i];
              final isSel = _selectedDay?.date == d.date;
              final dot = switch (d.taskStatus) {
                3 => p.success,
                4 => p.accent,
                2 => p.warning,
                _ => p.tertiaryLabel,
              };
              final label = d.dayNum > 0
                  ? '${d.dayNum}'
                  : (d.date.length >= 10 ? d.date.substring(8) : d.date);
              return GestureDetector(
                onTap: () => _fetchDay(d),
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
                          color: d.inCurrentMonth ? p.label : p.tertiaryLabel,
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
        if (_selectedDay != null) ...[
          const SizedBox(height: 14),
          Text(
            '${_selectedDay!.date} · ${_selectedDay!.taskStatusLabel}',
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              color: p.label,
              decoration: TextDecoration.none,
            ),
          ),
          const SizedBox(height: 8),
          if (_loadingDay)
            const Center(child: CupertinoActivityIndicator(radius: 8))
          else if (_dayTasks.isEmpty)
            Text(
              '当日无打卡任务',
              style: TextStyle(
                fontSize: 13,
                color: p.secondaryLabel,
                decoration: TextDecoration.none,
              ),
            )
          else
            for (final t in _dayTasks)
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
                      onPressed: () => widget.onSelectTask(_selectedDay!, t),
                      child: Text(
                        t.status == ScheduleStatus.learned
                            ? '看答案'
                            : (_selectedDay!.taskStatus == 2 ? '去补卡' : '去打卡'),
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                  ],
                ),
              ),
        ],
      ],
    );
  }
}

class _ExclusiveBooksModalBody extends StatefulWidget {
  const _ExclusiveBooksModalBody({
    required this.fetchRecords,
    required this.onOpenRecord,
  });

  final Future<QuizBookPageResult> Function({
    required QuizBookSection section,
    required QuizBookGroupMode groupMode,
    required int legalType,
  }) fetchRecords;
  final void Function(QuizBookSection section, QuizBookRecordItem record)
      onOpenRecord;

  @override
  State<_ExclusiveBooksModalBody> createState() =>
      _ExclusiveBooksModalBodyState();
}

class _ExclusiveBooksModalBodyState extends State<_ExclusiveBooksModalBody> {
  final RequestGenerationGuard _guard = RequestGenerationGuard();
  QuizBookSection _section = QuizBookSection.wrong;
  QuizBookGroupMode _groupMode = QuizBookGroupMode.byTestPaper;
  int _legalType = 0;
  List<QuizBookRecordItem> _records = const [];
  int? _wrongDedup;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _fetch();
  }

  @override
  void dispose() {
    _guard.invalidate();
    super.dispose();
  }

  Future<void> _fetch() async {
    final token = _guard.next();
    if (!mounted) return;
    setState(() => _loading = true);
    try {
      final res = await widget.fetchRecords(
        section: _section,
        groupMode: _groupMode,
        legalType: _legalType,
      );
      if (!mounted || !_guard.isCurrent(token)) return;
      setState(() {
        _records = res.records;
        _wrongDedup = res.wrongDedupTotal;
        _loading = false;
      });
    } catch (_) {
      if (!mounted || !_guard.isCurrent(token)) return;
      setState(() {
        _records = const [];
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.qmCupertino;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CupertinoSlidingSegmentedControl<QuizBookSection>(
          groupValue: _section,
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
            if (v == null || v == _section) return;
            setState(() => _section = v);
            _fetch();
          },
        ),
        if (_section != QuizBookSection.history) ...[
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final m in QuizBookGroupMode.values)
                _quizPill(m.label, _groupMode == m, () {
                  setState(() => _groupMode = m);
                  _fetch();
                }, p),
              _quizPill('客观题', _legalType == 0, () {
                setState(() => _legalType = 0);
                _fetch();
              }, p),
              _quizPill('主观题', _legalType == 1, () {
                setState(() => _legalType = 1);
                _fetch();
              }, p),
              if (_section == QuizBookSection.wrong && _wrongDedup != null)
                CupertinoPillBadge(
                  label: '去重 $_wrongDedup 题',
                  color: p.destructive,
                ),
            ],
          ),
        ],
        const SizedBox(height: 12),
        if (_loading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: Center(child: CupertinoActivityIndicator()),
          )
        else if (_records.isEmpty)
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
          for (final r in _records)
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
                      onPressed: () => widget.onOpenRecord(_section, r),
                      child: Text(
                        _section == QuizBookSection.history ? '报告' : '练习',
                        style: const TextStyle(fontSize: 12.5),
                      ),
                    ),
                ],
              ),
            ),
      ],
    );
  }
}

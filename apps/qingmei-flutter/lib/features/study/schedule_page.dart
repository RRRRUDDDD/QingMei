import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/models/models.dart';
import '../../core/state/app_providers.dart';
import '../../core/theme/qingmei_theme.dart';
import '../../core/utils/formatters.dart';
import '../../widgets/state_views.dart';

/// Native Week/Month study schedule calendar with 4-color status dots and Master-Detail pane.
class SchedulePage extends ConsumerStatefulWidget {
  const SchedulePage({super.key});

  @override
  ConsumerState<SchedulePage> createState() => _SchedulePageState();
}

class _SchedulePageState extends ConsumerState<SchedulePage> {
  static const _weekdayHeaders = ['一', '二', '三', '四', '五', '六', '日'];

  ScheduleViewMode _viewMode = ScheduleViewMode.week;
  DateTime _anchorDate = _dateOnly(DateTime.now());
  DateTime _selectedDate = _dateOnly(DateTime.now());

  Map<String, ScheduleDayCard> _calendarMap = {};
  ScheduleDayCard? _selectedDayCard;

  bool _loadingPeriod = true;
  bool _loadingDay = false;
  Object? _error;

  static DateTime _dateOnly(DateTime dt) => DateTime(dt.year, dt.month, dt.day);

  @override
  void initState() {
    super.initState();
    _loadPeriodAndSelectedDay();
  }

  Future<void> _loadPeriodAndSelectedDay() async {
    setState(() {
      _loadingPeriod = true;
      _error = null;
    });
    try {
      final api = ref.read(qingMeiApiProvider);
      final anchorStr = formatIsoDate(_anchorDate);
      final List<ScheduleDayCard> cards = _viewMode == ScheduleViewMode.week
          ? await api.studyScheduleWeek(anchorStr)
          : await api.studyScheduleMonth(anchorStr);
      if (!mounted) return;
      final map = <String, ScheduleDayCard>{
        for (final c in cards) c.date: c,
      };
      setState(() {
        _calendarMap = map;
        _loadingPeriod = false;
      });
      await _loadDayDetail(_selectedDate);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e;
        _loadingPeriod = false;
      });
    }
  }

  Future<void> _loadDayDetail(DateTime date) async {
    final iso = formatIsoDate(date);
    setState(() {
      _selectedDate = date;
      _loadingDay = true;
    });
    try {
      final card = await ref.read(qingMeiApiProvider).studyScheduleCards(iso);
      if (!mounted || formatIsoDate(_selectedDate) != iso) return;
      setState(() {
        _selectedDayCard = card.items.isNotEmpty ? card : (_calendarMap[iso] ?? card);
        _calendarMap[iso] = _selectedDayCard!;
        _loadingDay = false;
      });
    } catch (_) {
      if (!mounted || formatIsoDate(_selectedDate) != iso) return;
      setState(() {
        _selectedDayCard = _calendarMap[iso] ?? ScheduleDayCard(date: iso);
        _loadingDay = false;
      });
    }
  }

  void _shiftPeriod(int delta) {
    setState(() {
      if (_viewMode == ScheduleViewMode.week) {
        _anchorDate = _anchorDate.add(Duration(days: delta * 7));
        _selectedDate = _anchorDate;
      } else {
        _anchorDate = DateTime(_anchorDate.year, _anchorDate.month + delta, 1);
        _selectedDate = _anchorDate;
      }
    });
    _loadPeriodAndSelectedDay();
  }

  void _jumpToToday() {
    final today = _dateOnly(DateTime.now());
    setState(() {
      _anchorDate = today;
      _selectedDate = today;
    });
    _loadPeriodAndSelectedDay();
  }

  List<DateTime> _visibleDates() {
    if (_viewMode == ScheduleViewMode.week) {
      final monday = _anchorDate.subtract(Duration(days: _anchorDate.weekday - 1));
      return List.generate(7, (i) => monday.add(Duration(days: i)));
    }
    final firstOfMonth = DateTime(_anchorDate.year, _anchorDate.month, 1);
    final lastOfMonth = DateTime(_anchorDate.year, _anchorDate.month + 1, 0);
    final leadingDays = firstOfMonth.weekday - 1;
    final gridStart = firstOfMonth.subtract(Duration(days: leadingDays));
    final totalDays = leadingDays + lastOfMonth.day;
    final cellCount = ((totalDays + 6) ~/ 7) * 7;
    return List.generate(cellCount, (i) => gridStart.add(Duration(days: i)));
  }

  String _periodTitle() {
    if (_viewMode == ScheduleViewMode.month) {
      return '${_anchorDate.year}年${_anchorDate.month.toString().padLeft(2, '0')}月';
    }
    final days = _visibleDates();
    return '${formatIsoDate(days.first)} ~ ${formatIsoDate(days.last)}';
  }

  Color _statusColor(ScheduleStatus status, ColorScheme cs, QingMeiColors ext) {
    switch (status) {
      case ScheduleStatus.learned:
        return ext.success;
      case ScheduleStatus.unlearned:
        return cs.primary;
      case ScheduleStatus.pending:
        return ext.warning;
      case ScheduleStatus.liveUpcoming:
        return cs.tertiary;
    }
  }

  void _openScheduleItem(ScheduleItem item) {
    final cid = Uri.encodeComponent(item.courseId);
    if (item.lessonId != null && item.lessonId!.isNotEmpty) {
      final lid = Uri.encodeComponent(item.lessonId!);
      final title = Uri.encodeComponent(item.lessonTitle);
      context.push('/course/$cid/lesson/$lid?courseId=$cid&title=$title');
    } else {
      final title = Uri.encodeComponent(item.courseTitle);
      context.push('/course/$cid?title=$title');
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ext = context.qmColors;
    final width = MediaQuery.sizeOf(context).width;
    final isDualPane = QingMeiBreakpoints.supportsMasterDetail(width);
    final isPhone = QingMeiBreakpoints.isPhone(width);
    final padH = isPhone ? 14.0 : 24.0;

    return RefreshIndicator(
      onRefresh: _loadPeriodAndSelectedDay,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(padH, 20, padH, 28),
        children: [
          QingMeiPageHeader(
            title: '课程表',
            subtitle: '按周或月视图统筹直播与录播学习计划，点击日程卡片一键进入听课',
            icon: Icons.calendar_month_rounded,
            actions: [
              OutlinedButton.icon(
                onPressed: _jumpToToday,
                icon: const Icon(Icons.today_rounded, size: 17),
                label: const Text('回到今天'),
              ),
              SegmentedButton<ScheduleViewMode>(
                selected: {_viewMode},
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(
                    value: ScheduleViewMode.week,
                    label: Text('周视图'),
                  ),
                  ButtonSegment(
                    value: ScheduleViewMode.month,
                    label: Text('月视图'),
                  ),
                ],
                onSelectionChanged: (set) {
                  final next = set.first;
                  if (next != _viewMode) {
                    setState(() => _viewMode = next);
                    _loadPeriodAndSelectedDay();
                  }
                },
              ),
            ],
          ),
          const SizedBox(height: 18),
          if (_error != null && _calendarMap.isEmpty)
            QingMeiErrorView(
              error: _error!,
              onRetry: _loadPeriodAndSelectedDay,
            )
          else if (isDualPane)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  flex: 5,
                  child: _buildCalendarPanel(context, cs, ext),
                ),
                const SizedBox(width: 18),
                Expanded(
                  flex: 4,
                  child: _buildDayDetailPanel(context, cs, ext),
                ),
              ],
            )
          else
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildCalendarPanel(context, cs, ext),
                const SizedBox(height: 16),
                _buildDayDetailPanel(context, cs, ext),
              ],
            ),
        ],
      ),
    );
  }

  Widget _buildCalendarPanel(
    BuildContext context,
    ColorScheme cs,
    QingMeiColors ext,
  ) {
    final dates = _visibleDates();
    final todayIso = formatIsoDate(DateTime.now());
    final selectedIso = formatIsoDate(_selectedDate);
    final rows = <List<DateTime>>[];
    for (int i = 0; i < dates.length; i += 7) {
      rows.add(dates.sublist(i, i + 7));
    }

    return QingMeiSectionCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Period navigation header
          Row(
            children: [
              IconButton.filledTonal(
                tooltip: _viewMode == ScheduleViewMode.week ? '上一周' : '上个月',
                visualDensity: VisualDensity.compact,
                onPressed: () => _shiftPeriod(-1),
                icon: const Icon(Icons.chevron_left_rounded),
              ),
              Expanded(
                child: Text(
                  _periodTitle(),
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                ),
              ),
              IconButton.filledTonal(
                tooltip: _viewMode == ScheduleViewMode.week ? '下一周' : '下个月',
                visualDensity: VisualDensity.compact,
                onPressed: () => _shiftPeriod(1),
                icon: const Icon(Icons.chevron_right_rounded),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (_loadingPeriod) const LinearProgressIndicator(minHeight: 3),
          const SizedBox(height: 8),
          // 7-column weekday header
          Row(
            children: [
              for (final w in _weekdayHeaders)
                Expanded(
                  child: Center(
                    child: Text(
                      w,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          // Calendar cells
          for (final weekRow in rows) ...[
            Row(
              children: [
                for (final day in weekRow)
                  Expanded(
                    child: _buildDayCell(
                      context,
                      day: day,
                      isToday: formatIsoDate(day) == todayIso,
                      isSelected: formatIsoDate(day) == selectedIso,
                      isCurrentMonth: _viewMode == ScheduleViewMode.week ||
                          day.month == _anchorDate.month,
                      dayCard: _calendarMap[formatIsoDate(day)],
                      cs: cs,
                      ext: ext,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 6),
          ],
          const SizedBox(height: 10),
          Divider(color: ext.borderSubtle),
          const SizedBox(height: 10),
          // 4-color status legend
          Wrap(
            spacing: 14,
            runSpacing: 6,
            alignment: WrapAlignment.center,
            children: [
              for (final st in ScheduleStatus.values)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: _statusColor(st, cs, ext),
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 5),
                    Text(
                      st.label,
                      style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant),
                    ),
                  ],
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildDayCell(
    BuildContext context, {
    required DateTime day,
    required bool isToday,
    required bool isSelected,
    required bool isCurrentMonth,
    required ScheduleDayCard? dayCard,
    required ColorScheme cs,
    required QingMeiColors ext,
  }) {
    final Set<ScheduleStatus> dotStatuses = <ScheduleStatus>{
      if (dayCard != null) ...dayCard.statuses,
      if (dayCard != null) ...dayCard.items.map((e) => e.status),
    };

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: Material(
        color: isSelected
            ? cs.primary
            : (isToday
                ? cs.primaryContainer.withValues(alpha: 0.65)
                : Colors.transparent),
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () => _loadDayDetail(day),
          child: Container(
            height: 52,
            padding: const EdgeInsets.symmetric(vertical: 6),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: isToday && !isSelected
                  ? Border.all(color: cs.primary, width: 1.2)
                  : null,
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  '${day.day}',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight:
                        isSelected || isToday ? FontWeight.w700 : FontWeight.w500,
                    color: isSelected
                        ? cs.onPrimary
                        : (isCurrentMonth
                            ? cs.onSurface
                            : cs.onSurfaceVariant.withValues(alpha: 0.45)),
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(height: 5),
                SizedBox(
                  height: 7,
                  child: dotStatuses.isEmpty
                      ? null
                      : Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            for (final st in dotStatuses.take(4)) ...[
                              Container(
                                width: 6,
                                height: 6,
                                margin: const EdgeInsets.symmetric(horizontal: 1.2),
                                decoration: BoxDecoration(
                                  color: isSelected
                                      ? cs.onPrimary
                                      : _statusColor(st, cs, ext),
                                  shape: BoxShape.circle,
                                ),
                              ),
                            ],
                          ],
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildDayDetailPanel(
    BuildContext context,
    ColorScheme cs,
    QingMeiColors ext,
  ) {
    final iso = formatIsoDate(_selectedDate);
    final card = _selectedDayCard ?? _calendarMap[iso];
    final items = card?.items ?? const <ScheduleItem>[];

    return QingMeiSectionCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.event_note_rounded, size: 19, color: cs.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '$iso 课表安排',
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                decoration: BoxDecoration(
                  color: ext.surfaceContainer,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '${items.length} 节',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (_loadingDay)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 28),
              child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
            )
          else if (items.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 16),
              child: QingMeiEmptyView(
                icon: Icons.event_available_rounded,
                title: '当日暂无排课',
                subtitle: '可以选择其他带圆点标记的日期查看课表，或前往题库刷题巩固。',
              ),
            )
          else
            Column(
              children: [
                for (final item in items) ...[
                  _ScheduleItemCard(
                    item: item,
                    statusColor: _statusColor(item.status, cs, ext),
                    onTap: () => _openScheduleItem(item),
                  ),
                  const SizedBox(height: 10),
                ],
              ],
            ),
        ],
      ),
    );
  }
}

class _ScheduleItemCard extends StatelessWidget {
  const _ScheduleItemCard({
    required this.item,
    required this.statusColor,
    required this.onTap,
  });

  final ScheduleItem item;
  final Color statusColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ext = context.qmColors;
    final timeRange = [
      if (item.startTime != null && item.startTime!.isNotEmpty) item.startTime!,
      if (item.endTime != null && item.endTime!.isNotEmpty) item.endTime!,
    ].join(' - ');

    return Material(
      color: ext.surfacePaper,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: ext.borderSubtle),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: statusColor,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    item.status.label,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: statusColor,
                    ),
                  ),
                  if (timeRange.isNotEmpty) ...[
                    const SizedBox(width: 10),
                    Icon(
                      Icons.schedule_rounded,
                      size: 13.5,
                      color: cs.onSurfaceVariant,
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        timeRange,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: cs.onSurfaceVariant,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ] else
                    const Spacer(),
                  Icon(
                    Icons.play_circle_outline_rounded,
                    size: 19,
                    color: cs.primary,
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                item.lessonTitle.isNotEmpty ? item.lessonTitle : item.courseTitle,
                style: Theme.of(context)
                    .textTheme
                    .titleSmall
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 5),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (item.courseTitle.isNotEmpty)
                    Text(
                      item.courseTitle,
                      style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                    ),
                  if (item.teacherName != null && item.teacherName!.isNotEmpty)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: ext.surfaceContainer,
                        borderRadius: BorderRadius.circular(7),
                      ),
                      child: Text(
                        item.teacherName!,
                        style: TextStyle(
                          fontSize: 11,
                          color: cs.onSurfaceVariant,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

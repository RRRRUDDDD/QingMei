import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/models/models.dart';
import '../../../core/state/app_providers.dart';
import '../../../core/theme/cupertino_theme.dart';
import '../../../core/theme/qingmei_theme.dart' show QingMeiBreakpoints;
import '../../../core/utils/formatters.dart';
import '../../widgets/cupertino_state_views.dart';

/// Pure Apple HIG Schedule page inspired by iOS Calendar (week/month switcher + day cards).
class CupertinoSchedulePage extends ConsumerStatefulWidget {
  const CupertinoSchedulePage({super.key});

  @override
  ConsumerState<CupertinoSchedulePage> createState() =>
      _CupertinoSchedulePageState();
}

class _CupertinoSchedulePageState extends ConsumerState<CupertinoSchedulePage> {
  ScheduleViewMode _viewMode = ScheduleViewMode.week;
  DateTime _anchorDate = _dateOnly(DateTime.now());
  DateTime _selectedDate = _dateOnly(DateTime.now());

  bool _loading = true;
  Object? _error;
  Map<String, ScheduleDayCard> _dayMap = {};
  ScheduleDayCard? _selectedCard;

  static DateTime _dateOnly(DateTime dt) => DateTime(dt.year, dt.month, dt.day);

  @override
  void initState() {
    super.initState();
    Future.microtask(_load);
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final api = ref.read(qingMeiApiProvider);
      final anchorStr = formatIsoDate(_anchorDate);
      final cards = _viewMode == ScheduleViewMode.week
          ? await api.studyScheduleWeek(anchorStr)
          : await api.studyScheduleMonth(anchorStr);
      final map = {for (final c in cards) c.date: c};
      final selIso = formatIsoDate(_selectedDate);
      ScheduleDayCard? sel = map[selIso];
      if (sel == null) {
        try {
          sel = await api.studyScheduleCards(selIso);
        } catch (_) {}
      }
      if (!mounted) return;
      setState(() {
        _dayMap = map;
        _selectedCard = sel;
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

  Future<void> _selectDay(DateTime day) async {
    HapticFeedback.selectionClick();
    final iso = formatIsoDate(day);
    setState(() {
      _selectedDate = day;
      _selectedCard = _dayMap[iso];
    });
    if (_dayMap[iso] == null) {
      try {
        final card = await ref.read(qingMeiApiProvider).studyScheduleCards(iso);
        if (!mounted) return;
        setState(() {
          _dayMap[iso] = card;
          _selectedCard = card;
        });
      } catch (_) {}
    }
  }

  void _shiftAnchor(int delta) {
    setState(() {
      if (_viewMode == ScheduleViewMode.week) {
        _anchorDate = _anchorDate.add(Duration(days: delta * 7));
      } else {
        _anchorDate = DateTime(_anchorDate.year, _anchorDate.month + delta, 1);
      }
    });
    _load();
  }

  List<DateTime> _visibleDays() {
    if (_viewMode == ScheduleViewMode.week) {
      final monday =
          _anchorDate.subtract(Duration(days: _anchorDate.weekday - 1));
      return [for (int i = 0; i < 7; i++) monday.add(Duration(days: i))];
    }
    final firstOfMonth = DateTime(_anchorDate.year, _anchorDate.month, 1);
    final lastOfMonth = DateTime(_anchorDate.year, _anchorDate.month + 1, 0);
    final leading = firstOfMonth.weekday - 1;
    final start = firstOfMonth.subtract(Duration(days: leading));
    final totalCells = ((leading + lastOfMonth.day + 6) ~/ 7) * 7;
    return [for (int i = 0; i < totalCells; i++) start.add(Duration(days: i))];
  }

  @override
  Widget build(BuildContext context) {
    final p = context.qmCupertino;
    final width = MediaQuery.sizeOf(context).width;
    final isPhone = QingMeiBreakpoints.isPhone(width);
    final padH = isPhone ? 16.0 : 28.0;
    final days = _visibleDays();
    final todayIso = formatIsoDate(_dateOnly(DateTime.now()));
    final selIso = formatIsoDate(_selectedDate);
    final items = _selectedCard?.items ?? const [];

    return CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        CupertinoSliverRefreshControl(onRefresh: _load),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(padH, isPhone ? 12 : 22, padH, 32),
          sliver: SliverList(
            delegate: SliverChildListDelegate([
              if (!isPhone) ...[
                const CupertinoPageHeader(
                  title: '课程表',
                  subtitle: '周视图 / 月视图日程与课时提醒',
                  leadingIcon: CupertinoIcons.calendar,
                ),
                const SizedBox(height: 14),
              ],
              Row(
                children: [
                  CupertinoButton.tinted(
                    padding: const EdgeInsets.all(6),
                    minimumSize: Size.zero,
                    onPressed: () => _shiftAnchor(-1),
                    child: const Icon(CupertinoIcons.chevron_left, size: 16),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '${_anchorDate.year} 年 ${_anchorDate.month} 月',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: p.label,
                        decoration: TextDecoration.none,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  CupertinoButton.tinted(
                    padding: const EdgeInsets.all(6),
                    minimumSize: Size.zero,
                    onPressed: () => _shiftAnchor(1),
                    child: const Icon(CupertinoIcons.chevron_right, size: 16),
                  ),
                  const SizedBox(width: 10),
                  CupertinoSlidingSegmentedControl<ScheduleViewMode>(
                    groupValue: _viewMode,
                    children: const {
                      ScheduleViewMode.week: Padding(
                        padding: EdgeInsets.symmetric(horizontal: 10),
                        child: Text('周', style: TextStyle(fontSize: 13)),
                      ),
                      ScheduleViewMode.month: Padding(
                        padding: EdgeInsets.symmetric(horizontal: 10),
                        child: Text('月', style: TextStyle(fontSize: 13)),
                      ),
                    },
                    onValueChanged: (m) {
                      if (m == null || m == _viewMode) return;
                      setState(() => _viewMode = m);
                      _load();
                    },
                  ),
                ],
              ),
              const SizedBox(height: 12),
              CupertinoGroupedCard(
                padding: const EdgeInsets.all(12),
                child: Column(
                  children: [
                    Row(
                      children: [
                        for (final w in const ['一', '二', '三', '四', '五', '六', '日'])
                          Expanded(
                            child: Center(
                              child: Text(
                                w,
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: CupertinoColors.secondaryLabel,
                                  decoration: TextDecoration.none,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    for (int row = 0; row < days.length; row += 7)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 3),
                        child: Row(
                          children: [
                            for (int col = 0; col < 7; col++)
                              Expanded(
                                child: _buildDayCell(
                                  days[row + col],
                                  todayIso: todayIso,
                                  selIso: selIso,
                                  p: p,
                                ),
                              ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 18),
              CupertinoSectionHeader(title: '$selIso 日程（${items.length}）'),
              if (_loading)
                const CupertinoLoadingView()
              else if (_error != null)
                CupertinoErrorView(error: _error!, onRetry: _load)
              else if (items.isEmpty)
                const CupertinoEmptyView(
                  icon: CupertinoIcons.calendar_today,
                  title: '当日暂无课程安排',
                )
              else
                CupertinoListSection.insetGrouped(
                  margin: EdgeInsets.zero,
                  backgroundColor: CupertinoColors.transparent,
                  children: [
                    for (final item in items)
                      CupertinoListTile.notched(
                        leading: Icon(
                          item.status == ScheduleStatus.learned
                              ? CupertinoIcons.checkmark_circle_fill
                              : CupertinoIcons.play_circle_fill,
                          size: 20,
                          color: item.status == ScheduleStatus.learned
                              ? p.success
                              : p.accent,
                        ),
                        title: Text(
                          item.lessonTitle,
                          style: const TextStyle(fontSize: 14.5),
                        ),
                        subtitle: Text(
                          [
                            item.courseTitle,
                            if (item.startTime != null)
                              '${item.startTime}-${item.endTime ?? ''}',
                          ].join(' · '),
                        ),
                        trailing: CupertinoPillBadge(
                          label: item.status.label,
                          color: item.status == ScheduleStatus.learned
                              ? p.success
                              : p.accent,
                        ),
                        onTap: () {
                          if (item.lessonId?.isNotEmpty == true) {
                            context.push(
                              '/course/${Uri.encodeComponent(item.courseId)}/lesson/${Uri.encodeComponent(item.lessonId!)}?title=${Uri.encodeComponent(item.lessonTitle)}',
                            );
                          } else {
                            context.push(
                              '/course/${Uri.encodeComponent(item.courseId)}?title=${Uri.encodeComponent(item.courseTitle)}',
                            );
                          }
                        },
                      ),
                  ],
                ),
            ]),
          ),
        ),
      ],
    );
  }

  Widget _buildDayCell(
    DateTime day, {
    required String todayIso,
    required String selIso,
    required QingMeiCupertinoPalette p,
  }) {
    final iso = formatIsoDate(day);
    final isSelected = iso == selIso;
    final isToday = iso == todayIso;
    final hasItems = (_dayMap[iso]?.items.isNotEmpty ?? false) ||
        (_dayMap[iso]?.statuses.isNotEmpty ?? false);
    final dimmed = _viewMode == ScheduleViewMode.month &&
        day.month != _anchorDate.month;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _selectDay(day),
      child: Column(
        children: [
          Container(
            width: 32,
            height: 32,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: isSelected
                  ? p.accent
                  : (isToday ? p.accentTint : CupertinoColors.transparent),
              shape: BoxShape.circle,
            ),
            child: Text(
              '${day.day}',
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: isSelected || isToday
                    ? FontWeight.w700
                    : FontWeight.w400,
                color: isSelected
                    ? CupertinoColors.white
                    : (dimmed
                        ? p.tertiaryLabel
                        : (isToday ? p.accent : p.label)),
                fontFeatures: const [FontFeature.tabularFigures()],
                decoration: TextDecoration.none,
              ),
            ),
          ),
          const SizedBox(height: 3),
          Container(
            width: 5,
            height: 5,
            decoration: BoxDecoration(
              color: hasItems ? p.accent : CupertinoColors.transparent,
              shape: BoxShape.circle,
            ),
          ),
        ],
      ),
    );
  }
}

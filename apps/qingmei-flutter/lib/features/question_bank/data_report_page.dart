import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/controllers/controllers.dart';
import '../../core/models/models.dart';
import '../../core/state/app_providers.dart';
import '../../core/theme/qingmei_theme.dart';
import '../../widgets/adaptive_modal.dart';
import '../../widgets/state_views.dart';

/// Practice Data Report page (Material 3):
/// - User summary & ranking (`graspingOrder` + `indexImpAnswerStatistics`)
/// - Period trend switcher (`今日数据` / `本周数据` / `本月数据`) & proficiency TOP3
/// - Mastery TOP10 bars & Weak/Distribution TOP3 chapters
/// - Subject chapter list with drill-down detail modal & quick practice launch
class DataReportPage extends ConsumerStatefulWidget {
  const DataReportPage({super.key});

  @override
  ConsumerState<DataReportPage> createState() => _DataReportPageState();
}

class _DataReportPageState extends ConsumerState<DataReportPage> {
  final RequestGenerationGuard _reportGuard = RequestGenerationGuard();
  final RequestGenerationGuard _chapterGuard = RequestGenerationGuard();
  BusinessType? _loadedBiz;
  DataReportPeriod _period = DataReportPeriod.today;
  DataReportOverview? _overview;
  bool _loading = true;
  Object? _error;

  int _selectedTabIndex = 0;
  List<DataReportChapterItem> _chapters = const [];
  bool _loadingChapters = false;

  @override
  void initState() {
    super.initState();
    Future.microtask(_loadReport);
  }

  Future<void> _loadReport({DataReportPeriod? period}) async {
    final token = _reportGuard.next();
    final targetPeriod = period ?? _period;
    final biz = ref.read(activeBusinessTypeProvider);
    setState(() {
      _period = targetPeriod;
      _loading = _overview == null || _loadedBiz != biz;
      _error = null;
    });
    try {
      final overview = await ref
          .read(qingMeiApiProvider)
          .qbReportOverview(biz, period: targetPeriod);
      if (!mounted || !_reportGuard.isCurrent(token)) return;
      final tabIdx = _selectedTabIndex < overview.chapterTabs.length
          ? _selectedTabIndex
          : 0;
      setState(() {
        _loadedBiz = biz;
        _overview = overview;
        _selectedTabIndex = tabIdx;
        _loading = false;
      });
      if (overview.chapterTabs.isNotEmpty) {
        await _loadChapters(biz, overview.chapterTabs[tabIdx]);
      } else {
        setState(() => _chapters = const []);
      }
    } catch (e) {
      if (!mounted || !_reportGuard.isCurrent(token)) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  Future<void> _loadChapters(
    BusinessType biz,
    DataReportChapterTab tab,
  ) async {
    final token = _chapterGuard.next();
    setState(() => _loadingChapters = true);
    try {
      final list = await ref
          .read(qingMeiApiProvider)
          .qbReportChapters(biz, tab.questionTypeId, tab.catalogId);
      if (!mounted || !_chapterGuard.isCurrent(token)) return;
      setState(() {
        _chapters = list;
        _loadingChapters = false;
      });
    } catch (_) {
      if (!mounted || !_chapterGuard.isCurrent(token)) return;
      setState(() => _loadingChapters = false);
    }
  }

  Future<void> _openChapterDetail(DataReportChapterItem chapter) async {
    final biz = ref.read(activeBusinessTypeProvider);
    DataReportPeriod modalPeriod = _period;
    Future<DataReportChapterDetail> future = ref
        .read(qingMeiApiProvider)
        .qbReportChapterDetail(
          biz,
          chapter.catalogId,
          questionTypeId: chapter.questionTypeId,
          period: modalPeriod,
        );

    await showAdaptiveDialogOrSheet<void>(
      context: context,
      title: chapter.title.isEmpty ? '章节报告详情' : chapter.title,
      builder: (ctx) {
        final cs = Theme.of(ctx).colorScheme;
        final ext = ctx.qmColors;
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            return FutureBuilder<DataReportChapterDetail>(
              future: future,
              builder: (ctx, snap) {
                if (snap.connectionState == ConnectionState.waiting) {
                  return const Padding(
                    padding: EdgeInsets.symmetric(vertical: 28),
                    child: Center(child: CircularProgressIndicator()),
                  );
                }
                if (snap.hasError) {
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Text('加载章节详情失败：${snap.error}'),
                  );
                }
                final d = snap.data!;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: _MiniMetricTile(
                            label: '章节做题量',
                            value: '${d.totalAnswered}',
                            color: cs.primary,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _MiniMetricTile(
                            label: '掌握程度',
                            value: '${d.masteryPercent.round()}%',
                            color: ext.success,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _MiniMetricTile(
                            label: '正确率',
                            value: '${d.accuracyPercent.round()}%',
                            color: cs.tertiary,
                          ),
                        ),
                      ],
                    ),
                    if (d.surpassPercent > 0) ...[
                      const SizedBox(height: 8),
                      Text(
                        '掌握程度超越了 ${d.surpassPercent.round()}% 的学员',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                    const SizedBox(height: 14),
                    SegmentedButton<DataReportPeriod>(
                      segments: [
                        for (final p in DataReportPeriod.values)
                          ButtonSegment(value: p, label: Text(p.label)),
                      ],
                      selected: {modalPeriod},
                      onSelectionChanged: (sel) {
                        final next = sel.first;
                        setModalState(() {
                          modalPeriod = next;
                          future = ref
                              .read(qingMeiApiProvider)
                              .qbReportChapterDetail(
                                biz,
                                chapter.catalogId,
                                questionTypeId: chapter.questionTypeId,
                                period: next,
                              );
                        });
                      },
                    ),
                    const SizedBox(height: 12),
                    _PeriodMetricsRow(stats: d.periodStats),
                    if (d.distributionTop3.isNotEmpty) ...[
                      const SizedBox(height: 14),
                      Text(
                        '子章节分布 TOP3',
                        style: Theme.of(ctx)
                            .textTheme
                            .titleSmall
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 8),
                      for (final item in d.distributionTop3)
                        _ProgressRow(
                          title: item.title,
                          trailing: '${item.doneCount}/${item.totalCount} 题',
                          ratio: item.totalCount > 0
                              ? (item.doneCount / item.totalCount)
                                  .clamp(0.0, 1.0)
                              : 0.0,
                          color: cs.primary,
                        ),
                    ],
                    if (d.periodStats.proficiencyTop3.isNotEmpty) ...[
                      const SizedBox(height: 14),
                      Text(
                        '知识点熟练度变化 TOP3',
                        style: Theme.of(ctx)
                            .textTheme
                            .titleSmall
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 8),
                      for (final item in d.periodStats.proficiencyTop3)
                        _ProficiencyRow(item: item),
                    ],
                  ],
                );
              },
            );
          },
        );
      },
      actionsBuilder: (ctx) => [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('关闭'),
        ),
        FilledButton.icon(
          onPressed: () {
            Navigator.of(ctx).pop();
            final params = <String, String>{
              'title': chapter.title,
              if (chapter.questionTypeId.isNotEmpty)
                'questionTypeId': chapter.questionTypeId,
              'kindId': '1',
            };
            context.push(
              '/exercise/${Uri.encodeComponent(chapter.catalogId)}?${Uri(queryParameters: params).query}',
            );
          },
          icon: const Icon(Icons.play_arrow_rounded, size: 18),
          label: const Text('去刷本章'),
        ),
      ],
    );
  }

  String _formatDuration(int secs) {
    final hours = secs ~/ 3600;
    final mins = (secs % 3600) ~/ 60;
    final remSecs = secs % 60;
    if (hours > 0) return '$hours小时$mins分';
    if (mins > 0) return '$mins分$remSecs秒';
    return '$remSecs秒';
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<BusinessType>(activeBusinessTypeProvider, (prev, next) {
      if (prev != null && prev != next) {
        _loadReport();
      }
    });
    final biz = ref.watch(activeBusinessTypeProvider);

    final width = MediaQuery.sizeOf(context).width;
    final isPhone = QingMeiBreakpoints.isPhone(width);
    final pad = isPhone ? 14.0 : 24.0;
    final cs = Theme.of(context).colorScheme;
    final ext = context.qmColors;

    return RefreshIndicator(
      onRefresh: () => _loadReport(period: _period),
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverPadding(
            padding: EdgeInsets.fromLTRB(pad, isPhone ? 12 : 20, pad, 28),
            sliver: SliverList(
              delegate: SliverChildListDelegate([
                QingMeiPageHeader(
                  title: '${biz.displayName}刷题数据报告',
                  subtitle: _overview != null && _overview!.user.joinedDays > 0
                      ? '坚持备考第 ${_overview!.user.joinedDays} 天'
                      : '趋势统计、掌握度与薄弱章节钻取',
                  icon: Icons.insights_rounded,
                  actions: [
                    OutlinedButton.icon(
                      onPressed: () => context.go('/question-bank'),
                      icon: const Icon(Icons.arrow_back_rounded, size: 17),
                      label: const Text('返回题库'),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                if (_loading && _overview == null)
                  const QingMeiLoadingView(message: '正在汇总刷题数据报告...')
                else if (_error != null && _overview == null)
                  QingMeiErrorView(error: _error!, onRetry: _loadReport)
                else if (_overview != null) ...[
                  _buildSummaryCard(_overview!.user, cs, ext),
                  const SizedBox(height: 16),
                  _buildPeriodCard(_overview!.periodStats, cs, ext),
                  const SizedBox(height: 16),
                  if (width >= 960)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: _buildMasteryCard(
                              _overview!.masteryTop10, cs, ext),
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: _buildTopThreeCard(
                              _overview!.distributionTop3, cs, ext),
                        ),
                      ],
                    )
                  else ...[
                    _buildMasteryCard(_overview!.masteryTop10, cs, ext),
                    const SizedBox(height: 16),
                    _buildTopThreeCard(_overview!.distributionTop3, cs, ext),
                  ],
                  const SizedBox(height: 16),
                  _buildChaptersSection(biz, _overview!.chapterTabs, cs, ext),
                ],
              ]),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSummaryCard(
    DataReportUserSummary u,
    ColorScheme cs,
    QingMeiColors ext,
  ) {
    return QingMeiSectionCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 22,
                backgroundColor: cs.primaryContainer,
                child: Icon(Icons.person_rounded, color: cs.primary),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          u.userName.isEmpty ? '备考学员' : u.userName,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        if (u.titleName != null && u.titleName!.isNotEmpty) ...[
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: cs.secondaryContainer,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              u.titleName!,
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: cs.onSecondaryContainer,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '掌握程度超越 ${u.surpassPercent.round()}% 学员'
                      '${u.masterOrder > 0 ? ' · 排名 ${u.masterOrder}/${u.totalUsers}' : ''}',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              _SummaryStatChip(
                label: '累计做题',
                value: '${u.totalAnswered} 题',
                color: cs.primary,
              ),
              _SummaryStatChip(
                label: '掌握程度',
                value: '${u.masteryPercent.round()}%',
                color: ext.success,
              ),
              _SummaryStatChip(
                label: '综合正确率',
                value: '${u.accuracyPercent.round()}%',
                color: cs.tertiary,
              ),
              _SummaryStatChip(
                label: '刷题天数',
                value: '${u.studyDays} 天',
                color: cs.secondary,
              ),
              _SummaryStatChip(
                label: '练习次数',
                value: '${u.practiceCount} 次',
                color: cs.secondary,
              ),
              _SummaryStatChip(
                label: '累计用时',
                value: _formatDuration(u.totalDurationSecs),
                color: cs.secondary,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildPeriodCard(
    DataReportPeriodStats stats,
    ColorScheme cs,
    QingMeiColors ext,
  ) {
    return QingMeiSectionCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.trending_up_rounded, size: 19, color: cs.primary),
              const SizedBox(width: 8),
              const Text(
                '周期刷题趋势',
                style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700),
              ),
              const Spacer(),
              SegmentedButton<DataReportPeriod>(
                showSelectedIcon: false,
                segments: [
                  for (final p in DataReportPeriod.values)
                    ButtonSegment(value: p, label: Text(p.label)),
                ],
                selected: {_period},
                onSelectionChanged: (sel) => _loadReport(period: sel.first),
              ),
            ],
          ),
          const SizedBox(height: 14),
          _PeriodMetricsRow(stats: stats),
          if (stats.proficiencyTop3.isNotEmpty) ...[
            const SizedBox(height: 14),
            Text(
              '${_period.label.substring(0, 2)}知识点熟练度变化 TOP3',
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
                color: cs.onSurface,
              ),
            ),
            const SizedBox(height: 8),
            for (final item in stats.proficiencyTop3)
              _ProficiencyRow(item: item),
          ],
        ],
      ),
    );
  }

  Widget _buildMasteryCard(
    List<DataReportMasteryItem> list,
    ColorScheme cs,
    QingMeiColors ext,
  ) {
    return QingMeiSectionCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.leaderboard_rounded, size: 19, color: ext.success),
              const SizedBox(width: 8),
              const Text(
                '掌握情况排名 TOP10',
                style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (list.isEmpty)
            Text(
              '暂无掌握度排名数据，完成章节练习后自动更新。',
              style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
            )
          else
            for (int i = 0; i < list.length; i++)
              _ProgressRow(
                rank: i + 1,
                title: list[i].catalogName,
                trailing: '${list[i].masteryPercent.round()}%',
                ratio: (list[i].masteryPercent / 100.0).clamp(0.0, 1.0),
                color: ext.success,
              ),
        ],
      ),
    );
  }

  Widget _buildTopThreeCard(
    List<DataReportTopCatalogItem> list,
    ColorScheme cs,
    QingMeiColors ext,
  ) {
    return QingMeiSectionCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.radar_rounded, size: 19, color: cs.primary),
              const SizedBox(width: 8),
              const Text(
                '薄弱 / 重点分布 TOP3',
                style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (list.isEmpty)
            Text(
              '当前还没有做题分布记录，开始刷题后将定位薄弱章节。',
              style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
            )
          else
            for (int i = 0; i < list.length; i++)
              _ProgressRow(
                rank: i + 1,
                title: list[i].title,
                trailing: '${list[i].doneCount}/${list[i].totalCount} 题',
                ratio: list[i].totalCount > 0
                    ? (list[i].doneCount / list[i].totalCount).clamp(0.0, 1.0)
                    : 0.0,
                color: cs.primary,
              ),
        ],
      ),
    );
  }

  Widget _buildChaptersSection(
    BusinessType biz,
    List<DataReportChapterTab> tabs,
    ColorScheme cs,
    QingMeiColors ext,
  ) {
    return QingMeiSectionCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.account_tree_rounded, size: 19, color: cs.primary),
              const SizedBox(width: 8),
              const Text(
                '章节掌握详情与钻取',
                style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700),
              ),
            ],
          ),
          if (tabs.isNotEmpty) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (int i = 0; i < tabs.length; i++)
                  ChoiceChip(
                    label: Text(tabs[i].name),
                    selected: _selectedTabIndex == i,
                    onSelected: (_) {
                      setState(() => _selectedTabIndex = i);
                      _loadChapters(biz, tabs[i]);
                    },
                  ),
              ],
            ),
          ],
          const SizedBox(height: 12),
          if (_loadingChapters)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 20),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_chapters.isEmpty)
            Text(
              '暂无章节报告数据',
              style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
            )
          else
            for (final ch in _chapters)
              Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: ext.surfaceContainer,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: ext.borderSubtle),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            ch.title,
                            style: const TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 12,
                            runSpacing: 4,
                            children: [
                              Text(
                                '做题 ${ch.totalAnswered}',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: cs.onSurfaceVariant,
                                ),
                              ),
                              Text(
                                '掌握 ${ch.masteryPercent.round()}%',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: ext.success,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Text(
                                '正确率 ${ch.accuracyPercent.round()}%',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: cs.primary,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    FilledButton.tonal(
                      onPressed: () => _openChapterDetail(ch),
                      child: const Text('查看详情'),
                    ),
                  ],
                ),
              ),
        ],
      ),
    );
  }
}

class _SummaryStatChip extends StatelessWidget {
  const _SummaryStatChip({
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final ext = context.qmColors;
    final cs = Theme.of(context).colorScheme;
    return Container(
      constraints: const BoxConstraints(minWidth: 128),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: ext.surfaceContainer,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: ext.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
          ),
          const SizedBox(height: 4),
          Text(
            value,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

class _MiniMetricTile extends StatelessWidget {
  const _MiniMetricTile({
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final ext = context.qmColors;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      decoration: BoxDecoration(
        color: ext.surfaceContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        children: [
          Text(
            value,
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w800,
              color: color,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _PeriodMetricsRow extends StatelessWidget {
  const _PeriodMetricsRow({required this.stats});

  final DataReportPeriodStats stats;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ext = context.qmColors;
    return Row(
      children: [
        Expanded(
          child: _MiniMetricTile(
            label: '共计做题',
            value: '${stats.totalAnswered}',
            color: cs.onSurface,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _MiniMetricTile(
            label: '正确题量',
            value: '${stats.correctCount}',
            color: ext.success,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _MiniMetricTile(
            label: '错误题量',
            value: '${stats.wrongCount}',
            color: cs.error,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _MiniMetricTile(
            label: '正确率',
            value: '${stats.accuracyPercent.round()}%',
            color: cs.primary,
          ),
        ),
      ],
    );
  }
}

class _ProgressRow extends StatelessWidget {
  const _ProgressRow({
    this.rank,
    required this.title,
    required this.trailing,
    required this.ratio,
    required this.color,
  });

  final int? rank;
  final String title;
  final String trailing;
  final double ratio;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              if (rank != null) ...[
                Container(
                  width: 22,
                  height: 22,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: rank! <= 3
                        ? color.withValues(alpha: 0.16)
                        : cs.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(7),
                  ),
                  child: Text(
                    '$rank',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: rank! <= 3 ? color : cs.onSurfaceVariant,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                trailing,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: color,
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: ratio,
              minHeight: 6,
              color: color,
              backgroundColor: color.withValues(alpha: 0.12),
            ),
          ),
        ],
      ),
    );
  }
}

class _ProficiencyRow extends StatelessWidget {
  const _ProficiencyRow({required this.item});

  final DataReportProficiencyItem item;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ext = context.qmColors;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              item.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
            ),
          ),
          const SizedBox(width: 8),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (int i = 1; i <= 5; i++)
                Icon(
                  i <= item.proficiency
                      ? Icons.lightbulb_rounded
                      : Icons.lightbulb_outline_rounded,
                  size: 15,
                  color: i <= item.proficiency
                      ? ext.warning
                      : cs.onSurfaceVariant.withValues(alpha: 0.35),
                ),
            ],
          ),
          const SizedBox(width: 8),
          Text(
            '${item.doneCount}/${item.totalCount}',
            style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

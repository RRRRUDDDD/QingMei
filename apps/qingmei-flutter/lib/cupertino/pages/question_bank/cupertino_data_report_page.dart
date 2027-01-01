import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/controllers/controllers.dart';
import '../../../core/models/models.dart';
import '../../../core/state/app_providers.dart';
import '../../../core/theme/cupertino_theme.dart';
import '../../../core/theme/qingmei_theme.dart' show QingMeiBreakpoints;
import '../../widgets/cupertino_modal.dart';
import '../../widgets/cupertino_state_views.dart';

/// Pure Apple HIG Cupertino Practice Data Report page.
class CupertinoDataReportPage extends ConsumerStatefulWidget {
  const CupertinoDataReportPage({super.key});

  @override
  ConsumerState<CupertinoDataReportPage> createState() =>
      _CupertinoDataReportPageState();
}

class _CupertinoDataReportPageState
    extends ConsumerState<CupertinoDataReportPage> {
  final RequestGenerationGuard _reportGuard = RequestGenerationGuard();
  final RequestGenerationGuard _chapterGuard = RequestGenerationGuard();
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

  @override
  void dispose() {
    _reportGuard.invalidate();
    _chapterGuard.invalidate();
    super.dispose();
  }

  Future<void> _loadReport({DataReportPeriod? period, bool forceLoading = false}) async {
    final token = _reportGuard.next();
    final targetPeriod = period ?? _period;
    final biz = ref.read(activeBusinessTypeProvider);
    setState(() {
      _period = targetPeriod;
      _loading = _overview == null || forceLoading;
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

    await showCupertinoAdaptiveModal<void>(
      context: context,
      title: chapter.title.isEmpty ? '章节报告详情' : chapter.title,
      builder: (ctx) {
        final p = ctx.qmCupertino;
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            return FutureBuilder<DataReportChapterDetail>(
              future: future,
              builder: (ctx, snap) {
                if (snap.connectionState == ConnectionState.waiting) {
                  return const Padding(
                    padding: EdgeInsets.symmetric(vertical: 28),
                    child: Center(child: CupertinoActivityIndicator()),
                  );
                }
                if (snap.hasError || !snap.hasData) {
                  return Text(
                    '加载失败：${snap.error ?? '暂无章节详情'}',
                    style: TextStyle(
                      fontSize: 13.5,
                      color: p.destructive,
                      decoration: TextDecoration.none,
                    ),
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
                          child: _CupertinoMetricBox(
                            label: '章节做题',
                            value: '${d.totalAnswered}',
                            color: p.accent,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _CupertinoMetricBox(
                            label: '掌握程度',
                            value: '${d.masteryPercent.round()}%',
                            color: p.success,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _CupertinoMetricBox(
                            label: '正确率',
                            value: '${d.accuracyPercent.round()}%',
                            color: p.warning,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    CupertinoSlidingSegmentedControl<DataReportPeriod>(
                      groupValue: modalPeriod,
                      children: const {
                        DataReportPeriod.today: Text('今日'),
                        DataReportPeriod.week: Text('本周'),
                        DataReportPeriod.month: Text('本月'),
                      },
                      onValueChanged: (v) {
                        if (v == null) return;
                        setModalState(() {
                          modalPeriod = v;
                          future = ref
                              .read(qingMeiApiProvider)
                              .qbReportChapterDetail(
                                biz,
                                chapter.catalogId,
                                questionTypeId: chapter.questionTypeId,
                                period: v,
                              );
                        });
                      },
                    ),
                    const SizedBox(height: 10),
                    Text(
                      '共计 ${d.periodStats.totalAnswered} 题 · 正确 ${d.periodStats.correctCount} · 错误 ${d.periodStats.wrongCount} · 正确率 ${d.periodStats.accuracyPercent.round()}%',
                      style: TextStyle(
                        fontSize: 13,
                        color: p.secondaryLabel,
                        decoration: TextDecoration.none,
                      ),
                    ),
                    if (d.distributionTop3.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      for (final item in d.distributionTop3)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  item.title,
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    color: p.label,
                                    decoration: TextDecoration.none,
                                  ),
                                ),
                              ),
                              Text(
                                '${item.doneCount}/${item.totalCount} 题',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: p.accent,
                                  decoration: TextDecoration.none,
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ],
                );
              },
            );
          },
        );
      },
      actionsBuilder: (ctx) => [
        CupertinoButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('关闭'),
        ),
        CupertinoButton.filled(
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
          child: const Text('去刷本章'),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<BusinessType>(activeBusinessTypeProvider, (prev, next) {
      if (prev != null && prev != next) {
        _loadReport(forceLoading: true);
      }
    });
    final biz = ref.watch(activeBusinessTypeProvider);

    final p = context.qmCupertino;
    final width = MediaQuery.sizeOf(context).width;
    final isPhone = QingMeiBreakpoints.isPhone(width);
    final pad = isPhone ? 14.0 : 24.0;

    return CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        CupertinoSliverRefreshControl(
          onRefresh: () => _loadReport(period: _period),
        ),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(pad, isPhone ? 12 : 20, pad, 28),
          sliver: SliverList(
            delegate: SliverChildListDelegate([
              CupertinoPageHeader(
                title: '${biz.displayName}刷题数据报告',
                subtitle: _overview != null && _overview!.user.joinedDays > 0
                    ? '坚持备考第 ${_overview!.user.joinedDays} 天'
                    : '趋势统计、掌握度与薄弱章节钻取',
                actions: [
                  CupertinoButton.tinted(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    minimumSize: Size.zero,
                    onPressed: () => context.go('/question-bank'),
                    child: const Text('返回题库', style: TextStyle(fontSize: 13.5)),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              if (_loading && _overview == null)
                const CupertinoLoadingView(message: '正在加载刷题数据报告...')
              else if (_error != null && _overview == null)
                CupertinoErrorView(error: _error!, onRetry: _loadReport)
              else if (_overview != null) ...[
                CupertinoGroupedCard(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        '${_overview!.user.userName.isEmpty ? '备考学员' : _overview!.user.userName}'
                        '${_overview!.user.titleName != null ? ' · ${_overview!.user.titleName}' : ''}',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: p.label,
                          decoration: TextDecoration.none,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: _CupertinoMetricBox(
                              label: '累计做题',
                              value: '${_overview!.user.totalAnswered}',
                              color: p.accent,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: _CupertinoMetricBox(
                              label: '掌握程度',
                              value:
                                  '${_overview!.user.masteryPercent.round()}%',
                              color: p.success,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: _CupertinoMetricBox(
                              label: '正确率',
                              value:
                                  '${_overview!.user.accuracyPercent.round()}%',
                              color: p.warning,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                CupertinoGroupedCard(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      CupertinoSlidingSegmentedControl<DataReportPeriod>(
                        groupValue: _period,
                        children: const {
                          DataReportPeriod.today: Text('今日数据'),
                          DataReportPeriod.week: Text('本周数据'),
                          DataReportPeriod.month: Text('本月数据'),
                        },
                        onValueChanged: (v) {
                          if (v == null) return;
                          HapticFeedback.selectionClick();
                          _loadReport(period: v);
                        },
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: _CupertinoMetricBox(
                              label: '做题',
                              value: '${_overview!.periodStats.totalAnswered}',
                              color: p.label,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: _CupertinoMetricBox(
                              label: '正确',
                              value: '${_overview!.periodStats.correctCount}',
                              color: p.success,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: _CupertinoMetricBox(
                              label: '错误',
                              value: '${_overview!.periodStats.wrongCount}',
                              color: p.destructive,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: _CupertinoMetricBox(
                              label: '正确率',
                              value:
                                  '${_overview!.periodStats.accuracyPercent.round()}%',
                              color: p.accent,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                if (_overview!.distributionTop3.isNotEmpty) ...[
                  CupertinoGroupedCard(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          '薄弱 / 重点分布 TOP3',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: p.label,
                            decoration: TextDecoration.none,
                          ),
                        ),
                        const SizedBox(height: 10),
                        for (final item in _overview!.distributionTop3)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    item.title,
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      color: p.label,
                                      decoration: TextDecoration.none,
                                    ),
                                  ),
                                ),
                                Text(
                                  '${item.doneCount}/${item.totalCount} 题',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    color: p.accent,
                                    decoration: TextDecoration.none,
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                ],
                CupertinoGroupedCard(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        '章节掌握详情与钻取',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: p.label,
                          decoration: TextDecoration.none,
                        ),
                      ),
                      if (_overview!.chapterTabs.isNotEmpty) ...[
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (int i = 0;
                                i < _overview!.chapterTabs.length;
                                i++)
                              CupertinoButton(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 12, vertical: 6),
                                minimumSize: Size.zero,
                                color: _selectedTabIndex == i
                                    ? p.accent
                                    : p.tertiaryFill,
                                onPressed: () {
                                  setState(() => _selectedTabIndex = i);
                                  _loadChapters(
                                      biz, _overview!.chapterTabs[i]);
                                },
                                child: Text(
                                  _overview!.chapterTabs[i].name,
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: _selectedTabIndex == i
                                        ? CupertinoColors.white
                                        : p.label,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ],
                      const SizedBox(height: 12),
                      if (_loadingChapters)
                        const Center(child: CupertinoActivityIndicator())
                      else if (_chapters.isEmpty)
                        Text(
                          '暂无章节数据',
                          style: TextStyle(
                            fontSize: 13,
                            color: p.secondaryLabel,
                            decoration: TextDecoration.none,
                          ),
                        )
                      else
                        for (final ch in _chapters)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        ch.title,
                                        style: TextStyle(
                                          fontSize: 14,
                                          fontWeight: FontWeight.w600,
                                          color: p.label,
                                          decoration: TextDecoration.none,
                                        ),
                                      ),
                                      Text(
                                        '做题 ${ch.totalAnswered} · 掌握 ${ch.masteryPercent.round()}% · 正确率 ${ch.accuracyPercent.round()}%',
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: p.secondaryLabel,
                                          decoration: TextDecoration.none,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                CupertinoButton.tinted(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 10, vertical: 6),
                                  minimumSize: Size.zero,
                                  onPressed: () => _openChapterDetail(ch),
                                  child: const Text('详情',
                                      style: TextStyle(fontSize: 13)),
                                ),
                              ],
                            ),
                          ),
                    ],
                  ),
                ),
              ],
            ]),
          ),
        ),
      ],
    );
  }
}

class _CupertinoMetricBox extends StatelessWidget {
  const _CupertinoMetricBox({
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final p = context.qmCupertino;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
      decoration: BoxDecoration(
        color: p.tertiaryFill,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        children: [
          Text(
            value,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: color,
              decoration: TextDecoration.none,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              color: p.secondaryLabel,
              decoration: TextDecoration.none,
            ),
          ),
        ],
      ),
    );
  }
}

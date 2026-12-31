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
/// - 分段切换（随堂测试 / 分科测试 / 模考大赛 / 每日打卡）
/// - 可选班次/商品 SKU 筛选（`quizSkuList`）
/// - 分页测试卡片展示题量、已完成进度、得分徽章、开放时间窗口，并跳转 `/exercise/:paperId`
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
  String? _selectedSkuId;
  List<QuizSkuOption> _skus = const [];
  int? _exerciseStatus; // 1: 未开始, 2: 进行中, 3: 已结束
  int? _completedStatus; // 0: 未完成, 1: 已完成
  final TextEditingController _searchCtrl = TextEditingController();

  final List<QuizItem> _items = [];
  bool _loading = true;
  bool _loadingMore = false;
  Object? _error;
  int _pageNum = 1;
  bool _hasMore = false;
  int _total = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final biz = ref.read(activeBusinessTypeProvider);
      _loadTypesAndSkus(biz);
      _loadQuizzes(biz, reset: true);
    });
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadTypesAndSkus(BusinessType biz) async {
    try {
      final types = await ref.read(qingMeiApiProvider).quizTypes(biz);
      if (mounted && types.isNotEmpty) {
        setState(() {
          _quizTypes = types;
          if (_selectedTestType == null ||
              !types.any((e) => e.id == _selectedTestType)) {
            _selectedTestType = types.first.id;
          }
        });
      }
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
    } catch (_) {
      // SKU filter is optional.
    }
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
              status: _exerciseStatus?.toString(),
              completion: _completedStatus?.toString(),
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

  void _openQuizPaper(QuizItem item) {
    final targetId =
        (item.paperId != null && item.paperId!.trim().isNotEmpty)
            ? item.paperId!
            : item.id;
    final isCompleted =
        item.questionCount > 0 && item.doneCount >= item.questionCount;
    final params = <String, String>{
      'title': item.title,
      if (item.practiceAnswerId != null && item.practiceAnswerId!.isNotEmpty)
        'recordId': item.practiceAnswerId!,
      if (isCompleted &&
          item.practiceAnswerId != null &&
          item.practiceAnswerId!.isNotEmpty)
        'viewReport': 'true',
    };
    context.push(
      '/exercise/${Uri.encodeComponent(targetId)}?${Uri(queryParameters: params).query}',
    );
  }

  Future<void> _openCheckInCalendar() async {
    final now = DateTime.now();
    final monthStr =
        '${now.year}-${now.month.toString().padLeft(2, '0')}';
    await showAdaptiveDialogOrSheet<void>(
      context: context,
      title: '学习打卡日历（$monthStr）',
      builder: (ctx) {
        return FutureBuilder<List<TaskCalendarDay>>(
          future: ref.read(qingMeiApiProvider).studyTaskCalendar(
                monthStr,
                skuId: _selectedSkuId,
              ),
          builder: (ctx, snap) {
            if (snap.connectionState == ConnectionState.waiting) {
              return const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Center(child: CircularProgressIndicator()),
              );
            }
            if (snap.hasError) {
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: Text('加载打卡日历失败：${snap.error}'),
              );
            }
            final days = snap.data ?? const <TaskCalendarDay>[];
            if (days.isEmpty) {
              return const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Text('本月暂无打卡记录'),
              );
            }
            final cs = Theme.of(ctx).colorScheme;
            final ext = ctx.qmColors;
            return Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final d in days)
                  Container(
                    width: 68,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: d.completedTasks > 0
                          ? ext.successContainer
                          : (d.totalTasks > 0
                              ? cs.primaryContainer.withValues(alpha: 0.45)
                              : ext.surfaceContainer),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          d.date.length >= 10 ? d.date.substring(5) : d.date,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          d.completedTasks > 0
                              ? '已完成 ${d.completedTasks}'
                              : (d.totalTasks > 0 ? '待完成 ${d.totalTasks}' : '无'),
                          style: TextStyle(
                            fontSize: 11,
                            color: d.completedTasks > 0
                                ? ext.success
                                : cs.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            );
          },
        );
      },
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
        });
        _loadTypesAndSkus(next);
        _loadQuizzes(next, reset: true);
      }
    });

    final width = MediaQuery.sizeOf(context).width;
    final isPhone = QingMeiBreakpoints.isPhone(width);
    final hPad = isPhone ? 14.0 : 24.0;

    return RefreshIndicator(
      onRefresh: () async {
        await Future.wait([
          _loadSkus(biz),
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
                                  setState(() => _selectedTestType = qt.id);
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
                            setState(() => _category = next);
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
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      for (final st in const [
                        (null, '全部状态'),
                        (2, '进行中'),
                        (1, '未开始'),
                        (3, '已结束'),
                      ])
                        ChoiceChip(
                          label: Text(st.$2),
                          selected: _exerciseStatus == st.$1,
                          onSelected: (_) {
                            if (_exerciseStatus != st.$1) {
                              setState(() => _exerciseStatus = st.$1);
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
                action: _selectedSkuId != null
                    ? OutlinedButton.icon(
                        onPressed: () {
                          setState(() => _selectedSkuId = null);
                          _loadQuizzes(biz, reset: true);
                        },
                        icon: const Icon(Icons.clear_all_rounded, size: 18),
                        label: const Text('全部班次'),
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
        item.questionCount > 0 && item.doneCount >= item.questionCount;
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
                        '可打卡',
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
                label: Text(isCompleted || item.score != null ? '查看试卷' : '开始测试'),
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

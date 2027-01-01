import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/controllers/controllers.dart';
import '../../core/models/models.dart';
import '../../core/state/app_providers.dart';
import '../../core/theme/qingmei_theme.dart';
import '../../widgets/state_views.dart';

/// Fakao subjective Selected Cases (精选案例) page supporting Comprehensive & Breakdown modes.
class SelectedCasePage extends ConsumerStatefulWidget {
  const SelectedCasePage({super.key});

  @override
  ConsumerState<SelectedCasePage> createState() => _SelectedCasePageState();
}

class _SelectedCasePageState extends ConsumerState<SelectedCasePage> {
  final RequestGenerationGuard _requestGuard = RequestGenerationGuard();
  SelectedCaseMode _mode = SelectedCaseMode.comprehensive;
  List<SelectedCaseCatalogItem> _items = const [];
  bool _loading = false;
  Object? _error;

  final Set<String> _expandedIds = <String>{};
  final Map<String, List<SelectedCaseCatalogItem>> _lazyChildren = {};
  final Set<String> _loadingChildIds = <String>{};

  @override
  void initState() {
    super.initState();
    if (ref.read(activeBusinessTypeProvider) == BusinessType.fakao) {
      _loadCases();
    }
  }

  Future<void> _loadCases() async {
    final token = _requestGuard.next();
    final requestedMode = _mode;
    setState(() {
      _loading = true;
      _error = null;
      _loadingChildIds.clear();
    });
    try {
      final api = ref.read(qingMeiApiProvider);
      final data = await api.qbSelectedCases(requestedMode);
      if (!mounted || !_requestGuard.isCurrent(token)) return;
      setState(() {
        _items = data;
        _loading = false;
        _expandedIds.clear();
        _lazyChildren.clear();
        if (data.isNotEmpty) {
          _expandedIds.add(data.first.id);
        }
      });
    } catch (e) {
      if (!mounted || !_requestGuard.isCurrent(token)) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  Future<void> _toggleExpand(SelectedCaseCatalogItem item) async {
    if (_expandedIds.contains(item.id)) {
      setState(() => _expandedIds.remove(item.id));
      return;
    }

    setState(() => _expandedIds.add(item.id));

    if (item.children.isEmpty && !_lazyChildren.containsKey(item.id)) {
      final token = _requestGuard.current;
      final requestedMode = _mode;
      setState(() => _loadingChildIds.add(item.id));
      try {
        final children = await ref
            .read(qingMeiApiProvider)
            .qbSelectedCases(requestedMode, parentId: item.id);
        if (!mounted ||
            !_requestGuard.isCurrent(token) ||
            _mode != requestedMode) {
          return;
        }
        setState(() {
          _lazyChildren[item.id] = children;
          _loadingChildIds.remove(item.id);
        });
      } catch (_) {
        if (!mounted ||
            !_requestGuard.isCurrent(token) ||
            _mode != requestedMode) {
          return;
        }
        setState(() {
          _lazyChildren[item.id] = const [];
          _loadingChildIds.remove(item.id);
        });
      }
    }
  }

  void _openCaseExercise(SelectedCaseCatalogItem item) {
    final encodedId = Uri.encodeComponent(item.id);
    final encodedTitle = Uri.encodeComponent(item.title);
    final qtId = item.questionTypeId ??
        (_mode == SelectedCaseMode.comprehensive ? '708' : '709');
    context.push(
      '/exercise/$encodedId?title=$encodedTitle&subjective=true&kindId=6&code=6&questionTypeId=${Uri.encodeComponent(qtId)}',
    );
  }

  (int done, int total) _computeProgress(List<SelectedCaseCatalogItem> list) {
    int done = 0;
    int total = 0;
    for (final item in list) {
      done += item.doneCount;
      total += item.totalCount;
    }
    return (done, total);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<BusinessType>(activeBusinessTypeProvider, (prev, next) {
      if (prev != next && next == BusinessType.fakao) {
        _loadCases();
      }
    });
    final biz = ref.watch(activeBusinessTypeProvider);
    if (biz != BusinessType.fakao) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: QingMeiEmptyView(
            icon: Icons.balance_rounded,
            title: '精选案例仅适用于法考主观题',
            subtitle: '当前为法硕模式，可切换至法考查看精选案例，或返回法硕题库刷题。',
            action: Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: () {
                    ref
                        .read(sessionProvider.notifier)
                        .switchBusinessType(BusinessType.fakao);
                  },
                  icon: const Icon(Icons.swap_horiz_rounded, size: 18),
                  label: const Text('切换至法考'),
                ),
                OutlinedButton(
                  onPressed: () => context.go('/question-bank'),
                  child: const Text('返回题库'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final cs = Theme.of(context).colorScheme;
    final ext = context.qmColors;
    final width = MediaQuery.sizeOf(context).width;
    final isPhone = QingMeiBreakpoints.isPhone(width);
    final padH = isPhone ? 14.0 : 24.0;
    final (doneTotal, allTotal) = _computeProgress(_items);
    final overallProgress = allTotal > 0 ? (doneTotal / allTotal).clamp(0.0, 1.0) : 0.0;

    return RefreshIndicator(
      onRefresh: _loadCases,
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverPadding(
            padding: EdgeInsets.fromLTRB(padH, 20, padH, 16),
            sliver: SliverToBoxAdapter(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1040),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      QingMeiPageHeader(
                        title: '精选案例',
                        icon: Icons.balance_rounded,
                        actions: [
                          IconButton.outlined(
                            tooltip: '刷新',
                            onPressed: _loading ? null : _loadCases,
                            icon: const Icon(Icons.refresh_rounded, size: 19),
                          ),
                        ],
                      ),
                      const SizedBox(height: 18),
                      // Mode switch + Overall stats banner
                      QingMeiSectionCard(
                        padding: EdgeInsets.all(isPhone ? 16 : 20),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Wrap(
                              spacing: 12,
                              runSpacing: 12,
                              alignment: WrapAlignment.spaceBetween,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                SegmentedButton<SelectedCaseMode>(
                                  selected: {_mode},
                                  showSelectedIcon: false,
                                  segments: const [
                                    ButtonSegment<SelectedCaseMode>(
                                      value: SelectedCaseMode.comprehensive,
                                      icon: Icon(Icons.article_outlined, size: 18),
                                      label: Text('综合版'),
                                    ),
                                    ButtonSegment<SelectedCaseMode>(
                                      value: SelectedCaseMode.breakdown,
                                      icon: Icon(Icons.account_tree_outlined, size: 18),
                                      label: Text('分拆版'),
                                    ),
                                  ],
                                  onSelectionChanged: (set) {
                                    final next = set.first;
                                    if (next != _mode) {
                                      setState(() => _mode = next);
                                      _loadCases();
                                    }
                                  },
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 6,
                                  ),
                                  decoration: BoxDecoration(
                                    color: cs.primaryContainer.withValues(alpha: 0.7),
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.task_alt_rounded,
                                        size: 16,
                                        color: cs.onPrimaryContainer,
                                      ),
                                      const SizedBox(width: 6),
                                      Text(
                                        '已练 $doneTotal / $allTotal 题',
                                        style: TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w600,
                                          color: cs.onPrimaryContainer,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            if (allTotal > 0) ...[
                              const SizedBox(height: 12),
                              ClipRRect(
                                borderRadius: BorderRadius.circular(6),
                                child: LinearProgressIndicator(
                                  value: overallProgress,
                                  minHeight: 7,
                                  backgroundColor: ext.surfaceContainerHigh,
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
          ),
          if (_loading)
            const SliverFillRemaining(
              hasScrollBody: false,
              child: QingMeiLoadingView(message: '加载中...'),
            )
          else if (_error != null)
            SliverFillRemaining(
              hasScrollBody: false,
              child: QingMeiErrorView(error: _error!, onRetry: _loadCases),
            )
          else if (_items.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: QingMeiEmptyView(
                icon: Icons.balance_outlined,
                title: '暂无精选案例',
                action: OutlinedButton.icon(
                  onPressed: _loadCases,
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  label: const Text('刷新'),
                ),
              ),
            )
          else
            SliverPadding(
              padding: EdgeInsets.fromLTRB(padH, 0, padH, 28),
              sliver: SliverToBoxAdapter(
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1040),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final item in _items) ...[
                          _buildCaseTreeCard(context, item, depth: 0),
                          const SizedBox(height: 12),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildCaseTreeCard(
    BuildContext context,
    SelectedCaseCatalogItem item, {
    required int depth,
  }) {
    final cs = Theme.of(context).colorScheme;
    final ext = context.qmColors;
    final children = item.children.isNotEmpty
        ? item.children
        : (_lazyChildren[item.id] ?? const <SelectedCaseCatalogItem>[]);
    final isExpanded = _expandedIds.contains(item.id);
    final isLoadingChildren = _loadingChildIds.contains(item.id);
    final hasKnownChildren = children.isNotEmpty || (depth == 0 && !_lazyChildren.containsKey(item.id));
    final progress = item.totalCount > 0
        ? (item.doneCount / item.totalCount).clamp(0.0, 1.0)
        : 0.0;
    final percentText = '${(progress * 100).round()}%';

    if (depth > 0) {
      return Padding(
        padding: EdgeInsets.only(left: depth == 1 ? 12 : 20, top: 8),
        child: Container(
          decoration: BoxDecoration(
            color: ext.surfacePaper,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: ext.borderSubtle),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: () => _openCaseExercise(item),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  child: Row(
                    children: [
                      if (children.isNotEmpty)
                        InkWell(
                          onTap: () => _toggleExpand(item),
                          borderRadius: BorderRadius.circular(10),
                          child: Padding(
                            padding: const EdgeInsets.all(4),
                            child: Icon(
                              isExpanded
                                  ? Icons.keyboard_arrow_down_rounded
                                  : Icons.keyboard_arrow_right_rounded,
                              size: 20,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        )
                      else
                        Icon(
                          item.doneCount >= item.totalCount && item.totalCount > 0
                              ? Icons.check_circle_rounded
                              : Icons.description_outlined,
                          size: 18,
                          color: item.doneCount >= item.totalCount && item.totalCount > 0
                              ? ext.success
                              : cs.primary,
                        ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              item.title,
                              style: Theme.of(context)
                                  .textTheme
                                  .bodyMedium
                                  ?.copyWith(fontWeight: FontWeight.w600),
                            ),
                            const SizedBox(height: 6),
                            Row(
                              children: [
                                Expanded(
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(4),
                                    child: LinearProgressIndicator(
                                      value: progress,
                                      minHeight: 5,
                                      backgroundColor: ext.surfaceContainerHigh,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Text(
                                  '${item.doneCount}/${item.totalCount}',
                                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                                        color: cs.onSurfaceVariant,
                                        fontFeatures: const [FontFeature.tabularFigures()],
                                      ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      FilledButton.tonalIcon(
                        onPressed: () => _openCaseExercise(item),
                        icon: const Icon(Icons.edit_note_rounded, size: 17),
                        label: const Text('刷题'),
                        style: FilledButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (isExpanded && children.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 0, 10, 10),
                  child: Column(
                    children: [
                      for (final sub in children)
                        _buildCaseTreeCard(context, sub, depth: depth + 1),
                    ],
                  ),
                ),
            ],
          ),
        ),
      );
    }

    return QingMeiSectionCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(20),
            onTap: hasKnownChildren
                ? () => _toggleExpand(item)
                : () => _openCaseExercise(item),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 38,
                        height: 38,
                        decoration: BoxDecoration(
                          color: cs.primaryContainer,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Icon(
                          _mode == SelectedCaseMode.comprehensive
                              ? Icons.menu_book_rounded
                              : Icons.view_agenda_outlined,
                          size: 20,
                          color: cs.onPrimaryContainer,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              item.title,
                              style: Theme.of(context)
                                  .textTheme
                                  .titleMedium
                                  ?.copyWith(fontWeight: FontWeight.w700),
                            ),
                            const SizedBox(height: 6),
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: ext.surfaceContainer,
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Text(
                                    '进度 ${item.doneCount} / ${item.totalCount} ($percentText)',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: cs.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                                if (children.isNotEmpty)
                                  Text(
                                    '${children.length} 个子专题',
                                    style: Theme.of(context)
                                        .textTheme
                                        .labelSmall
                                        ?.copyWith(color: cs.onSurfaceVariant),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      if (hasKnownChildren)
                        Icon(
                          isExpanded
                              ? Icons.expand_less_rounded
                              : Icons.expand_more_rounded,
                          color: cs.onSurfaceVariant,
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(5),
                          child: LinearProgressIndicator(
                            value: progress,
                            minHeight: 6,
                            backgroundColor: ext.surfaceContainerHigh,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      FilledButton.tonalIcon(
                        onPressed: () => _openCaseExercise(item),
                        icon: const Icon(Icons.play_arrow_rounded, size: 18),
                        label: const Text('开始作答'),
                        style: FilledButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          if (isExpanded && isLoadingChildren)
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Row(
                children: [
                  SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  SizedBox(width: 8),
                  Text('加载中...', style: TextStyle(fontSize: 12.5)),
                ],
              ),
            )
          else if (isExpanded && children.isNotEmpty) ...[
            Divider(color: ext.borderSubtle, height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 14, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final child in children)
                    _buildCaseTreeCard(context, child, depth: depth + 1),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

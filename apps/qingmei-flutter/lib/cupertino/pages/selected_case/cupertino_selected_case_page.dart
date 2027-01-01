import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/controllers/controllers.dart';
import '../../../core/models/models.dart';
import '../../../core/state/app_providers.dart';
import '../../../core/theme/cupertino_theme.dart';
import '../../../core/theme/qingmei_theme.dart' show QingMeiBreakpoints;
import '../../widgets/cupertino_state_views.dart';

/// Pure Apple HIG Selected Case (法考主观题精选案例) page with Fashuo guard and lazy children.
class CupertinoSelectedCasePage extends ConsumerStatefulWidget {
  const CupertinoSelectedCasePage({super.key});

  @override
  ConsumerState<CupertinoSelectedCasePage> createState() =>
      _CupertinoSelectedCasePageState();
}

class _CupertinoSelectedCasePageState
    extends ConsumerState<CupertinoSelectedCasePage> {
  final RequestGenerationGuard _requestGuard = RequestGenerationGuard();
  SelectedCaseMode _mode = SelectedCaseMode.comprehensive;
  bool _loading = false;
  Object? _error;
  List<SelectedCaseCatalogItem> _items = const [];
  final Set<String> _expandedIds = <String>{};
  final Map<String, List<SelectedCaseCatalogItem>> _lazyChildren = {};
  final Set<String> _loadingChildIds = <String>{};

  @override
  void initState() {
    super.initState();
    if (ref.read(activeBusinessTypeProvider) == BusinessType.fakao) {
      Future.microtask(_load);
    }
  }

  @override
  void dispose() {
    _requestGuard.invalidate();
    super.dispose();
  }

  Future<void> _load() async {
    final token = _requestGuard.next();
    final requestedMode = _mode;
    setState(() {
      _loading = true;
      _error = null;
      _loadingChildIds.clear();
    });
    try {
      final list =
          await ref.read(qingMeiApiProvider).qbSelectedCases(requestedMode);
      if (!mounted || !_requestGuard.isCurrent(token)) return;
      setState(() {
        _items = list;
        _loading = false;
        _expandedIds.clear();
        _lazyChildren.clear();
        if (list.isNotEmpty) {
          _expandedIds.add(list.first.id);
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

  void _openCase(SelectedCaseCatalogItem item) {
    final qtId = (item.questionTypeId != null && item.questionTypeId!.isNotEmpty)
        ? item.questionTypeId!
        : (_mode == SelectedCaseMode.comprehensive ? '708' : '709');
    final params = <String, String>{
      'title': item.title,
      'subjective': 'true',
      'kindId': '6',
      'code': '6',
      'questionTypeId': qtId,
    };
    context.push(
      '/exercise/${Uri.encodeComponent(item.id)}?${Uri(queryParameters: params).query}',
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<BusinessType>(activeBusinessTypeProvider, (prev, next) {
      if (prev != next && next == BusinessType.fakao) {
        _load();
      }
    });
    final biz = ref.watch(activeBusinessTypeProvider);
    if (biz != BusinessType.fakao) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CupertinoEmptyView(
                icon: CupertinoIcons.briefcase,
                title: '精选案例仅适用于法考主观题',
                subtitle: '当前为法硕模式，可切换至法考查看精选案例，或返回法硕题库刷题。',
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                children: [
                  CupertinoButton.filled(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
                    onPressed: () {
                      ref
                          .read(sessionProvider.notifier)
                          .switchBusinessType(BusinessType.fakao);
                    },
                    child: const Text('切换至法考', style: TextStyle(fontSize: 14)),
                  ),
                  CupertinoButton.tinted(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
                    onPressed: () => context.go('/question-bank'),
                    child: const Text('返回题库', style: TextStyle(fontSize: 14)),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    }

    final p = context.qmCupertino;
    final width = MediaQuery.sizeOf(context).width;
    final isPhone = QingMeiBreakpoints.isPhone(width);
    final padH = isPhone ? 16.0 : 28.0;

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
                  title: '精选案例',
                  subtitle: '法考主观题综合案例与分步拆解训练',
                  leadingIcon: CupertinoIcons.briefcase_fill,
                ),
                const SizedBox(height: 14),
              ],
              CupertinoSlidingSegmentedControl<SelectedCaseMode>(
                groupValue: _mode,
                children: const {
                  SelectedCaseMode.comprehensive: Padding(
                    padding: EdgeInsets.symmetric(vertical: 6),
                    child: Text('综合案例', style: TextStyle(fontSize: 13.5)),
                  ),
                  SelectedCaseMode.breakdown: Padding(
                    padding: EdgeInsets.symmetric(vertical: 6),
                    child: Text('案例拆解', style: TextStyle(fontSize: 13.5)),
                  ),
                },
                onValueChanged: (v) {
                  if (v == null || v == _mode) return;
                  HapticFeedback.selectionClick();
                  setState(() => _mode = v);
                  _load();
                },
              ),
              const SizedBox(height: 16),
              if (_loading)
                const CupertinoLoadingView()
              else if (_error != null)
                CupertinoErrorView(error: _error!, onRetry: _load)
              else if (_items.isEmpty)
                const CupertinoEmptyView(
                  icon: CupertinoIcons.briefcase,
                  title: '暂无精选案例',
                )
              else
                for (final item in _items) _buildCaseGroupCard(item, p),
            ]),
          ),
        ),
      ],
    );
  }

  Widget _buildCaseGroupCard(
    SelectedCaseCatalogItem item,
    QingMeiCupertinoPalette p,
  ) {
    final expanded = _expandedIds.contains(item.id);
    final loadingChildren = _loadingChildIds.contains(item.id);
    final children = item.children.isNotEmpty
        ? item.children
        : (_lazyChildren[item.id] ?? const <SelectedCaseCatalogItem>[]);

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: CupertinoGroupedCard(
        padding: EdgeInsets.zero,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _toggleExpand(item),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            item.title,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: p.label,
                              decoration: TextDecoration.none,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            '已完成 ${item.doneCount}/${item.totalCount} 题',
                            style: TextStyle(
                              fontSize: 12.5,
                              color: p.secondaryLabel,
                              decoration: TextDecoration.none,
                            ),
                          ),
                        ],
                      ),
                    ),
                    CupertinoButton.tinted(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      minimumSize: Size.zero,
                      onPressed: () => _openCase(item),
                      child: const Text('开始', style: TextStyle(fontSize: 12.5)),
                    ),
                    const SizedBox(width: 6),
                    Icon(
                      expanded
                          ? CupertinoIcons.chevron_up
                          : CupertinoIcons.chevron_down,
                      size: 16,
                      color: p.secondaryLabel,
                    ),
                  ],
                ),
              ),
            ),
            if (expanded) ...[
              Container(
                height: QingMeiCupertinoMetrics.hairline,
                color: p.separator,
              ),
              if (loadingChildren)
                const Padding(
                  padding: EdgeInsets.all(14),
                  child: Center(child: CupertinoActivityIndicator()),
                )
              else if (children.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(
                    '点击右上角「开始」直接练习本专题',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: p.secondaryLabel,
                      decoration: TextDecoration.none,
                    ),
                  ),
                )
              else
                for (final child in children)
                  CupertinoListTile.notched(
                    title: Text(
                      child.title,
                      style: const TextStyle(fontSize: 14.5),
                    ),
                    subtitle: Text('${child.doneCount}/${child.totalCount} 题'),
                    trailing: const CupertinoListTileChevron(),
                    onTap: () => _openCase(child),
                  ),
            ],
          ],
        ),
      ),
    );
  }
}

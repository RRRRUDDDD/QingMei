import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/models/models.dart';
import '../../../core/state/app_providers.dart';
import '../../../core/theme/cupertino_theme.dart';
import '../../../core/theme/qingmei_theme.dart' show QingMeiBreakpoints;
import '../../widgets/cupertino_state_views.dart';

/// Pure Apple HIG Selected Case (主观题精选案例) page.
class CupertinoSelectedCasePage extends ConsumerStatefulWidget {
  const CupertinoSelectedCasePage({super.key});

  @override
  ConsumerState<CupertinoSelectedCasePage> createState() =>
      _CupertinoSelectedCasePageState();
}

class _CupertinoSelectedCasePageState
    extends ConsumerState<CupertinoSelectedCasePage> {
  SelectedCaseMode _mode = SelectedCaseMode.comprehensive;
  bool _loading = true;
  Object? _error;
  List<SelectedCaseCatalogItem> _items = const [];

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
      final list =
          await ref.read(qingMeiApiProvider).qbSelectedCases(_mode);
      if (!mounted) return;
      setState(() {
        _items = list;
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

  void _openCase(SelectedCaseCatalogItem item) {
    final params = <String, String>{
      'title': item.title,
      'subjective': 'true',
      if (item.questionTypeId != null && item.questionTypeId!.isNotEmpty)
        'questionTypeId': item.questionTypeId!,
    };
    context.push(
      '/exercise/${Uri.encodeComponent(item.id)}?${Uri(queryParameters: params).query}',
    );
  }

  @override
  Widget build(BuildContext context) {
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
                for (final item in _items) ...[
                  if (item.children.isNotEmpty) ...[
                    CupertinoSectionHeader(
                      title: '${item.title}（${item.doneCount}/${item.totalCount}）',
                    ),
                    CupertinoListSection.insetGrouped(
                      margin: const EdgeInsets.only(bottom: 16),
                      backgroundColor: CupertinoColors.transparent,
                      children: [
                        for (final child in item.children)
                          CupertinoListTile.notched(
                            title: Text(
                              child.title,
                              style: const TextStyle(fontSize: 14.5),
                            ),
                            subtitle:
                                Text('${child.doneCount}/${child.totalCount} 题'),
                            trailing: const CupertinoListTileChevron(),
                            onTap: () => _openCase(child),
                          ),
                      ],
                    ),
                  ] else
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: CupertinoGroupedCard(
                        padding: const EdgeInsets.all(14),
                        onTap: () => _openCase(item),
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
                            const CupertinoListTileChevron(),
                          ],
                        ),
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

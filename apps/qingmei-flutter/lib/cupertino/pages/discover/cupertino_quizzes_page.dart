import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/models/models.dart';
import '../../../core/state/app_providers.dart';
import '../../../core/theme/cupertino_theme.dart';
import '../../../core/theme/qingmei_theme.dart' show QingMeiBreakpoints;
import '../../widgets/cupertino_state_views.dart';

/// Pure Apple HIG Learning Effect Quizzes (效果测试 / 模考 / 打卡) page.
class CupertinoQuizzesPage extends ConsumerStatefulWidget {
  const CupertinoQuizzesPage({super.key});

  @override
  ConsumerState<CupertinoQuizzesPage> createState() =>
      _CupertinoQuizzesPageState();
}

class _CupertinoQuizzesPageState extends ConsumerState<CupertinoQuizzesPage> {
  BusinessType? _loadedBiz;
  QuizCategory _category = QuizCategory.classroom;
  List<QuizSkuOption> _skus = const [];
  String? _selectedSkuId;
  final List<QuizItem> _items = [];
  bool _loading = true;
  Object? _error;
  int _pageNum = 1;
  bool _hasMore = false;

  @override
  void initState() {
    super.initState();
    Future.microtask(_loadAll);
  }

  Future<void> _loadAll() async {
    final biz = ref.read(activeBusinessTypeProvider);
    _loadedBiz = biz;
    try {
      final skus = await ref.read(qingMeiApiProvider).quizSkuList(biz);
      if (mounted) setState(() => _skus = skus);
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
              if (!isPhone) ...[
                const CupertinoPageHeader(
                  title: '效果测试',
                  subtitle: '随堂测试、分科测试、模考大赛与每日打卡',
                  leadingIcon: CupertinoIcons.checkmark_shield_fill,
                ),
                const SizedBox(height: 14),
              ],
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
                  setState(() => _category = c);
                  _load(reset: true);
                },
              ),
              if (_skus.isNotEmpty) ...[
                const SizedBox(height: 10),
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
                            '${item.doneCount}/${item.questionCount} 题',
                            if (item.score != null)
                              '得分 ${item.score!.toStringAsFixed(1)}',
                            if (item.status.isNotEmpty) item.status,
                          ].join(' · '),
                        ),
                        trailing: const CupertinoListTileChevron(),
                        onTap: () {
                          final pid = item.paperId?.isNotEmpty == true
                              ? item.paperId!
                              : item.id;
                          context.push(
                            '/exercise/${Uri.encodeComponent(pid)}?title=${Uri.encodeComponent(item.title)}',
                          );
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

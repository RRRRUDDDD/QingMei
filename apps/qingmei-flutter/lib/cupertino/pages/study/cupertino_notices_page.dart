import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/controllers/controllers.dart';
import '../../../core/models/models.dart';
import '../../../core/state/app_providers.dart';
import '../../../core/theme/cupertino_theme.dart';
import '../../../core/theme/qingmei_theme.dart' show QingMeiBreakpoints;
import '../../../core/utils/formatters.dart';
import '../../widgets/cupertino_modal.dart';
import '../../widgets/cupertino_rich_content.dart';
import '../../widgets/cupertino_state_views.dart';
import '../../widgets/cupertino_toast.dart';

/// Pure Apple HIG Notifications page with server notice groups, expandable previews,
/// unread indicators, and mark-all-read action.
class CupertinoNoticesPage extends ConsumerStatefulWidget {
  const CupertinoNoticesPage({super.key});

  @override
  ConsumerState<CupertinoNoticesPage> createState() =>
      _CupertinoNoticesPageState();
}

class _CupertinoNoticesPageState extends ConsumerState<CupertinoNoticesPage> {
  final PaginatedListController<NoticeItem> _listCtrl =
      PaginatedListController<NoticeItem>();
  final Set<String> _expandedIds = <String>{};
  List<NoticeGroupSummary> _serverGroups = const [];
  String? _selectedGroupId;
  bool _markingAll = false;

  @override
  void initState() {
    super.initState();
    Future.microtask(() {
      _loadGroups();
      _load(reset: true);
    });
  }

  @override
  void dispose() {
    _listCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadGroups() async {
    try {
      final groups = await ref.read(qingMeiApiProvider).studyNoticeGroups();
      if (!mounted) return;
      setState(() => _serverGroups = groups);
    } catch (_) {}
  }

  Future<void> _load({required bool reset}) async {
    final groupId = _selectedGroupId;
    await _listCtrl.load(
      reset: reset,
      fetcher: (next) => ref.read(qingMeiApiProvider).studyNoticesList(
            groupId: groupId,
            pageNum: next,
            pageSize: 20,
          ),
      onLoadMoreError: (e) {
        if (mounted) showCupertinoToast(context, '加载更多失败：$e', isError: true);
      },
    );
  }

  Future<void> _markAllRead() async {
    setState(() => _markingAll = true);
    try {
      await ref.read(qingMeiApiProvider).studyNoticesMarkAllRead();
      if (!mounted) return;
      _listCtrl.updateItems(
        (cur) => [
          for (final n in cur)
            NoticeItem(
              id: n.id,
              groupType: n.groupType,
              title: n.title,
              contentHtml: n.contentHtml,
              createdAt: n.createdAt,
              isRead: true,
            ),
        ],
      );
      setState(() => _markingAll = false);
      showCupertinoToast(context, '已全部标为已读');
    } catch (e) {
      if (!mounted) return;
      setState(() => _markingAll = false);
      showCupertinoToast(context, '操作失败：$e', isError: true);
    }
  }

  void _openNoticeDetail(NoticeItem item) {
    showCupertinoAdaptiveModal<void>(
      context: context,
      title: item.title,
      builder: (ctx) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (item.createdAt.isNotEmpty) ...[
            Text(
              formatTimestamp(item.createdAt),
              style: TextStyle(
                fontSize: 12.5,
                color: ctx.qmCupertino.secondaryLabel,
                decoration: TextDecoration.none,
              ),
            ),
            const SizedBox(height: 10),
          ],
          CupertinoRichHtmlView(
            html: item.contentHtml.isNotEmpty ? item.contentHtml : item.title,
            fontSize: 14.5,
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.qmCupertino;
    final width = MediaQuery.sizeOf(context).width;
    final isPhone = QingMeiBreakpoints.isPhone(width);
    final padH = isPhone ? 16.0 : 28.0;

    return ListenableBuilder(
      listenable: _listCtrl,
      builder: (context, _) {
        final state = _listCtrl.state;
        final unreadCount = state.items.where((n) => !n.isRead).length;
        return CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            CupertinoSliverRefreshControl(
              onRefresh: () async {
                await Future.wait([_loadGroups(), _load(reset: true)]);
              },
            ),
            SliverPadding(
              padding: EdgeInsets.fromLTRB(padH, isPhone ? 12 : 22, padH, 0),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (!isPhone) ...[
                      CupertinoPageHeader(
                        title: '通知',
                        subtitle:
                            unreadCount > 0 ? '$unreadCount 条未读通知' : '全部通知已读',
                        leadingIcon: CupertinoIcons.bell_fill,
                        actions: [
                          if (unreadCount > 0)
                            CupertinoButton.tinted(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 7,
                              ),
                              minimumSize: Size.zero,
                              onPressed: _markingAll ? null : _markAllRead,
                              child: Text(
                                _markingAll ? '处理中...' : '全部已读',
                                style: const TextStyle(fontSize: 13.5),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 14),
                    ] else if (unreadCount > 0) ...[
                      Align(
                        alignment: Alignment.centerRight,
                        child: CupertinoButton(
                          padding: EdgeInsets.zero,
                          minimumSize: Size.zero,
                          onPressed: _markingAll ? null : _markAllRead,
                          child: const Text('全部已读',
                              style: TextStyle(fontSize: 13.5)),
                        ),
                      ),
                      const SizedBox(height: 8),
                    ],
                    if (_serverGroups.isNotEmpty) ...[
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            _groupPill('全部通知', _selectedGroupId == null, () {
                              if (_selectedGroupId != null) {
                                setState(() => _selectedGroupId = null);
                                _load(reset: true);
                              }
                            }, p),
                            const SizedBox(width: 8),
                            for (final g in _serverGroups) ...[
                              _groupPill(
                                g.unreadCount > 0
                                    ? '${g.title} (${g.unreadCount})'
                                    : g.title,
                                _selectedGroupId == g.groupId,
                                () {
                                  setState(() => _selectedGroupId = g.groupId);
                                  _load(reset: true);
                                },
                                p,
                              ),
                              const SizedBox(width: 8),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                    ],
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
                  icon: CupertinoIcons.bell,
                  title: '暂无通知消息',
                ),
              )
            else
              SliverPadding(
                padding: EdgeInsets.fromLTRB(padH, 0, padH, 32),
                sliver: SliverList.builder(
                  itemCount: state.items.length + (state.hasMore ? 1 : 0),
                  itemBuilder: (ctx, idx) {
                    if (idx == state.items.length) {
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
                    final item = state.items[idx];
                    final expanded = _expandedIds.contains(item.id);
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: CupertinoGroupedCard(
                        padding: const EdgeInsets.all(14),
                        onTap: () => setState(() {
                          if (!_expandedIds.remove(item.id)) {
                            _expandedIds.add(item.id);
                          }
                        }),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Container(
                                  width: 8,
                                  height: 8,
                                  decoration: BoxDecoration(
                                    color: item.isRead
                                        ? CupertinoColors.transparent
                                        : p.accent,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    item.title,
                                    maxLines: expanded ? 4 : 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 14.5,
                                      fontWeight: item.isRead
                                          ? FontWeight.w400
                                          : FontWeight.w600,
                                      color: p.label,
                                      decoration: TextDecoration.none,
                                    ),
                                  ),
                                ),
                                CupertinoButton(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                  ),
                                  minimumSize: Size.zero,
                                  onPressed: () => _openNoticeDetail(item),
                                  child: const Text(
                                    '详情',
                                    style: TextStyle(fontSize: 12.5),
                                  ),
                                ),
                              ],
                            ),
                            if (item.createdAt.isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Padding(
                                padding: const EdgeInsets.only(left: 16),
                                child: Text(
                                  formatTimestamp(item.createdAt),
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: p.secondaryLabel,
                                    decoration: TextDecoration.none,
                                  ),
                                ),
                              ),
                            ],
                            if (expanded &&
                                item.contentHtml.trim().isNotEmpty) ...[
                              const SizedBox(height: 10),
                              Padding(
                                padding: const EdgeInsets.only(left: 16),
                                child: CupertinoRichHtmlView(
                                  html: item.contentHtml,
                                  fontSize: 13.5,
                                ),
                              ),
                            ],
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

  Widget _groupPill(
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
            fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
            color: selected ? CupertinoColors.white : p.label,
            decoration: TextDecoration.none,
          ),
        ),
      ),
    );
  }
}

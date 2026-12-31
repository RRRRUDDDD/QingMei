import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/models.dart';
import '../../../core/state/app_providers.dart';
import '../../../core/theme/cupertino_theme.dart';
import '../../../core/theme/qingmei_theme.dart' show QingMeiBreakpoints;
import '../../../core/utils/formatters.dart';
import '../../widgets/cupertino_modal.dart';
import '../../widgets/cupertino_rich_content.dart';
import '../../widgets/cupertino_state_views.dart';
import '../../widgets/cupertino_toast.dart';

/// Pure Apple HIG Notifications page with unread blue dots and mark-all-read action.
class CupertinoNoticesPage extends ConsumerStatefulWidget {
  const CupertinoNoticesPage({super.key});

  @override
  ConsumerState<CupertinoNoticesPage> createState() =>
      _CupertinoNoticesPageState();
}

class _CupertinoNoticesPageState extends ConsumerState<CupertinoNoticesPage> {
  final List<NoticeItem> _notices = [];
  bool _loading = true;
  Object? _error;
  int _pageNum = 1;
  bool _hasMore = false;
  bool _markingAll = false;

  @override
  void initState() {
    super.initState();
    Future.microtask(() => _load(reset: true));
  }

  int get _unreadCount => _notices.where((n) => !n.isRead).length;

  Future<void> _load({required bool reset}) async {
    if (reset) {
      setState(() {
        _loading = true;
        _error = null;
        _pageNum = 1;
      });
    }
    try {
      final next = reset ? 1 : _pageNum + 1;
      final res = await ref
          .read(qingMeiApiProvider)
          .studyNoticesList(pageNum: next, pageSize: 20);
      if (!mounted) return;
      setState(() {
        if (reset) _notices.clear();
        _notices.addAll(res.records);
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

  Future<void> _markAllRead() async {
    setState(() => _markingAll = true);
    try {
      await ref.read(qingMeiApiProvider).studyNoticesMarkAllRead();
      if (!mounted) return;
      setState(() {
        for (int i = 0; i < _notices.length; i++) {
          final n = _notices[i];
          _notices[i] = NoticeItem(
            id: n.id,
            groupType: n.groupType,
            title: n.title,
            contentHtml: n.contentHtml,
            createdAt: n.createdAt,
            isRead: true,
          );
        }
        _markingAll = false;
      });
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

    return CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        CupertinoSliverRefreshControl(onRefresh: () => _load(reset: true)),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(padH, isPhone ? 12 : 22, padH, 32),
          sliver: SliverList(
            delegate: SliverChildListDelegate([
              if (!isPhone) ...[
                CupertinoPageHeader(
                  title: '通知',
                  subtitle: _unreadCount > 0 ? '$_unreadCount 条未读通知' : '全部通知已读',
                  leadingIcon: CupertinoIcons.bell_fill,
                  actions: [
                    if (_unreadCount > 0)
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
                const SizedBox(height: 16),
              ] else if (_unreadCount > 0) ...[
                Align(
                  alignment: Alignment.centerRight,
                  child: CupertinoButton(
                    padding: EdgeInsets.zero,
                    minimumSize: Size.zero,
                    onPressed: _markingAll ? null : _markAllRead,
                    child: const Text('全部已读', style: TextStyle(fontSize: 13.5)),
                  ),
                ),
                const SizedBox(height: 8),
              ],
              if (_loading)
                const CupertinoLoadingView()
              else if (_error != null)
                CupertinoErrorView(
                  error: _error!,
                  onRetry: () => _load(reset: true),
                )
              else if (_notices.isEmpty)
                const CupertinoEmptyView(
                  icon: CupertinoIcons.bell,
                  title: '暂无通知消息',
                )
              else ...[
                CupertinoListSection.insetGrouped(
                  margin: EdgeInsets.zero,
                  backgroundColor: CupertinoColors.transparent,
                  children: [
                    for (final item in _notices)
                      CupertinoListTile.notched(
                        leading: Container(
                          width: 9,
                          height: 9,
                          decoration: BoxDecoration(
                            color: item.isRead
                                ? CupertinoColors.transparent
                                : p.accent,
                            shape: BoxShape.circle,
                          ),
                        ),
                        title: Text(
                          item.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: item.isRead
                                ? FontWeight.w400
                                : FontWeight.w600,
                          ),
                        ),
                        subtitle: item.createdAt.isNotEmpty
                            ? Text(formatTimestamp(item.createdAt))
                            : null,
                        trailing: const CupertinoListTileChevron(),
                        onTap: () => _openNoticeDetail(item),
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
}

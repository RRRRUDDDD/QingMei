import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/models.dart';
import '../../core/state/app_providers.dart';
import '../../core/theme/qingmei_theme.dart';
import '../../core/utils/formatters.dart';
import '../../widgets/adaptive_modal.dart';
import '../../widgets/rich_content.dart';
import '../../widgets/state_views.dart';

/// 我的通知页：
/// - 支持分页拉取通知、一键“全部已读”
/// - 展示未读红点、分类标签（系统通知 / 模考大赛 / 其他）与格式化时间
/// - 点击展开正文或弹窗查看完整富文本详情
class NoticesPage extends ConsumerStatefulWidget {
  const NoticesPage({super.key});

  @override
  ConsumerState<NoticesPage> createState() => _NoticesPageState();
}

class _NoticesPageState extends ConsumerState<NoticesPage> {
  static const int _pageSize = 20;

  final List<NoticeItem> _notices = [];
  final Set<String> _expandedIds = <String>{};
  List<NoticeGroupSummary> _serverGroups = const [];
  String? _selectedGroupId;
  NoticeGroupType? _groupFilter;

  bool _loading = true;
  bool _loadingMore = false;
  bool _markingAll = false;
  Object? _error;
  int _pageNum = 1;
  bool _hasMore = false;

  @override
  void initState() {
    super.initState();
    _loadGroups();
    _loadNotices(reset: true);
  }

  Future<void> _loadGroups() async {
    try {
      final groups = await ref.read(qingMeiApiProvider).studyNoticeGroups();
      if (!mounted) return;
      setState(() => _serverGroups = groups);
    } catch (_) {}
  }

  Future<void> _loadNotices({required bool reset}) async {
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
      final res = await ref.read(qingMeiApiProvider).studyNoticesList(
            groupId: _selectedGroupId,
            pageNum: targetPage,
            pageSize: _pageSize,
          );
      if (!mounted) return;
      setState(() {
        if (reset) {
          _notices
            ..clear()
            ..addAll(res.records);
        } else {
          _notices.addAll(res.records);
        }
        _pageNum = res.pageNum;
        _hasMore = res.hasMore;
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

  Future<void> _markAllRead() async {
    setState(() => _markingAll = true);
    try {
      await ref.read(qingMeiApiProvider).studyNoticesMarkAllRead();
      if (!mounted) return;
      setState(() {
        for (int i = 0; i < _notices.length; i++) {
          final n = _notices[i];
          if (!n.isRead) {
            _notices[i] = NoticeItem(
              id: n.id,
              groupType: n.groupType,
              title: n.title,
              contentHtml: n.contentHtml,
              createdAt: n.createdAt,
              isRead: true,
            );
          }
        }
        _markingAll = false;
      });
      showQingMeiSnackBar(context, '已全部标为已读');
    } catch (e) {
      if (!mounted) return;
      setState(() => _markingAll = false);
      showQingMeiSnackBar(context, '操作失败：$e', isError: true);
    }
  }

  int get _unreadCount => _notices.where((e) => !e.isRead).length;

  List<NoticeItem> get _filteredNotices {
    if (_groupFilter == null) return _notices;
    return _notices.where((e) => e.groupType == _groupFilter).toList();
  }

  String _groupLabel(NoticeGroupType group) {
    switch (group) {
      case NoticeGroupType.system:
        return '系统通知';
      case NoticeGroupType.mockContest:
        return '模考大赛';
      case NoticeGroupType.other:
        return '其他';
    }
  }

  Future<void> _openNoticeModal(NoticeItem item, double fontScale) async {
    final timeText = formatTimestamp(item.createdAt);
    await showAdaptiveDialogOrSheet<void>(
      context: context,
      title: item.title,
      builder: (ctx) {
        final cs = Theme.of(ctx).colorScheme;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                _NoticeGroupTag(
                  groupType: item.groupType,
                  label: _groupLabel(item.groupType),
                ),
                if (timeText.isNotEmpty)
                  Text(
                    timeText,
                    style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            RichHtmlView(
              html: item.contentHtml.trim().isNotEmpty
                  ? item.contentHtml
                  : '<p>暂无正文</p>',
              fontSize: 15 * fontScale,
            ),
          ],
        );
      },
      actionsBuilder: (ctx) => [
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('关闭'),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final fontScale = ref.watch(preferencesProvider).fontScale;
    final width = MediaQuery.sizeOf(context).width;
    final isPhone = QingMeiBreakpoints.isPhone(width);
    final hPad = isPhone ? 14.0 : 24.0;
    final unread = _unreadCount;
    final visible = _filteredNotices;

    return RefreshIndicator(
      onRefresh: () async {
        await Future.wait([_loadGroups(), _loadNotices(reset: true)]);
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
                    title: '我的通知',
                    subtitle: unread > 0 ? '$unread 条未读' : null,
                    icon: Icons.notifications_rounded,
                    actions: [
                      FilledButton.tonalIcon(
                        onPressed: _markingAll || _loading || _notices.isEmpty
                            ? null
                            : _markAllRead,
                        icon: _markingAll
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.done_all_rounded, size: 18),
                        label: const Text('全部已读'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        if (_serverGroups.isNotEmpty) ...[
                          ChoiceChip(
                            label: const Text('全部'),
                            selected: _selectedGroupId == null,
                            onSelected: (_) {
                              if (_selectedGroupId != null) {
                                setState(() {
                                  _selectedGroupId = null;
                                  _groupFilter = null;
                                });
                                _loadNotices(reset: true);
                              }
                            },
                          ),
                          const SizedBox(width: 8),
                          for (final g in _serverGroups) ...[
                            ChoiceChip(
                              label: Text(
                                g.unreadCount > 0
                                    ? '${g.title} (${g.unreadCount})'
                                    : g.title,
                              ),
                              selected: _selectedGroupId == g.groupId,
                              onSelected: (selected) {
                                final next = selected ? g.groupId : null;
                                if (next != _selectedGroupId) {
                                  setState(() {
                                    _selectedGroupId = next;
                                    _groupFilter = null;
                                  });
                                  _loadNotices(reset: true);
                                }
                              },
                            ),
                            const SizedBox(width: 8),
                          ],
                        ] else ...[
                          ChoiceChip(
                            label: const Text('全部'),
                            selected: _groupFilter == null,
                            onSelected: (_) =>
                                setState(() => _groupFilter = null),
                          ),
                          const SizedBox(width: 8),
                          for (final g in NoticeGroupType.values) ...[
                            ChoiceChip(
                              label: Text(_groupLabel(g)),
                              selected: _groupFilter == g,
                              onSelected: (selected) => setState(
                                () => _groupFilter = selected ? g : null,
                              ),
                            ),
                            const SizedBox(width: 8),
                          ],
                        ],
                      ],
                    ),
                  ),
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
                onRetry: () => _loadNotices(reset: true),
              ),
            )
          else if (visible.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: QingMeiEmptyView(
                icon: Icons.notifications_off_outlined,
                title: '暂无通知',
                action: _groupFilter != null
                    ? OutlinedButton.icon(
                        onPressed: () => setState(() => _groupFilter = null),
                        icon: const Icon(Icons.clear_all_rounded, size: 18),
                        label: const Text('查看全部'),
                      )
                    : null,
              ),
            )
          else
            SliverPadding(
              padding: EdgeInsets.fromLTRB(hPad, 4, hPad, 28),
              sliver: SliverList.separated(
                itemCount: visible.length + (_hasMore ? 1 : 0),
                separatorBuilder: (_, _) => const SizedBox(height: 12),
                itemBuilder: (context, index) {
                  if (index == visible.length) {
                    return Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Center(
                        child: OutlinedButton.icon(
                          onPressed: _loadingMore
                              ? null
                              : () => _loadNotices(reset: false),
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
                  final item = visible[index];
                  final expanded = _expandedIds.contains(item.id);
                  return _NoticeCard(
                    item: item,
                    groupLabel: _groupLabel(item.groupType),
                    expanded: expanded,
                    fontScale: fontScale,
                    onToggleExpand: () {
                      setState(() {
                        if (!_expandedIds.remove(item.id)) {
                          _expandedIds.add(item.id);
                        }
                      });
                    },
                    onOpenModal: () => _openNoticeModal(item, fontScale),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

class _NoticeCard extends StatelessWidget {
  const _NoticeCard({
    required this.item,
    required this.groupLabel,
    required this.expanded,
    required this.fontScale,
    required this.onToggleExpand,
    required this.onOpenModal,
  });

  final NoticeItem item;
  final String groupLabel;
  final bool expanded;
  final double fontScale;
  final VoidCallback onToggleExpand;
  final VoidCallback onOpenModal;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ext = context.qmColors;
    final timeStr = formatTimestamp(item.createdAt);
    final plainPreview = stripHtmlTags(item.contentHtml);

    return QingMeiSectionCard(
      padding: EdgeInsets.zero,
      color: item.isRead ? ext.surfaceContainerLow : ext.surfacePaper,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: onToggleExpand,
            borderRadius: BorderRadius.circular(20),
            child: Padding(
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
                        width: 9,
                        height: 9,
                        decoration: BoxDecoration(
                          color: item.isRead
                              ? ext.borderSubtle
                              : cs.primary,
                          shape: BoxShape.circle,
                        ),
                      ),
                      _NoticeGroupTag(
                        groupType: item.groupType,
                        label: groupLabel,
                      ),
                      Text(
                        item.isRead ? '已读' : '未读',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight:
                              item.isRead ? FontWeight.w500 : FontWeight.w700,
                          color: item.isRead ? cs.onSurfaceVariant : cs.primary,
                        ),
                      ),
                      if (timeStr.isNotEmpty)
                        Text(
                          timeStr,
                          style: TextStyle(
                            fontSize: 12,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          item.title,
                          style: Theme.of(context)
                              .textTheme
                              .titleMedium
                              ?.copyWith(
                                fontWeight: item.isRead
                                    ? FontWeight.w600
                                    : FontWeight.w700,
                              ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Icon(
                        expanded
                            ? Icons.keyboard_arrow_up_rounded
                            : Icons.keyboard_arrow_down_rounded,
                        color: cs.onSurfaceVariant,
                      ),
                    ],
                  ),
                  if (!expanded && plainPreview.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      plainPreview,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          if (expanded) ...[
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 18, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  RichHtmlView(
                    html: item.contentHtml.trim().isNotEmpty
                        ? item.contentHtml
                        : '<p>暂无正文</p>',
                    fontSize: 14.5 * fontScale,
                  ),
                  const SizedBox(height: 10),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton.icon(
                      onPressed: onOpenModal,
                      icon: const Icon(Icons.open_in_full_rounded, size: 16),
                      label: const Text('查看全文'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _NoticeGroupTag extends StatelessWidget {
  const _NoticeGroupTag({
    required this.groupType,
    required this.label,
  });

  final NoticeGroupType groupType;
  final String label;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ext = context.qmColors;

    final (Color bg, Color fg) = switch (groupType) {
      NoticeGroupType.system => (cs.primaryContainer, cs.onPrimaryContainer),
      NoticeGroupType.mockContest => (ext.warningContainer, ext.warning),
      NoticeGroupType.other => (ext.surfaceContainerHigh, cs.onSurfaceVariant),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(9),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
          color: fg,
        ),
      ),
    );
  }
}

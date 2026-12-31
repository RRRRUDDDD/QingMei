import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/models/models.dart';
import '../../../core/state/app_providers.dart';
import '../../../core/theme/cupertino_theme.dart';
import '../../../core/theme/qingmei_theme.dart' show QingMeiBreakpoints;
import '../../../core/utils/formatters.dart';
import '../../widgets/cupertino_modal.dart';
import '../../widgets/cupertino_state_views.dart';
import '../../widgets/cupertino_toast.dart';

/// Pure Apple HIG Course Notes page with Spotlight search and inline note editing.
class CupertinoCourseNotesPage extends ConsumerStatefulWidget {
  const CupertinoCourseNotesPage({super.key});

  @override
  ConsumerState<CupertinoCourseNotesPage> createState() =>
      _CupertinoCourseNotesPageState();
}

class _CupertinoCourseNotesPageState
    extends ConsumerState<CupertinoCourseNotesPage> {
  final _searchCtrl = TextEditingController();
  final List<CourseNoteItem> _notes = [];
  bool _loading = true;
  Object? _error;
  String _keyword = '';
  int _pageNum = 1;
  bool _hasMore = false;

  @override
  void initState() {
    super.initState();
    Future.microtask(() => _load(reset: true));
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _load({required bool reset}) async {
    if (reset) {
      setState(() {
        _loading = true;
        _error = null;
        _pageNum = 1;
      });
    }
    try {
      final targetPage = reset ? 1 : _pageNum + 1;
      final res = await ref
          .read(qingMeiApiProvider)
          .courseListNotes(pageNum: targetPage, pageSize: 20);
      if (!mounted) return;
      setState(() {
        if (reset) _notes.clear();
        _notes.addAll(res.records);
        _pageNum = targetPage;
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

  Future<void> _editNote(CourseNoteItem note) async {
    final ctrl = TextEditingController(text: note.content);
    await showCupertinoAdaptiveModal<void>(
      context: context,
      title: note.lessonTitle ?? '编辑随堂笔记',
      builder: (ctx) => CupertinoTextField(
        controller: ctrl,
        minLines: 5,
        maxLines: 10,
        padding: const EdgeInsets.all(12),
      ),
      actionsBuilder: (ctx) => [
        CupertinoButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('取消'),
        ),
        CupertinoButton.filled(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          onPressed: () async {
            final text = ctrl.text.trim();
            Navigator.of(ctx).pop();
            try {
              final saved = await ref.read(qingMeiApiProvider).courseSaveNote(
                    SaveCourseNoteRequest(
                      noteId: note.id,
                      courseId: note.courseId,
                      specId: note.specId,
                      lessonId: note.lessonId,
                      videoPositionSecs: note.videoPositionSecs,
                      content: text,
                    ),
                  );
              if (!mounted) return;
              final idx = _notes.indexWhere((e) => e.id == note.id);
              if (idx >= 0) setState(() => _notes[idx] = saved);
              showCupertinoToast(context, '笔记已更新');
            } catch (e) {
              if (mounted) showCupertinoToast(context, '保存失败：$e', isError: true);
            }
          },
          child: const Text('保存', style: TextStyle(fontSize: 14)),
        ),
      ],
    );
    ctrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.qmCupertino;
    final width = MediaQuery.sizeOf(context).width;
    final isPhone = QingMeiBreakpoints.isPhone(width);
    final padH = isPhone ? 16.0 : 28.0;
    final kw = _keyword.trim().toLowerCase();
    final filtered = kw.isEmpty
        ? _notes
        : _notes
            .where((n) =>
                n.content.toLowerCase().contains(kw) ||
                (n.courseTitle?.toLowerCase().contains(kw) ?? false) ||
                (n.lessonTitle?.toLowerCase().contains(kw) ?? false))
            .toList();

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
                  title: '课程笔记',
                  subtitle: '随堂记录汇总与视频定位回顾',
                  leadingIcon: CupertinoIcons.square_pencil_fill,
                ),
                const SizedBox(height: 14),
              ],
              CupertinoSearchTextField(
                controller: _searchCtrl,
                placeholder: '搜索课程或笔记正文...',
                onChanged: (v) => setState(() => _keyword = v),
              ),
              const SizedBox(height: 14),
              if (_loading)
                const CupertinoLoadingView()
              else if (_error != null)
                CupertinoErrorView(
                  error: _error!,
                  onRetry: () => _load(reset: true),
                )
              else if (filtered.isEmpty)
                const CupertinoEmptyView(
                  icon: CupertinoIcons.square_pencil,
                  title: '暂无课程笔记',
                  subtitle: '在视频播放页记录的随堂笔记会汇总在这里',
                )
              else ...[
                for (final note in filtered) ...[
                  CupertinoGroupedCard(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                note.lessonTitle?.isNotEmpty == true
                                    ? note.lessonTitle!
                                    : (note.courseTitle ?? '课程笔记'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                  color: p.label,
                                  decoration: TextDecoration.none,
                                ),
                              ),
                            ),
                            CupertinoButton(
                              padding: const EdgeInsets.symmetric(horizontal: 6),
                              minimumSize: Size.zero,
                              onPressed: () => _editNote(note),
                              child: const Text('编辑',
                                  style: TextStyle(fontSize: 13)),
                            ),
                            CupertinoButton(
                              padding: const EdgeInsets.symmetric(horizontal: 6),
                              minimumSize: Size.zero,
                              onPressed: () => context.push(
                                '/course/${Uri.encodeComponent(note.courseId)}/lesson/${Uri.encodeComponent(note.lessonId)}?title=${Uri.encodeComponent(note.lessonTitle ?? '课时')}',
                              ),
                              child: const Text('跳转视频',
                                  style: TextStyle(fontSize: 13)),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          note.content,
                          style: TextStyle(
                            fontSize: 14,
                            height: 1.55,
                            color: p.label,
                            decoration: TextDecoration.none,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          [
                            if (note.courseTitle?.isNotEmpty == true)
                              note.courseTitle!,
                            if (note.videoPositionSecs != null)
                              '定位 ${formatDurationSecs(note.videoPositionSecs!)}',
                            if (note.updatedAt.isNotEmpty)
                              formatTimestamp(note.updatedAt),
                          ].join(' · '),
                          style: TextStyle(
                            fontSize: 12,
                            color: p.secondaryLabel,
                            decoration: TextDecoration.none,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                ],
                if (_hasMore)
                  Center(
                    child: CupertinoButton.tinted(
                      onPressed: () => _load(reset: false),
                      child: const Text('加载更多', style: TextStyle(fontSize: 13.5)),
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

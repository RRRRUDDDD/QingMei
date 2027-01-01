import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/controllers/controllers.dart';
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
  final PaginatedListController<CourseNoteItem> _listCtrl =
      PaginatedListController<CourseNoteItem>();
  String _keyword = '';

  @override
  void initState() {
    super.initState();
    Future.microtask(() => _load(reset: true));
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _listCtrl.dispose();
    super.dispose();
  }

  Future<void> _load({required bool reset}) async {
    await _listCtrl.load(
      reset: reset,
      fetcher: (targetPage) => ref
          .read(qingMeiApiProvider)
          .courseListNotes(pageNum: targetPage, pageSize: 20),
      onLoadMoreError: (e) {
        if (mounted) showCupertinoToast(context, '加载更多失败：$e', isError: true);
      },
    );
  }

  Future<void> _editNote(CourseNoteItem note) async {
    final saved = await showCupertinoAdaptiveModal<CourseNoteItem>(
      context: context,
      title: note.lessonTitle ?? '编辑随堂笔记',
      builder: (ctx) => _CourseNoteEditModalBody(
        initialText: note.content,
        onSave: (text) => ref.read(qingMeiApiProvider).courseSaveNote(
              SaveCourseNoteRequest(
                noteId: note.id,
                courseId: note.courseId,
                specId: note.specId,
                lessonId: note.lessonId,
                videoPositionSecs: note.videoPositionSecs,
                content: text,
              ),
            ),
      ),
    );
    if (saved != null && mounted) {
      _listCtrl.updateItems(
        (cur) => [
          for (final item in cur)
            if (item.id == note.id)
              CourseNoteItem(
                id: saved.id.isNotEmpty ? saved.id : note.id,
                courseId:
                    saved.courseId.isNotEmpty ? saved.courseId : note.courseId,
                courseTitle: saved.courseTitle ?? note.courseTitle,
                specId: saved.specId ?? note.specId,
                lessonId:
                    saved.lessonId.isNotEmpty ? saved.lessonId : note.lessonId,
                lessonTitle: saved.lessonTitle ?? note.lessonTitle,
                videoPositionSecs:
                    saved.videoPositionSecs ?? note.videoPositionSecs,
                content: saved.content,
                updatedAt: saved.updatedAt.isNotEmpty
                    ? saved.updatedAt
                    : note.updatedAt,
              )
            else
              item,
        ],
      );
      showCupertinoToast(context, '笔记已更新');
    }
  }

  void _jumpToLesson(CourseNoteItem note) {
    final params = <String, String>{
      'courseId': note.courseId,
      if (note.specId != null && note.specId!.isNotEmpty)
        'specId': note.specId!,
      if (note.lessonTitle != null && note.lessonTitle!.isNotEmpty)
        'title': note.lessonTitle!,
      if (note.videoPositionSecs != null && note.videoPositionSecs! > 0)
        'startPos': '${note.videoPositionSecs}',
    };
    context.push(
      '/course/${Uri.encodeComponent(note.courseId)}/lesson/${Uri.encodeComponent(note.lessonId)}?${Uri(queryParameters: params).query}',
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.qmCupertino;
    final width = MediaQuery.sizeOf(context).width;
    final isPhone = QingMeiBreakpoints.isPhone(width);
    final padH = isPhone ? 16.0 : 28.0;
    final kw = _keyword.trim().toLowerCase();

    return ListenableBuilder(
      listenable: _listCtrl,
      builder: (context, _) {
        final state = _listCtrl.state;
        final filtered = kw.isEmpty
            ? state.items
            : state.items
                .where(
                  (n) =>
                      n.content.toLowerCase().contains(kw) ||
                      (n.courseTitle?.toLowerCase().contains(kw) ?? false) ||
                      (n.lessonTitle?.toLowerCase().contains(kw) ?? false),
                )
                .toList();

        return CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            CupertinoSliverRefreshControl(onRefresh: () => _load(reset: true)),
            SliverPadding(
              padding: EdgeInsets.fromLTRB(padH, isPhone ? 12 : 22, padH, 0),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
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
            else if (filtered.isEmpty)
              const SliverFillRemaining(
                hasScrollBody: false,
                child: CupertinoEmptyView(
                  icon: CupertinoIcons.square_pencil,
                  title: '暂无课程笔记',
                  subtitle: '在视频播放页记录的随堂笔记会汇总在这里',
                ),
              )
            else
              SliverPadding(
                padding: EdgeInsets.fromLTRB(padH, 0, padH, 32),
                sliver: SliverList.builder(
                  itemCount: filtered.length + (state.hasMore ? 1 : 0),
                  itemBuilder: (ctx, i) {
                    if (i == filtered.length) {
                      return Center(
                        child: CupertinoButton.tinted(
                          onPressed: state.loadingMore
                              ? null
                              : () => _load(reset: false),
                          child: state.loadingMore
                              ? const CupertinoActivityIndicator(radius: 8)
                              : const Text('加载更多',
                                  style: TextStyle(fontSize: 13.5)),
                        ),
                      );
                    }
                    final note = filtered[i];
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: CupertinoGroupedCard(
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
                                  padding:
                                      const EdgeInsets.symmetric(horizontal: 6),
                                  minimumSize: Size.zero,
                                  onPressed: () => _editNote(note),
                                  child: const Text('编辑',
                                      style: TextStyle(fontSize: 13)),
                                ),
                                CupertinoButton(
                                  padding:
                                      const EdgeInsets.symmetric(horizontal: 6),
                                  minimumSize: Size.zero,
                                  onPressed: () => _jumpToLesson(note),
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
                    );
                  },
                ),
              ),
          ],
        );
      },
    );
  }
}

class _CourseNoteEditModalBody extends StatefulWidget {
  const _CourseNoteEditModalBody({
    required this.initialText,
    required this.onSave,
  });

  final String initialText;
  final Future<CourseNoteItem> Function(String text) onSave;

  @override
  State<_CourseNoteEditModalBody> createState() =>
      _CourseNoteEditModalBodyState();
}

class _CourseNoteEditModalBodyState extends State<_CourseNoteEditModalBody> {
  late final TextEditingController _ctrl;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.initialText);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      final saved = await widget.onSave(_ctrl.text.trim());
      if (!mounted) return;
      Navigator.of(context).pop(saved);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      showCupertinoToast(context, '保存失败：$e', isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CupertinoTextField(
          controller: _ctrl,
          minLines: 5,
          maxLines: 10,
          padding: const EdgeInsets.all(12),
        ),
        const SizedBox(height: 16),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            CupertinoButton(
              onPressed: _saving ? null : () => Navigator.of(context).pop(),
              child: const Text('取消'),
            ),
            const SizedBox(width: 8),
            CupertinoButton.filled(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              onPressed: _saving ? null : _save,
              child: _saving
                  ? const CupertinoActivityIndicator(
                      color: CupertinoColors.white,
                    )
                  : const Text('保存', style: TextStyle(fontSize: 14)),
            ),
          ],
        ),
      ],
    );
  }
}

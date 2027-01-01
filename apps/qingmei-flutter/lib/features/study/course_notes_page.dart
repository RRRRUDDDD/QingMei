import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/models/models.dart';
import '../../core/state/app_providers.dart';
import '../../core/theme/qingmei_theme.dart';
import '../../core/utils/formatters.dart';
import '../../widgets/adaptive_modal.dart';
import '../../widgets/state_views.dart';

/// 课程笔记页（独立于题库笔记，支持关键词搜索、视频时间戳展示、编辑保存与一键跳回原课时）。
class CourseNotesPage extends ConsumerStatefulWidget {
  const CourseNotesPage({super.key});

  @override
  ConsumerState<CourseNotesPage> createState() => _CourseNotesPageState();
}

class _CourseNotesPageState extends ConsumerState<CourseNotesPage> {
  static const int _pageSize = 20;

  final TextEditingController _searchController = TextEditingController();
  final List<CourseNoteItem> _notes = [];

  bool _loading = true;
  bool _loadingMore = false;
  Object? _error;
  int _pageNum = 1;
  bool _hasMore = false;
  int _total = 0;
  String _keyword = '';
  String? _selectedCourseId;

  @override
  void initState() {
    super.initState();
    _loadNotes(reset: true);
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadNotes({required bool reset}) async {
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
      final res = await ref.read(qingMeiApiProvider).courseListNotes(
            courseId: _selectedCourseId,
            pageNum: targetPage,
            pageSize: _pageSize,
          );
      if (!mounted) return;
      setState(() {
        if (reset) {
          _notes
            ..clear()
            ..addAll(res.records);
        } else {
          _notes.addAll(res.records);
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

  List<CourseNoteItem> get _filteredNotes {
    final kw = _keyword.trim().toLowerCase();
    return _notes.where((note) {
      if (_selectedCourseId != null && note.courseId != _selectedCourseId) {
        return false;
      }
      if (kw.isEmpty) return true;
      return note.content.toLowerCase().contains(kw) ||
          (note.courseTitle?.toLowerCase().contains(kw) ?? false) ||
          (note.lessonTitle?.toLowerCase().contains(kw) ?? false);
    }).toList();
  }

  Map<String, String> get _courseFilterOptions {
    final map = <String, String>{};
    for (final note in _notes) {
      if (note.courseId.isNotEmpty) {
        map.putIfAbsent(
          note.courseId,
          () => (note.courseTitle != null && note.courseTitle!.trim().isNotEmpty)
              ? note.courseTitle!.trim()
              : '课程 ${note.courseId}',
        );
      }
    }
    return map;
  }

  Future<void> _openEditDialog(CourseNoteItem note) async {
    final updated = await showAdaptiveDialogOrSheet<CourseNoteItem>(
      context: context,
      title: '编辑笔记',
      builder: (ctx) => _CourseNoteEditModalBody(
        note: note,
        onSave: (content) => ref.read(qingMeiApiProvider).courseSaveNote(
              SaveCourseNoteRequest(
                noteId: note.id,
                courseId: note.courseId,
                specId: note.specId,
                lessonId: note.lessonId,
                videoPositionSecs: note.videoPositionSecs,
                content: content,
              ),
            ),
        onValidationError: (msg) {
          if (mounted) showQingMeiSnackBar(context, msg, isError: true);
        },
        onError: (e) {
          if (mounted) showQingMeiSnackBar(context, '保存失败：$e', isError: true);
        },
      ),
    );

    if (updated != null && mounted) {
      setState(() {
        final idx = _notes.indexWhere((e) => e.id == note.id);
        if (idx >= 0) {
          _notes[idx] = CourseNoteItem(
            id: updated.id.isNotEmpty ? updated.id : note.id,
            courseId: updated.courseId.isNotEmpty ? updated.courseId : note.courseId,
            courseTitle: updated.courseTitle ?? note.courseTitle,
            specId: updated.specId ?? note.specId,
            lessonId: updated.lessonId.isNotEmpty ? updated.lessonId : note.lessonId,
            lessonTitle: updated.lessonTitle ?? note.lessonTitle,
            videoPositionSecs: updated.videoPositionSecs ?? note.videoPositionSecs,
            content: updated.content,
            updatedAt: updated.updatedAt.isNotEmpty
                ? updated.updatedAt
                : DateTime.now().millisecondsSinceEpoch.toString(),
          );
        }
      });
      showQingMeiSnackBar(context, '已保存');
    }
  }

  Future<void> _deleteNote(CourseNoteItem note) async {
    final confirmed = await showAdaptiveDialogOrSheet<bool>(
      context: context,
      title: '删除笔记',
      builder: (ctx) => const Text('确定删除这条课程笔记吗？'),
      actionsBuilder: (ctx) => [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          child: const Text('删除'),
        ),
      ],
    );
    if (confirmed != true || !mounted) return;
    try {
      await ref.read(qingMeiApiProvider).courseDeleteNote(note.id);
      if (!mounted) return;
      setState(() {
        _notes.removeWhere((e) => e.id == note.id);
        if (_total > 0) _total -= 1;
      });
      showQingMeiSnackBar(context, '笔记已删除');
    } catch (e) {
      if (!mounted) return;
      showQingMeiSnackBar(
        context,
        e is ApiErrorDto ? e.message : '删除失败：$e',
        isError: true,
      );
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
    final route =
        '/course/${Uri.encodeComponent(note.courseId)}/lesson/${Uri.encodeComponent(note.lessonId)}?${Uri(queryParameters: params).query}';
    context.push(route);
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final isPhone = QingMeiBreakpoints.isPhone(width);
    final horizontalPadding = isPhone ? 14.0 : 24.0;
    final cs = Theme.of(context).colorScheme;
    final courses = _courseFilterOptions;
    final filtered = _filteredNotes;

    return RefreshIndicator(
      onRefresh: () => _loadNotes(reset: true),
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              horizontalPadding,
              isPhone ? 14 : 22,
              horizontalPadding,
              12,
            ),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  QingMeiPageHeader(
                    title: '课程笔记',
                    subtitle: _total > 0 ? '共 $_total 条' : null,
                    icon: Icons.edit_note_rounded,
                    actions: [
                      OutlinedButton.icon(
                        onPressed: _loading ? null : () => _loadNotes(reset: true),
                        icon: const Icon(Icons.refresh_rounded, size: 18),
                        label: const Text('刷新'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: _searchController,
                    onChanged: (v) => setState(() => _keyword = v),
                    decoration: InputDecoration(
                      hintText: '搜索课程、课时或笔记内容',
                      prefixIcon: const Icon(Icons.search_rounded),
                      suffixIcon: _keyword.isNotEmpty
                          ? IconButton(
                              tooltip: '清除',
                              onPressed: () {
                                _searchController.clear();
                                setState(() => _keyword = '');
                              },
                              icon: const Icon(Icons.close_rounded),
                            )
                          : null,
                    ),
                  ),
                  if (courses.length > 1) ...[
                    const SizedBox(height: 12),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          ChoiceChip(
                            label: const Text('全部课程'),
                            selected: _selectedCourseId == null,
                            onSelected: (_) {
                              if (_selectedCourseId != null) {
                                setState(() => _selectedCourseId = null);
                                _loadNotes(reset: true);
                              }
                            },
                          ),
                          const SizedBox(width: 8),
                          for (final entry in courses.entries) ...[
                            ChoiceChip(
                              label: Text(
                                entry.value,
                                overflow: TextOverflow.ellipsis,
                              ),
                              selected: _selectedCourseId == entry.key,
                              onSelected: (selected) {
                                final next = selected ? entry.key : null;
                                if (next != _selectedCourseId) {
                                  setState(() => _selectedCourseId = next);
                                  _loadNotes(reset: true);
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
                onRetry: () => _loadNotes(reset: true),
              ),
            )
          else if (_notes.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: QingMeiEmptyView(
                icon: Icons.edit_note_rounded,
                title: '暂无课程笔记',
                action: FilledButton.icon(
                  onPressed: () => context.go('/courses'),
                  icon: const Icon(Icons.play_circle_outline_rounded, size: 18),
                  label: const Text('我的课程'),
                ),
              ),
            )
          else if (filtered.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: QingMeiEmptyView(
                icon: Icons.filter_alt_off_rounded,
                title: '无匹配笔记',
                action: OutlinedButton.icon(
                  onPressed: () {
                    _searchController.clear();
                    setState(() {
                      _keyword = '';
                      _selectedCourseId = null;
                    });
                  },
                  icon: const Icon(Icons.clear_all_rounded, size: 18),
                  label: const Text('清除筛选'),
                ),
              ),
            )
          else
            SliverPadding(
              padding: EdgeInsets.fromLTRB(
                horizontalPadding,
                4,
                horizontalPadding,
                28,
              ),
              sliver: SliverList.separated(
                itemCount: filtered.length + (_hasMore ? 1 : 0),
                separatorBuilder: (_, _) => const SizedBox(height: 12),
                itemBuilder: (context, index) {
                  if (index == filtered.length) {
                    return Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Center(
                        child: OutlinedButton.icon(
                          onPressed:
                              _loadingMore ? null : () => _loadNotes(reset: false),
                          icon: _loadingMore
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(strokeWidth: 2),
                                )
                              : const Icon(Icons.expand_more_rounded),
                          label: Text(_loadingMore ? '加载中...' : '加载更多'),
                        ),
                      ),
                    );
                  }
                  final note = filtered[index];
                  return _CourseNoteCard(
                    note: note,
                    cs: cs,
                    onEdit: () => _openEditDialog(note),
                    onDelete: () => _deleteNote(note),
                    onJump: () => _jumpToLesson(note),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

class _CourseNoteCard extends StatelessWidget {
  const _CourseNoteCard({
    required this.note,
    required this.cs,
    required this.onEdit,
    required this.onDelete,
    required this.onJump,
  });

  final CourseNoteItem note;
  final ColorScheme cs;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final VoidCallback onJump;

  @override
  Widget build(BuildContext context) {
    final ext = context.qmColors;
    final updatedStr = formatTimestamp(note.updatedAt);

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
              if (note.courseTitle != null && note.courseTitle!.trim().isNotEmpty)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: cs.primaryContainer,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    note.courseTitle!,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: cs.onPrimaryContainer,
                    ),
                  ),
                ),
              if (note.videoPositionSecs != null)
                _TimestampPill(secs: note.videoPositionSecs!),
              if (updatedStr.isNotEmpty)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.schedule_rounded,
                        size: 14, color: cs.onSurfaceVariant),
                    const SizedBox(width: 4),
                    Text(
                      updatedStr,
                      style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                    ),
                  ],
                ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Icon(Icons.ondemand_video_rounded, size: 17, color: cs.primary),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  note.lessonTitle?.trim().isNotEmpty == true
                      ? note.lessonTitle!
                      : '课时 ${note.lessonId}',
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: ext.surfacePaper,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: ext.borderSubtle),
            ),
            child: SelectableText(
              note.content,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    height: 1.65,
                  ),
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.end,
            children: [
              TextButton.icon(
                onPressed: onDelete,
                style: TextButton.styleFrom(foregroundColor: cs.error),
                icon: const Icon(Icons.delete_outline_rounded, size: 17),
                label: const Text('删除'),
              ),
              OutlinedButton.icon(
                onPressed: onEdit,
                icon: const Icon(Icons.edit_outlined, size: 17),
                label: const Text('编辑'),
              ),
              FilledButton.tonalIcon(
                onPressed: onJump,
                icon: const Icon(Icons.play_arrow_rounded, size: 18),
                label: const Text('回到课时'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _TimestampPill extends StatelessWidget {
  const _TimestampPill({required this.secs});

  final int secs;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: cs.tertiaryContainer,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.av_timer_rounded, size: 14, color: cs.onTertiaryContainer),
          const SizedBox(width: 4),
          Text(
            formatDurationSecs(secs),
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: cs.onTertiaryContainer,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

class _CourseNoteEditModalBody extends StatefulWidget {
  const _CourseNoteEditModalBody({
    required this.note,
    required this.onSave,
    required this.onValidationError,
    required this.onError,
  });

  final CourseNoteItem note;
  final Future<CourseNoteItem> Function(String content) onSave;
  final void Function(String message) onValidationError;
  final void Function(Object error) onError;

  @override
  State<_CourseNoteEditModalBody> createState() =>
      _CourseNoteEditModalBodyState();
}

class _CourseNoteEditModalBodyState extends State<_CourseNoteEditModalBody> {
  late final TextEditingController _controller;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.note.content);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final text = _controller.text.trim();
    if (text.isEmpty) {
      widget.onValidationError('请输入笔记内容');
      return;
    }
    setState(() => _saving = true);
    try {
      final saved = await widget.onSave(text);
      if (mounted) Navigator.of(context).pop(saved);
    } catch (e) {
      if (mounted) setState(() => _saving = false);
      widget.onError(e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ext = context.qmColors;
    final note = widget.note;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: ext.surfaceContainerLow,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: ext.borderSubtle),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (note.courseTitle != null &&
                  note.courseTitle!.trim().isNotEmpty)
                Text(
                  note.courseTitle!,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: cs.primary,
                  ),
                ),
              const SizedBox(height: 2),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    note.lessonTitle?.trim().isNotEmpty == true
                        ? note.lessonTitle!
                        : '课时 ${note.lessonId}',
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                  ),
                  if (note.videoPositionSecs != null)
                    _TimestampPill(secs: note.videoPositionSecs!),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        TextField(
          controller: _controller,
          minLines: 5,
          maxLines: 10,
          autofocus: true,
          enabled: !_saving,
          decoration: const InputDecoration(
            labelText: '笔记内容',
            hintText: '输入笔记内容',
            alignLabelWithHint: true,
          ),
        ),
        const SizedBox(height: 16),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            TextButton(
              onPressed: _saving ? null : () => Navigator.of(context).pop(),
              child: const Text('取消'),
            ),
            const SizedBox(width: 10),
            FilledButton.icon(
              onPressed: _saving ? null : _submit,
              icon: _saving
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.save_rounded, size: 18),
              label: Text(_saving ? '保存中...' : '保存'),
            ),
          ],
        ),
      ],
    );
  }
}

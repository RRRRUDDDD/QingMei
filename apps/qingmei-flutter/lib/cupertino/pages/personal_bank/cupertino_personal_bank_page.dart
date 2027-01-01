import 'dart:io';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/controllers/controllers.dart';
import '../../../core/models/models.dart';
import '../../../core/state/app_providers.dart';
import '../../../core/theme/cupertino_theme.dart';
import '../../../core/theme/qingmei_theme.dart' show QingMeiBreakpoints;
import '../../../core/utils/formatters.dart';
import '../../widgets/cupertino_lesson_player.dart';
import '../../widgets/cupertino_modal.dart';
import '../../widgets/cupertino_rich_content.dart';
import '../../widgets/cupertino_state_views.dart';
import '../../widgets/cupertino_toast.dart';

/// Pure Apple HIG Personal Bank page: Wrong Book, Favorites, Notes & Practice History.
class CupertinoPersonalBankPage extends ConsumerStatefulWidget {
  const CupertinoPersonalBankPage({super.key});

  @override
  ConsumerState<CupertinoPersonalBankPage> createState() =>
      _CupertinoPersonalBankPageState();
}

class _CupertinoPersonalBankPageState
    extends ConsumerState<CupertinoPersonalBankPage> {
  final RequestGenerationGuard _requestGuard = RequestGenerationGuard();
  final PaginatedListController<QuestionItem> _detailListCtrl =
      PaginatedListController<QuestionItem>(initialLoading: false);
  final PaginatedListController<PracticeHistoryItem> _historyListCtrl =
      PaginatedListController<PracticeHistoryItem>(initialLoading: false);

  int _activeTab = 0; // 0: 错题, 1: 收藏, 2: 笔记, 3: 历史
  bool _isSubjective = false;
  PersonalBankGroupMode _groupMode = PersonalBankGroupMode.byKnowledgePoint;
  PracticeHistoryTab _historyFilter = PracticeHistoryTab.all;

  PersonalBankStats? _stats;
  WrongRemovalRule _wrongRule = WrongRemovalRule.never;

  bool _loadingGroups = true;
  Object? _groupsError;
  List<PersonalBankGroupNode> _groups = const [];
  PersonalBankGroupNode? _selectedGroup;
  bool _exporting = false;

  @override
  void initState() {
    super.initState();
    Future.microtask(_loadInitial);
  }

  @override
  void dispose() {
    _requestGuard.invalidate();
    _detailListCtrl.dispose();
    _historyListCtrl.dispose();
    super.dispose();
  }

  PersonalBankSection get _currentSection => switch (_activeTab) {
        0 => PersonalBankSection.wrong,
        1 => PersonalBankSection.favorite,
        _ => PersonalBankSection.note,
      };

  Future<void> _loadInitial() async {
    final token = _requestGuard.next();
    final biz = ref.read(activeBusinessTypeProvider);
    if (biz != BusinessType.fakao && _isSubjective) {
      _isSubjective = false;
    }
    await Future.wait([
      _loadStats(biz, token: token),
      if (_activeTab == 3)
        _loadHistory(biz, reset: true)
      else
        _loadGroups(biz, token: token),
    ]);
  }

  Future<void> _loadStats(BusinessType biz, {int? token}) async {
    final gen = token ?? _requestGuard.current;
    try {
      final stats = await ref
          .read(qingMeiApiProvider)
          .pbStats(biz, isSubjective: _isSubjective);
      if (!mounted || !_requestGuard.isCurrent(gen)) return;
      setState(() {
        _stats = stats;
        _wrongRule = stats.wrongRemovalRule;
      });
    } catch (_) {}
  }

  Future<void> _loadGroups(BusinessType biz, {int? token}) async {
    final gen = token ?? _requestGuard.next();
    _detailListCtrl.clear();
    if (mounted) {
      setState(() {
        _loadingGroups = true;
        _groupsError = null;
        _selectedGroup = null;
      });
    }
    try {
      final list = await ref.read(qingMeiApiProvider).pbListByKnowledge(
            biz,
            _currentSection,
            _groupMode,
            isSubjective: _isSubjective,
          );
      if (!mounted || !_requestGuard.isCurrent(gen)) return;
      setState(() {
        _groups = list;
        _loadingGroups = false;
      });
      if (list.isNotEmpty &&
          QingMeiBreakpoints.supportsMasterDetail(
            MediaQuery.sizeOf(context).width,
          )) {
        _selectGroup(list.first, openSheetOnPhone: false);
      }
    } catch (e) {
      if (!mounted || !_requestGuard.isCurrent(gen)) return;
      setState(() {
        _groupsError = e;
        _loadingGroups = false;
      });
    }
  }

  Future<void> _selectGroup(
    PersonalBankGroupNode node, {
    required bool openSheetOnPhone,
  }) async {
    setState(() => _selectedGroup = node);
    final biz = ref.read(activeBusinessTypeProvider);
    final section = _currentSection;
    final subjective = _isSubjective;
    final ok = await _detailListCtrl.load(
      reset: true,
      fetcher: (pageNum) => ref.read(qingMeiApiProvider).pbDetailByKnowledge(
            biz,
            section,
            node.id,
            pageNum: pageNum,
            pageSize: 30,
            isSubjective: subjective,
          ),
    );
    if (!mounted) return;
    if (ok &&
        openSheetOnPhone &&
        !QingMeiBreakpoints.supportsMasterDetail(
          MediaQuery.sizeOf(context).width,
        )) {
      _openPhoneDetailModal(node);
    } else if (!ok && openSheetOnPhone && _detailListCtrl.error != null) {
      final e = _detailListCtrl.error!;
      showCupertinoToast(
        context,
        e is ApiErrorDto ? e.message : '加载失败：$e',
        isError: true,
      );
    }
  }

  Future<void> _loadMoreDetail() async {
    final node = _selectedGroup;
    if (node == null) return;
    final biz = ref.read(activeBusinessTypeProvider);
    final section = _currentSection;
    final subjective = _isSubjective;
    await _detailListCtrl.load(
      reset: false,
      fetcher: (pageNum) => ref.read(qingMeiApiProvider).pbDetailByKnowledge(
            biz,
            section,
            node.id,
            pageNum: pageNum,
            pageSize: 30,
            isSubjective: subjective,
          ),
      onLoadMoreError: (e) {
        if (mounted) showCupertinoToast(context, '加载更多失败：$e', isError: true);
      },
    );
  }

  Future<void> _loadHistory(BusinessType biz, {required bool reset}) async {
    final filter = _historyFilter;
    await _historyListCtrl.load(
      reset: reset,
      fetcher: (pageNum) => ref.read(qingMeiApiProvider).pbPracticeHistory(
            biz,
            filter,
            pageNum: pageNum,
            pageSize: 30,
          ),
      onLoadMoreError: (e) {
        if (mounted) showCupertinoToast(context, '加载更多失败：$e', isError: true);
      },
    );
  }

  String _buildGroupRedoRoute(PersonalBankGroupNode node) {
    final params = <String, String>{
      'title': node.name,
      'subjective': '$_isSubjective',
      if (_activeTab == 0) 'wrongRedo': 'true',
      if (_activeTab == 0) 'groupMode': _groupMode.toJson(),
      if (node.questionTypeId != null && node.questionTypeId!.isNotEmpty)
        'questionTypeId': node.questionTypeId!,
    };
    return Uri(
      path: '/exercise/${Uri.encodeComponent(node.id)}',
      queryParameters: params,
    ).toString();
  }

  Future<void> _deleteWrongQuestion(QuestionItem q) async {
    final confirmed = await showCupertinoConfirmDialog(
      context: context,
      title: '移除错题',
      content: '确认从错题本中删除该题吗？',
      confirmText: '删除',
      isDestructive: true,
    );
    if (!confirmed || !mounted) return;
    final biz = ref.read(activeBusinessTypeProvider);
    try {
      await ref.read(qingMeiApiProvider).pbDeleteWrongQuestion(
            q.id,
            businessType: biz,
            questionTypeId: _selectedGroup?.questionTypeId,
            isSubjective: _isSubjective,
          );
      if (!mounted) return;
      _detailListCtrl.updateItems(
        (cur) => cur.where((e) => e.id != q.id).toList(),
        totalDelta: -1,
      );
      _loadStats(biz);
      showCupertinoToast(context, '已从错题本删除');
    } catch (e) {
      if (!mounted) return;
      showCupertinoToast(
        context,
        e is ApiErrorDto ? e.message : '删除失败：$e',
        isError: true,
      );
    }
  }

  Future<void> _openTeacherVideoDialog(QuestionItem q) async {
    final videoId = q.videoId ?? q.id;
    final videoSignFuture = ref.read(qingMeiApiProvider).pbTeacherVideoSign(
          TeacherVideoSignRequest(questionId: q.id, videoId: videoId),
        );
    await showCupertinoAdaptiveModal<void>(
      context: context,
      title: '名师视频解析',
      maxDialogWidth: 680,
      builder: (ctx) => FutureBuilder<TeacherVideoSignInfo>(
        future: videoSignFuture,
        builder: (ctx, snap) {
          final p = ctx.qmCupertino;
          if (snap.connectionState == ConnectionState.waiting) {
            return const Padding(
              padding: EdgeInsets.symmetric(vertical: 28),
              child: Center(child: CupertinoActivityIndicator()),
            );
          }
          if (snap.hasError || !snap.hasData) {
            return Text(
              '获取视频解析失败：${snap.error ?? '暂无视频'}',
              style: TextStyle(
                fontSize: 13.5,
                color: p.destructive,
                decoration: TextDecoration.none,
              ),
            );
          }
          final playInfo = LessonPlayInfo.fromTeacherVideoSign(
            snap.data!,
            questionId: q.id,
          );
          return CupertinoLessonPlayerWidget(
            playInfo: playInfo,
            compact: true,
          );
        },
      ),
      actionsBuilder: (ctx) => [
        CupertinoButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('关闭'),
        ),
      ],
    );
  }

  Future<void> _pickWrongRemovalRule() async {
    final picked = await showCupertinoModalPopup<WrongRemovalRule>(
      context: context,
      builder: (ctx) => CupertinoActionSheet(
        title: const Text('错题自动移出规则'),
        message: const Text('设置连续答对几次后自动将错题移出错题本'),
        actions: [
          for (final rule in WrongRemovalRule.values)
            CupertinoActionSheetAction(
              isDefaultAction: rule == _wrongRule,
              onPressed: () => Navigator.of(ctx).pop(rule),
              child: Text(rule.label),
            ),
        ],
        cancelButton: CupertinoActionSheetAction(
          isDestructiveAction: false,
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('取消'),
        ),
      ),
    );
    if (!mounted || picked == null || picked == _wrongRule) return;
    final prev = _wrongRule;
    setState(() => _wrongRule = picked);
    try {
      final biz = ref.read(activeBusinessTypeProvider);
      await ref.read(qingMeiApiProvider).pbSetWrongRemovalRule(biz, picked);
      final prefs = ref.read(preferencesProvider);
      await ref
          .read(preferencesProvider.notifier)
          .update(prefs.copyWith(wrongRemovalRule: picked));
      if (mounted) showCupertinoToast(context, '已更新：${picked.label}');
    } catch (e) {
      if (!mounted) return;
      setState(() => _wrongRule = prev);
      showCupertinoToast(
        context,
        e is ApiErrorDto ? e.message : '设置失败：$e',
        isError: true,
      );
    }
  }

  Future<void> _exportCurrentGroup() async {
    final items = _detailListCtrl.items;
    if (items.isEmpty || _exporting) return;
    setState(() => _exporting = true);
    try {
      final res = await ref.read(qingMeiApiProvider).pbExportNotesOrWrong(
            ExportQuestionsRequest(
              title: _selectedGroup?.name ?? '我的题库导出',
              questionIds: items.map((q) => q.id).toList(),
              format: ExportFormat.markdown,
            ),
          );
      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}/${res.suggestedFilename}');
      await file.writeAsString(res.content);
      if (!mounted) return;
      setState(() => _exporting = false);
      await SharePlus.instance.share(
        ShareParams(files: [XFile(file.path)], text: _selectedGroup?.name),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _exporting = false);
      showCupertinoToast(context, '导出失败：$e', isError: true);
    }
  }

  Future<void> _editQuestionNote(QuestionItem q) async {
    final saved = await showCupertinoAdaptiveModal<bool>(
      context: context,
      title: '题目笔记',
      builder: (ctx) => _PersonalBankNoteModalBody(
        initialText: q.noteContent ?? '',
        onSave: (content) => ref.read(qingMeiApiProvider).pbSaveNote(
              SaveQuestionNoteRequest(questionId: q.id, content: content),
            ),
      ),
    );
    if (saved == true && mounted) {
      showCupertinoToast(context, '笔记已保存');
      if (_selectedGroup != null) {
        _selectGroup(_selectedGroup!, openSheetOnPhone: false);
      }
    }
  }

  void _openPhoneDetailModal(PersonalBankGroupNode node) {
    showCupertinoAdaptiveModal<void>(
      context: context,
      title: '${node.name}（${node.count}）',
      builder: (ctx) => ListenableBuilder(
        listenable: _detailListCtrl,
        builder: (ctx, _) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_activeTab == 0) ...[
              CupertinoButton.filled(
                padding: const EdgeInsets.symmetric(vertical: 9),
                onPressed: () {
                  Navigator.of(ctx).pop();
                  context.push(_buildGroupRedoRoute(node));
                },
                child: const Text('错题整组重刷', style: TextStyle(fontSize: 13.5)),
              ),
              const SizedBox(height: 12),
            ],
            for (final q in _detailListCtrl.items) ...[
              _buildQuestionCard(q, ctx.qmCupertino),
              const SizedBox(height: 10),
            ],
            if (_detailListCtrl.hasMore)
              Center(
                child: CupertinoButton.tinted(
                  onPressed:
                      _detailListCtrl.loadingMore ? null : _loadMoreDetail,
                  child: _detailListCtrl.loadingMore
                      ? const CupertinoActivityIndicator(radius: 8)
                      : const Text('加载更多', style: TextStyle(fontSize: 13.5)),
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<BusinessType>(activeBusinessTypeProvider, (prev, next) {
      if (prev != null && prev != next) {
        _loadInitial();
      }
    });
    final biz = ref.watch(activeBusinessTypeProvider);
    final p = context.qmCupertino;
    final width = MediaQuery.sizeOf(context).width;
    final isPhone = QingMeiBreakpoints.isPhone(width);
    final isWide = QingMeiBreakpoints.supportsMasterDetail(width);
    final padH = isPhone ? 16.0 : 28.0;

    return Padding(
      padding: EdgeInsets.fromLTRB(padH, isPhone ? 12 : 20, padH, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!isPhone) ...[
            ListenableBuilder(
              listenable: _detailListCtrl,
              builder: (context, _) => CupertinoPageHeader(
                title: '我的题库',
                subtitle:
                    '错题 ${_stats?.wrongCount ?? 0} · 收藏 ${_stats?.favoriteCount ?? 0} · 笔记 ${_stats?.noteCount ?? 0} · 历史 ${_stats?.historyCount ?? 0}',
                leadingIcon: CupertinoIcons.bookmark_fill,
                actions: [
                  if (_activeTab == 0)
                    CupertinoButton.tinted(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 7,
                      ),
                      minimumSize: Size.zero,
                      onPressed: _pickWrongRemovalRule,
                      child: Text(
                        '移出规则：${_wrongRule.label}',
                        style: const TextStyle(fontSize: 13),
                      ),
                    ),
                  if (_activeTab != 3 && _detailListCtrl.items.isNotEmpty)
                    CupertinoButton.tinted(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 7,
                      ),
                      minimumSize: Size.zero,
                      onPressed: _exporting ? null : _exportCurrentGroup,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (_exporting)
                            const CupertinoActivityIndicator(radius: 7)
                          else
                            const Icon(CupertinoIcons.share, size: 15),
                          const SizedBox(width: 5),
                          const Text('导出', style: TextStyle(fontSize: 13)),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 14),
          ],
          CupertinoSlidingSegmentedControl<int>(
            groupValue: _activeTab,
            children: const {
              0: Padding(
                padding: EdgeInsets.symmetric(vertical: 6),
                child: Text('错题本', style: TextStyle(fontSize: 13)),
              ),
              1: Padding(
                padding: EdgeInsets.symmetric(vertical: 6),
                child: Text('收藏', style: TextStyle(fontSize: 13)),
              ),
              2: Padding(
                padding: EdgeInsets.symmetric(vertical: 6),
                child: Text('笔记', style: TextStyle(fontSize: 13)),
              ),
              3: Padding(
                padding: EdgeInsets.symmetric(vertical: 6),
                child: Text('历史', style: TextStyle(fontSize: 13)),
              ),
            },
            onValueChanged: (v) {
              if (v == null || v == _activeTab) return;
              HapticFeedback.selectionClick();
              setState(() => _activeTab = v);
              final b = ref.read(activeBusinessTypeProvider);
              if (v == 3) {
                _loadHistory(b, reset: true);
              } else {
                _loadGroups(b);
              }
            },
          ),
          const SizedBox(height: 12),
          if (_activeTab != 3)
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (biz == BusinessType.fakao)
                  CupertinoSlidingSegmentedControl<bool>(
                    groupValue: _isSubjective,
                    children: const {
                      false: Padding(
                        padding:
                            EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                        child: Text('客观题', style: TextStyle(fontSize: 12.5)),
                      ),
                      true: Padding(
                        padding:
                            EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                        child: Text('主观题', style: TextStyle(fontSize: 12.5)),
                      ),
                    },
                    onValueChanged: (v) {
                      if (v == null || v == _isSubjective) return;
                      setState(() => _isSubjective = v);
                      _loadStats(biz);
                      _loadGroups(biz);
                    },
                  ),
                CupertinoSlidingSegmentedControl<PersonalBankGroupMode>(
                  groupValue: _groupMode,
                  children: const {
                    PersonalBankGroupMode.byKnowledgePoint: Padding(
                      padding:
                          EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                      child: Text('按考点', style: TextStyle(fontSize: 12.5)),
                    ),
                    PersonalBankGroupMode.byPaper: Padding(
                      padding:
                          EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                      child: Text('按试卷', style: TextStyle(fontSize: 12.5)),
                    ),
                  },
                  onValueChanged: (m) {
                    if (m == null || m == _groupMode) return;
                    setState(() => _groupMode = m);
                    _loadGroups(biz);
                  },
                ),
                if (isPhone && _activeTab == 0)
                  CupertinoButton(
                    padding: EdgeInsets.zero,
                    minimumSize: Size.zero,
                    onPressed: _pickWrongRemovalRule,
                    child: const Text('移出规则', style: TextStyle(fontSize: 13)),
                  ),
              ],
            )
          else
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: CupertinoSlidingSegmentedControl<PracticeHistoryTab>(
                groupValue: _historyFilter,
                children: const {
                  PracticeHistoryTab.all: Padding(
                    padding: EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    child: Text('全部', style: TextStyle(fontSize: 12.5)),
                  ),
                  PracticeHistoryTab.chapter: Padding(
                    padding: EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    child: Text('考点', style: TextStyle(fontSize: 12.5)),
                  ),
                  PracticeHistoryTab.paper: Padding(
                    padding: EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    child: Text('试卷', style: TextStyle(fontSize: 12.5)),
                  ),
                  PracticeHistoryTab.objective: Padding(
                    padding: EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    child: Text('客观题', style: TextStyle(fontSize: 12.5)),
                  ),
                  PracticeHistoryTab.subjective: Padding(
                    padding: EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    child: Text('主观题', style: TextStyle(fontSize: 12.5)),
                  ),
                },
                onValueChanged: (v) {
                  if (v == null || v == _historyFilter) return;
                  setState(() => _historyFilter = v);
                  _loadHistory(biz, reset: true);
                },
              ),
            ),
          const SizedBox(height: 12),
          Expanded(
            child: _activeTab == 3
                ? _buildHistoryList(biz, p)
                : isWide
                    ? Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(
                            width: 300,
                            child: _buildGroupList(biz, p, openSheet: false),
                          ),
                          const SizedBox(width: 16),
                          Expanded(child: _buildWideDetailPane(p)),
                        ],
                      )
                    : _buildGroupList(biz, p, openSheet: true),
          ),
        ],
      ),
    );
  }

  Widget _buildGroupList(
    BusinessType biz,
    QingMeiCupertinoPalette p, {
    required bool openSheet,
  }) {
    if (_loadingGroups) return const CupertinoLoadingView();
    if (_groupsError != null) {
      return CupertinoErrorView(
        error: _groupsError!,
        onRetry: () => _loadGroups(biz),
      );
    }
    if (_groups.isEmpty) {
      return const CupertinoEmptyView(
        icon: CupertinoIcons.bookmark,
        title: '暂无记录',
        subtitle: '刷题产生的错题、收藏与笔记会自动汇总于此',
      );
    }

    return CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        CupertinoSliverRefreshControl(onRefresh: () => _loadGroups(biz)),
        SliverPadding(
          padding: const EdgeInsets.only(bottom: 24),
          sliver: SliverList.builder(
            itemCount: _groups.length,
            itemBuilder: (ctx, idx) {
              final node = _groups[idx];
              final selected = _selectedGroup?.id == node.id;
              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: CupertinoGroupedCard(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                  color: selected ? p.accentTint : p.cardBg,
                  onTap: () => _selectGroup(node, openSheetOnPhone: openSheet),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              node.name,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 14.5,
                                fontWeight: selected
                                    ? FontWeight.w600
                                    : FontWeight.w500,
                                color: p.label,
                                decoration: TextDecoration.none,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${node.count} 题',
                              style: TextStyle(
                                fontSize: 12,
                                color: p.secondaryLabel,
                                decoration: TextDecoration.none,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (_activeTab == 0) ...[
                        CupertinoButton.tinted(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          minimumSize: Size.zero,
                          onPressed: () =>
                              context.push(_buildGroupRedoRoute(node)),
                          child:
                              const Text('重刷', style: TextStyle(fontSize: 12)),
                        ),
                        const SizedBox(width: 4),
                      ],
                      const CupertinoListTileChevron(),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildWideDetailPane(QingMeiCupertinoPalette p) {
    final node = _selectedGroup;
    if (node == null) {
      return const CupertinoEmptyView(
        icon: CupertinoIcons.doc_text_search,
        title: '选择左侧分组查看题目',
      );
    }
    return ListenableBuilder(
      listenable: _detailListCtrl,
      builder: (context, _) {
        final state = _detailListCtrl.state;
        if (state.loading) return const CupertinoLoadingView();
        if (state.error != null) {
          return CupertinoErrorView(
            error: state.error!,
            onRetry: () => _selectGroup(node, openSheetOnPhone: false),
          );
        }
        if (state.items.isEmpty) {
          return const CupertinoEmptyView(
            icon: CupertinoIcons.doc_text,
            title: '该分组暂无题目',
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_activeTab == 0) ...[
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '${node.name}（${state.items.length} 题）',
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
                  CupertinoButton.filled(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    minimumSize: Size.zero,
                    onPressed: () => context.push(_buildGroupRedoRoute(node)),
                    child:
                        const Text('错题整组重刷', style: TextStyle(fontSize: 13)),
                  ),
                ],
              ),
              const SizedBox(height: 10),
            ],
            Expanded(
              child: ListView.builder(
                padding: const EdgeInsets.only(bottom: 28),
                itemCount: state.items.length + (state.hasMore ? 1 : 0),
                itemBuilder: (ctx, idx) {
                  if (idx == state.items.length) {
                    return Center(
                      child: CupertinoButton.tinted(
                        onPressed: state.loadingMore ? null : _loadMoreDetail,
                        child: state.loadingMore
                            ? const CupertinoActivityIndicator(radius: 8)
                            : const Text('加载更多',
                                style: TextStyle(fontSize: 13.5)),
                      ),
                    );
                  }
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: _buildQuestionCard(state.items[idx], p),
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildQuestionCard(QuestionItem q, QingMeiCupertinoPalette p) {
    final fontScale = ref.watch(preferencesProvider).fontScale;
    return CupertinoGroupedCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CupertinoPillBadge(label: q.kind.label, color: p.accent),
              if (q.year?.isNotEmpty == true) ...[
                const SizedBox(width: 6),
                CupertinoPillBadge(
                  label: '${q.year}',
                  color: p.secondaryLabel,
                ),
              ],
              const Spacer(),
              if (q.videoId?.isNotEmpty == true)
                CupertinoButton(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  minimumSize: Size.zero,
                  onPressed: () => _openTeacherVideoDialog(q),
                  child: Icon(
                    CupertinoIcons.play_circle,
                    size: 18,
                    color: p.accent,
                  ),
                ),
              CupertinoButton(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                minimumSize: Size.zero,
                onPressed: () => _editQuestionNote(q),
                child: Icon(
                  CupertinoIcons.square_pencil,
                  size: 18,
                  color: p.accent,
                ),
              ),
              if (_activeTab == 0)
                CupertinoButton(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  minimumSize: Size.zero,
                  onPressed: () => _deleteWrongQuestion(q),
                  child: Icon(
                    CupertinoIcons.trash,
                    size: 17,
                    color: p.destructive,
                  ),
                ),
              CupertinoButton(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                minimumSize: Size.zero,
                onPressed: () => context.push(
                  '/exercise/${Uri.encodeComponent(q.id)}?singleQuestion=true&subjective=$_isSubjective&title=${Uri.encodeComponent('单题精练')}',
                ),
                child: const Text('重做', style: TextStyle(fontSize: 13.5)),
              ),
            ],
          ),
          const SizedBox(height: 10),
          CupertinoRichHtmlView(
            html: q.stemHtml,
            fontSize: 14.5 * fontScale,
          ),
          if (q.correctAnswer?.isNotEmpty == true) ...[
            const SizedBox(height: 8),
            Text(
              '参考答案：${q.correctAnswer}',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: p.success,
                decoration: TextDecoration.none,
              ),
            ),
          ],
          if (q.noteContent?.isNotEmpty == true) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: p.warningTint,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                '笔记：${q.noteContent}',
                style: TextStyle(
                  fontSize: 13,
                  color: p.label,
                  decoration: TextDecoration.none,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildHistoryList(BusinessType biz, QingMeiCupertinoPalette p) {
    return ListenableBuilder(
      listenable: _historyListCtrl,
      builder: (context, _) {
        final state = _historyListCtrl.state;
        if (state.loading) return const CupertinoLoadingView();
        if (state.error != null) {
          return CupertinoErrorView(
            error: state.error!,
            onRetry: () => _loadHistory(biz, reset: true),
          );
        }
        if (state.items.isEmpty) {
          return const CupertinoEmptyView(
            icon: CupertinoIcons.clock,
            title: '暂无做题历史',
          );
        }

        return CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            CupertinoSliverRefreshControl(
              onRefresh: () => _loadHistory(biz, reset: true),
            ),
            SliverPadding(
              padding: const EdgeInsets.only(bottom: 24),
              sliver: SliverList.builder(
                itemCount: state.items.length + (state.hasMore ? 1 : 0),
                itemBuilder: (ctx, idx) {
                  if (idx == state.items.length) {
                    return Center(
                      child: CupertinoButton.tinted(
                        onPressed: state.loadingMore
                            ? null
                            : () => _loadHistory(biz, reset: false),
                        child: state.loadingMore
                            ? const CupertinoActivityIndicator(radius: 8)
                            : const Text('加载更多',
                                style: TextStyle(fontSize: 13.5)),
                      ),
                    );
                  }
                  final item = state.items[idx];
                  final params = <String, String>{
                    'recordId': item.recordId,
                    'title': item.title,
                    if (item.isFinished && item.recordId.isNotEmpty)
                      'viewReport': 'true',
                  };
                  final route = Uri(
                    path: '/exercise/${Uri.encodeComponent(item.paperId)}',
                    queryParameters: params,
                  ).toString();
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: CupertinoGroupedCard(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      onTap: () => context.push(route),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  item.title,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 14.5,
                                    fontWeight: FontWeight.w500,
                                    color: p.label,
                                    decoration: TextDecoration.none,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  '${item.doneCount}/${item.totalCount} 题'
                                  '${item.accuracy != null ? ' · 正确率 ${item.accuracy!.toStringAsFixed(0)}%' : ''}'
                                  ' · ${formatTimestamp(item.updatedAt)}',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: p.secondaryLabel,
                                    decoration: TextDecoration.none,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          CupertinoPillBadge(
                            label: item.isFinished ? '查看报告' : '继续',
                            color: item.isFinished ? p.success : p.accent,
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

class _PersonalBankNoteModalBody extends StatefulWidget {
  const _PersonalBankNoteModalBody({
    required this.initialText,
    required this.onSave,
  });

  final String initialText;
  final Future<void> Function(String content) onSave;

  @override
  State<_PersonalBankNoteModalBody> createState() =>
      _PersonalBankNoteModalBodyState();
}

class _PersonalBankNoteModalBodyState
    extends State<_PersonalBankNoteModalBody> {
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
      await widget.onSave(_ctrl.text.trim());
      if (!mounted) return;
      Navigator.of(context).pop(true);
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
          maxLines: 6,
          minLines: 4,
          placeholder: '记录本题考点、易错陷阱或法条依据...',
          padding: const EdgeInsets.all(12),
        ),
        const SizedBox(height: 16),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            CupertinoButton(
              onPressed:
                  _saving ? null : () => Navigator.of(context).pop(false),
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

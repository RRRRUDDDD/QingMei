import 'dart:io';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/models/models.dart';
import '../../../core/state/app_providers.dart';
import '../../../core/theme/cupertino_theme.dart';
import '../../../core/theme/qingmei_theme.dart' show QingMeiBreakpoints;
import '../../../core/utils/formatters.dart';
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
  BusinessType? _loadedBiz;
  int _activeTab = 0; // 0: 错题, 1: 收藏, 2: 笔记, 3: 历史
  PersonalBankGroupMode _groupMode = PersonalBankGroupMode.byKnowledgePoint;
  final PracticeHistoryTab _historyFilter = PracticeHistoryTab.all;

  PersonalBankStats? _stats;
  WrongRemovalRule _wrongRule = WrongRemovalRule.never;

  bool _loadingGroups = true;
  Object? _groupsError;
  List<PersonalBankGroupNode> _groups = const [];
  PersonalBankGroupNode? _selectedGroup;

  bool _loadingDetail = false;
  Object? _detailError;
  List<QuestionItem> _detailQuestions = const [];

  bool _loadingHistory = false;
  Object? _historyError;
  List<PracticeHistoryItem> _historyItems = const [];
  bool _exporting = false;

  @override
  void initState() {
    super.initState();
    Future.microtask(_loadInitial);
  }

  PersonalBankSection get _currentSection => switch (_activeTab) {
        0 => PersonalBankSection.wrong,
        1 => PersonalBankSection.favorite,
        _ => PersonalBankSection.note,
      };

  Future<void> _loadInitial() async {
    final biz = ref.read(activeBusinessTypeProvider);
    _loadedBiz = biz;
    await Future.wait([
      _loadStats(biz),
      if (_activeTab == 3) _loadHistory(biz) else _loadGroups(biz),
    ]);
  }

  Future<void> _loadStats(BusinessType biz) async {
    try {
      final stats = await ref.read(qingMeiApiProvider).pbStats(biz);
      if (!mounted) return;
      setState(() {
        _stats = stats;
        _wrongRule = stats.wrongRemovalRule;
      });
    } catch (_) {}
  }

  Future<void> _loadGroups(BusinessType biz) async {
    if (mounted) {
      setState(() {
        _loadingGroups = true;
        _groupsError = null;
        _selectedGroup = null;
        _detailQuestions = const [];
      });
    }
    try {
      final list = await ref
          .read(qingMeiApiProvider)
          .pbListByKnowledge(biz, _currentSection, _groupMode);
      if (!mounted) return;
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
      if (!mounted) return;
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
    setState(() {
      _selectedGroup = node;
      _loadingDetail = true;
      _detailError = null;
    });
    final biz = ref.read(activeBusinessTypeProvider);
    try {
      final page = await ref.read(qingMeiApiProvider).pbDetailByKnowledge(
            biz,
            _currentSection,
            node.id,
            pageNum: 1,
            pageSize: 30,
          );
      if (!mounted) return;
      setState(() {
        _detailQuestions = page.records;
        _loadingDetail = false;
      });
      if (openSheetOnPhone &&
          !QingMeiBreakpoints.supportsMasterDetail(
            MediaQuery.sizeOf(context).width,
          )) {
        _openPhoneDetailModal(node);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _detailError = e;
        _loadingDetail = false;
      });
      if (openSheetOnPhone) {
        showCupertinoToast(
          context,
          e is ApiErrorDto ? e.message : '加载失败：$e',
          isError: true,
        );
      }
    }
  }

  Future<void> _loadHistory(BusinessType biz) async {
    if (mounted) {
      setState(() {
        _loadingHistory = true;
        _historyError = null;
      });
    }
    try {
      final page = await ref.read(qingMeiApiProvider).pbPracticeHistory(
            biz,
            _historyFilter,
            pageNum: 1,
            pageSize: 30,
          );
      if (!mounted) return;
      setState(() {
        _historyItems = page.records;
        _loadingHistory = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _historyError = e;
        _loadingHistory = false;
      });
    }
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
    if (picked == null || picked == _wrongRule) return;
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
    if (_detailQuestions.isEmpty || _exporting) return;
    setState(() => _exporting = true);
    try {
      final res = await ref.read(qingMeiApiProvider).pbExportNotesOrWrong(
            ExportQuestionsRequest(
              title: _selectedGroup?.name ?? '我的题库导出',
              questionIds: _detailQuestions.map((q) => q.id).toList(),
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
    final ctrl = TextEditingController(text: q.noteContent ?? '');
    await showCupertinoAdaptiveModal<void>(
      context: context,
      title: '题目笔记',
      builder: (ctx) => CupertinoTextField(
        controller: ctrl,
        maxLines: 6,
        minLines: 4,
        placeholder: '记录本题考点、易错陷阱或法条依据...',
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
            final content = ctrl.text.trim();
            Navigator.of(ctx).pop();
            try {
              await ref.read(qingMeiApiProvider).pbSaveNote(
                    SaveQuestionNoteRequest(questionId: q.id, content: content),
                  );
              if (mounted) {
                showCupertinoToast(context, '笔记已保存');
                if (_selectedGroup != null) {
                  _selectGroup(_selectedGroup!, openSheetOnPhone: false);
                }
              }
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

  void _openPhoneDetailModal(PersonalBankGroupNode node) {
    showCupertinoAdaptiveModal<void>(
      context: context,
      title: '${node.name}（${node.count}）',
      builder: (ctx) => _buildQuestionDetailList(ctx.qmCupertino),
    );
  }

  @override
  Widget build(BuildContext context) {
    final biz = ref.watch(activeBusinessTypeProvider);
    if (_loadedBiz != null && _loadedBiz != biz) {
      Future.microtask(_loadInitial);
    }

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
            CupertinoPageHeader(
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
                if (_activeTab != 3 && _detailQuestions.isNotEmpty)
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
                _loadHistory(b);
              } else {
                _loadGroups(b);
              }
            },
          ),
          const SizedBox(height: 12),
          if (_activeTab != 3)
            Row(
              children: [
                CupertinoSlidingSegmentedControl<PersonalBankGroupMode>(
                  groupValue: _groupMode,
                  children: const {
                    PersonalBankGroupMode.byKnowledgePoint: Padding(
                      padding: EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                      child: Text('按考点', style: TextStyle(fontSize: 12.5)),
                    ),
                    PersonalBankGroupMode.byPaper: Padding(
                      padding: EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                      child: Text('按试卷', style: TextStyle(fontSize: 12.5)),
                    ),
                  },
                  onValueChanged: (m) {
                    if (m == null || m == _groupMode) return;
                    setState(() => _groupMode = m);
                    _loadGroups(biz);
                  },
                ),
                const Spacer(),
                if (isPhone && _activeTab == 0)
                  CupertinoButton(
                    padding: EdgeInsets.zero,
                    minimumSize: Size.zero,
                    onPressed: _pickWrongRemovalRule,
                    child: const Text('移出规则', style: TextStyle(fontSize: 13)),
                  ),
              ],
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
          sliver: SliverToBoxAdapter(
            child: CupertinoListSection.insetGrouped(
              margin: EdgeInsets.zero,
              backgroundColor: CupertinoColors.transparent,
              children: [
                for (final node in _groups)
                  CupertinoListTile.notched(
                    backgroundColor: _selectedGroup?.id == node.id
                        ? p.accentTint
                        : p.cardBg,
                    title: Text(
                      node.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: _selectedGroup?.id == node.id
                            ? FontWeight.w600
                            : FontWeight.w400,
                      ),
                    ),
                    additionalInfo: Text('${node.count} 题'),
                    trailing: const CupertinoListTileChevron(),
                    onTap: () =>
                        _selectGroup(node, openSheetOnPhone: openSheet),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildWideDetailPane(QingMeiCupertinoPalette p) {
    if (_selectedGroup == null) {
      return const CupertinoEmptyView(
        icon: CupertinoIcons.doc_text_search,
        title: '选择左侧分组查看题目',
      );
    }
    if (_loadingDetail) return const CupertinoLoadingView();
    if (_detailError != null) {
      return CupertinoErrorView(
        error: _detailError!,
        onRetry: () => _selectGroup(_selectedGroup!, openSheetOnPhone: false),
      );
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: 28),
      child: _buildQuestionDetailList(p),
    );
  }

  Widget _buildQuestionDetailList(QingMeiCupertinoPalette p) {
    final fontScale = ref.watch(preferencesProvider).fontScale;
    if (_detailQuestions.isEmpty) {
      return const CupertinoEmptyView(
        icon: CupertinoIcons.doc_text,
        title: '该分组暂无题目',
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final q in _detailQuestions) ...[
          CupertinoGroupedCard(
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
                    CupertinoButton(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      minimumSize: Size.zero,
                      onPressed: () => context.push(
                        '/exercise/${Uri.encodeComponent(q.id)}?singleQuestion=true&title=${Uri.encodeComponent('单题精练')}',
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
          ),
          const SizedBox(height: 10),
        ],
      ],
    );
  }

  Widget _buildHistoryList(BusinessType biz, QingMeiCupertinoPalette p) {
    if (_loadingHistory) return const CupertinoLoadingView();
    if (_historyError != null) {
      return CupertinoErrorView(
        error: _historyError!,
        onRetry: () => _loadHistory(biz),
      );
    }
    if (_historyItems.isEmpty) {
      return const CupertinoEmptyView(
        icon: CupertinoIcons.clock,
        title: '暂无做题历史',
      );
    }

    return CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        CupertinoSliverRefreshControl(onRefresh: () => _loadHistory(biz)),
        SliverPadding(
          padding: const EdgeInsets.only(bottom: 24),
          sliver: SliverToBoxAdapter(
            child: CupertinoListSection.insetGrouped(
              margin: EdgeInsets.zero,
              backgroundColor: CupertinoColors.transparent,
              children: [
                for (final item in _historyItems)
                  CupertinoListTile.notched(
                    title: Text(
                      item.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 14.5),
                    ),
                    subtitle: Text(
                      '${item.doneCount}/${item.totalCount} 题'
                      '${item.accuracy != null ? ' · 正确率 ${item.accuracy!.toStringAsFixed(0)}%' : ''}'
                      ' · ${formatTimestamp(item.updatedAt)}',
                    ),
                    trailing: CupertinoPillBadge(
                      label: item.isFinished ? '已完成' : '继续',
                      color: item.isFinished ? p.success : p.accent,
                    ),
                    onTap: () => context.push(
                      '/exercise/${Uri.encodeComponent(item.paperId)}?recordId=${Uri.encodeComponent(item.recordId)}&title=${Uri.encodeComponent(item.title)}',
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

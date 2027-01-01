import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/controllers/controllers.dart';
import '../../core/models/models.dart';
import '../../core/state/app_providers.dart';
import '../../core/theme/qingmei_theme.dart';
import '../../widgets/adaptive_modal.dart';
import '../../widgets/rich_content.dart';
import '../../widgets/state_views.dart';
import 'suji_practice_view.dart';

class LawsRecitePage extends ConsumerStatefulWidget {
  const LawsRecitePage({super.key});

  @override
  ConsumerState<LawsRecitePage> createState() => _LawsRecitePageState();
}

class _LawsRecitePageState extends ConsumerState<LawsRecitePage>
    with SingleTickerProviderStateMixin {
  int _activeSegment = 0; // 0: 电子法条, 1: 985 背诵

  // Offline laws search & tree browsing state
  final _searchCtrl = TextEditingController();
  LawVersionInfo? _lawVersion;
  bool _checkingVersion = false;
  bool _syncingStatutes = false;
  bool _searchingLaws = false;
  Object? _lawSearchError;
  List<LawSearchHit> _lawHits = const [];
  Timer? _debounce;

  // Law catalog tree (分类 -> 法律 -> 编章节)
  int _lawSubMode = 0; // 0: 目录树浏览, 1: 关键词检索
  List<LawTreeNode> _lawTree = const [];
  bool _loadingLawTree = false;
  Object? _lawTreeError;
  final Set<String> _expandedLawNodeIds = <String>{};
  String? _selectedLawId;
  String? _selectedLawTitle;
  String? _selectedChapterTitle;
  List<LawArticle> _lawArticles = const [];
  bool _loadingLawArticles = false;
  Object? _lawArticlesError;

  // 985 Recite cards state
  final RequestGenerationGuard _reciteGuard = RequestGenerationGuard();
  bool _loadingRecite = true;
  Object? _reciteError;
  ReciteGraspStats? _reciteStats;
  List<ReciteSubjectOption> _reciteSubjects = const [];
  String? _selectedSubjectId;
  List<ReciteCardItem> _allCards = const [];
  int _cardFilter = 0; // 0: 全部, 1: 未掌握, 2: 重点
  int _cardIndex = 0;
  bool _updatingCard = false;

  late final AnimationController _flipCtrl;
  late final Animation<double> _flipAnim;
  final FocusNode _deckFocusNode = FocusNode();

  @override
  void initState() {
    super.initState();
    _flipCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 420),
    );
    _flipAnim = Tween<double>(begin: 0, end: math.pi).animate(
      CurvedAnimation(parent: _flipCtrl, curve: Curves.easeInOutCubic),
    );
    Future.microtask(() {
      _checkLawVersion();
      _loadLawTree();
      _loadReciteDeck();
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchCtrl.dispose();
    _flipCtrl.dispose();
    _deckFocusNode.dispose();
    super.dispose();
  }

  List<ReciteCardItem> get _filteredCards {
    switch (_cardFilter) {
      case 1:
        return _allCards
            .where((c) => c.graspStatus != ReciteGraspStatus.grasped)
            .toList();
      case 2:
        return _allCards.where((c) => c.isImportant).toList();
      default:
        return _allCards;
    }
  }

  Future<void> _checkLawVersion() async {
    setState(() => _checkingVersion = true);
    try {
      final info = await ref.read(qingMeiApiProvider).lawCheckVersion();
      if (!mounted) return;
      setState(() {
        _lawVersion = info;
        _checkingVersion = false;
      });
    } catch (_) {
      if (mounted) setState(() => _checkingVersion = false);
    }
  }

  Future<void> _syncStatutes() async {
    if (_syncingStatutes) return;
    setState(() => _syncingStatutes = true);
    try {
      final info = await ref.read(qingMeiApiProvider).lawSyncStatutes();
      if (!mounted) return;
      setState(() {
        _lawVersion = info;
        _syncingStatutes = false;
      });
      showQingMeiSnackBar(
        context,
        '法条库已更新：${info.totalLaws} 部法律，${info.totalArticles} 条',
      );
      _loadLawTree();
      if (_searchCtrl.text.trim().isNotEmpty) {
        _searchStatutes(_searchCtrl.text);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _syncingStatutes = false);
      showQingMeiSnackBar(
        context,
        e is ApiErrorDto ? e.message : '同步失败：$e',
        isError: true,
      );
    }
  }

  Future<void> _loadLawTree() async {
    setState(() {
      _loadingLawTree = true;
      _lawTreeError = null;
    });
    try {
      final tree = await ref.read(qingMeiApiProvider).lawGetTree();
      if (!mounted) return;
      setState(() {
        _lawTree = tree;
        _loadingLawTree = false;
        if (tree.isNotEmpty && _expandedLawNodeIds.isEmpty) {
          _expandedLawNodeIds.add(tree.first.id);
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _lawTreeError = e;
        _loadingLawTree = false;
      });
    }
  }

  Future<void> _selectLawNode({
    required String lawId,
    required String lawTitle,
    String? chapterTitle,
    bool isLeaf = false,
  }) async {
    setState(() {
      _selectedLawId = lawId;
      _selectedLawTitle = lawTitle;
      _selectedChapterTitle = chapterTitle;
      _loadingLawArticles = true;
      _lawArticlesError = null;
    });
    try {
      final list = await ref.read(qingMeiApiProvider).lawGetArticles(
            lawId,
            chapterTitle: chapterTitle,
            isLeaf: isLeaf,
            lawTitle: lawTitle,
            limit: 150,
          );
      if (!mounted) return;
      setState(() {
        _lawArticles = list;
        _loadingLawArticles = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _lawArticlesError = e;
        _loadingLawArticles = false;
      });
    }
  }

  void _onSearchChanged(String val) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 240), () {
      _searchStatutes(val);
    });
  }

  Future<void> _searchStatutes(String raw, {String? scopedLawId}) async {
    final kw = raw.trim();
    if (kw.isEmpty) {
      setState(() {
        _lawHits = const [];
        _lawSearchError = null;
      });
      return;
    }
    setState(() {
      _searchingLaws = true;
      _lawSearchError = null;
    });
    try {
      final hits = await ref.read(qingMeiApiProvider).lawSearchOffline(
            LawSearchQuery(
              keywords: kw,
              lawId: scopedLawId,
              limit: 50,
            ),
          );
      if (!mounted) return;
      setState(() {
        _lawHits = hits;
        _searchingLaws = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _lawSearchError = e;
        _searchingLaws = false;
      });
    }
  }

  Future<void> _loadReciteDeck() async {
    final token = _reciteGuard.next();
    if (mounted) {
      setState(() {
        _loadingRecite = true;
        _reciteError = null;
      });
    }
    try {
      final biz = ref.read(activeBusinessTypeProvider);
      final api = ref.read(qingMeiApiProvider);
      List<ReciteSubjectOption> subjects = _reciteSubjects;
      try {
        subjects = await api.lawReciteSubjects(businessType: biz);
      } catch (_) {}
      if (!mounted || !_reciteGuard.isCurrent(token)) return;
      if (_selectedSubjectId != null &&
          !subjects.any((s) => s.id == _selectedSubjectId)) {
        _selectedSubjectId = null;
      }
      final results = await Future.wait([
        api.lawReciteStats(),
        api.lawReciteCards(subjectId: _selectedSubjectId),
      ]);
      if (!mounted || !_reciteGuard.isCurrent(token)) return;
      setState(() {
        _reciteSubjects = subjects;
        _reciteStats = results[0] as ReciteGraspStats;
        _allCards = results[1] as List<ReciteCardItem>;
        _cardIndex = 0;
        _loadingRecite = false;
      });
      _flipCtrl.value = 0;
    } catch (e) {
      if (!mounted || !_reciteGuard.isCurrent(token)) return;
      setState(() {
        _reciteError = e;
        _loadingRecite = false;
      });
    }
  }

  void _toggleFlip() {
    if (_flipCtrl.isAnimating) return;
    if (_flipCtrl.value < 0.5) {
      _flipCtrl.forward();
    } else {
      _flipCtrl.reverse();
    }
  }

  void _goToCard(int nextIndex) {
    final cards = _filteredCards;
    if (cards.isEmpty) return;
    final clamped = nextIndex.clamp(0, cards.length - 1);
    if (clamped == _cardIndex) return;
    _flipCtrl.value = 0;
    setState(() => _cardIndex = clamped);
  }

  Future<void> _markCurrentCard({
    ReciteGraspStatus? status,
    bool? isImportant,
  }) async {
    final cards = _filteredCards;
    if (cards.isEmpty || _updatingCard) return;
    final current = cards[_cardIndex.clamp(0, cards.length - 1)];

    setState(() => _updatingCard = true);
    try {
      final biz = ref.read(activeBusinessTypeProvider);
      await ref.read(qingMeiApiProvider).lawMarkReciteCard(
            UpdateReciteCardStatusRequest(
              cardId: current.id,
              graspStatus: status,
              isImportant: isImportant,
            ),
            answerId: current.answerId,
            businessType: current.businessType ?? biz,
          );
      if (!mounted) return;

      final updatedAll = [
        for (final c in _allCards)
          if (c.id == current.id)
            c.copyWith(graspStatus: status, isImportant: isImportant)
          else
            c,
      ];

      // Refresh stats in background
      ReciteGraspStats? refreshedStats;
      try {
        refreshedStats = await ref.read(qingMeiApiProvider).lawReciteStats();
      } catch (_) {}

      if (!mounted) return;
      setState(() {
        _allCards = updatedAll;
        if (refreshedStats != null) _reciteStats = refreshedStats;
        final nextLen = _filteredCards.length;
        if (nextLen == 0) {
          _cardIndex = 0;
        } else if (_cardIndex >= nextLen) {
          _cardIndex = nextLen - 1;
        }
        _updatingCard = false;
      });

      if (status != null) {
        showQingMeiSnackBar(
          context,
          status == ReciteGraspStatus.grasped ? '已掌握' : '已标为未掌握',
        );
        if (_cardIndex < _filteredCards.length - 1) {
          _goToCard(_cardIndex + 1);
        }
      } else if (isImportant != null) {
        showQingMeiSnackBar(
          context,
          isImportant ? '已标为重点' : '已取消重点',
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _updatingCard = false);
      showQingMeiSnackBar(
        context,
        e is ApiErrorDto ? e.message : '操作失败：$e',
        isError: true,
      );
    }
  }

  KeyEventResult _onDeckKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent || _activeSegment != 1) {
      return KeyEventResult.ignored;
    }
    final primary = FocusManager.instance.primaryFocus;
    if (primary?.context?.widget is EditableText) {
      return KeyEventResult.ignored;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
      _goToCard(_cardIndex - 1);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
      _goToCard(_cardIndex + 1);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.space) {
      _toggleFlip();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<BusinessType>(activeBusinessTypeProvider, (prev, next) {
      if (prev != null && prev != next) {
        _loadReciteDeck();
      }
    });
    ref.watch(activeBusinessTypeProvider);
    final width = MediaQuery.sizeOf(context).width;
    final isPhone = QingMeiBreakpoints.isPhone(width);
    final pad = isPhone ? 14.0 : 24.0;
    final cs = Theme.of(context).colorScheme;
    final ext = context.qmColors;

    return Focus(
      focusNode: _deckFocusNode,
      onKeyEvent: _onDeckKeyEvent,
      child: Padding(
        padding: EdgeInsets.fromLTRB(pad, isPhone ? 12 : 20, pad, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            QingMeiPageHeader(
              title: '法条与背诵',
              icon: Icons.gavel_rounded,
              actions: [
                if (_activeSegment == 0)
                  FilledButton.tonalIcon(
                    onPressed: _syncingStatutes ? null : _syncStatutes,
                    icon: _syncingStatutes
                        ? const SizedBox(
                            width: 15,
                            height: 15,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.sync_rounded, size: 17),
                    label: Text(_syncingStatutes ? '同步中...' : '同步法条'),
                  )
                else
                  OutlinedButton.icon(
                    onPressed: _loadReciteDeck,
                    icon: const Icon(Icons.refresh_rounded, size: 17),
                    label: const Text('刷新'),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            SegmentedButton<int>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(
                  value: 0,
                  icon: Icon(Icons.manage_search_rounded, size: 17),
                  label: Text('电子法条'),
                ),
                ButtonSegment(
                  value: 1,
                  icon: Icon(Icons.style_rounded, size: 17),
                  label: Text('985 背诵'),
                ),
                ButtonSegment(
                  value: 2,
                  icon: Icon(Icons.bolt_rounded, size: 17),
                  label: Text('速记刷题'),
                ),
              ],
              selected: {_activeSegment},
              onSelectionChanged: (set) {
                setState(() => _activeSegment = set.first);
                if (set.first == 1) {
                  _deckFocusNode.requestFocus();
                }
              },
            ),
            const SizedBox(height: 16),
            Expanded(
              child: _activeSegment == 0
                  ? _buildLawsSearchPane(cs, ext, isPhone)
                  : (_activeSegment == 1
                      ? _buildReciteDeckPane(cs, ext, isPhone)
                      : const SujiPracticeView()),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLawsSearchPane(
    ColorScheme cs,
    QingMeiColors ext,
    bool isPhone,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 10,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          alignment: WrapAlignment.spaceBetween,
          children: [
            SegmentedButton<int>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(
                  value: 0,
                  icon: Icon(Icons.account_tree_outlined, size: 16),
                  label: Text('目录树浏览'),
                ),
                ButtonSegment(
                  value: 1,
                  icon: Icon(Icons.search_rounded, size: 16),
                  label: Text('关键词检索'),
                ),
              ],
              selected: {_lawSubMode},
              onSelectionChanged: (sel) {
                setState(() => _lawSubMode = sel.first);
                if (sel.first == 0 && _lawTree.isEmpty && !_loadingLawTree) {
                  _loadLawTree();
                }
              },
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.offline_bolt_rounded, size: 16, color: ext.success),
                const SizedBox(width: 6),
                Text(
                  _checkingVersion
                      ? '检查版本中...'
                      : _lawVersion != null && _lawVersion!.totalArticles > 0
                          ? '${_lawVersion!.version.isEmpty ? "已同步" : "v${_lawVersion!.version}"} · ${_lawVersion!.totalLaws} 部 · ${_lawVersion!.totalArticles} 条'
                          : '点击右上角「同步法条」缓存离线全文',
                  style: Theme.of(context)
                      .textTheme
                      .bodySmall
                      ?.copyWith(color: cs.onSurfaceVariant),
                ),
              ],
            ),
          ],
        ),
        if (_syncingStatutes) ...[
          const SizedBox(height: 8),
          const LinearProgressIndicator(),
        ],
        const SizedBox(height: 12),
        Expanded(
          child: _lawSubMode == 0
              ? _buildLawTreeBrowser(cs, ext, isPhone)
              : _buildLawKeywordSearchPane(cs, ext, isPhone),
        ),
      ],
    );
  }

  Widget _buildLawTreeBrowser(
    ColorScheme cs,
    QingMeiColors ext,
    bool isPhone,
  ) {
    if (_loadingLawTree) {
      return const QingMeiLoadingView(message: '正在加载电子法条目录树...');
    }
    if (_lawTreeError != null && _lawTree.isEmpty) {
      return QingMeiErrorView(error: _lawTreeError!, onRetry: _loadLawTree);
    }
    if (_lawTree.isEmpty) {
      return QingMeiEmptyView(
        icon: Icons.account_tree_rounded,
        title: '暂无法条目录树',
        subtitle: '点击右上角「同步法条」拉取最新分类、法律与编章节目录',
        action: FilledButton.icon(
          onPressed: _syncStatutes,
          icon: const Icon(Icons.sync_rounded, size: 18),
          label: const Text('立即同步法条'),
        ),
      );
    }

    final width = MediaQuery.sizeOf(context).width;
    final splitLayout = width >= 900;

    Widget buildTreeNode(
      LawTreeNode node, {
      int depth = 0,
      String? ancestorLawId,
      String? ancestorLawTitle,
    }) {
      final isCategory = node.nodeType == 0;
      final isLaw = node.nodeType == 1;
      final isLeaf = node.nodeType == 4;
      final effectiveLawId = isLaw ? node.id : (ancestorLawId ?? node.id);
      final effectiveLawTitle =
          isLaw ? node.title : (ancestorLawTitle ?? node.title);
      final hasChildren = node.children.isNotEmpty;
      final expanded = _expandedLawNodeIds.contains(node.id);
      final isSelected = _selectedLawId == effectiveLawId &&
          ((isLaw && _selectedChapterTitle == null) ||
              (!isLaw && !isCategory && _selectedChapterTitle == node.title));

      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: () {
              if (isCategory) {
                setState(() {
                  if (expanded) {
                    _expandedLawNodeIds.remove(node.id);
                  } else {
                    _expandedLawNodeIds.add(node.id);
                  }
                });
                return;
              }
              if (isLaw) {
                if (hasChildren) {
                  setState(() {
                    if (expanded) {
                      _expandedLawNodeIds.remove(node.id);
                    } else {
                      _expandedLawNodeIds.add(node.id);
                    }
                  });
                }
                _selectLawNode(
                  lawId: node.id,
                  lawTitle: node.title,
                  isLeaf: false,
                );
                return;
              }
              // Chapter / section or direct leaf node
              if (hasChildren) {
                setState(() {
                  if (expanded) {
                    _expandedLawNodeIds.remove(node.id);
                  } else {
                    _expandedLawNodeIds.add(node.id);
                  }
                });
              }
              _selectLawNode(
                lawId: effectiveLawId,
                lawTitle: effectiveLawTitle,
                chapterTitle: isLeaf && ancestorLawId == null ? null : node.title,
                isLeaf: isLeaf && ancestorLawId == null,
              );
            },
            child: Container(
              padding: EdgeInsets.fromLTRB(10.0 + depth * 14.0, 9, 10, 9),
              decoration: BoxDecoration(
                color: isSelected
                    ? cs.primaryContainer.withValues(alpha: 0.55)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  if (hasChildren)
                    Icon(
                      expanded
                          ? Icons.keyboard_arrow_down_rounded
                          : Icons.keyboard_arrow_right_rounded,
                      size: 18,
                      color: cs.onSurfaceVariant,
                    )
                  else
                    Icon(
                      isLaw
                          ? Icons.menu_book_rounded
                          : Icons.article_outlined,
                      size: 16,
                      color: isSelected ? cs.primary : cs.onSurfaceVariant,
                    ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      node.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: depth == 0 ? 14 : (depth == 1 ? 13.5 : 12.8),
                        fontWeight: depth <= 1 || isSelected
                            ? FontWeight.w700
                            : FontWeight.w500,
                        color: isSelected ? cs.primary : cs.onSurface,
                      ),
                    ),
                  ),
                  if (node.articleCount > 0)
                    Text(
                      '${node.articleCount}',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (hasChildren && expanded)
            for (final child in node.children)
              buildTreeNode(
                child,
                depth: depth + 1,
                ancestorLawId: effectiveLawId,
                ancestorLawTitle: effectiveLawTitle,
              ),
        ],
      );
    }

    final treeWidget = QingMeiSectionCard(
      color: ext.surfacePaper,
      padding: const EdgeInsets.all(10),
      child: ListView(
        children: [
          for (final root in _lawTree) buildTreeNode(root),
        ],
      ),
    );

    final articlesWidget = QingMeiSectionCard(
      color: ext.surfacePaper,
      padding: const EdgeInsets.all(16),
      child: _selectedLawId == null
          ? const QingMeiEmptyView(
              icon: Icons.menu_book_rounded,
              title: '请从目录树选择法律或章节',
              subtitle: '支持按「法律分类 → 法律 → 编/章/节」逐级定位条文',
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    if (!splitLayout)
                      IconButton(
                        tooltip: '返回目录树',
                        onPressed: () => setState(() {
                          _selectedLawId = null;
                          _selectedLawTitle = null;
                          _selectedChapterTitle = null;
                        }),
                        icon: const Icon(Icons.arrow_back_rounded, size: 19),
                      ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _selectedLawTitle ?? '电子法条',
                            style: const TextStyle(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          if (_selectedChapterTitle != null)
                            Text(
                              _selectedChapterTitle!,
                              style: TextStyle(
                                fontSize: 12.5,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                        ],
                      ),
                    ),
                    OutlinedButton.icon(
                      onPressed: () {
                        setState(() => _lawSubMode = 1);
                        if (_searchCtrl.text.trim().isNotEmpty) {
                          _searchStatutes(
                            _searchCtrl.text,
                            scopedLawId: _selectedLawId,
                          );
                        }
                      },
                      icon: const Icon(Icons.search_rounded, size: 16),
                      label: const Text('搜本法'),
                    ),
                  ],
                ),
                const Divider(height: 18),
                Expanded(
                  child: _loadingLawArticles
                      ? const QingMeiLoadingView(message: '加载条文中...')
                      : _lawArticlesError != null
                          ? QingMeiErrorView(
                              error: _lawArticlesError!,
                              onRetry: () => _selectLawNode(
                                lawId: _selectedLawId!,
                                lawTitle: _selectedLawTitle ?? '',
                                chapterTitle: _selectedChapterTitle,
                              ),
                            )
                          : _lawArticles.isEmpty
                              ? const QingMeiEmptyView(
                                  icon: Icons.article_outlined,
                                  title: '该节点暂无条文内容',
                                  subtitle: '可点击具体子章节或先同步法条库',
                                )
                              : ListView.separated(
                                  itemCount: _lawArticles.length,
                                  separatorBuilder: (_, _) =>
                                      const Divider(height: 18),
                                  itemBuilder: (ctx, i) {
                                    final art = _lawArticles[i];
                                    return Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Wrap(
                                          spacing: 8,
                                          runSpacing: 4,
                                          crossAxisAlignment:
                                              WrapCrossAlignment.center,
                                          children: [
                                            Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                horizontal: 8,
                                                vertical: 2,
                                              ),
                                              decoration: BoxDecoration(
                                                color: cs.primaryContainer,
                                                borderRadius:
                                                    BorderRadius.circular(8),
                                              ),
                                              child: Text(
                                                art.articleNo,
                                                style: TextStyle(
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.w700,
                                                  color: cs.onPrimaryContainer,
                                                ),
                                              ),
                                            ),
                                            if (art.chapterTitle != null &&
                                                art.chapterTitle!.isNotEmpty)
                                              Text(
                                                art.chapterTitle!,
                                                style: TextStyle(
                                                  fontSize: 12,
                                                  color: cs.onSurfaceVariant,
                                                ),
                                              ),
                                          ],
                                        ),
                                        const SizedBox(height: 6),
                                        SelectableText(
                                          art.content,
                                          style: const TextStyle(
                                            fontSize: 14.5,
                                            height: 1.65,
                                          ),
                                        ),
                                      ],
                                    );
                                  },
                                ),
                ),
              ],
            ),
    );

    if (splitLayout) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(width: 330, child: treeWidget),
          const SizedBox(width: 14),
          Expanded(child: articlesWidget),
        ],
      );
    }

    return _selectedLawId == null ? treeWidget : articlesWidget;
  }

  Widget _buildLawKeywordSearchPane(
    ColorScheme cs,
    QingMeiColors ext,
    bool isPhone,
  ) {
    final samples = const [
      '民法典 善意取得',
      '刑法 正当防卫',
      '民诉 管辖',
      '行政许可 撤销',
      '公司法 股东出资',
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Centered search bar + version info
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: QingMeiSectionCard(
              color: ext.surfacePaper,
              padding: EdgeInsets.all(isPhone ? 14 : 18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: _searchCtrl,
                    decoration: InputDecoration(
                      hintText: _selectedLawTitle != null
                          ? '在《$_selectedLawTitle》中检索（或清空范围全库搜）'
                          : '输入关键词，空格分隔（如：民法典 抵押权）',
                      prefixIcon: Icon(Icons.search_rounded, color: cs.primary),
                      suffixIcon: _searchCtrl.text.isNotEmpty
                          ? IconButton(
                              tooltip: '清空',
                              icon: const Icon(Icons.clear_rounded),
                              onPressed: () {
                                _searchCtrl.clear();
                                _searchStatutes('');
                              },
                            )
                          : null,
                    ),
                    onChanged: _onSearchChanged,
                    onSubmitted: (v) =>
                        _searchStatutes(v, scopedLawId: _selectedLawId),
                  ),
                  if (_selectedLawTitle != null) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      children: [
                        InputChip(
                          label: Text('限定范围：$_selectedLawTitle'),
                          onDeleted: () {
                            setState(() {
                              _selectedLawId = null;
                              _selectedLawTitle = null;
                              _selectedChapterTitle = null;
                            });
                            if (_searchCtrl.text.trim().isNotEmpty) {
                              _searchStatutes(_searchCtrl.text);
                            }
                          },
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final q in samples)
                        ActionChip(
                          label: Text(q),
                          onPressed: () {
                            _searchCtrl.text = q;
                            _searchStatutes(q, scopedLawId: _selectedLawId);
                          },
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 14),
        Expanded(
          child: _searchingLaws
              ? const QingMeiLoadingView(message: '搜索中...')
              : _lawSearchError != null
                  ? QingMeiErrorView(
                      error: _lawSearchError!,
                      onRetry: () => _searchStatutes(_searchCtrl.text),
                    )
                  : _lawHits.isEmpty
                      ? QingMeiEmptyView(
                          icon: Icons.gavel_rounded,
                          title: _searchCtrl.text.trim().isEmpty
                              ? '输入关键词搜索法条'
                              : '未找到相关法条',
                          subtitle: _searchCtrl.text.trim().isEmpty
                              ? null
                              : '可更换关键词或同步最新法条',
                        )
                      : Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 860),
                            child: ListView.separated(
                              itemCount: _lawHits.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(height: 10),
                              itemBuilder: (ctx, idx) {
                                final hit = _lawHits[idx];
                                return QingMeiSectionCard(
                                  color: ext.surfacePaper,
                                  padding: const EdgeInsets.all(16),
                                  onTap: () => showAdaptiveDialogOrSheet<void>(
                                    context: context,
                                    title: '${hit.lawTitle} · ${hit.articleNo}',
                                    builder: (_) => ConstrainedBox(
                                      constraints: const BoxConstraints(
                                        maxHeight: 540,
                                      ),
                                      child: SingleChildScrollView(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            if (hit.chapterTitle != null &&
                                                hit.chapterTitle!.isNotEmpty) ...[
                                              Text(
                                                hit.chapterTitle!,
                                                style: Theme.of(context)
                                                    .textTheme
                                                    .labelLarge
                                                    ?.copyWith(
                                                      color: cs.onSurfaceVariant,
                                                    ),
                                              ),
                                              const SizedBox(height: 10),
                                            ],
                                            RichHtmlView(
                                              html: hit.contentHtml.isNotEmpty
                                                  ? hit.contentHtml
                                                  : hit.snippetHtml,
                                              fontSize: 15.5,
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Wrap(
                                        spacing: 8,
                                        runSpacing: 4,
                                        crossAxisAlignment:
                                            WrapCrossAlignment.center,
                                        children: [
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 9,
                                              vertical: 3,
                                            ),
                                            decoration: BoxDecoration(
                                              color: cs.primaryContainer,
                                              borderRadius:
                                                  BorderRadius.circular(8),
                                            ),
                                            child: Text(
                                              hit.lawTitle,
                                              style: TextStyle(
                                                fontSize: 12,
                                                fontWeight: FontWeight.w700,
                                                color: cs.onPrimaryContainer,
                                              ),
                                            ),
                                          ),
                                          Text(
                                            hit.articleNo,
                                            style: Theme.of(context)
                                                .textTheme
                                                .titleSmall
                                                ?.copyWith(
                                                  fontWeight: FontWeight.w800,
                                                ),
                                          ),
                                          if (hit.chapterTitle != null &&
                                              hit.chapterTitle!.isNotEmpty)
                                            Text(
                                              hit.chapterTitle!,
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .bodySmall
                                                  ?.copyWith(
                                                    color: cs.onSurfaceVariant,
                                                  ),
                                            ),
                                        ],
                                      ),
                                      const SizedBox(height: 10),
                                      RichHtmlView(
                                        html: hit.snippetHtml,
                                        fontSize: 14.5,
                                      ),
                                    ],
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
        ),
      ],
    );
  }

  Widget _buildReciteDeckPane(
    ColorScheme cs,
    QingMeiColors ext,
    bool isPhone,
  ) {
    if (_loadingRecite) {
      return const QingMeiLoadingView(message: '加载中...');
    }
    if (_reciteError != null) {
      return QingMeiErrorView(error: _reciteError!, onRetry: _loadReciteDeck);
    }

    final stats = _reciteStats ?? const ReciteGraspStats();
    final cards = _filteredCards;
    final currentCard =
        cards.isNotEmpty ? cards[_cardIndex.clamp(0, cards.length - 1)] : null;
    final graspProgress = stats.totalCards > 0
        ? (stats.graspedCount / stats.totalCards).clamp(0.0, 1.0)
        : 0.0;

    return SingleChildScrollView(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 780),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Mastery stats bar
              QingMeiSectionCard(
                color: ext.surfacePaper,
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 12,
                      runSpacing: 8,
                      alignment: WrapAlignment.spaceBetween,
                      children: [
                        _StatPill(
                          label: '总卡片',
                          value: '${stats.totalCards}',
                          color: cs.primary,
                        ),
                        _StatPill(
                          label: '已掌握',
                          value: '${stats.graspedCount}',
                          color: ext.success,
                        ),
                        _StatPill(
                          label: '未掌握',
                          value: '${stats.notGraspedCount}',
                          color: cs.error,
                        ),
                        _StatPill(
                          label: '重点',
                          value: '${stats.importantCount}',
                          color: ext.warning,
                        ),
                        _StatPill(
                          label: '今日复习',
                          value: '${stats.todayReviewed}',
                          color: cs.tertiary,
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(999),
                      child: LinearProgressIndicator(
                        value: graspProgress,
                        minHeight: 6,
                        backgroundColor: ext.surfaceContainer,
                      ),
                    ),
                    if (stats.weekTrend.isNotEmpty) ...[
                      const SizedBox(height: 14),
                      Text(
                        '本周背诵掌握趋势（周一至周日）',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 8),
                      SizedBox(
                        height: 68,
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            for (int i = 0;
                                i < stats.weekTrend.length && i < 7;
                                i++)
                              Expanded(
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.end,
                                  children: [
                                    Text(
                                      '${stats.weekTrend[i]}',
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        color: cs.onSurfaceVariant,
                                      ),
                                    ),
                                    const SizedBox(height: 3),
                                    Container(
                                      width: 14,
                                      height: (() {
                                        final maxVal = stats.weekTrend.fold<int>(
                                            1, (a, b) => a > b ? a : b);
                                        return (stats.weekTrend[i] /
                                                    maxVal *
                                                    32.0)
                                                .clamp(4.0, 32.0);
                                      })(),
                                      decoration: BoxDecoration(
                                        color: cs.primary,
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      const [
                                        '一',
                                        '二',
                                        '三',
                                        '四',
                                        '五',
                                        '六',
                                        '日'
                                      ][i],
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: cs.onSurfaceVariant,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 12),
              if (_reciteSubjects.isNotEmpty) ...[
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      ChoiceChip(
                        label: const Text('全部科目'),
                        selected: _selectedSubjectId == null,
                        onSelected: (_) {
                          if (_selectedSubjectId != null) {
                            setState(() => _selectedSubjectId = null);
                            _loadReciteDeck();
                          }
                        },
                      ),
                      const SizedBox(width: 8),
                      for (final sub in _reciteSubjects) ...[
                        ChoiceChip(
                          label: Text(
                            sub.totalCards > 0
                                ? '${sub.name} (${sub.graspedCount}/${sub.totalCards})'
                                : sub.name,
                          ),
                          selected: _selectedSubjectId == sub.id,
                          onSelected: (_) {
                            if (_selectedSubjectId != sub.id) {
                              setState(() => _selectedSubjectId = sub.id);
                              _loadReciteDeck();
                            }
                          },
                        ),
                        const SizedBox(width: 8),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 10),
              ],
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  ChoiceChip(
                    label: Text('全部 (${_allCards.length})'),
                    selected: _cardFilter == 0,
                    onSelected: (_) {
                      _flipCtrl.value = 0;
                      setState(() {
                        _cardFilter = 0;
                        _cardIndex = 0;
                      });
                    },
                  ),
                  ChoiceChip(
                    label: const Text('待掌握'),
                    selected: _cardFilter == 1,
                    onSelected: (_) {
                      _flipCtrl.value = 0;
                      setState(() {
                        _cardFilter = 1;
                        _cardIndex = 0;
                      });
                    },
                  ),
                  ChoiceChip(
                    label: const Text('重点标注'),
                    selected: _cardFilter == 2,
                    onSelected: (_) {
                      _flipCtrl.value = 0;
                      setState(() {
                        _cardFilter = 2;
                        _cardIndex = 0;
                      });
                    },
                  ),
                ],
              ),
              const SizedBox(height: 16),
              if (currentCard == null)
                const QingMeiEmptyView(
                  icon: Icons.style_outlined,
                  title: '暂无背诵卡片',
                )
              else ...[
                // 3D Y-axis flip card with swipe gesture
                GestureDetector(
                  onTap: _toggleFlip,
                  onHorizontalDragEnd: (details) {
                    final vx = details.primaryVelocity ?? 0;
                    if (vx < -200) {
                      _goToCard(_cardIndex + 1);
                    } else if (vx > 200) {
                      _goToCard(_cardIndex - 1);
                    }
                  },
                  child: AnimatedBuilder(
                    animation: _flipAnim,
                    builder: (ctx, _) {
                      final angle = _flipAnim.value;
                      final isBack = angle > math.pi / 2;
                      return Transform(
                        alignment: Alignment.center,
                        transform: Matrix4.identity()
                          ..setEntry(3, 2, 0.001)
                          ..rotateY(angle),
                        child: isBack
                            ? Transform(
                                alignment: Alignment.center,
                                transform: Matrix4.identity()..rotateY(math.pi),
                                child: _ReciteCardFace(
                                  card: currentCard,
                                  isBack: true,
                                  index: _cardIndex,
                                  total: cards.length,
                                  isPhone: isPhone,
                                ),
                              )
                            : _ReciteCardFace(
                                card: currentCard,
                                isBack: false,
                                index: _cardIndex,
                                total: cards.length,
                                isPhone: isPhone,
                              ),
                      );
                    },
                  ),
                ),
                const SizedBox(height: 16),
                // Card navigation & grasp actions
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  alignment: WrapAlignment.center,
                  children: [
                    OutlinedButton.icon(
                      onPressed: _cardIndex > 0
                          ? () => _goToCard(_cardIndex - 1)
                          : null,
                      icon: const Icon(Icons.chevron_left_rounded, size: 19),
                      label: const Text('上一张'),
                    ),
                    FilledButton.tonalIcon(
                      onPressed: _toggleFlip,
                      icon: const Icon(Icons.flip_rounded, size: 18),
                      label: const Text('翻面'),
                    ),
                    OutlinedButton.icon(
                      onPressed: _cardIndex < cards.length - 1
                          ? () => _goToCard(_cardIndex + 1)
                          : null,
                      icon: const Icon(Icons.chevron_right_rounded, size: 19),
                      label: const Text('下一张'),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  alignment: WrapAlignment.center,
                  children: [
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: ext.success,
                        foregroundColor: Colors.white,
                      ),
                      onPressed: _updatingCard
                          ? null
                          : () => _markCurrentCard(
                                status: ReciteGraspStatus.grasped,
                              ),
                      icon: const Icon(Icons.check_circle_rounded, size: 18),
                      label: const Text('已掌握'),
                    ),
                    FilledButton.tonalIcon(
                      onPressed: _updatingCard
                          ? null
                          : () => _markCurrentCard(
                                status: ReciteGraspStatus.notGrasped,
                              ),
                      icon: Icon(Icons.replay_rounded, size: 18, color: cs.error),
                      label: Text('未掌握', style: TextStyle(color: cs.error)),
                    ),
                    OutlinedButton.icon(
                      onPressed: _updatingCard
                          ? null
                          : () => _markCurrentCard(
                                isImportant: !currentCard.isImportant,
                              ),
                      icon: Icon(
                        currentCard.isImportant
                            ? Icons.star_rounded
                            : Icons.star_outline_rounded,
                        size: 18,
                        color: currentCard.isImportant
                            ? ext.warning
                            : cs.onSurfaceVariant,
                      ),
                      label: Text(currentCard.isImportant ? '取消重点' : '标为重点'),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  '空格翻面 · ←/→ 切卡',
                  textAlign: TextAlign.center,
                  style: Theme.of(context)
                      .textTheme
                      .labelSmall
                      ?.copyWith(color: cs.onSurfaceVariant),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _StatPill extends StatelessWidget {
  const _StatPill({
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Text(
          '$label ',
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
        ),
        Text(
          value,
          style: Theme.of(context).textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w800,
              ),
        ),
      ],
    );
  }
}

class _ReciteCardFace extends StatelessWidget {
  const _ReciteCardFace({
    required this.card,
    required this.isBack,
    required this.index,
    required this.total,
    required this.isPhone,
  });

  final ReciteCardItem card;
  final bool isBack;
  final int index;
  final int total;
  final bool isPhone;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ext = context.qmColors;

    return Container(
      constraints: BoxConstraints(minHeight: isPhone ? 280 : 340),
      padding: EdgeInsets.all(isPhone ? 18 : 26),
      decoration: BoxDecoration(
        color: isBack ? ext.surfaceContainerLow : ext.surfacePaper,
        borderRadius: BorderRadius.circular(26),
        border: Border.all(
          color: isBack ? cs.primary.withValues(alpha: 0.45) : ext.borderSubtle,
          width: isBack ? 1.5 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: isBack ? cs.primaryContainer : ext.surfaceContainer,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  isBack ? '背面' : '正面',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: isBack ? cs.onPrimaryContainer : cs.onSurfaceVariant,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  [
                    card.subjectName,
                    if (card.chapterName != null && card.chapterName!.isNotEmpty)
                      card.chapterName!,
                  ].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context)
                      .textTheme
                      .labelMedium
                      ?.copyWith(color: cs.onSurfaceVariant),
                ),
              ),
              if (card.isImportant)
                Icon(Icons.star_rounded, size: 18, color: ext.warning),
              const SizedBox(width: 6),
              Text(
                '${index + 1}/$total',
                style: Theme.of(context)
                    .textTheme
                    .labelMedium
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
            ],
          ),
          const SizedBox(height: 18),
          Text(
            card.title,
            style: Theme.of(context).textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w800,
                  height: 1.35,
                ),
          ),
          const SizedBox(height: 14),
          if (!isBack) ...[
            if (card.frontHtml.trim().isNotEmpty)
              RichHtmlView(html: card.frontHtml, fontSize: 15.5)
            else
              Text(
                '点击翻面查看答案',
                style: Theme.of(context)
                    .textTheme
                    .bodyMedium
                    ?.copyWith(color: cs.onSurfaceVariant, height: 1.6),
              ),
          ] else ...[
            if (card.backHtml.trim().isNotEmpty)
              RichHtmlView(html: card.backHtml, fontSize: 15)
            else
              Text(
                '暂无内容',
                style: Theme.of(context)
                    .textTheme
                    .bodyMedium
                    ?.copyWith(color: cs.onSurfaceVariant),
              ),
            if (card.keyPoints.isNotEmpty) ...[
              const SizedBox(height: 14),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final kp in card.keyPoints)
                    Chip(
                      label: Text(kp, style: const TextStyle(fontSize: 12)),
                      visualDensity: VisualDensity.compact,
                    ),
                ],
              ),
            ],
          ],
          const SizedBox(height: 18),
          Row(
            children: [
              Icon(Icons.touch_app_rounded, size: 15, color: cs.onSurfaceVariant),
              const SizedBox(width: 6),
              Text(
                isBack ? '点击翻回正面' : '点击翻面',
                style: Theme.of(context)
                    .textTheme
                    .labelSmall
                    ?.copyWith(color: cs.onSurfaceVariant),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

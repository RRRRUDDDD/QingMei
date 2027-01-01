import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/controllers/controllers.dart';
import '../../../core/models/models.dart';
import '../../../core/state/app_providers.dart';
import '../../../core/theme/cupertino_theme.dart';
import '../../../core/theme/qingmei_theme.dart' show QingMeiBreakpoints;
import '../../widgets/cupertino_rich_content.dart';
import '../../widgets/cupertino_state_views.dart';
import '../../widgets/cupertino_toast.dart';
import 'cupertino_suji_practice_view.dart';

/// Pure Apple HIG Electronic Laws (FTS5 offline search) & 985 Recite Flashcards page.
class CupertinoLawsRecitePage extends ConsumerStatefulWidget {
  const CupertinoLawsRecitePage({super.key});

  @override
  ConsumerState<CupertinoLawsRecitePage> createState() =>
      _CupertinoLawsRecitePageState();
}

class _CupertinoLawsRecitePageState
    extends ConsumerState<CupertinoLawsRecitePage> {
  int _mode = 0; // 0: 电子法条, 1: 985 背诵卡片

  // Statutes state
  LawVersionInfo? _lawVersion;
  bool _syncingLaws = false;
  final _searchCtrl = TextEditingController();
  bool _searching = false;
  List<LawSearchHit> _hits = const [];
  LawSearchHit? _selectedHit;
  Object? _lawError;
  Timer? _debounce;

  // Law tree browsing state
  int _lawSubMode = 0; // 0: 目录树, 1: 全文检索
  List<LawTreeNode> _lawTree = const [];
  bool _loadingTree = false;
  final Set<String> _expandedTreeIds = <String>{};
  String? _selectedLawId;
  String? _selectedLawTitle;
  String? _selectedChapterTitle;
  List<LawArticle> _lawArticles = const [];
  bool _loadingArticles = false;

  // Recite cards state
  final _reciteGuard = RequestGenerationGuard();
  final _searchGuard = RequestGenerationGuard();
  bool _loadingRecite = false;
  Object? _reciteError;
  ReciteGraspStats? _stats;
  List<ReciteSubjectOption> _reciteSubjects = const [];
  String? _selectedSubjectId;
  List<ReciteCardItem> _cards = const [];
  int _cardIndex = 0;
  bool _flipped = false;

  @override
  void initState() {
    super.initState();
    Future.microtask(_loadInitial);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _reciteGuard.invalidate();
    _searchGuard.invalidate();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadInitial() async {
    await Future.wait([
      _checkLawVersion(),
      _loadLawTree(),
      _loadReciteData(),
    ]);
  }

  Future<void> _loadLawTree() async {
    setState(() => _loadingTree = true);
    try {
      final tree = await ref.read(qingMeiApiProvider).lawGetTree();
      if (!mounted) return;
      setState(() {
        _lawTree = tree;
        _loadingTree = false;
        if (tree.isNotEmpty && _expandedTreeIds.isEmpty) {
          _expandedTreeIds.add(tree.first.id);
        }
      });
    } catch (_) {
      if (mounted) setState(() => _loadingTree = false);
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
      _loadingArticles = true;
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
        _loadingArticles = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingArticles = false);
    }
  }

  Future<void> _checkLawVersion() async {
    try {
      final info = await ref.read(qingMeiApiProvider).lawCheckVersion();
      if (!mounted) return;
      setState(() => _lawVersion = info);
    } catch (_) {}
  }

  Future<void> _syncStatutes() async {
    setState(() => _syncingLaws = true);
    try {
      final info = await ref.read(qingMeiApiProvider).lawSyncStatutes();
      if (!mounted) return;
      setState(() {
        _lawVersion = info;
        _syncingLaws = false;
      });
      await _loadLawTree();
      if (!mounted) return;
      showCupertinoToast(context, '法条库已同步（共 ${info.totalArticles} 条）');
    } catch (e) {
      if (!mounted) return;
      setState(() => _syncingLaws = false);
      showCupertinoToast(
        context,
        e is ApiErrorDto ? e.message : '同步法条失败：$e',
        isError: true,
      );
    }
  }

  Future<void> _searchStatutes(String raw) async {
    final kw = raw.trim();
    final token = _searchGuard.next();
    if (kw.isEmpty) {
      setState(() {
        _hits = const [];
        _selectedHit = null;
        _lawError = null;
      });
      return;
    }
    setState(() {
      _searching = true;
      _lawError = null;
    });
    try {
      final res = await ref
          .read(qingMeiApiProvider)
          .lawSearchOffline(LawSearchQuery(keywords: kw, limit: 50));
      if (!mounted || !_searchGuard.isCurrent(token)) return;
      setState(() {
        _hits = res;
        _selectedHit = res.isNotEmpty ? res.first : null;
        _searching = false;
      });
    } catch (e) {
      if (!mounted || !_searchGuard.isCurrent(token)) return;
      setState(() {
        _lawError = e;
        _searching = false;
      });
    }
  }

  Future<void> _loadReciteData({bool resetSubject = false}) async {
    final token = _reciteGuard.next();
    if (resetSubject) {
      _selectedSubjectId = null;
    }
    setState(() {
      _loadingRecite = true;
      _reciteError = null;
    });
    try {
      final biz = ref.read(activeBusinessTypeProvider);
      final api = ref.read(qingMeiApiProvider);
      List<ReciteSubjectOption> subjects = resetSubject ? const [] : _reciteSubjects;
      try {
        subjects = await api.lawReciteSubjects(businessType: biz);
      } catch (_) {}
      if (!mounted || !_reciteGuard.isCurrent(token)) return;
      final results = await Future.wait([
        api.lawReciteStats(),
        api.lawReciteCards(subjectId: _selectedSubjectId),
      ]);
      if (!mounted || !_reciteGuard.isCurrent(token)) return;
      setState(() {
        _reciteSubjects = subjects;
        _stats = results[0] as ReciteGraspStats;
        _cards = results[1] as List<ReciteCardItem>;
        _cardIndex = 0;
        _flipped = false;
        _loadingRecite = false;
      });
    } catch (e) {
      if (!mounted || !_reciteGuard.isCurrent(token)) return;
      setState(() {
        _reciteError = e;
        _loadingRecite = false;
      });
    }
  }

  Future<void> _markCard(
    ReciteCardItem card, {
    ReciteGraspStatus? status,
    bool? important,
  }) async {
    HapticFeedback.selectionClick();
    try {
      await ref.read(qingMeiApiProvider).lawMarkReciteCard(
            UpdateReciteCardStatusRequest(
              cardId: card.id,
              graspStatus: status,
              isImportant: important,
            ),
          );
      if (!mounted) return;
      setState(() {
        final prevStatus = card.graspStatus;
        if (status != null && status != prevStatus && _stats != null) {
          var grasped = _stats!.graspedCount;
          var notGrasped = _stats!.notGraspedCount;
          var unlearned = _stats!.unlearnedCount;
          switch (prevStatus) {
            case ReciteGraspStatus.grasped:
              if (grasped > 0) grasped -= 1;
            case ReciteGraspStatus.notGrasped:
              if (notGrasped > 0) notGrasped -= 1;
            case ReciteGraspStatus.unlearned:
              if (unlearned > 0) unlearned -= 1;
          }
          switch (status) {
            case ReciteGraspStatus.grasped:
              grasped += 1;
            case ReciteGraspStatus.notGrasped:
              notGrasped += 1;
            case ReciteGraspStatus.unlearned:
              unlearned += 1;
          }
          _stats = ReciteGraspStats(
            totalCards: _stats!.totalCards,
            graspedCount: grasped,
            notGraspedCount: notGrasped,
            unlearnedCount: unlearned,
            importantCount: _stats!.importantCount,
          );
        }
        _cards = [
          for (final c in _cards)
            if (c.id == card.id)
              c.copyWith(graspStatus: status, isImportant: important)
            else
              c,
        ];
        if (status != null && _cardIndex < _cards.length - 1) {
          _cardIndex += 1;
          _flipped = false;
        }
      });
    } catch (e) {
      if (mounted) showCupertinoToast(context, '标记失败：$e', isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<BusinessType>(activeBusinessTypeProvider, (prev, next) {
      if (prev != null && prev != next) {
        _loadReciteData(resetSubject: true);
      }
    });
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
              title: '法条与背诵',
              subtitle: _lawVersion != null && _lawVersion!.totalArticles > 0
                  ? '离线法条 ${_lawVersion!.totalArticles} 条 · v${_lawVersion!.version}'
                  : 'SQLite FTS5 全文毫秒检索与 985 速记卡片',
              leadingIcon: CupertinoIcons.book_fill,
              actions: [
                CupertinoButton.tinted(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                  minimumSize: Size.zero,
                  onPressed: _syncingLaws ? null : _syncStatutes,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_syncingLaws)
                        const CupertinoActivityIndicator(radius: 7)
                      else
                        const Icon(CupertinoIcons.cloud_download, size: 15),
                      const SizedBox(width: 5),
                      Text(
                        _syncingLaws ? '同步法条中...' : '同步离线法条',
                        style: const TextStyle(fontSize: 13),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
          ],
          CupertinoSlidingSegmentedControl<int>(
            groupValue: _mode,
            children: const {
              0: Padding(
                padding: EdgeInsets.symmetric(vertical: 6),
                child: Text('电子法条检索', style: TextStyle(fontSize: 13.5)),
              ),
              1: Padding(
                padding: EdgeInsets.symmetric(vertical: 6),
                child: Text('985 背诵', style: TextStyle(fontSize: 13.5)),
              ),
              2: Padding(
                padding: EdgeInsets.symmetric(vertical: 6),
                child: Text('速记刷题', style: TextStyle(fontSize: 13.5)),
              ),
            },
            onValueChanged: (v) {
              if (v == null) return;
              HapticFeedback.selectionClick();
              setState(() => _mode = v);
            },
          ),
          const SizedBox(height: 12),
          Expanded(
            child: _mode == 0
                ? _buildStatutesPane(p, isWide, isPhone)
                : (_mode == 1
                    ? _buildRecitePane(p)
                    : const CupertinoSujiPracticeView()),
          ),
        ],
      ),
    );
  }

  Widget _buildStatutesPane(
    QingMeiCupertinoPalette p,
    bool isWide,
    bool isPhone,
  ) {
    final fontScale = ref.watch(preferencesProvider).fontScale;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: CupertinoSlidingSegmentedControl<int>(
                groupValue: _lawSubMode,
                children: const {
                  0: Padding(
                    padding: EdgeInsets.symmetric(vertical: 4),
                    child: Text('目录树浏览', style: TextStyle(fontSize: 12.5)),
                  ),
                  1: Padding(
                    padding: EdgeInsets.symmetric(vertical: 4),
                    child: Text('关键词检索', style: TextStyle(fontSize: 12.5)),
                  ),
                },
                onValueChanged: (v) {
                  if (v == null) return;
                  setState(() => _lawSubMode = v);
                  if (v == 0 && _lawTree.isEmpty && !_loadingTree) {
                    _loadLawTree();
                  }
                },
              ),
            ),
            if (isPhone) ...[
              const SizedBox(width: 8),
              CupertinoButton.tinted(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                minimumSize: const Size(34, 34),
                onPressed: _syncingLaws ? null : _syncStatutes,
                child: _syncingLaws
                    ? const CupertinoActivityIndicator(radius: 7)
                    : const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(CupertinoIcons.cloud_download, size: 15),
                          SizedBox(width: 4),
                          Text('同步', style: TextStyle(fontSize: 12)),
                        ],
                      ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 10),
        if (_lawSubMode == 0)
          Expanded(child: _buildCupertinoLawTree(p, isWide, fontScale))
        else ...[
        CupertinoSearchTextField(
          controller: _searchCtrl,
          placeholder: '全文检索法条（如：表见代理、正当防卫、第584条）',
          onChanged: (v) {
            _debounce?.cancel();
            _debounce = Timer(
              const Duration(milliseconds: 280),
              () => _searchStatutes(v),
            );
          },
          onSubmitted: _searchStatutes,
        ),
        const SizedBox(height: 12),
        Expanded(
          child: _searching
              ? const CupertinoLoadingView(message: '正在检索离线法条...')
              : _lawError != null
                  ? CupertinoErrorView(
                      error: _lawError!,
                      onRetry: () => _searchStatutes(_searchCtrl.text),
                    )
                  : _hits.isEmpty
                      ? const CupertinoEmptyView(
                          icon: CupertinoIcons.book,
                          title: '离线法条全文检索',
                          subtitle: '输入关键词实时匹配民法典、刑法、诉讼法等全部条文',
                        )
                      : isWide
                          ? Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                SizedBox(
                                  width: 340,
                                  child: _buildHitList(p),
                                ),
                                const SizedBox(width: 16),
                                Expanded(
                                  child: _selectedHit == null
                                      ? const SizedBox.shrink()
                                      : SingleChildScrollView(
                                          padding:
                                              const EdgeInsets.only(bottom: 24),
                                          child: CupertinoGroupedCard(
                                            padding: const EdgeInsets.all(18),
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  '${_selectedHit!.lawTitle} · ${_selectedHit!.articleNo}',
                                                  style: TextStyle(
                                                    fontSize: 17,
                                                    fontWeight: FontWeight.w700,
                                                    color: p.accent,
                                                    decoration:
                                                        TextDecoration.none,
                                                  ),
                                                ),
                                                if (_selectedHit!.chapterTitle
                                                        ?.isNotEmpty ==
                                                    true) ...[
                                                  const SizedBox(height: 4),
                                                  Text(
                                                    _selectedHit!.chapterTitle!,
                                                    style: TextStyle(
                                                      fontSize: 13,
                                                      color: p.secondaryLabel,
                                                      decoration:
                                                          TextDecoration.none,
                                                    ),
                                                  ),
                                                ],
                                                const SizedBox(height: 12),
                                                CupertinoRichHtmlView(
                                                  html: _selectedHit!
                                                          .contentHtml
                                                          .isNotEmpty
                                                      ? _selectedHit!.contentHtml
                                                      : _selectedHit!
                                                          .snippetHtml,
                                                  fontSize: 15 * fontScale,
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                ),
                              ],
                            )
                          : _buildHitList(p, showFull: true),
        ),
        ],
      ],
    );
  }

  Widget _buildCupertinoLawTree(
    QingMeiCupertinoPalette p,
    bool isWide,
    double fontScale,
  ) {
    if (_loadingTree) {
      return const CupertinoLoadingView(message: '加载法条目录树...');
    }
    if (_lawTree.isEmpty) {
      return CupertinoEmptyView(
        icon: CupertinoIcons.book,
        title: '暂无法条目录树',
        subtitle: '同步离线法条后即可按分类、法律、编章节浏览',
        action: CupertinoButton.filled(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
          onPressed: _syncingLaws ? null : _syncStatutes,
          child: Text(
            _syncingLaws ? '同步法条中...' : '立即同步离线法条',
            style: const TextStyle(fontSize: 13.5),
          ),
        ),
      );
    }

    final visibleRows = <({
      LawTreeNode node,
      int depth,
      String effId,
      String effTitle,
      bool hasAncestorLaw,
    })>[];

    void flatten(
      List<LawTreeNode> nodes, {
      int depth = 0,
      String? ancestorLawId,
      String? ancestorLawTitle,
    }) {
      for (final node in nodes) {
        final isLaw = node.nodeType == 1;
        final effId = isLaw ? node.id : (ancestorLawId ?? node.id);
        final effTitle = isLaw ? node.title : (ancestorLawTitle ?? node.title);
        visibleRows.add((
          node: node,
          depth: depth,
          effId: effId,
          effTitle: effTitle,
          hasAncestorLaw: ancestorLawId != null,
        ));
        if (node.children.isNotEmpty && _expandedTreeIds.contains(node.id)) {
          flatten(
            node.children,
            depth: depth + 1,
            ancestorLawId: effId,
            ancestorLawTitle: effTitle,
          );
        }
      }
    }

    flatten(_lawTree);

    final treePane = CupertinoGroupedCard(
      padding: const EdgeInsets.all(10),
      child: ListView.builder(
        itemCount: visibleRows.length,
        itemBuilder: (ctx, idx) {
          final row = visibleRows[idx];
          final node = row.node;
          final isCategory = node.nodeType == 0;
          final isLaw = node.nodeType == 1;
          final isLeaf = node.nodeType == 4;
          final expanded = _expandedTreeIds.contains(node.id);
          final hasChildren = node.children.isNotEmpty;
          final selected = _selectedLawId == row.effId &&
              ((isLaw && _selectedChapterTitle == null) ||
                  (!isLaw &&
                      !isCategory &&
                      _selectedChapterTitle == node.title));
          return GestureDetector(
            onTap: () {
              if (hasChildren) {
                setState(() {
                  if (expanded) {
                    _expandedTreeIds.remove(node.id);
                  } else {
                    _expandedTreeIds.add(node.id);
                  }
                });
              }
              if (!isCategory) {
                _selectLawNode(
                  lawId: row.effId,
                  lawTitle: row.effTitle,
                  chapterTitle: isLaw || (isLeaf && !row.hasAncestorLaw)
                      ? null
                      : node.title,
                  isLeaf: isLeaf && !row.hasAncestorLaw,
                );
              }
            },
            child: Container(
              padding: EdgeInsets.fromLTRB(10.0 + row.depth * 12.0, 8, 10, 8),
              decoration: BoxDecoration(
                color: selected ? p.accentTint : CupertinoColors.transparent,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                children: [
                  Icon(
                    hasChildren
                        ? (expanded
                            ? CupertinoIcons.chevron_down
                            : CupertinoIcons.chevron_right)
                        : CupertinoIcons.doc_text,
                    size: 14,
                    color: selected ? p.accent : p.secondaryLabel,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      node.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: row.depth == 0 ? 14 : 13,
                        fontWeight: row.depth <= 1 || selected
                            ? FontWeight.w600
                            : FontWeight.w400,
                        color: selected ? p.accent : p.label,
                        decoration: TextDecoration.none,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );

    final articlePane = CupertinoGroupedCard(
      padding: const EdgeInsets.all(14),
      child: _selectedLawId == null
          ? const CupertinoEmptyView(
              icon: CupertinoIcons.book,
              title: '选择左侧法律或编章节',
              subtitle: '支持按分类 → 法律 → 编章节浏览离线条文',
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    if (!isWide)
                      CupertinoButton(
                        padding: EdgeInsets.zero,
                        minimumSize: const Size(28, 28),
                        onPressed: () => setState(() {
                          _selectedLawId = null;
                          _selectedLawTitle = null;
                          _selectedChapterTitle = null;
                        }),
                        child: const Icon(CupertinoIcons.back, size: 18),
                      ),
                    Expanded(
                      child: Text(
                        _selectedChapterTitle != null
                            ? '${_selectedLawTitle ?? ''} · $_selectedChapterTitle'
                            : (_selectedLawTitle ?? '条文'),
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: p.label,
                          decoration: TextDecoration.none,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Expanded(
                  child: _loadingArticles
                      ? const CupertinoLoadingView(message: '加载条文中...')
                      : _lawArticles.isEmpty
                          ? const CupertinoEmptyView(
                              icon: CupertinoIcons.doc_text,
                              title: '该节点暂无条文',
                            )
                          : ListView.separated(
                              itemCount: _lawArticles.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(height: 12),
                              itemBuilder: (ctx, i) {
                                final art = _lawArticles[i];
                                return Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      art.articleNo,
                                      style: TextStyle(
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w700,
                                        color: p.accent,
                                        decoration: TextDecoration.none,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      art.content,
                                      style: TextStyle(
                                        fontSize: 14 * fontScale,
                                        height: 1.55,
                                        color: p.label,
                                        decoration: TextDecoration.none,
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

    if (isWide) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(width: 310, child: treePane),
          const SizedBox(width: 14),
          Expanded(child: articlePane),
        ],
      );
    }
    return _selectedLawId == null ? treePane : articlePane;
  }

  Widget _buildHitList(QingMeiCupertinoPalette p, {bool showFull = false}) {
    final fontScale = ref.watch(preferencesProvider).fontScale;
    return ListView.separated(
      padding: const EdgeInsets.only(bottom: 24),
      itemCount: _hits.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (ctx, i) {
        final hit = _hits[i];
        final selected = _selectedHit?.articleId == hit.articleId;
        return CupertinoGroupedCard(
          padding: const EdgeInsets.all(13),
          color: (!showFull && selected) ? p.accentTint : p.cardBg,
          onTap: () => setState(() => _selectedHit = hit),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${hit.lawTitle} · ${hit.articleNo}',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: p.accent,
                  decoration: TextDecoration.none,
                ),
              ),
              const SizedBox(height: 6),
              CupertinoRichHtmlView(
                html: showFull && hit.contentHtml.isNotEmpty
                    ? hit.contentHtml
                    : hit.snippetHtml,
                fontSize: 13.5 * fontScale,
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildRecitePane(QingMeiCupertinoPalette p) {
    if (_loadingRecite) return const CupertinoLoadingView();
    if (_reciteError != null) {
      return CupertinoErrorView(
        error: _reciteError!,
        onRetry: _loadReciteData,
      );
    }
    if (_cards.isEmpty) {
      return const CupertinoEmptyView(
        icon: CupertinoIcons.layers_alt,
        title: '暂无背诵卡片',
        subtitle: '登录后可同步 985 法考速记卡片',
      );
    }

    final card = _cards[_cardIndex.clamp(0, _cards.length - 1)];
    final fontScale = ref.watch(preferencesProvider).fontScale;

    return SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: 28),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_reciteSubjects.isNotEmpty) ...[
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      CupertinoButton(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 6),
                        minimumSize: Size.zero,
                        color: _selectedSubjectId == null
                            ? p.accent
                            : p.tertiaryFill,
                        onPressed: () {
                          if (_selectedSubjectId != null) {
                            setState(() => _selectedSubjectId = null);
                            _loadReciteData();
                          }
                        },
                        child: Text(
                          '全部科目',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: _selectedSubjectId == null
                                ? CupertinoColors.white
                                : p.label,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      for (final sub in _reciteSubjects) ...[
                        CupertinoButton(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 6),
                          minimumSize: Size.zero,
                          color: _selectedSubjectId == sub.id
                              ? p.accent
                              : p.tertiaryFill,
                          onPressed: () {
                            if (_selectedSubjectId != sub.id) {
                              setState(() => _selectedSubjectId = sub.id);
                              _loadReciteData();
                            }
                          },
                          child: Text(
                            sub.name,
                            style: TextStyle(
                              fontSize: 12.5,
                              color: _selectedSubjectId == sub.id
                                  ? CupertinoColors.white
                                  : p.label,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 12),
              ],
              if (_stats != null) ...[
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    CupertinoPillBadge(
                      label: '已掌握 ${_stats!.graspedCount}',
                      color: p.success,
                    ),
                    CupertinoPillBadge(
                      label: '待巩固 ${_stats!.notGraspedCount}',
                      color: p.warning,
                    ),
                    CupertinoPillBadge(
                      label: '未学 ${_stats!.unlearnedCount}',
                      color: p.secondaryLabel,
                    ),
                    CupertinoPillBadge(
                      label: '${_cardIndex + 1} / ${_cards.length}',
                      color: p.accent,
                    ),
                  ],
                ),
                const SizedBox(height: 14),
              ],
              GestureDetector(
                onTap: () {
                  HapticFeedback.selectionClick();
                  setState(() => _flipped = !_flipped);
                },
                child: CupertinoGroupedCard(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          CupertinoPillBadge(
                            label: card.subjectName,
                            color: p.accent,
                          ),
                          const SizedBox(width: 8),
                          CupertinoPillBadge(
                            label: _flipped ? '背面 · 速记要点' : '正面 · 点击翻面',
                            color: _flipped ? p.success : p.secondaryLabel,
                          ),
                          const Spacer(),
                          CupertinoButton(
                            padding: EdgeInsets.zero,
                            minimumSize: const Size(30, 30),
                            onPressed: () => _markCard(
                              card,
                              important: !card.isImportant,
                            ),
                            child: Icon(
                              card.isImportant
                                  ? CupertinoIcons.star_fill
                                  : CupertinoIcons.star,
                              size: 20,
                              color: card.isImportant
                                  ? p.warning
                                  : p.secondaryLabel,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      Text(
                        card.title,
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          color: p.label,
                          decoration: TextDecoration.none,
                        ),
                      ),
                      const SizedBox(height: 12),
                      CupertinoRichHtmlView(
                        html: _flipped
                            ? (card.backHtml.isNotEmpty
                                ? card.backHtml
                                : card.frontHtml)
                            : card.frontHtml,
                        fontSize: 15 * fontScale,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: CupertinoButton.tinted(
                      onPressed: () => _markCard(
                        card,
                        status: ReciteGraspStatus.notGrasped,
                      ),
                      child: Text(
                        '没记住',
                        style: TextStyle(
                          color: p.warning,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: CupertinoButton.filled(
                      onPressed: () => _markCard(
                        card,
                        status: ReciteGraspStatus.grasped,
                      ),
                      child: const Text(
                        '已掌握',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

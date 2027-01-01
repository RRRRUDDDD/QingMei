import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/controllers/controllers.dart';
import '../../../core/models/models.dart';
import '../../../core/state/app_providers.dart';
import '../../../core/theme/cupertino_theme.dart';
import '../../../core/theme/qingmei_theme.dart' show QingMeiBreakpoints;
import '../../widgets/cupertino_modal.dart';
import '../../widgets/cupertino_state_views.dart';
import '../../widgets/cupertino_toast.dart';

/// Pure Apple HIG Question Bank page: Knowledge tree, Past Exams & Smart Volume builder.
class CupertinoQuestionBankPage extends ConsumerStatefulWidget {
  const CupertinoQuestionBankPage({super.key});

  @override
  ConsumerState<CupertinoQuestionBankPage> createState() =>
      _CupertinoQuestionBankPageState();
}

class _CupertinoQuestionBankPageState
    extends ConsumerState<CupertinoQuestionBankPage> {
  final _bizGuard = RequestGenerationGuard();
  final _pastExamsGuard = RequestGenerationGuard();
  int _activeSegment = 0; // 0: 考点刷题, 1: 历年真题, 2: 智能组卷

  // Lobby & Catalog
  bool _loadingLobby = true;
  Object? _lobbyError;
  QuestionBankLobby? _lobby;
  CatalogMode _catalogMode = CatalogMode.knowledgeNetwork;
  final Set<String> _expandedSubjectIds = <String>{};
  final Map<String, List<CatalogNode>> _subjectTrees = {};
  final Set<String> _loadingSubjectIds = <String>{};

  // Past Exams
  bool _pastExamsSubjective = false;
  bool _loadingPastExams = false;
  Object? _pastExamsError;
  List<PastExamYearGroup> _pastExams = const [];

  // Smart Volumes
  bool _loadingSmart = false;
  Object? _smartError;
  SmartVolumeFilterOptions? _smartFilters;
  List<SmartVolumeCatalogItem> _smartVolumes = const [];
  final Set<String> _selectedSmartSubjects = <String>{};
  final Set<String> _selectedSmartYears = <String>{};
  final Set<String> _selectedSmartTypes = <String>{};
  String? _selectedSmartDifficulty;
  int _smartQuestionCount = 20;
  bool _smartExcludeDone = false;
  bool _generatingSmart = false;

  // Practice settings
  PracticeSettings _practiceSettings = const PracticeSettings(questionCount: 15);

  @override
  void initState() {
    super.initState();
    Future.microtask(() {
      if (!mounted) return;
      final prefs = ref.read(preferencesProvider);
      _practiceSettings = PracticeSettings(
        questionCount: prefs.defaultQuestionCount,
      );
      _loadAllForCurrentBiz();
    });
  }

  @override
  void dispose() {
    _bizGuard.invalidate();
    _pastExamsGuard.invalidate();
    super.dispose();
  }

  Future<void> _loadAllForCurrentBiz() async {
    final biz = ref.read(activeBusinessTypeProvider);
    final token = _bizGuard.next();
    _expandedSubjectIds.clear();
    _subjectTrees.clear();
    _selectedSmartSubjects.clear();
    _selectedSmartYears.clear();
    _selectedSmartTypes.clear();
    _selectedSmartDifficulty = null;

    await Future.wait([
      _loadLobby(biz, token: token),
      _loadPastExams(biz),
      _loadSmartVolumes(biz, token: token),
    ]);
  }

  Future<void> _loadLobby(BusinessType biz, {int? token}) async {
    final reqToken = token ?? _bizGuard.current;
    if (mounted) {
      setState(() {
        _loadingLobby = true;
        _lobbyError = null;
      });
    }
    try {
      final lobby = await ref.read(qingMeiApiProvider).qbLobby(biz);
      if (!mounted || !_bizGuard.isCurrent(reqToken)) return;
      setState(() {
        _lobby = lobby;
        _loadingLobby = false;
      });
    } catch (e) {
      if (!mounted || !_bizGuard.isCurrent(reqToken)) return;
      setState(() {
        _lobbyError = e;
        _loadingLobby = false;
      });
    }
  }

  Future<void> _loadPastExams(BusinessType biz) async {
    final token = _pastExamsGuard.next();
    if (mounted) {
      setState(() {
        _loadingPastExams = true;
        _pastExamsError = null;
      });
    }
    try {
      final groups = await ref
          .read(qingMeiApiProvider)
          .qbPastExams(biz, isSubjective: _pastExamsSubjective);
      if (!mounted || !_pastExamsGuard.isCurrent(token)) return;
      setState(() {
        _pastExams = groups;
        _loadingPastExams = false;
      });
    } catch (e) {
      if (!mounted || !_pastExamsGuard.isCurrent(token)) return;
      setState(() {
        _pastExamsError = e;
        _loadingPastExams = false;
      });
    }
  }

  Future<void> _loadSmartVolumes(BusinessType biz, {int? token}) async {
    final reqToken = token ?? _bizGuard.current;
    if (mounted) {
      setState(() {
        _loadingSmart = true;
        _smartError = null;
      });
    }
    try {
      final api = ref.read(qingMeiApiProvider);
      final results = await Future.wait([
        api.qbSmartVolumeFilters(biz),
        api.qbSmartVolumes(biz),
      ]);
      if (!mounted || !_bizGuard.isCurrent(reqToken)) return;
      setState(() {
        _smartFilters = results[0] as SmartVolumeFilterOptions;
        _smartVolumes = results[1] as List<SmartVolumeCatalogItem>;
        _loadingSmart = false;
      });
    } catch (e) {
      if (!mounted || !_bizGuard.isCurrent(reqToken)) return;
      setState(() {
        _smartError = e;
        _loadingSmart = false;
      });
    }
  }

  Future<void> _toggleSubjectTree(QuestionTypeItem subject) async {
    final key = subject.id;
    if (_expandedSubjectIds.contains(key)) {
      setState(() => _expandedSubjectIds.remove(key));
      return;
    }
    setState(() => _expandedSubjectIds.add(key));
    await _fetchSubjectTree(subject);
  }

  Future<void> _fetchSubjectTree(QuestionTypeItem subject) async {
    final key = subject.id;
    final cacheKey = '${_catalogMode.name}:$key';
    if (_subjectTrees.containsKey(cacheKey)) return;

    setState(() => _loadingSubjectIds.add(key));
    try {
      final biz = ref.read(activeBusinessTypeProvider);
      final nodes = await ref.read(qingMeiApiProvider).qbCatalogTree(
            biz,
            subject.id,
            parentId: subject.subjectId,
            mode: _catalogMode,
          );
      if (!mounted) return;
      setState(() {
        _subjectTrees[cacheKey] = nodes;
        _loadingSubjectIds.remove(key);
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loadingSubjectIds.remove(key));
      showCupertinoToast(
        context,
        e is ApiErrorDto ? e.message : '加载目录失败：$e',
        isError: true,
      );
    }
  }

  void _openExercise(
    String id,
    String title, {
    bool isSubjective = false,
    String? questionTypeId,
    int kindId = 1,
    int? code,
  }) {
    final params = <String, String>{
      'title': title,
      'subjective': '$isSubjective',
      'kindId': '$kindId',
      'code': '${code ?? kindId}',
      'questionCount': '${_practiceSettings.questionCount}',
      if (_practiceSettings.startYear != null)
        'startYear': '${_practiceSettings.startYear}',
      if (_practiceSettings.endYear != null)
        'endYear': '${_practiceSettings.endYear}',
      if (_practiceSettings.excludeDone) 'excludeDone': 'true',
      if (_practiceSettings.onlyWrong) 'onlyWrong': 'true',
      if (_practiceSettings.deduplicateKnowledge) 'deduplicateKnowledge': 'true',
      if (questionTypeId != null && questionTypeId.isNotEmpty)
        'questionTypeId': questionTypeId,
    };
    final query = Uri(queryParameters: params).query;
    context.push('/exercise/${Uri.encodeComponent(id)}?$query');
  }

  Future<void> _generateSmartVolume() async {
    setState(() => _generatingSmart = true);
    try {
      final biz = ref.read(activeBusinessTypeProvider);
      final paper = await ref
          .read(qingMeiApiProvider)
          .qbGenerateSmartVolumePaper(
            SmartVolumeRequest(
              businessType: biz,
              subjectIds: _selectedSmartSubjects.toList(),
              years: _selectedSmartYears.toList(),
              questionTypeIds: _selectedSmartTypes.toList(),
              difficulty: _selectedSmartDifficulty,
              questionCount: _smartQuestionCount,
              excludeDone: _smartExcludeDone,
            ),
          );
      if (!mounted) return;
      final created = SmartVolumeCatalogItem(
        id: paper.paperId,
        title: paper.title.isNotEmpty ? paper.title : '智能组卷',
        totalCount: paper.questions.length,
        doneCount: 0,
      );
      setState(() {
        _smartVolumes = [
          created,
          ..._smartVolumes.where((e) => e.id != created.id),
        ];
        _generatingSmart = false;
      });
      showCupertinoToast(context, '已生成试卷：「${created.title}」');
      _openExercise(
        paper.paperId,
        created.title,
        isSubjective: paper.isSubjective,
        kindId: 1,
        code: 9,
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _generatingSmart = false);
      showCupertinoToast(
        context,
        e is ApiErrorDto ? e.message : '组卷失败：$e',
        isError: true,
      );
    }
  }

  Future<void> _showPracticeSettingsModal() async {
    int count = _practiceSettings.questionCount;
    bool excludeDone = _practiceSettings.excludeDone;
    bool onlyWrong = _practiceSettings.onlyWrong;

    await showCupertinoAdaptiveModal<void>(
      context: context,
      title: '出题设置',
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          final p = ctx.qmCupertino;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Text(
                    '每次抽题数量',
                    style: TextStyle(
                      fontSize: 15,
                      color: p.label,
                      decoration: TextDecoration.none,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    '$count 题',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: p.accent,
                      decoration: TextDecoration.none,
                    ),
                  ),
                ],
              ),
              CupertinoSlider(
                value: count.toDouble().clamp(5, 50),
                min: 5,
                max: 50,
                divisions: 9,
                onChanged: (v) => setModalState(() => count = v.round()),
              ),
              const SizedBox(height: 8),
              CupertinoListSection.insetGrouped(
                margin: EdgeInsets.zero,
                backgroundColor: CupertinoColors.transparent,
                children: [
                  CupertinoListTile.notched(
                    title: const Text('跳过已做题目'),
                    trailing: CupertinoSwitch(
                      value: excludeDone,
                      onChanged: (v) => setModalState(() => excludeDone = v),
                    ),
                  ),
                  CupertinoListTile.notched(
                    title: const Text('仅刷错题'),
                    trailing: CupertinoSwitch(
                      value: onlyWrong,
                      onChanged: (v) => setModalState(() => onlyWrong = v),
                    ),
                  ),
                ],
              ),
            ],
          );
        },
      ),
      actionsBuilder: (ctx) => [
        CupertinoButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('取消'),
        ),
        CupertinoButton.filled(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
          onPressed: () {
            setState(() {
              _practiceSettings = PracticeSettings(
                questionCount: count,
                excludeDone: excludeDone,
                onlyWrong: onlyWrong,
              );
            });
            final prefs = ref.read(preferencesProvider);
            ref
                .read(preferencesProvider.notifier)
                .update(prefs.copyWith(defaultQuestionCount: count));
            Navigator.of(ctx).pop();
            showCupertinoToast(context, '出题设置已保存');
          },
          child: const Text('保存', style: TextStyle(fontSize: 14)),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<BusinessType>(activeBusinessTypeProvider, (prev, next) {
      if (prev != null && prev != next) {
        _loadAllForCurrentBiz();
      }
    });
    final biz = ref.watch(activeBusinessTypeProvider);

    final p = context.qmCupertino;
    final width = MediaQuery.sizeOf(context).width;
    final isPhone = QingMeiBreakpoints.isPhone(width);
    final padH = isPhone ? 16.0 : 28.0;

    return CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        CupertinoSliverRefreshControl(onRefresh: _loadAllForCurrentBiz),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(padH, isPhone ? 12 : 22, padH, 32),
          sliver: SliverList(
            delegate: SliverChildListDelegate([
              if (!isPhone) ...[
                CupertinoPageHeader(
                  title: '题库',
                  subtitle: '${biz.displayName}考点刷题、历年真题与智能组卷',
                  leadingIcon: CupertinoIcons.doc_text_fill,
                  actions: [
                    CupertinoButton.tinted(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 7,
                      ),
                      minimumSize: Size.zero,
                      onPressed: () => context.go('/search-question'),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(CupertinoIcons.search, size: 15),
                          SizedBox(width: 5),
                          Text('搜题', style: TextStyle(fontSize: 13.5)),
                        ],
                      ),
                    ),
                    CupertinoButton.tinted(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 7,
                      ),
                      minimumSize: Size.zero,
                      onPressed: () => context.push('/data-report'),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(CupertinoIcons.chart_bar_alt_fill, size: 15),
                          SizedBox(width: 5),
                          Text('数据报告', style: TextStyle(fontSize: 13.5)),
                        ],
                      ),
                    ),
                    CupertinoButton.tinted(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 7,
                      ),
                      minimumSize: Size.zero,
                      onPressed: _showPracticeSettingsModal,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(CupertinoIcons.slider_horizontal_3,
                              size: 15),
                          const SizedBox(width: 5),
                          Text(
                            '出题 ${_practiceSettings.questionCount} 题',
                            style: const TextStyle(fontSize: 13.5),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
              ],
              Row(
                children: [
                  Expanded(
                    child: CupertinoSlidingSegmentedControl<int>(
                      groupValue: _activeSegment,
                      children: const {
                        0: Padding(
                          padding: EdgeInsets.symmetric(vertical: 6),
                          child: Text('考点刷题', style: TextStyle(fontSize: 13.5)),
                        ),
                        1: Padding(
                          padding: EdgeInsets.symmetric(vertical: 6),
                          child: Text('历年真题', style: TextStyle(fontSize: 13.5)),
                        ),
                        2: Padding(
                          padding: EdgeInsets.symmetric(vertical: 6),
                          child: Text('智能组卷', style: TextStyle(fontSize: 13.5)),
                        ),
                      },
                      onValueChanged: (v) {
                        if (v == null) return;
                        HapticFeedback.selectionClick();
                        setState(() => _activeSegment = v);
                      },
                    ),
                  ),
                  if (isPhone) ...[
                    const SizedBox(width: 6),
                    CupertinoButton.tinted(
                      padding: const EdgeInsets.all(8),
                      minimumSize: const Size(34, 34),
                      onPressed: () => context.push('/data-report'),
                      child: const Icon(
                        CupertinoIcons.chart_bar_alt_fill,
                        size: 17,
                      ),
                    ),
                    const SizedBox(width: 6),
                    CupertinoButton.tinted(
                      padding: const EdgeInsets.all(8),
                      minimumSize: const Size(34, 34),
                      onPressed: _showPracticeSettingsModal,
                      child: const Icon(
                        CupertinoIcons.slider_horizontal_3,
                        size: 17,
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 16),
              if (_activeSegment == 0)
                _buildKnowledgeSection(p)
              else if (_activeSegment == 1)
                _buildPastExamsSection(biz, p)
              else
                _buildSmartVolumeSection(p),
            ]),
          ),
        ),
      ],
    );
  }

  Widget _buildKnowledgeSection(QingMeiCupertinoPalette p) {
    if (_loadingLobby) return const CupertinoLoadingView();
    if (_lobbyError != null) {
      return CupertinoErrorView(
        error: _lobbyError!,
        onRetry: () => _loadLobby(ref.read(activeBusinessTypeProvider)),
      );
    }

    final subjects = _lobby?.subjects ?? const [];
    if (subjects.isEmpty) {
      return const CupertinoEmptyView(
        icon: CupertinoIcons.doc_text,
        title: '暂无科目目录',
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CupertinoSectionHeader(
          title: '目录维度',
          padding: EdgeInsets.zero,
          trailing: CupertinoSlidingSegmentedControl<CatalogMode>(
            groupValue: _catalogMode,
            children: const {
              CatalogMode.knowledgeNetwork: Padding(
                padding: EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                child: Text('考点网络', style: TextStyle(fontSize: 12.5)),
              ),
              CatalogMode.chapter: Padding(
                padding: EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                child: Text('章节目录', style: TextStyle(fontSize: 12.5)),
              ),
            },
            onValueChanged: (mode) {
              if (mode == null || mode == _catalogMode) return;
              setState(() => _catalogMode = mode);
              for (final s in subjects) {
                if (_expandedSubjectIds.contains(s.id)) {
                  _fetchSubjectTree(s);
                }
              }
            },
          ),
        ),
        const SizedBox(height: 12),
        for (final subject in subjects) ...[
          _buildSubjectCard(subject, p),
          const SizedBox(height: 10),
        ],
      ],
    );
  }

  Widget _buildSubjectCard(QuestionTypeItem subject, QingMeiCupertinoPalette p) {
    final expanded = _expandedSubjectIds.contains(subject.id);
    final loading = _loadingSubjectIds.contains(subject.id);
    final cacheKey = '${_catalogMode.name}:${subject.id}';
    final nodes = _subjectTrees[cacheKey] ?? const [];
    final ratio = subject.totalCount > 0
        ? (subject.doneCount / subject.totalCount).clamp(0.0, 1.0)
        : 0.0;

    return CupertinoGroupedCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _toggleSubjectTree(subject),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: subject.isSubjective ? p.indigoTint : p.accentTint,
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: Icon(
                      subject.isSubjective
                          ? CupertinoIcons.pencil_outline
                          : CupertinoIcons.book_fill,
                      size: 17,
                      color: subject.isSubjective ? p.indigo : p.accent,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                subject.name,
                                style: TextStyle(
                                  fontSize: 15.5,
                                  fontWeight: FontWeight.w600,
                                  color: p.label,
                                  decoration: TextDecoration.none,
                                ),
                              ),
                            ),
                            Text(
                              '${subject.doneCount}/${subject.totalCount}',
                              style: TextStyle(
                                fontSize: 12.5,
                                color: p.secondaryLabel,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                                decoration: TextDecoration.none,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(99),
                          child: SizedBox(
                            height: 4,
                            child: Stack(
                              children: [
                                Container(color: p.tertiaryFill),
                                FractionallySizedBox(
                                  widthFactor: ratio,
                                  child: Container(
                                    color: subject.isSubjective
                                        ? p.indigo
                                        : p.accent,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  CupertinoButton.tinted(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    minimumSize: Size.zero,
                    onPressed: () => _openExercise(
                      subject.id,
                      subject.name,
                      isSubjective: subject.isSubjective,
                      questionTypeId: subject.id,
                      kindId: subject.kindId ?? 1,
                    ),
                    child: const Text('刷题', style: TextStyle(fontSize: 12.5)),
                  ),
                  const SizedBox(width: 6),
                  Icon(
                    expanded
                        ? CupertinoIcons.chevron_up
                        : CupertinoIcons.chevron_down,
                    size: 16,
                    color: p.secondaryLabel,
                  ),
                ],
              ),
            ),
          ),
          if (expanded) ...[
            Container(
              height: QingMeiCupertinoMetrics.hairline,
              color: p.separator,
            ),
            if (loading)
              const Padding(
                padding: EdgeInsets.all(16),
                child: Center(child: CupertinoActivityIndicator()),
              )
            else if (nodes.isEmpty)
              Padding(
                padding: const EdgeInsets.all(14),
                child: Text(
                  '暂无子考点，点击右侧「刷题」直接开始练习',
                  style: TextStyle(
                    fontSize: 13,
                    color: p.secondaryLabel,
                    decoration: TextDecoration.none,
                  ),
                ),
              )
            else
              for (final node in nodes)
                _buildCatalogNodeRow(subject, node, p, depth: 0),
          ],
        ],
      ),
    );
  }

  Widget _buildCatalogNodeRow(
    QuestionTypeItem subject,
    CatalogNode node,
    QingMeiCupertinoPalette p, {
    required int depth,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => _openExercise(
            node.id,
            node.name,
            isSubjective: subject.isSubjective,
            questionTypeId: node.questionTypeId ?? subject.id,
            kindId: subject.kindId ?? 1,
          ),
          child: Padding(
            padding: EdgeInsets.fromLTRB(16 + depth * 16.0, 10, 14, 10),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        node.name,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight:
                              depth == 0 ? FontWeight.w500 : FontWeight.w400,
                          color: p.label,
                          decoration: TextDecoration.none,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${node.doneCount}/${node.totalCount} 题 · 正确率 ${(node.masteryRate).toStringAsFixed(0)}%',
                        style: TextStyle(
                          fontSize: 12,
                          color: p.secondaryLabel,
                          decoration: TextDecoration.none,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  CupertinoIcons.play_circle,
                  size: 20,
                  color: p.accent,
                ),
              ],
            ),
          ),
        ),
        if (node.children.isNotEmpty)
          for (final child in node.children)
            _buildCatalogNodeRow(subject, child, p, depth: depth + 1),
      ],
    );
  }

  Widget _buildPastExamsSection(BusinessType biz, QingMeiCupertinoPalette p) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CupertinoSectionHeader(
          title: '真题试卷',
          padding: EdgeInsets.zero,
          trailing: CupertinoSlidingSegmentedControl<bool>(
            groupValue: _pastExamsSubjective,
            children: const {
              false: Padding(
                padding: EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                child: Text('客观卷', style: TextStyle(fontSize: 12.5)),
              ),
              true: Padding(
                padding: EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                child: Text('主观卷', style: TextStyle(fontSize: 12.5)),
              ),
            },
            onValueChanged: (v) {
              if (v == null || v == _pastExamsSubjective) return;
              setState(() => _pastExamsSubjective = v);
              _loadPastExams(biz);
            },
          ),
        ),
        const SizedBox(height: 12),
        if (_loadingPastExams)
          const CupertinoLoadingView()
        else if (_pastExamsError != null)
          CupertinoErrorView(
            error: _pastExamsError!,
            onRetry: () => _loadPastExams(biz),
          )
        else if (_pastExams.isEmpty)
          const CupertinoEmptyView(
            icon: CupertinoIcons.doc_on_doc,
            title: '暂无历年真题',
          )
        else
          for (final group in _pastExams) ...[
            CupertinoSectionHeader(title: '${group.year} 年'),
            CupertinoListSection.insetGrouped(
              margin: const EdgeInsets.only(bottom: 16),
              backgroundColor: CupertinoColors.transparent,
              children: [
                for (final paper in group.papers)
                  CupertinoListTile.notched(
                    title: Text(
                      paper.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 14.5),
                    ),
                    subtitle: Text(
                      '${paper.doneCount}/${paper.totalCount} 题'
                      '${paper.score != null ? ' · 得分 ${paper.score!.toStringAsFixed(1)}' : ''}',
                    ),
                    trailing: const CupertinoListTileChevron(),
                    onTap: () => _openExercise(
                      paper.paperId,
                      paper.title,
                      isSubjective: paper.isSubjective,
                      questionTypeId: paper.questionTypeId,
                    ),
                  ),
              ],
            ),
          ],
      ],
    );
  }

  Widget _buildSmartVolumeSection(QingMeiCupertinoPalette p) {
    if (_loadingSmart) return const CupertinoLoadingView();
    if (_smartError != null) {
      return CupertinoErrorView(
        error: _smartError!,
        onRetry: () => _loadSmartVolumes(ref.read(activeBusinessTypeProvider)),
      );
    }

    final filters = _smartFilters;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CupertinoGroupedCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '智能组卷条件',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: p.label,
                  decoration: TextDecoration.none,
                ),
              ),
              if (filters != null && filters.subjects.isNotEmpty) ...[
                const SizedBox(height: 12),
                _buildPillFilterGroup(
                  '科目',
                  filters.subjects,
                  _selectedSmartSubjects,
                  p,
                ),
              ],
              if (filters != null && filters.years.isNotEmpty) ...[
                const SizedBox(height: 12),
                _buildPillFilterGroup(
                  '年份',
                  filters.years,
                  _selectedSmartYears,
                  p,
                ),
              ],
              if (filters != null && filters.questionTypes.isNotEmpty) ...[
                const SizedBox(height: 12),
                _buildPillFilterGroup(
                  '题型',
                  filters.questionTypes,
                  _selectedSmartTypes,
                  p,
                ),
              ],
              const SizedBox(height: 14),
              Row(
                children: [
                  Text(
                    '题目数量：$_smartQuestionCount 题',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                      color: p.label,
                      decoration: TextDecoration.none,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    '排除已做',
                    style: TextStyle(
                      fontSize: 13.5,
                      color: p.secondaryLabel,
                      decoration: TextDecoration.none,
                    ),
                  ),
                  const SizedBox(width: 6),
                  CupertinoSwitch(
                    value: _smartExcludeDone,
                    onChanged: (v) => setState(() => _smartExcludeDone = v),
                  ),
                ],
              ),
              CupertinoSlider(
                value: _smartQuestionCount.toDouble().clamp(5, 100),
                min: 5,
                max: 100,
                divisions: 19,
                onChanged: (v) =>
                    setState(() => _smartQuestionCount = v.round()),
              ),
              const SizedBox(height: 8),
              CupertinoButton.filled(
                padding: const EdgeInsets.symmetric(vertical: 12),
                onPressed: _generatingSmart ? null : _generateSmartVolume,
                child: _generatingSmart
                    ? const CupertinoActivityIndicator(
                        color: CupertinoColors.white,
                      )
                    : const Text(
                        '生成智能试卷并开始刷题',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        const CupertinoSectionHeader(title: '已生成的自由组卷'),
        if (_smartVolumes.isEmpty)
          const CupertinoEmptyView(
            icon: CupertinoIcons.wand_stars,
            title: '暂无自由组卷',
            subtitle: '在上方勾选条件即可生成定制刷题试卷',
          )
        else
          CupertinoListSection.insetGrouped(
            margin: EdgeInsets.zero,
            backgroundColor: CupertinoColors.transparent,
            children: [
              for (final vol in _smartVolumes)
                CupertinoListTile.notched(
                  title: Text(vol.title, style: const TextStyle(fontSize: 14.5)),
                  subtitle: Text(
                    '${vol.doneCount}/${vol.totalCount} 题'
                    '${vol.accuracy != null ? ' · 正确率 ${vol.accuracy!.toStringAsFixed(0)}%' : ''}',
                  ),
                  trailing: const CupertinoListTileChevron(),
                  onTap: () =>
                      _openExercise(vol.id, vol.title, isSubjective: false),
                ),
            ],
          ),
      ],
    );
  }

  Widget _buildPillFilterGroup(
    String title,
    List<SmartVolumeFilterOption> options,
    Set<String> selected,
    QingMeiCupertinoPalette p,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: p.secondaryLabel,
            decoration: TextDecoration.none,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final opt in options)
              GestureDetector(
                onTap: () {
                  setState(() {
                    if (!selected.remove(opt.id)) {
                      selected.add(opt.id);
                    }
                  });
                },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 120),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 11,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: selected.contains(opt.id)
                        ? p.accent
                        : p.tertiaryFill,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    opt.label,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                      color: selected.contains(opt.id)
                          ? CupertinoColors.white
                          : p.label,
                      decoration: TextDecoration.none,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/controllers/controllers.dart';
import '../../core/models/models.dart';
import '../../core/state/app_providers.dart';
import '../../core/theme/qingmei_theme.dart';
import '../../widgets/adaptive_modal.dart';
import '../../widgets/state_views.dart';

class QuestionBankPage extends ConsumerStatefulWidget {
  const QuestionBankPage({super.key});

  @override
  ConsumerState<QuestionBankPage> createState() => _QuestionBankPageState();
}

class _QuestionBankPageState extends ConsumerState<QuestionBankPage> {
  final RequestGenerationGuard _requestGuard = RequestGenerationGuard();
  int _activeSegment = 0; // 0: 考点刷题, 1: 历年真题, 2: 自由组卷

  // Lobby & Catalog
  bool _loadingLobby = true;
  Object? _lobbyError;
  QuestionBankLobby? _lobby;
  QuestionBankTab? _selectedLobbyTab;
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
      final prefs = ref.read(preferencesProvider);
      _practiceSettings = PracticeSettings(
        questionCount: prefs.defaultQuestionCount,
      );
      _loadAllForCurrentBiz();
    });
  }

  Future<void> _loadAllForCurrentBiz() async {
    final token = _requestGuard.next();
    final biz = ref.read(activeBusinessTypeProvider);
    _selectedLobbyTab = null;
    _expandedSubjectIds.clear();
    _subjectTrees.clear();
    _selectedSmartSubjects.clear();
    _selectedSmartYears.clear();
    _selectedSmartTypes.clear();
    _selectedSmartDifficulty = null;

    await Future.wait([
      _loadLobby(biz, token: token),
      _loadPastExams(biz, token: token),
      _loadSmartVolumes(biz, token: token),
    ]);
  }

  Future<void> _loadLobby(BusinessType biz, {int? token}) async {
    final gen = token ?? _requestGuard.current;
    if (mounted) {
      setState(() {
        _loadingLobby = true;
        _lobbyError = null;
      });
    }
    try {
      final lobby = await ref.read(qingMeiApiProvider).qbLobby(biz);
      if (!mounted || !_requestGuard.isCurrent(gen)) return;
      setState(() {
        _lobby = lobby;
        _loadingLobby = false;
      });
    } catch (e) {
      if (!mounted || !_requestGuard.isCurrent(gen)) return;
      setState(() {
        _lobbyError = e;
        _loadingLobby = false;
      });
    }
  }

  Future<void> _loadPastExams(BusinessType biz, {int? token}) async {
    final gen = token ?? _requestGuard.current;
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
      if (!mounted || !_requestGuard.isCurrent(gen)) return;
      setState(() {
        _pastExams = groups;
        _loadingPastExams = false;
      });
    } catch (e) {
      if (!mounted || !_requestGuard.isCurrent(gen)) return;
      setState(() {
        _pastExamsError = e;
        _loadingPastExams = false;
      });
    }
  }

  Future<void> _loadSmartVolumes(BusinessType biz, {int? token}) async {
    final gen = token ?? _requestGuard.current;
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
      if (!mounted || !_requestGuard.isCurrent(gen)) return;
      setState(() {
        _smartFilters = results[0] as SmartVolumeFilterOptions;
        _smartVolumes = results[1] as List<SmartVolumeCatalogItem>;
        _loadingSmart = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _smartError = e;
        _loadingSmart = false;
      });
    }
  }

  Future<void> _toggleSubjectTree(QuestionTypeItem subject) async {
    final subjectKey = subject.id;
    if (_expandedSubjectIds.contains(subjectKey)) {
      setState(() => _expandedSubjectIds.remove(subjectKey));
      return;
    }
    setState(() => _expandedSubjectIds.add(subjectKey));
    await _fetchSubjectTree(subject);
  }

  Future<void> _fetchSubjectTree(QuestionTypeItem subject) async {
    final subjectKey = subject.id;
    final cacheKey = '${_catalogMode.name}:$subjectKey';
    if (_subjectTrees.containsKey(cacheKey)) return;

    setState(() => _loadingSubjectIds.add(subjectKey));
    try {
      final biz = ref.read(activeBusinessTypeProvider);
      final nodes = await ref.read(qingMeiApiProvider).qbCatalogTree(
            biz,
            subject.id,
            parentId: subject.subjectId,
            mode: _catalogMode,
            isSubjective: subject.isSubjective,
          );
      if (!mounted) return;
      setState(() {
        _subjectTrees[cacheKey] = nodes;
        _loadingSubjectIds.remove(subjectKey);
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loadingSubjectIds.remove(subjectKey));
      showQingMeiSnackBar(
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
      showQingMeiSnackBar(context, '已生成试卷：「${created.title}」');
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
      showQingMeiSnackBar(
        context,
        e is ApiErrorDto ? e.message : '组卷失败：$e',
        isError: true,
      );
    }
  }

  Future<void> _showPracticeSettingsModal() async {
    final nextSettings = await showAdaptiveDialogOrSheet<PracticeSettings>(
      context: context,
      title: '刷题设置',
      builder: (ctx) => _PracticeSettingsModalBody(initial: _practiceSettings),
    );

    if (nextSettings != null && mounted) {
      setState(() => _practiceSettings = nextSettings);
      final prefs = ref.read(preferencesProvider);
      await ref
          .read(preferencesProvider.notifier)
          .update(prefs.copyWith(defaultQuestionCount: nextSettings.questionCount));
      if (mounted) {
        showQingMeiSnackBar(context, '已保存（每次 ${nextSettings.questionCount} 题）');
      }
    }
  }

  Future<void> _showClearRecordsModal() async {
    final biz = ref.read(activeBusinessTypeProvider);
    ClearRecordScope scope = ClearRecordScope.objective1;
    String cleanUpType = '0'; // "0": 考点/知识点, "1": 试卷, "2": 课后练
    bool clearAll = true;
    bool submitting = false;

    final scopeOptions = biz == BusinessType.fashuo
        ? const [
            (ClearRecordScope.objective1, '基础课/综合课'),
            (ClearRecordScope.subjective, '主观题'),
            (ClearRecordScope.suji, '速记/法条'),
          ]
        : const [
            (ClearRecordScope.objective1, '客观卷一'),
            (ClearRecordScope.objective2, '客观卷二'),
            (ClearRecordScope.subjective, '主观题'),
            (ClearRecordScope.suji, '速记/法条'),
          ];

    await showAdaptiveDialogOrSheet<void>(
      context: context,
      title: '清空做题记录',
      builder: (ctx) {
        final cs = Theme.of(ctx).colorScheme;
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: cs.errorContainer.withValues(alpha: 0.45),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.warning_amber_rounded, color: cs.error, size: 20),
                      const SizedBox(width: 10),
                      const Expanded(
                        child: Text(
                          '清空后所选范围的做题进度将被重置，无法恢复。',
                          style: TextStyle(fontSize: 13),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  '选择清空范围',
                  style: Theme.of(ctx)
                      .textTheme
                      .titleSmall
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final entry in scopeOptions)
                      ChoiceChip(
                        label: Text(entry.$2),
                        selected: scope == entry.$1,
                        onSelected: (_) => setModalState(() => scope = entry.$1),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  '清空维度',
                  style: Theme.of(ctx)
                      .textTheme
                      .titleSmall
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final entry in const [
                      ('0', '按知识点'),
                      ('1', '按试卷'),
                      ('2', '课后练习'),
                    ])
                      ChoiceChip(
                        label: Text(entry.$2),
                        selected: cleanUpType == entry.$1,
                        onSelected: (_) =>
                            setModalState(() => cleanUpType = entry.$1),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: clearAll,
                  onChanged: (v) => setModalState(() => clearAll = v ?? true),
                  title: const Text('清空该范围下全部章节进度'),
                ),
                const SizedBox(height: 14),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: submitting ? null : () => Navigator.of(ctx).pop(),
                      child: const Text('取消'),
                    ),
                    const SizedBox(width: 10),
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: cs.error,
                        foregroundColor: cs.onError,
                      ),
                      onPressed: submitting
                          ? null
                          : () async {
                              setModalState(() => submitting = true);
                              try {
                                await ref
                                    .read(qingMeiApiProvider)
                                    .qbClearRecords(
                                      ClearRecordRequest(
                                        businessType: biz,
                                        scope: scope,
                                        clearAll: clearAll,
                                      ),
                                      cleanUpType: cleanUpType,
                                    );
                                if (ctx.mounted) Navigator.of(ctx).pop();
                                if (mounted) {
                                  showQingMeiSnackBar(context, '记录已清空');
                                  _loadAllForCurrentBiz();
                                }
                              } catch (e) {
                                if (ctx.mounted) {
                                  setModalState(() => submitting = false);
                                }
                                if (mounted) {
                                  showQingMeiSnackBar(
                                    context,
                                    e is ApiErrorDto ? e.message : '清空失败：$e',
                                    isError: true,
                                  );
                                }
                              }
                            },
                      icon: submitting
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.delete_outline_rounded, size: 18),
                      label: const Text('确认清空'),
                    ),
                  ],
                ),
              ],
            );
          },
        );
      },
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

    final width = MediaQuery.sizeOf(context).width;
    final isPhone = QingMeiBreakpoints.isPhone(width);
    final pad = isPhone ? 14.0 : 24.0;
    final cs = Theme.of(context).colorScheme;
    final ext = context.qmColors;

    return RefreshIndicator(
      onRefresh: _loadAllForCurrentBiz,
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverPadding(
            padding: EdgeInsets.fromLTRB(pad, isPhone ? 12 : 20, pad, 28),
            sliver: SliverList(
              delegate: SliverChildListDelegate([
                QingMeiPageHeader(
                  title: '${biz.displayName}题库',
                  subtitle: _lobby != null && _lobby!.subjects.isNotEmpty
                      ? (() {
                          final total = _lobby!.subjects
                              .fold<int>(0, (s, e) => s + e.totalCount);
                          final done = _lobby!.subjects
                              .fold<int>(0, (s, e) => s + e.doneCount);
                          return total > 0 ? '已刷 $done / $total 题' : null;
                        })()
                      : null,
                  icon: Icons.quiz_rounded,
                  actions: [
                    FilledButton.tonalIcon(
                      onPressed: () => context.push('/data-report'),
                      icon: const Icon(Icons.insights_rounded, size: 17),
                      label: const Text('数据报告'),
                    ),
                    OutlinedButton.icon(
                      onPressed: _showPracticeSettingsModal,
                      icon: const Icon(Icons.tune_rounded, size: 17),
                      label: Text('抽题 ${_practiceSettings.questionCount} 题'),
                    ),
                    OutlinedButton.icon(
                      onPressed: _showClearRecordsModal,
                      icon: const Icon(Icons.cleaning_services_rounded, size: 17),
                      label: const Text('清空记录'),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                _QuickBankShortcuts(businessType: biz),
                const SizedBox(height: 16),
                if (_lobby?.continuePaperId != null &&
                    _lobby!.continuePaperId!.isNotEmpty) ...[
                  QingMeiSectionCard(
                    color: cs.primaryContainer.withValues(alpha: 0.42),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                    onTap: () => _openExercise(
                      _lobby!.continuePaperId!,
                      _lobby!.continuePaperTitle ?? '继续练习',
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.history_rounded, color: cs.primary, size: 22),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '上次进度',
                                style: Theme.of(context)
                                    .textTheme
                                    .labelMedium
                                    ?.copyWith(
                                      color: cs.primary,
                                      fontWeight: FontWeight.w700,
                                    ),
                              ),
                              Text(
                                _lobby!.continuePaperTitle ??
                                    _lobby!.continuePaperId!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context)
                                    .textTheme
                                    .titleSmall
                                    ?.copyWith(fontWeight: FontWeight.w700),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        FilledButton.tonal(
                          onPressed: () => _openExercise(
                            _lobby!.continuePaperId!,
                            _lobby!.continuePaperTitle ?? '继续刷题',
                          ),
                          child: const Text('继续'),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                ],
                // Segmented switcher
                SegmentedButton<int>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment<int>(
                      value: 0,
                      icon: Icon(Icons.account_tree_rounded, size: 17),
                      label: Text('考点刷题'),
                    ),
                    ButtonSegment<int>(
                      value: 1,
                      icon: Icon(Icons.history_edu_rounded, size: 17),
                      label: Text('历年真题'),
                    ),
                    ButtonSegment<int>(
                      value: 2,
                      icon: Icon(Icons.auto_awesome_rounded, size: 17),
                      label: Text('自由组卷'),
                    ),
                  ],
                  selected: {_activeSegment},
                  onSelectionChanged: (set) {
                    setState(() => _activeSegment = set.first);
                  },
                ),
                const SizedBox(height: 18),
                if (_activeSegment == 0)
                  _buildCatalogSection(cs, ext)
                else if (_activeSegment == 1)
                  _buildPastExamsSection(cs, ext)
                else
                  _buildSmartVolumeSection(cs, ext),
              ]),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCatalogSection(ColorScheme cs, QingMeiColors ext) {
    if (_loadingLobby) {
      return const QingMeiLoadingView(message: '加载中...');
    }
    if (_lobbyError != null) {
      return QingMeiErrorView(
        error: _lobbyError!,
        onRetry: () => _loadLobby(ref.read(activeBusinessTypeProvider)),
      );
    }
    final allSubjects = _lobby?.subjects ?? const <QuestionTypeItem>[];
    final tabs = _lobby?.tabs ?? const <QuestionBankTab>[];
    final activeTab = _selectedLobbyTab;
    final subjects = activeTab == null
        ? allSubjects
        : allSubjects.where((s) {
            switch (activeTab) {
              case QuestionBankTab.fakaoSubjective:
              case QuestionBankTab.fashuoSubjective:
                return s.isSubjective;
              case QuestionBankTab.fakaoObjective1:
                return !s.isSubjective &&
                    (s.name.contains('卷一') ||
                        s.name.contains('刑') ||
                        s.name.contains('行政') ||
                        s.name.contains('法理') ||
                        s.name.contains('宪法') ||
                        s.name.contains('理论') ||
                        s.name.contains('三国') ||
                        s.name.contains('司职'));
              case QuestionBankTab.fakaoObjective2:
                return !s.isSubjective &&
                    !(s.name.contains('卷一') ||
                        s.name.contains('刑') ||
                        s.name.contains('行政') ||
                        s.name.contains('法理') ||
                        s.name.contains('宪法') ||
                        s.name.contains('理论') ||
                        s.name.contains('三国') ||
                        s.name.contains('司职'));
              case QuestionBankTab.fashuoObjective:
                return !s.isSubjective;
            }
          }).toList();
    if (allSubjects.isEmpty) {
      return const QingMeiEmptyView(
        icon: Icons.folder_open_rounded,
        title: '暂无科目',
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (tabs.length > 1) ...[
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                ChoiceChip(
                  label: const Text('全部板块'),
                  selected: _selectedLobbyTab == null,
                  onSelected: (_) {
                    if (_selectedLobbyTab != null) {
                      setState(() => _selectedLobbyTab = null);
                    }
                  },
                ),
                const SizedBox(width: 8),
                for (final tab in tabs) ...[
                  ChoiceChip(
                    label: Text(tab.label),
                    selected: _selectedLobbyTab == tab,
                    onSelected: (_) {
                      setState(() => _selectedLobbyTab = tab);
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
              avatar: const Icon(Icons.hub_rounded, size: 16),
              label: const Text('知识网'),
              selected: _catalogMode == CatalogMode.knowledgeNetwork,
              onSelected: (_) {
                if (_catalogMode != CatalogMode.knowledgeNetwork) {
                  setState(() => _catalogMode = CatalogMode.knowledgeNetwork);
                  for (final s in subjects) {
                    if (_expandedSubjectIds.contains(s.id)) {
                      _fetchSubjectTree(s);
                    }
                  }
                }
              },
            ),
            ChoiceChip(
              avatar: const Icon(Icons.format_list_numbered_rounded, size: 16),
              label: const Text('章节目录'),
              selected: _catalogMode == CatalogMode.chapter,
              onSelected: (_) {
                if (_catalogMode != CatalogMode.chapter) {
                  setState(() => _catalogMode = CatalogMode.chapter);
                  for (final s in subjects) {
                    if (_expandedSubjectIds.contains(s.id)) {
                      _fetchSubjectTree(s);
                    }
                  }
                }
              },
            ),
          ],
        ),
        const SizedBox(height: 14),
        for (int i = 0; i < subjects.length; i++) ...[
          if (i > 0) const SizedBox(height: 12),
          _buildSubjectCard(subjects[i], cs, ext),
        ],
      ],
    );
  }

  Widget _buildSubjectCard(
    QuestionTypeItem subject,
    ColorScheme cs,
    QingMeiColors ext,
  ) {
    final subjectKey = subject.id;
    final expanded = _expandedSubjectIds.contains(subjectKey);
    final loadingTree = _loadingSubjectIds.contains(subjectKey);
    final cacheKey = '${_catalogMode.name}:$subjectKey';
    final nodes = _subjectTrees[cacheKey] ?? const <CatalogNode>[];
    final progress = subject.totalCount > 0
        ? (subject.doneCount / subject.totalCount).clamp(0.0, 1.0)
        : 0.0;

    return QingMeiSectionCard(
      color: ext.surfacePaper,
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(20),
            onTap: () => _toggleSubjectTree(subject),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: subject.isSubjective
                              ? cs.tertiaryContainer
                              : cs.primaryContainer,
                          borderRadius: BorderRadius.circular(13),
                        ),
                        child: Icon(
                          subject.isSubjective
                              ? Icons.edit_document
                              : Icons.menu_book_rounded,
                          size: 20,
                          color: subject.isSubjective
                              ? cs.onTertiaryContainer
                              : cs.onPrimaryContainer,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    subject.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleMedium
                                        ?.copyWith(fontWeight: FontWeight.w700),
                                  ),
                                ),
                                if (subject.isSubjective) ...[
                                  const SizedBox(width: 6),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: cs.tertiaryContainer,
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Text(
                                      '主观',
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w700,
                                        color: cs.onTertiaryContainer,
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '已刷 ${subject.doneCount}/${subject.totalCount} 题 · 掌握率 ${subject.masteryRate.toStringAsFixed(1)}%',
                              style: Theme.of(context)
                                  .textTheme
                                  .bodySmall
                                  ?.copyWith(color: cs.onSurfaceVariant),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 6),
                      FilledButton.tonal(
                        onPressed: () => _openExercise(
                          subject.subjectId ?? subject.id,
                          subject.name,
                          isSubjective: subject.isSubjective,
                          questionTypeId: subject.id,
                          kindId: subject.kindId ?? 1,
                        ),
                        style: FilledButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                        ),
                        child: const Text('开始刷题'),
                      ),
                      const SizedBox(width: 4),
                      Icon(
                        expanded
                            ? Icons.keyboard_arrow_up_rounded
                            : Icons.keyboard_arrow_down_rounded,
                        color: cs.onSurfaceVariant,
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(999),
                    child: LinearProgressIndicator(
                      value: progress,
                      minHeight: 5,
                      backgroundColor: ext.surfaceContainer,
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (expanded) ...[
            const Divider(height: 1),
            if (loadingTree)
              const Padding(
                padding: EdgeInsets.all(16),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    SizedBox(width: 10),
                    Text('加载中...'),
                  ],
                ),
              )
            else if (nodes.isEmpty)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  '暂无子考点，可直接开始刷题',
                  style: Theme.of(context)
                      .textTheme
                      .bodySmall
                      ?.copyWith(color: cs.onSurfaceVariant),
                ),
              )
            else
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                child: Column(
                  children: [
                    for (final node in nodes)
                      _CatalogTreeTile(
                        node: node,
                        depth: 0,
                        subjectId: subject.id,
                        catalogMode: _catalogMode,
                        isSubjective: subject.isSubjective,
                        onPractice: (n) => _openExercise(
                          n.id,
                          n.name,
                          isSubjective: subject.isSubjective,
                          questionTypeId: n.questionTypeId ?? subject.id,
                          kindId: subject.kindId ?? 1,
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

  Widget _buildPastExamsSection(ColorScheme cs, QingMeiColors ext) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            ChoiceChip(
              label: const Text('客观题'),
              selected: !_pastExamsSubjective,
              onSelected: (_) {
                if (_pastExamsSubjective) {
                  setState(() => _pastExamsSubjective = false);
                  _loadPastExams(ref.read(activeBusinessTypeProvider));
                }
              },
            ),
            ChoiceChip(
              label: const Text('主观题'),
              selected: _pastExamsSubjective,
              onSelected: (_) {
                if (!_pastExamsSubjective) {
                  setState(() => _pastExamsSubjective = true);
                  _loadPastExams(ref.read(activeBusinessTypeProvider));
                }
              },
            ),
          ],
        ),
        const SizedBox(height: 14),
        if (_loadingPastExams)
          const QingMeiLoadingView(message: '加载中...')
        else if (_pastExamsError != null)
          QingMeiErrorView(
            error: _pastExamsError!,
            onRetry: () => _loadPastExams(ref.read(activeBusinessTypeProvider)),
          )
        else if (_pastExams.isEmpty)
          const QingMeiEmptyView(
            icon: Icons.history_edu_rounded,
            title: '暂无真题',
          )
        else
          Column(
            children: [
              for (int i = 0; i < _pastExams.length; i++) ...[
                if (i > 0) const SizedBox(height: 14),
                QingMeiSectionCard(
                  color: ext.surfacePaper,
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: cs.primaryContainer,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              '${_pastExams[i].year} 年',
                              style: TextStyle(
                                fontWeight: FontWeight.w800,
                                color: cs.onPrimaryContainer,
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Text(
                            '共 ${_pastExams[i].papers.length} 套试卷',
                            style: Theme.of(context)
                                .textTheme
                                .bodySmall
                                ?.copyWith(color: cs.onSurfaceVariant),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      for (int j = 0; j < _pastExams[i].papers.length; j++) ...[
                        if (j > 0) const Divider(height: 14),
                        _PastExamRow(
                          paper: _pastExams[i].papers[j],
                          onStart: () => _openExercise(
                            _pastExams[i].papers[j].paperId,
                            _pastExams[i].papers[j].title,
                            isSubjective: _pastExams[i].papers[j].isSubjective ||
                                _pastExamsSubjective,
                            questionTypeId: _pastExams[i].papers[j].questionTypeId,
                            kindId: 2,
                            code: 2,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ],
          ),
      ],
    );
  }

  Widget _buildSmartVolumeSection(ColorScheme cs, QingMeiColors ext) {
    if (_loadingSmart) {
      return const QingMeiLoadingView(message: '加载中...');
    }
    if (_smartError != null) {
      return QingMeiErrorView(
        error: _smartError!,
        onRetry: () => _loadSmartVolumes(ref.read(activeBusinessTypeProvider)),
      );
    }

    final filters = _smartFilters;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        QingMeiSectionCard(
          color: ext.surfacePaper,
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.auto_awesome_rounded, color: cs.primary, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '组卷条件',
                      style: Theme.of(context)
                          .textTheme
                          .titleMedium
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              if (filters != null && filters.subjects.isNotEmpty) ...[
                Text(
                  '科目（不选则全科）',
                  style: Theme.of(context)
                      .textTheme
                      .labelLarge
                      ?.copyWith(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final item in filters.subjects)
                      FilterChip(
                        label: Text(item.label),
                        selected: _selectedSmartSubjects.contains(item.id),
                        onSelected: (v) {
                          setState(() {
                            if (v) {
                              _selectedSmartSubjects.add(item.id);
                            } else {
                              _selectedSmartSubjects.remove(item.id);
                            }
                          });
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 14),
              ],
              if (filters != null && filters.years.isNotEmpty) ...[
                Text(
                  '年份',
                  style: Theme.of(context)
                      .textTheme
                      .labelLarge
                      ?.copyWith(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final item in filters.years)
                      FilterChip(
                        label: Text(item.label),
                        selected: _selectedSmartYears.contains(item.id),
                        onSelected: (v) {
                          setState(() {
                            if (v) {
                              _selectedSmartYears.add(item.id);
                            } else {
                              _selectedSmartYears.remove(item.id);
                            }
                          });
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 14),
              ],
              if (filters != null && filters.questionTypes.isNotEmpty) ...[
                Text(
                  '题型',
                  style: Theme.of(context)
                      .textTheme
                      .labelLarge
                      ?.copyWith(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final item in filters.questionTypes)
                      FilterChip(
                        label: Text(item.label),
                        selected: _selectedSmartTypes.contains(item.id),
                        onSelected: (v) {
                          setState(() {
                            if (v) {
                              _selectedSmartTypes.add(item.id);
                            } else {
                              _selectedSmartTypes.remove(item.id);
                            }
                          });
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 14),
              ],
              if (filters != null && filters.difficulties.isNotEmpty) ...[
                Text(
                  '难度',
                  style: Theme.of(context)
                      .textTheme
                      .labelLarge
                      ?.copyWith(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ChoiceChip(
                      label: const Text('不限'),
                      selected: _selectedSmartDifficulty == null,
                      onSelected: (_) =>
                          setState(() => _selectedSmartDifficulty = null),
                    ),
                    for (final item in filters.difficulties)
                      ChoiceChip(
                        label: Text(item.label),
                        selected: _selectedSmartDifficulty == item.id,
                        onSelected: (_) =>
                            setState(() => _selectedSmartDifficulty = item.id),
                      ),
                  ],
                ),
                const SizedBox(height: 14),
              ],
              Wrap(
                spacing: 12,
                runSpacing: 10,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    '题量：',
                    style: Theme.of(context)
                        .textTheme
                        .labelLarge
                        ?.copyWith(fontWeight: FontWeight.w600),
                  ),
                  for (final n in [10, 20, 30, 50])
                    ChoiceChip(
                      label: Text('$n 题'),
                      selected: _smartQuestionCount == n,
                      onSelected: (_) =>
                          setState(() => _smartQuestionCount = n),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: const Text('跳过已做题目'),
                value: _smartExcludeDone,
                onChanged: (v) => setState(() => _smartExcludeDone = v),
              ),
              const SizedBox(height: 10),
              FilledButton.icon(
                onPressed: _generatingSmart ? null : _generateSmartVolume,
                icon: _generatingSmart
                    ? const SizedBox(
                        width: 17,
                        height: 17,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.auto_fix_high_rounded, size: 18),
                label: Text(_generatingSmart ? '组卷中...' : '生成试卷'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        Text(
          '历史试卷（${_smartVolumes.length}）',
          style: Theme.of(context)
              .textTheme
              .titleMedium
              ?.copyWith(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 10),
        if (_smartVolumes.isEmpty)
          const QingMeiEmptyView(
            icon: Icons.description_outlined,
            title: '暂无自组试卷',
          )
        else
          Column(
            children: [
              for (int i = 0; i < _smartVolumes.length; i++) ...[
                if (i > 0) const SizedBox(height: 10),
                QingMeiSectionCard(
                  color: ext.surfacePaper,
                  padding: const EdgeInsets.all(14),
                  onTap: () => _openExercise(
                    _smartVolumes[i].id,
                    _smartVolumes[i].title,
                    code: 9,
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 38,
                        height: 38,
                        decoration: BoxDecoration(
                          color: cs.primaryContainer,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Icon(
                          Icons.assignment_rounded,
                          size: 20,
                          color: cs.onPrimaryContainer,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _smartVolumes[i].title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context)
                                  .textTheme
                                  .titleSmall
                                  ?.copyWith(fontWeight: FontWeight.w700),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              [
                                '已做 ${_smartVolumes[i].doneCount}/${_smartVolumes[i].totalCount} 题',
                                if (_smartVolumes[i].accuracy != null)
                                  '正确率 ${_smartVolumes[i].accuracy!.toStringAsFixed(1)}%',
                                if (_smartVolumes[i].createdAt != null &&
                                    _smartVolumes[i].createdAt!.isNotEmpty)
                                  _smartVolumes[i].createdAt!,
                              ].join(' · '),
                              style: Theme.of(context)
                                  .textTheme
                                  .bodySmall
                                  ?.copyWith(color: cs.onSurfaceVariant),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilledButton.tonal(
                        onPressed: () => _openExercise(
                          _smartVolumes[i].id,
                          _smartVolumes[i].title,
                          code: 9,
                        ),
                        child: const Text('进入'),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
      ],
    );
  }
}

class _QuickBankShortcuts extends StatelessWidget {
  const _QuickBankShortcuts({required this.businessType});
  final BusinessType businessType;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        if (businessType == BusinessType.fakao)
          ActionChip(
            avatar: Icon(Icons.cases_rounded, size: 17, color: cs.primary),
            label: const Text('精选案例'),
            onPressed: () => context.go('/selected-case'),
          ),
        ActionChip(
          avatar: Icon(Icons.manage_search_rounded, size: 17, color: cs.primary),
          label: const Text('搜题'),
          onPressed: () => context.go('/search-question'),
        ),
        ActionChip(
          avatar: Icon(Icons.style_rounded, size: 17, color: cs.primary),
          label: const Text('法条与背诵'),
          onPressed: () => context.go('/laws-recite'),
        ),
        ActionChip(
          avatar: Icon(Icons.folder_special_rounded, size: 17, color: cs.primary),
          label: const Text('错题本'),
          onPressed: () => context.go('/personal-bank'),
        ),
      ],
    );
  }
}

class _CatalogTreeTile extends ConsumerStatefulWidget {
  const _CatalogTreeTile({
    required this.node,
    required this.depth,
    required this.subjectId,
    required this.catalogMode,
    required this.isSubjective,
    required this.onPractice,
  });

  final CatalogNode node;
  final int depth;
  final String subjectId;
  final CatalogMode catalogMode;
  final bool isSubjective;
  final ValueChanged<CatalogNode> onPractice;

  @override
  ConsumerState<_CatalogTreeTile> createState() => _CatalogTreeTileState();
}

class _CatalogTreeTileState extends ConsumerState<_CatalogTreeTile> {
  bool _expanded = false;
  bool _loadingChildren = false;
  List<CatalogNode>? _lazyChildren;

  Future<void> _toggleOrPractice() async {
    final children = _lazyChildren ?? widget.node.children;
    final canExpand = children.isNotEmpty || (widget.node.hasChildren && _lazyChildren == null);
    if (!canExpand) {
      widget.onPractice(widget.node);
      return;
    }
    if (_expanded) {
      setState(() => _expanded = false);
      return;
    }
    setState(() => _expanded = true);
    if (children.isEmpty && _lazyChildren == null) {
      setState(() => _loadingChildren = true);
      try {
        final biz = ref.read(activeBusinessTypeProvider);
        final fetched = await ref.read(qingMeiApiProvider).qbCatalogTree(
              biz,
              widget.node.questionTypeId ?? widget.subjectId,
              parentId: widget.node.id,
              mode: widget.catalogMode,
              isSubjective: widget.isSubjective,
            );
        if (!mounted) return;
        setState(() {
          _lazyChildren = fetched;
          _loadingChildren = false;
        });
      } catch (_) {
        if (!mounted) return;
        setState(() {
          _lazyChildren = const [];
          _loadingChildren = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final effectiveChildren = _lazyChildren ?? widget.node.children;
    final hasChildren = effectiveChildren.isNotEmpty ||
        (widget.node.hasChildren && _lazyChildren == null);
    final leftIndent = (widget.depth * 14.0).clamp(0.0, 42.0);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: _toggleOrPractice,
          child: Padding(
            padding: EdgeInsets.fromLTRB(leftIndent + 8, 9, 8, 9),
            child: Row(
              children: [
                if (hasChildren)
                  Icon(
                    _expanded
                        ? Icons.expand_more_rounded
                        : Icons.chevron_right_rounded,
                    size: 18,
                    color: cs.onSurfaceVariant,
                  )
                else
                  Icon(
                    Icons.circle,
                    size: 6,
                    color: cs.primary.withValues(alpha: 0.65),
                  ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.node.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                              fontWeight: widget.depth == 0
                                  ? FontWeight.w600
                                  : FontWeight.w500,
                            ),
                      ),
                      Text(
                        '${widget.node.doneCount}/${widget.node.totalCount} 题 · 掌握 ${widget.node.masteryRate.toStringAsFixed(0)}%',
                        style: Theme.of(context)
                            .textTheme
                            .labelSmall
                            ?.copyWith(color: cs.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                TextButton(
                  onPressed: () => widget.onPractice(widget.node),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                  ),
                  child: const Text('刷题'),
                ),
              ],
            ),
          ),
        ),
        if (_expanded && _loadingChildren)
          Padding(
            padding: EdgeInsets.fromLTRB(leftIndent + 28, 6, 8, 6),
            child: const Row(
              children: [
                SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                SizedBox(width: 8),
                Text('加载中...', style: TextStyle(fontSize: 12)),
              ],
            ),
          )
        else if (_expanded && effectiveChildren.isNotEmpty)
          for (final child in effectiveChildren)
            _CatalogTreeTile(
              node: child,
              depth: widget.depth + 1,
              subjectId: widget.node.questionTypeId ?? widget.subjectId,
              catalogMode: widget.catalogMode,
              isSubjective: widget.isSubjective,
              onPractice: widget.onPractice,
            ),
      ],
    );
  }
}

class _PastExamRow extends StatelessWidget {
  const _PastExamRow({required this.paper, required this.onStart});
  final PastExamPaperItem paper;
  final VoidCallback onStart;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onStart,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    paper.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context)
                        .textTheme
                        .titleSmall
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    [
                      if (paper.subjectName != null &&
                          paper.subjectName!.isNotEmpty)
                        paper.subjectName!,
                      '已答 ${paper.doneCount}/${paper.totalCount} 题',
                      if (paper.score != null)
                        '得分 ${paper.score!.toStringAsFixed(1)}',
                    ].join(' · '),
                    style: Theme.of(context)
                        .textTheme
                        .bodySmall
                        ?.copyWith(color: cs.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            FilledButton.tonal(
              onPressed: onStart,
              child: Text(paper.doneCount > 0 ? '继续' : '模考'),
            ),
          ],
        ),
      ),
    );
  }
}

class _PracticeSettingsModalBody extends StatefulWidget {
  const _PracticeSettingsModalBody({required this.initial});

  final PracticeSettings initial;

  @override
  State<_PracticeSettingsModalBody> createState() =>
      _PracticeSettingsModalBodyState();
}

class _PracticeSettingsModalBodyState
    extends State<_PracticeSettingsModalBody> {
  late int _count;
  late bool _excludeDone;
  late bool _onlyWrong;
  late bool _deduplicateKnowledge;
  late final TextEditingController _startYearCtrl;
  late final TextEditingController _endYearCtrl;

  @override
  void initState() {
    super.initState();
    _count = widget.initial.questionCount;
    _excludeDone = widget.initial.excludeDone;
    _onlyWrong = widget.initial.onlyWrong;
    _deduplicateKnowledge = widget.initial.deduplicateKnowledge;
    _startYearCtrl = TextEditingController(
      text: widget.initial.startYear?.toString() ?? '',
    );
    _endYearCtrl = TextEditingController(
      text: widget.initial.endYear?.toString() ?? '',
    );
  }

  @override
  void dispose() {
    _startYearCtrl.dispose();
    _endYearCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          '每次抽题：$_count 题',
          style: Theme.of(context)
              .textTheme
              .titleSmall
              ?.copyWith(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final n in [10, 15, 20, 30, 50])
              ChoiceChip(
                label: Text('$n 题'),
                selected: _count == n,
                onSelected: (_) => setState(() => _count = n),
              ),
          ],
        ),
        const SizedBox(height: 14),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: const Text('跳过已做题目'),
          value: _excludeDone,
          onChanged: (v) => setState(() => _excludeDone = v),
        ),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: const Text('仅刷错题'),
          value: _onlyWrong,
          onChanged: (v) => setState(() => _onlyWrong = v),
        ),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: const Text('考点去重'),
          value: _deduplicateKnowledge,
          onChanged: (v) => setState(() => _deduplicateKnowledge = v),
        ),
        const SizedBox(height: 12),
        Text(
          '年份范围（选填）',
          style: Theme.of(context)
              .textTheme
              .titleSmall
              ?.copyWith(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _startYearCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: '起始年份',
                  hintText: '如 2018',
                  isDense: true,
                ),
              ),
            ),
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 10),
              child: Text('至'),
            ),
            Expanded(
              child: TextField(
                controller: _endYearCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: '结束年份',
                  hintText: '如 2025',
                  isDense: true,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('取消'),
            ),
            const SizedBox(width: 10),
            FilledButton(
              onPressed: () {
                Navigator.of(context).pop(
                  PracticeSettings(
                    questionCount: _count,
                    startYear: int.tryParse(_startYearCtrl.text.trim()),
                    endYear: int.tryParse(_endYearCtrl.text.trim()),
                    excludeDone: _excludeDone,
                    onlyWrong: _onlyWrong,
                    deduplicateKnowledge: _deduplicateKnowledge,
                  ),
                );
              },
              child: const Text('保存'),
            ),
          ],
        ),
      ],
    );
  }
}

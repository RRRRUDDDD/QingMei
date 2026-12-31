import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/models/models.dart';
import '../../core/state/app_providers.dart';
import '../../core/theme/qingmei_theme.dart';
import '../../core/utils/formatters.dart';
import '../../widgets/adaptive_modal.dart';
import '../../widgets/lesson_player_widget.dart';
import '../../widgets/rich_content.dart';
import '../../widgets/state_views.dart';

class PersonalBankPage extends ConsumerStatefulWidget {
  const PersonalBankPage({super.key});

  @override
  ConsumerState<PersonalBankPage> createState() => _PersonalBankPageState();
}

class _PersonalBankPageState extends ConsumerState<PersonalBankPage> {
  BusinessType? _loadedBiz;
  int _activeTab = 0; // 0: 错题本, 1: 收藏夹, 2: 题库笔记, 3: 做题历史
  bool _isSubjective = false;
  PersonalBankGroupMode _groupMode = PersonalBankGroupMode.byKnowledgePoint;
  PracticeHistoryTab _historyFilter = PracticeHistoryTab.all;

  // Stats & rule
  PersonalBankStats? _stats;
  WrongRemovalRule _wrongRule = WrongRemovalRule.never;

  // Groups & questions
  bool _loadingGroups = true;
  Object? _groupsError;
  List<PersonalBankGroupNode> _groups = const [];
  PersonalBankGroupNode? _selectedGroup;

  bool _loadingDetail = false;
  bool _loadingMoreDetail = false;
  Object? _detailError;
  List<QuestionItem> _detailQuestions = const [];
  int _detailPage = 1;
  bool _detailHasMore = false;

  // Practice history
  bool _loadingHistory = false;
  bool _loadingMoreHistory = false;
  Object? _historyError;
  List<PracticeHistoryItem> _historyItems = const [];
  int _historyPage = 1;
  bool _historyHasMore = false;

  bool _exporting = false;

  @override
  void initState() {
    super.initState();
    Future.microtask(_loadInitial);
  }

  PersonalBankSection get _currentSection {
    switch (_activeTab) {
      case 0:
        return PersonalBankSection.wrong;
      case 1:
        return PersonalBankSection.favorite;
      default:
        return PersonalBankSection.note;
    }
  }

  Future<void> _loadInitial() async {
    final biz = ref.read(activeBusinessTypeProvider);
    _loadedBiz = biz;
    if (biz != BusinessType.fakao && _isSubjective) {
      _isSubjective = false;
    }
    await Future.wait([
      _loadStats(biz),
      if (_activeTab == 3) _loadHistory(biz) else _loadGroups(biz),
    ]);
  }

  Future<void> _loadStats(BusinessType biz) async {
    try {
      final stats = await ref
          .read(qingMeiApiProvider)
          .pbStats(biz, isSubjective: _isSubjective);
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
        _detailPage = 1;
        _detailHasMore = false;
      });
    }
    try {
      final list = await ref.read(qingMeiApiProvider).pbListByKnowledge(
            biz,
            _currentSection,
            _groupMode,
            isSubjective: _isSubjective,
          );
      if (!mounted) return;
      setState(() {
        _groups = list;
        _loadingGroups = false;
      });
      if (list.isNotEmpty) {
        final width = MediaQuery.sizeOf(context).width;
        if (QingMeiBreakpoints.supportsMasterDetail(width)) {
          _selectGroup(list.first, openSheetOnPhone: false);
        }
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
      _detailPage = 1;
      _detailHasMore = false;
    });

    final biz = ref.read(activeBusinessTypeProvider);
    try {
      final page = await ref.read(qingMeiApiProvider).pbDetailByKnowledge(
            biz,
            _currentSection,
            node.id,
            mode: _groupMode,
            questionTypeId: node.questionTypeId,
            isSubjective: _isSubjective,
            pageNum: 1,
            pageSize: 30,
          );
      if (!mounted) return;
      setState(() {
        _detailQuestions = page.records;
        _detailPage = 1;
        _detailHasMore = page.hasMore;
        _loadingDetail = false;
      });

      if (openSheetOnPhone &&
          !QingMeiBreakpoints.supportsMasterDetail(MediaQuery.sizeOf(context).width)) {
        _showPhoneDetailModal(node);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _detailError = e;
        _loadingDetail = false;
      });
      if (openSheetOnPhone) {
        showQingMeiSnackBar(
          context,
          e is ApiErrorDto ? e.message : '加载失败：$e',
          isError: true,
        );
      }
    }
  }

  Future<void> _loadMoreDetail() async {
    final node = _selectedGroup;
    if (node == null || _loadingMoreDetail || !_detailHasMore) return;
    setState(() => _loadingMoreDetail = true);
    final biz = ref.read(activeBusinessTypeProvider);
    final nextPage = _detailPage + 1;
    try {
      final page = await ref.read(qingMeiApiProvider).pbDetailByKnowledge(
            biz,
            _currentSection,
            node.id,
            mode: _groupMode,
            questionTypeId: node.questionTypeId,
            isSubjective: _isSubjective,
            pageNum: nextPage,
            pageSize: 30,
          );
      if (!mounted) return;
      setState(() {
        _detailQuestions = [..._detailQuestions, ...page.records];
        _detailPage = nextPage;
        _detailHasMore = page.hasMore;
        _loadingMoreDetail = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loadingMoreDetail = false);
      showQingMeiSnackBar(
        context,
        e is ApiErrorDto ? e.message : '加载更多失败：$e',
        isError: true,
      );
    }
  }

  Future<void> _loadHistory(BusinessType biz) async {
    if (mounted) {
      setState(() {
        _loadingHistory = true;
        _historyError = null;
        _historyPage = 1;
        _historyHasMore = false;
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
        _historyPage = 1;
        _historyHasMore = page.hasMore;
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

  Future<void> _loadMoreHistory() async {
    if (_loadingMoreHistory || !_historyHasMore) return;
    setState(() => _loadingMoreHistory = true);
    final biz = ref.read(activeBusinessTypeProvider);
    final nextPage = _historyPage + 1;
    try {
      final page = await ref.read(qingMeiApiProvider).pbPracticeHistory(
            biz,
            _historyFilter,
            pageNum: nextPage,
            pageSize: 30,
          );
      if (!mounted) return;
      setState(() {
        _historyItems = [..._historyItems, ...page.records];
        _historyPage = nextPage;
        _historyHasMore = page.hasMore;
        _loadingMoreHistory = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loadingMoreHistory = false);
      showQingMeiSnackBar(
        context,
        e is ApiErrorDto ? e.message : '加载更多失败：$e',
        isError: true,
      );
    }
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
    final confirmed = await showAdaptiveDialogOrSheet<bool>(
      context: context,
      title: '移除错题',
      builder: (ctx) => const Text('确认从错题本中删除该题吗？'),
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
    final biz = ref.read(activeBusinessTypeProvider);
    try {
      await ref.read(qingMeiApiProvider).pbDeleteWrongQuestion(
            q.id,
            businessType: biz,
            questionTypeId: _selectedGroup?.questionTypeId,
            isSubjective: _isSubjective,
          );
      if (!mounted) return;
      setState(() {
        _detailQuestions = _detailQuestions.where((e) => e.id != q.id).toList();
      });
      _loadStats(biz);
      showQingMeiSnackBar(context, '已从错题本删除');
    } catch (e) {
      if (!mounted) return;
      showQingMeiSnackBar(
        context,
        e is ApiErrorDto ? e.message : '删除失败：$e',
        isError: true,
      );
    }
  }

  Future<void> _openTeacherVideoDialog(QuestionItem q) async {
    final videoId = q.videoId ?? q.id;
    await showAdaptiveDialogOrSheet<void>(
      context: context,
      title: '视频解析',
      builder: (ctx) {
        return FutureBuilder<TeacherVideoSignInfo>(
          future: ref.read(qingMeiApiProvider).pbTeacherVideoSign(
                TeacherVideoSignRequest(questionId: q.id, videoId: videoId),
              ),
          builder: (ctx, snap) {
            if (snap.connectionState == ConnectionState.waiting) {
              return const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Center(child: CircularProgressIndicator()),
              );
            }
            if (snap.hasError) {
              return Text('获取视频失败：${snap.error}');
            }
            final info = snap.data!;
            final playInfo = LessonPlayInfo.fromTeacherVideoSign(
              info,
              questionId: q.id,
            );
            return ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (playInfo.isPlayable) ...[
                    LessonPlayerWidget(playInfo: playInfo, compact: true),
                    if (info.videoUrl != null && info.videoUrl!.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton.icon(
                          onPressed: () async {
                            final uri = Uri.tryParse(info.videoUrl!);
                            if (uri != null) {
                              await launchUrl(
                                uri,
                                mode: LaunchMode.externalApplication,
                              );
                            }
                          },
                          icon: const Icon(Icons.open_in_new_rounded, size: 16),
                          label: const Text('外部打开'),
                        ),
                      ),
                    ],
                  ] else
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 16),
                      child: Text('暂无可播放的视频地址'),
                    ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _updateWrongRemovalRule(WrongRemovalRule rule) async {
    final prev = _wrongRule;
    setState(() => _wrongRule = rule);
    try {
      final biz = ref.read(activeBusinessTypeProvider);
      await ref.read(qingMeiApiProvider).pbSetWrongRemovalRule(biz, rule);
      final prefs = ref.read(preferencesProvider);
      await ref
          .read(preferencesProvider.notifier)
          .update(prefs.copyWith(wrongRemovalRule: rule));
      if (mounted) {
        showQingMeiSnackBar(context, '已更新：${rule.label}');
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _wrongRule = prev);
      showQingMeiSnackBar(
        context,
        e is ApiErrorDto ? e.message : '设置失败：$e',
        isError: true,
      );
    }
  }

  Future<void> _toggleFavorite(QuestionItem q) async {
    final next = !q.isFavorited;
    try {
      await ref.read(qingMeiApiProvider).pbToggleFavorite(
            q.id,
            next,
            businessType: ref.read(activeBusinessTypeProvider),
            questionTypeId: _selectedGroup?.questionTypeId,
          );
      if (!mounted) return;
      setState(() {
        _detailQuestions = [
          for (final item in _detailQuestions)
            if (item.id == q.id)
              QuestionItem(
                id: item.id,
                questionNo: item.questionNo,
                kind: item.kind,
                stemHtml: item.stemHtml,
                materialHtml: item.materialHtml,
                options: item.options,
                subQuestions: item.subQuestions,
                correctAnswer: item.correctAnswer,
                analysisHtml: item.analysisHtml,
                knowledgePoints: item.knowledgePoints,
                year: item.year,
                sourceName: item.sourceName,
                globalAccuracy: item.globalAccuracy,
                mostWrongOption: item.mostWrongOption,
                isFavorited: next,
                noteContent: item.noteContent,
                videoId: item.videoId,
                hasVideoAnalysis: item.hasVideoAnalysis,
                userAnswer: item.userAnswer,
                isCorrect: item.isCorrect,
                isMarked: item.isMarked,
              )
            else
              item,
        ];
      });
      showQingMeiSnackBar(context, next ? '已收藏' : '已取消收藏');
    } catch (e) {
      if (mounted) {
        showQingMeiSnackBar(
          context,
          e is ApiErrorDto ? e.message : '收藏失败：$e',
          isError: true,
        );
      }
    }
  }

  Future<void> _editNote(QuestionItem q) async {
    final ctrl = TextEditingController(text: q.noteContent ?? '');
    bool saving = false;
    await showAdaptiveDialogOrSheet<void>(
      context: context,
      title: '编辑笔记',
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: ctrl,
                  minLines: 4,
                  maxLines: 8,
                  maxLength: 1000,
                  decoration: const InputDecoration(
                    hintText: '写下笔记...',
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: saving ? null : () => Navigator.of(ctx).pop(),
                      child: const Text('取消'),
                    ),
                    const SizedBox(width: 10),
                    FilledButton(
                      onPressed: saving
                          ? null
                          : () async {
                              setModalState(() => saving = true);
                              try {
                                final isUpdate = q.noteContent != null &&
                                    q.noteContent!.trim().isNotEmpty;
                                final saved = await ref
                                    .read(qingMeiApiProvider)
                                    .pbSaveNote(
                                      SaveQuestionNoteRequest(
                                        questionId: q.id,
                                        content: ctrl.text.trim(),
                                      ),
                                      businessType:
                                          ref.read(activeBusinessTypeProvider),
                                      catalogId: _selectedGroup?.id,
                                      isUpdate: isUpdate,
                                    );
                                if (mounted) {
                                  setState(() {
                                    _detailQuestions = [
                                      for (final item in _detailQuestions)
                                        if (item.id == q.id)
                                          QuestionItem(
                                            id: item.id,
                                            questionNo: item.questionNo,
                                            kind: item.kind,
                                            stemHtml: item.stemHtml,
                                            materialHtml: item.materialHtml,
                                            options: item.options,
                                            subQuestions: item.subQuestions,
                                            correctAnswer: item.correctAnswer,
                                            analysisHtml: item.analysisHtml,
                                            knowledgePoints: item.knowledgePoints,
                                            year: item.year,
                                            sourceName: item.sourceName,
                                            globalAccuracy: item.globalAccuracy,
                                            mostWrongOption: item.mostWrongOption,
                                            isFavorited: item.isFavorited,
                                            noteContent: saved.content,
                                            videoId: item.videoId,
                                            hasVideoAnalysis: item.hasVideoAnalysis,
                                            userAnswer: item.userAnswer,
                                            isCorrect: item.isCorrect,
                                            isMarked: item.isMarked,
                                          )
                                        else
                                          item,
                                    ];
                                  });
                                }
                                if (ctx.mounted) Navigator.of(ctx).pop();
                                if (mounted) {
                                  showQingMeiSnackBar(context, '笔记已保存');
                                }
                              } catch (e) {
                                setModalState(() => saving = false);
                                if (mounted) {
                                  showQingMeiSnackBar(
                                    context,
                                    e is ApiErrorDto ? e.message : '保存失败：$e',
                                    isError: true,
                                  );
                                }
                              }
                            },
                      child: const Text('保存'),
                    ),
                  ],
                ),
              ],
            );
          },
        );
      },
    );
    ctrl.dispose();
  }

  Future<void> _exportCurrentGroup() async {
    if (_detailQuestions.isEmpty) {
      showQingMeiSnackBar(context, '当前分组暂无题目可导出', isError: true);
      return;
    }

    ExportFormat format = ExportFormat.markdown;
    bool includeAnalysis = true;
    bool includeNotes = true;

    final confirmed = await showAdaptiveDialogOrSheet<bool>(
      context: context,
      title: '导出题目',
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '导出「${_selectedGroup?.name ?? "当前分组"}」，共 ${_detailQuestions.length} 题',
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  children: [
                    ChoiceChip(
                      label: const Text('Markdown'),
                      selected: format == ExportFormat.markdown,
                      onSelected: (_) =>
                          setModalState(() => format = ExportFormat.markdown),
                    ),
                    ChoiceChip(
                      label: const Text('HTML'),
                      selected: format == ExportFormat.html,
                      onSelected: (_) =>
                          setModalState(() => format = ExportFormat.html),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('包含答案与解析'),
                  value: includeAnalysis,
                  onChanged: (v) => setModalState(() => includeAnalysis = v),
                ),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('包含笔记'),
                  value: includeNotes,
                  onChanged: (v) => setModalState(() => includeNotes = v),
                ),
              ],
            );
          },
        );
      },
      actionsBuilder: (ctx) => [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text('取消'),
        ),
        FilledButton.icon(
          onPressed: () => Navigator.of(ctx).pop(true),
          icon: const Icon(Icons.download_rounded, size: 18),
          label: const Text('导出'),
        ),
      ],
    );

    if (confirmed != true || !mounted) return;
    setState(() => _exporting = true);
    try {
      final result = await ref.read(qingMeiApiProvider).pbExportNotesOrWrong(
            ExportQuestionsRequest(
              title: _selectedGroup?.name ?? '青梅题库导出',
              questionIds: _detailQuestions.map((e) => e.id).toList(),
              includeAnalysis: includeAnalysis,
              includeNotes: includeNotes,
              format: format,
            ),
          );
      final docsDir = await getApplicationDocumentsDirectory();
      final safeName = result.suggestedFilename.replaceAll(
        RegExp(r'[\\/:*?"<>|]'),
        '_',
      );
      final outFile = File('${docsDir.path}${Platform.pathSeparator}$safeName');
      await outFile.writeAsString(result.content);

      if (!mounted) return;
      setState(() => _exporting = false);
      showQingMeiSnackBar(
        context,
        '已导出 ${result.exportedCount} 题：${outFile.path}',
      );

      try {
        await SharePlus.instance.share(
          ShareParams(
            files: [XFile(outFile.path)],
            subject: _selectedGroup?.name ?? '青梅题库导出',
          ),
        );
      } catch (_) {
        // Desktop environments without system share sheet still keep saved file.
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _exporting = false);
      showQingMeiSnackBar(
        context,
        e is ApiErrorDto ? e.message : '导出失败：$e',
        isError: true,
      );
    }
  }

  void _showPhoneDetailModal(PersonalBankGroupNode node) {
    showAdaptiveDialogOrSheet<void>(
      context: context,
      title: '${node.name}（${_detailQuestions.length} 题）',
      builder: (ctx) {
        if (_detailQuestions.isEmpty) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 20),
            child: Center(child: Text('该分组暂无题目')),
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.end,
              children: [
                FilledButton.tonalIcon(
                  onPressed: () {
                    Navigator.of(ctx).pop();
                    context.push(_buildGroupRedoRoute(node));
                  },
                  icon: const Icon(Icons.play_arrow_rounded, size: 17),
                  label: Text(_activeTab == 0 ? '重刷错题' : '重刷本组'),
                ),
                OutlinedButton.icon(
                  onPressed: _exporting ? null : _exportCurrentGroup,
                  icon: const Icon(Icons.ios_share_rounded, size: 17),
                  label: const Text('导出本组'),
                ),
              ],
            ),
            const SizedBox(height: 10),
            for (int i = 0; i < _detailQuestions.length; i++) ...[
              if (i > 0) const SizedBox(height: 12),
              _QuestionDetailCard(
                index: i,
                question: _detailQuestions[i],
                onToggleFavorite: () => _toggleFavorite(_detailQuestions[i]),
                onEditNote: () => _editNote(_detailQuestions[i]),
                onDeleteWrong: _activeTab == 0
                    ? () => _deleteWrongQuestion(_detailQuestions[i])
                    : null,
                onOpenVideo: (_detailQuestions[i].hasVideoAnalysis ||
                        (_detailQuestions[i].videoId?.isNotEmpty == true))
                    ? () => _openTeacherVideoDialog(_detailQuestions[i])
                    : null,
              ),
            ],
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final biz = ref.watch(activeBusinessTypeProvider);
    if (_loadedBiz != null && _loadedBiz != biz) {
      Future.microtask(_loadInitial);
    }

    final width = MediaQuery.sizeOf(context).width;
    final isPhone = QingMeiBreakpoints.isPhone(width);
    final isMasterDetail = QingMeiBreakpoints.supportsMasterDetail(width);
    final pad = isPhone ? 14.0 : 24.0;
    final cs = Theme.of(context).colorScheme;
    final ext = context.qmColors;

    return Padding(
      padding: EdgeInsets.fromLTRB(pad, isPhone ? 12 : 20, pad, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          QingMeiPageHeader(
            title: '错题本',
            subtitle: _stats != null
                ? '错题 ${_stats!.wrongCount} · 收藏 ${_stats!.favoriteCount} · 笔记 ${_stats!.noteCount} · 正确率 ${_stats!.accuracyRate.toStringAsFixed(1)}%'
                : null,
            icon: Icons.folder_special_rounded,
            actions: [
              if (_activeTab != 3)
                FilledButton.tonalIcon(
                  onPressed: (_exporting || _detailQuestions.isEmpty)
                      ? null
                      : _exportCurrentGroup,
                  icon: _exporting
                      ? const SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.download_rounded, size: 17),
                  label: const Text('导出'),
                ),
              IconButton.outlined(
                tooltip: '刷新',
                onPressed: _loadInitial,
                icon: const Icon(Icons.refresh_rounded, size: 19),
              ),
            ],
          ),
          const SizedBox(height: 14),
          // 4-tab switcher
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SegmentedButton<int>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(
                  value: 0,
                  icon: Icon(Icons.error_outline_rounded, size: 17),
                  label: Text('错题本'),
                ),
                ButtonSegment(
                  value: 1,
                  icon: Icon(Icons.bookmark_rounded, size: 17),
                  label: Text('收藏夹'),
                ),
                ButtonSegment(
                  value: 2,
                  icon: Icon(Icons.edit_note_rounded, size: 17),
                  label: Text('笔记'),
                ),
                ButtonSegment(
                  value: 3,
                  icon: Icon(Icons.history_rounded, size: 17),
                  label: Text('做题记录'),
                ),
              ],
              selected: {_activeTab},
              onSelectionChanged: (set) {
                final next = set.first;
                if (next == _activeTab) return;
                setState(() => _activeTab = next);
                if (next == 3) {
                  _loadHistory(biz);
                } else {
                  _loadGroups(biz);
                }
              },
            ),
          ),
          const SizedBox(height: 12),
          // Toolbar specific to tab
          if (_activeTab != 3)
            Wrap(
              spacing: 10,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (biz == BusinessType.fakao) ...[
                  ChoiceChip(
                    label: const Text('客观题'),
                    selected: !_isSubjective,
                    onSelected: (_) {
                      if (_isSubjective) {
                        setState(() => _isSubjective = false);
                        _loadStats(biz);
                        _loadGroups(biz);
                      }
                    },
                  ),
                  ChoiceChip(
                    label: const Text('主观题'),
                    selected: _isSubjective,
                    onSelected: (_) {
                      if (!_isSubjective) {
                        setState(() => _isSubjective = true);
                        _loadStats(biz);
                        _loadGroups(biz);
                      }
                    },
                  ),
                ],
                ChoiceChip(
                  label: const Text('按知识点'),
                  selected: _groupMode == PersonalBankGroupMode.byKnowledgePoint,
                  onSelected: (_) {
                    if (_groupMode != PersonalBankGroupMode.byKnowledgePoint) {
                      setState(
                        () => _groupMode = PersonalBankGroupMode.byKnowledgePoint,
                      );
                      _loadGroups(biz);
                    }
                  },
                ),
                ChoiceChip(
                  label: const Text('按试卷'),
                  selected: _groupMode == PersonalBankGroupMode.byPaper,
                  onSelected: (_) {
                    if (_groupMode != PersonalBankGroupMode.byPaper) {
                      setState(() => _groupMode = PersonalBankGroupMode.byPaper);
                      _loadGroups(biz);
                    }
                  },
                ),
                if (_activeTab == 0)
                  PopupMenuButton<WrongRemovalRule>(
                    tooltip: '错题移出规则',
                    onSelected: _updateWrongRemovalRule,
                    itemBuilder: (ctx) => [
                      for (final rule in WrongRemovalRule.values)
                        CheckedPopupMenuItem<WrongRemovalRule>(
                          value: rule,
                          checked: _wrongRule == rule,
                          child: Text(rule.label),
                        ),
                    ],
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 7,
                      ),
                      decoration: BoxDecoration(
                        color: ext.surfacePaper,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: ext.borderSubtle),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.auto_delete_outlined,
                              size: 16, color: cs.primary),
                          const SizedBox(width: 6),
                          Text(
                            '移出规则：${_wrongRule.label}',
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(width: 4),
                          const Icon(Icons.arrow_drop_down_rounded, size: 18),
                        ],
                      ),
                    ),
                  ),
              ],
            )
          else
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final entry in const [
                    (PracticeHistoryTab.all, '全部'),
                    (PracticeHistoryTab.chapter, '考点刷题'),
                    (PracticeHistoryTab.paper, '整卷真题'),
                    (PracticeHistoryTab.afterClass, '课后练习'),
                    (PracticeHistoryTab.subjectPastExam, '学科真题'),
                    (PracticeHistoryTab.objective, '客观题'),
                    (PracticeHistoryTab.subjective, '主观题'),
                    (PracticeHistoryTab.selectedCase, '精选案例'),
                  ])
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(entry.$2),
                        selected: _historyFilter == entry.$1,
                        onSelected: (_) {
                          if (_historyFilter != entry.$1) {
                            setState(() => _historyFilter = entry.$1);
                            _loadHistory(biz);
                          }
                        },
                      ),
                    ),
                ],
              ),
            ),
          const SizedBox(height: 14),
          Expanded(
            child: _activeTab == 3
                ? _buildHistoryView(cs, ext)
                : _buildGroupMasterDetail(isMasterDetail, cs, ext),
          ),
        ],
      ),
    );
  }

  Widget _buildGroupMasterDetail(
    bool isMasterDetail,
    ColorScheme cs,
    QingMeiColors ext,
  ) {
    if (_loadingGroups) {
      return const QingMeiLoadingView(message: '加载中...');
    }
    if (_groupsError != null) {
      return QingMeiErrorView(
        error: _groupsError!,
        onRetry: () => _loadGroups(ref.read(activeBusinessTypeProvider)),
      );
    }
    if (_groups.isEmpty) {
      final emptyTitle = switch (_activeTab) {
        0 => '暂无错题',
        1 => '暂无收藏',
        _ => '暂无笔记',
      };
      return QingMeiEmptyView(
        icon: Icons.inbox_rounded,
        title: emptyTitle,
      );
    }

    final masterList = Container(
      decoration: BoxDecoration(
        color: ext.surfacePaper,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: ext.borderSubtle),
      ),
      clipBehavior: Clip.antiAlias,
      child: ListView.separated(
        padding: const EdgeInsets.all(10),
        itemCount: _groups.length,
        separatorBuilder: (_, _) => const Divider(height: 6),
        itemBuilder: (ctx, idx) {
          final node = _groups[idx];
          return _GroupNodeTile(
            node: node,
            selectedId: _selectedGroup?.id,
            onSelect: (selected) => _selectGroup(
              selected,
              openSheetOnPhone: !isMasterDetail,
            ),
          );
        },
      ),
    );

    if (!isMasterDetail) return masterList;

    final detailPane = Container(
      decoration: BoxDecoration(
        color: ext.surfacePaper,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: ext.borderSubtle),
      ),
      padding: const EdgeInsets.all(18),
      child: _selectedGroup == null
          ? const QingMeiEmptyView(
              icon: Icons.touch_app_rounded,
              title: '选择左侧分组查看题目',
            )
          : _loadingDetail
              ? const QingMeiLoadingView(message: '加载中...')
              : _detailError != null
                  ? QingMeiErrorView(
                      error: _detailError!,
                      onRetry: () => _selectGroup(
                        _selectedGroup!,
                        openSheetOnPhone: false,
                      ),
                    )
                  : _detailQuestions.isEmpty
                      ? const QingMeiEmptyView(
                          icon: Icons.quiz_outlined,
                          title: '该分组暂无题目',
                        )
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    '${_selectedGroup!.name}（共 ${_detailQuestions.length} 题）',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleMedium
                                        ?.copyWith(fontWeight: FontWeight.w700),
                                  ),
                                ),
                                FilledButton.tonalIcon(
                                  onPressed: () => context.push(
                                    _buildGroupRedoRoute(_selectedGroup!),
                                  ),
                                  icon: const Icon(Icons.play_arrow_rounded, size: 18),
                                  label: Text(_activeTab == 0 ? '重刷错题' : '重刷本组'),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            Expanded(
                              child: ListView.separated(
                                itemCount: _detailQuestions.length +
                                    (_detailHasMore ? 1 : 0),
                                separatorBuilder: (_, _) =>
                                    const SizedBox(height: 12),
                                itemBuilder: (ctx, i) {
                                  if (i >= _detailQuestions.length) {
                                    return Center(
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          vertical: 8,
                                        ),
                                        child: OutlinedButton(
                                          onPressed: _loadingMoreDetail
                                              ? null
                                              : _loadMoreDetail,
                                          child: _loadingMoreDetail
                                              ? const SizedBox(
                                                  width: 16,
                                                  height: 16,
                                                  child: CircularProgressIndicator(
                                                    strokeWidth: 2,
                                                  ),
                                                )
                                              : const Text('加载更多'),
                                        ),
                                      ),
                                    );
                                  }
                                  final q = _detailQuestions[i];
                                  return _QuestionDetailCard(
                                    index: i,
                                    question: q,
                                    onToggleFavorite: () => _toggleFavorite(q),
                                    onEditNote: () => _editNote(q),
                                    onDeleteWrong: _activeTab == 0
                                        ? () => _deleteWrongQuestion(q)
                                        : null,
                                    onOpenVideo: (q.hasVideoAnalysis ||
                                            (q.videoId?.isNotEmpty == true))
                                        ? () => _openTeacherVideoDialog(q)
                                        : null,
                                  );
                                },
                              ),
                            ),
                          ],
                        ),
    );

    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(width: 310, child: masterList),
        const SizedBox(width: 16),
        Expanded(child: detailPane),
      ],
    );
  }

  Widget _buildHistoryView(ColorScheme cs, QingMeiColors ext) {
    if (_loadingHistory) {
      return const QingMeiLoadingView(message: '加载中...');
    }
    if (_historyError != null) {
      return QingMeiErrorView(
        error: _historyError!,
        onRetry: () => _loadHistory(ref.read(activeBusinessTypeProvider)),
      );
    }
    if (_historyItems.isEmpty) {
      return const QingMeiEmptyView(
        icon: Icons.history_rounded,
        title: '暂无做题记录',
      );
    }

    return ListView.separated(
      itemCount: _historyItems.length + (_historyHasMore ? 1 : 0),
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (ctx, idx) {
        if (idx >= _historyItems.length) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: OutlinedButton(
                onPressed: _loadingMoreHistory ? null : _loadMoreHistory,
                child: _loadingMoreHistory
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('加载更多'),
              ),
            ),
          );
        }
        final item = _historyItems[idx];
        final isSubj = item.tab == PracticeHistoryTab.subjective ||
            item.tab == PracticeHistoryTab.selectedCase;
        final route = Uri(
          path: '/exercise/${Uri.encodeComponent(item.paperId)}',
          queryParameters: {
            'recordId': item.recordId,
            'title': item.title,
            'subjective': '$isSubj',
            if (item.isFinished && item.recordId.isNotEmpty)
              'viewReport': 'true',
          },
        ).toString();
        return QingMeiSectionCard(
          color: ext.surfacePaper,
          padding: const EdgeInsets.all(16),
          onTap: () => context.push(route),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: item.isFinished
                      ? ext.successContainer
                      : cs.primaryContainer,
                  borderRadius: BorderRadius.circular(13),
                ),
                child: Icon(
                  item.isFinished
                      ? Icons.check_circle_outline_rounded
                      : Icons.pending_actions_rounded,
                  color: item.isFinished ? ext.success : cs.onPrimaryContainer,
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context)
                          .textTheme
                          .titleSmall
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      [
                        '已答 ${item.doneCount}/${item.totalCount}',
                        if (item.score != null)
                          '得分 ${item.score!.toStringAsFixed(1)}${item.maxScore != null ? "/${item.maxScore!.toStringAsFixed(0)}" : ""}',
                        if (item.accuracy != null)
                          '正确率 ${item.accuracy!.toStringAsFixed(1)}%',
                        if (item.updatedAt.isNotEmpty)
                          formatTimestamp(item.updatedAt),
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
                onPressed: () => context.push(route),
                child: Text(item.isFinished ? '查看报告' : '继续'),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _GroupNodeTile extends StatelessWidget {
  const _GroupNodeTile({
    required this.node,
    required this.selectedId,
    required this.onSelect,
    this.depth = 0,
  });

  final PersonalBankGroupNode node;
  final String? selectedId;
  final ValueChanged<PersonalBankGroupNode> onSelect;
  final int depth;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final selected = node.id == selectedId;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () => onSelect(node),
          child: Container(
            padding: EdgeInsets.fromLTRB(12 + depth * 12.0, 10, 12, 10),
            decoration: BoxDecoration(
              color: selected ? cs.primaryContainer : Colors.transparent,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    node.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          fontWeight:
                              selected ? FontWeight.w700 : FontWeight.w600,
                          color: selected
                              ? cs.onPrimaryContainer
                              : cs.onSurface,
                        ),
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: selected
                        ? cs.primary.withValues(alpha: 0.16)
                        : context.qmColors.surfaceContainer,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '${node.count}',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: selected ? cs.primary : cs.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        for (final child in node.children)
          _GroupNodeTile(
            node: child,
            selectedId: selectedId,
            onSelect: onSelect,
            depth: depth + 1,
          ),
      ],
    );
  }
}

class _QuestionDetailCard extends StatelessWidget {
  const _QuestionDetailCard({
    required this.index,
    required this.question,
    required this.onToggleFavorite,
    required this.onEditNote,
    this.onDeleteWrong,
    this.onOpenVideo,
  });

  final int index;
  final QuestionItem question;
  final VoidCallback onToggleFavorite;
  final VoidCallback onEditNote;
  final VoidCallback? onDeleteWrong;
  final VoidCallback? onOpenVideo;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ext = context.qmColors;

    return QingMeiSectionCard(
      color: ext.surfaceContainerLow,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: cs.primaryContainer,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '#${index + 1} · ${question.kind.label}',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: cs.onPrimaryContainer,
                  ),
                ),
              ),
              if (question.year != null && question.year!.isNotEmpty) ...[
                const SizedBox(width: 8),
                Text(
                  '${question.year}年',
                  style: Theme.of(context)
                      .textTheme
                      .labelSmall
                      ?.copyWith(color: cs.onSurfaceVariant),
                ),
              ],
              const Spacer(),
              if (onOpenVideo != null)
                IconButton(
                  tooltip: '视频解析',
                  onPressed: onOpenVideo,
                  icon: Icon(
                    Icons.play_circle_outline_rounded,
                    size: 20,
                    color: cs.primary,
                  ),
                  visualDensity: VisualDensity.compact,
                ),
              if (onDeleteWrong != null)
                IconButton(
                  tooltip: '删除错题',
                  onPressed: onDeleteWrong,
                  icon: Icon(
                    Icons.delete_outline_rounded,
                    size: 20,
                    color: cs.error,
                  ),
                  visualDensity: VisualDensity.compact,
                ),
              IconButton(
                tooltip: question.isFavorited ? '取消收藏' : '加入收藏',
                onPressed: onToggleFavorite,
                icon: Icon(
                  question.isFavorited
                      ? Icons.bookmark_rounded
                      : Icons.bookmark_border_rounded,
                  size: 20,
                  color: question.isFavorited ? ext.warning : cs.onSurfaceVariant,
                ),
                visualDensity: VisualDensity.compact,
              ),
              IconButton(
                tooltip: '编辑笔记',
                onPressed: onEditNote,
                icon: Icon(
                  Icons.edit_note_rounded,
                  size: 20,
                  color: cs.primary,
                ),
                visualDensity: VisualDensity.compact,
              ),
            ],
          ),
          const SizedBox(height: 8),
          RichHtmlView(html: question.stemHtml, fontSize: 14.5),
          if (question.options.isNotEmpty) ...[
            const SizedBox(height: 10),
            for (final opt in question.options)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${opt.key}. ',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    Expanded(
                      child: RichHtmlView(html: opt.contentHtml, fontSize: 14),
                    ),
                  ],
                ),
              ),
          ],
          const SizedBox(height: 10),
          Wrap(
            spacing: 12,
            runSpacing: 4,
            children: [
              if (question.correctAnswer != null)
                Text(
                  '正确答案：${question.correctAnswer}',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: ext.success,
                    fontSize: 13.5,
                  ),
                ),
              if (question.userAnswer != null && question.userAnswer!.isNotEmpty)
                Text(
                  '我的答案：${question.userAnswer}',
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: cs.error,
                    fontSize: 13.5,
                  ),
                ),
            ],
          ),
          if (question.analysisHtml != null &&
              question.analysisHtml!.trim().isNotEmpty) ...[
            const SizedBox(height: 8),
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              childrenPadding: const EdgeInsets.only(bottom: 8),
              title: Text(
                '查看解析',
                style: Theme.of(context).textTheme.labelLarge?.copyWith(
                      color: cs.primary,
                      fontWeight: FontWeight.w700,
                    ),
              ),
              children: [
                RichHtmlView(html: question.analysisHtml!, fontSize: 13.8),
              ],
            ),
          ],
          if (question.noteContent != null &&
              question.noteContent!.trim().isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: cs.primaryContainer.withValues(alpha: 0.35),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '笔记',
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: cs.primary,
                        ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    question.noteContent!,
                    style: Theme.of(context).textTheme.bodySmall,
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

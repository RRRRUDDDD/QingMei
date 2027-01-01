import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/controllers/controllers.dart';
import '../../../core/models/models.dart';
import '../../../core/state/app_providers.dart';
import '../../../core/theme/cupertino_theme.dart';
import '../../../core/theme/qingmei_theme.dart' show QingMeiBreakpoints;
import '../../widgets/cupertino_rich_content.dart';
import '../../widgets/cupertino_state_views.dart';
import '../../widgets/cupertino_toast.dart';

/// Pure Apple HIG Study Plan & Diagnostic Questionnaire page.
class CupertinoStudyPlanPage extends ConsumerStatefulWidget {
  const CupertinoStudyPlanPage({super.key});

  @override
  ConsumerState<CupertinoStudyPlanPage> createState() =>
      _CupertinoStudyPlanPageState();
}

class _CupertinoStudyPlanPageState
    extends ConsumerState<CupertinoStudyPlanPage> {
  final RequestGenerationGuard _loadGuard = RequestGenerationGuard();
  bool _loading = true;
  Object? _error;
  StudyPlanSummary? _plan;
  List<DiagnosticQuestion> _questions = const [];
  final Map<String, Set<String>> _answers = {};
  bool _showWizard = false;
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    Future.microtask(_load);
  }

  @override
  void dispose() {
    _loadGuard.invalidate();
    super.dispose();
  }

  Future<void> _load() async {
    final token = _loadGuard.next();
    final biz = ref.read(activeBusinessTypeProvider);
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final api = ref.read(qingMeiApiProvider);
      final plan = await api.studyGetDiagnostics(biz);
      List<DiagnosticQuestion> qs = const [];
      if (!plan.hasPlan) {
        qs = await api.studyDiagnosticQuestions(biz);
      }
      if (!mounted || !_loadGuard.isCurrent(token)) return;
      _answers.clear();
      for (final q in qs) {
        _answers[q.id] = q.selectedValues.toSet();
      }
      setState(() {
        _plan = plan;
        _questions = qs;
        _showWizard = !plan.hasPlan;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || !_loadGuard.isCurrent(token)) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  Future<void> _openReDiagnose() async {
    final biz = ref.read(activeBusinessTypeProvider);
    try {
      final qs =
          await ref.read(qingMeiApiProvider).studyDiagnosticQuestions(biz);
      if (!mounted) return;
      _answers.clear();
      for (final q in qs) {
        _answers[q.id] = q.selectedValues.toSet();
      }
      setState(() {
        _questions = qs;
        _showWizard = true;
      });
    } catch (e) {
      if (mounted) showCupertinoToast(context, '加载诊断问卷失败：$e', isError: true);
    }
  }

  Future<void> _submitDiagnostic() async {
    setState(() => _submitting = true);
    try {
      final biz = ref.read(activeBusinessTypeProvider);
      final inputs = [
        for (final q in _questions)
          DiagnosticAnswerInput(
            questionId: q.id,
            selectedValues: (_answers[q.id] ?? const <String>{}).toList(),
          ),
      ];
      final plan = await ref
          .read(qingMeiApiProvider)
          .studySubmitDiagnostics(biz, inputs);
      if (!mounted) return;
      setState(() {
        _plan = plan;
        _showWizard = false;
        _submitting = false;
      });
      showCupertinoToast(context, '学习计划已生成');
    } catch (e) {
      if (!mounted) return;
      setState(() => _submitting = false);
      showCupertinoToast(context, '提交失败：$e', isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<BusinessType>(activeBusinessTypeProvider, (prev, next) {
      if (prev != null && prev != next) {
        _load();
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
        CupertinoSliverRefreshControl(onRefresh: _load),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(padH, isPhone ? 12 : 22, padH, 32),
          sliver: SliverList(
            delegate: SliverChildListDelegate([
              if (!isPhone) ...[
                CupertinoPageHeader(
                  title: '学习计划',
                  subtitle: '${biz.displayName}学情诊断与阶段推进计划',
                  leadingIcon: CupertinoIcons.compass_fill,
                  actions: [
                    if (_plan?.hasPlan == true && !_showWizard)
                      CupertinoButton.tinted(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 7,
                        ),
                        minimumSize: Size.zero,
                        onPressed: _openReDiagnose,
                        child: const Text('重新诊断',
                            style: TextStyle(fontSize: 13.5)),
                      ),
                  ],
                ),
                const SizedBox(height: 16),
              ],
              if (_loading)
                const CupertinoLoadingView()
              else if (_error != null)
                CupertinoErrorView(error: _error!, onRetry: _load)
              else if (_showWizard)
                _buildWizard(p)
              else
                _buildPlanView(p, isPhone),
            ]),
          ),
        ),
      ],
    );
  }

  Widget _buildPlanView(QingMeiCupertinoPalette p, bool isPhone) {
    final plan = _plan;
    if (plan == null || !plan.hasPlan) {
      return CupertinoEmptyView(
        icon: CupertinoIcons.compass,
        title: '尚未生成学习计划',
        action: CupertinoButton.filled(
          onPressed: _openReDiagnose,
          child: const Text('开始学情诊断'),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CupertinoGroupedCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      plan.title?.isNotEmpty == true
                          ? plan.title!
                          : '${plan.businessType.displayName}专属备考计划',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: p.label,
                        decoration: TextDecoration.none,
                      ),
                    ),
                  ),
                  if (isPhone)
                    CupertinoButton(
                      padding: EdgeInsets.zero,
                      minimumSize: Size.zero,
                      onPressed: _openReDiagnose,
                      child: const Text('重新诊断', style: TextStyle(fontSize: 13)),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  if (plan.dailyHours != null)
                    CupertinoPillBadge(
                      icon: CupertinoIcons.clock,
                      label: '每日 ${plan.dailyHours!.toStringAsFixed(1)} 小时',
                      color: p.accent,
                    ),
                  if (plan.startDate != null && plan.endDate != null)
                    CupertinoPillBadge(
                      icon: CupertinoIcons.calendar,
                      label: '${plan.startDate} ~ ${plan.endDate}',
                      color: p.indigo,
                    ),
                ],
              ),
              if (plan.summaryHtml?.isNotEmpty == true) ...[
                const SizedBox(height: 12),
                CupertinoRichHtmlView(html: plan.summaryHtml!, fontSize: 14),
              ],
            ],
          ),
        ),
        const SizedBox(height: 18),
        const CupertinoSectionHeader(title: '备考阶段'),
        for (final stage in plan.stages) ...[
          CupertinoGroupedCard(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        stage.name,
                        style: TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w600,
                          color: p.label,
                          decoration: TextDecoration.none,
                        ),
                      ),
                    ),
                    Text(
                      '${stage.progressPercent.toStringAsFixed(0)}%',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: p.accent,
                        fontFeatures: const [FontFeature.tabularFigures()],
                        decoration: TextDecoration.none,
                      ),
                    ),
                  ],
                ),
                if (stage.startDate != null) ...[
                  const SizedBox(height: 3),
                  Text(
                    '${stage.startDate} ~ ${stage.endDate ?? ''}',
                    style: TextStyle(
                      fontSize: 12,
                      color: p.secondaryLabel,
                      decoration: TextDecoration.none,
                    ),
                  ),
                ],
                if (stage.description?.isNotEmpty == true) ...[
                  const SizedBox(height: 6),
                  Text(
                    stage.description!,
                    style: TextStyle(
                      fontSize: 13.5,
                      color: p.secondaryLabel,
                      decoration: TextDecoration.none,
                    ),
                  ),
                ],
                const SizedBox(height: 8),
                ClipRRect(
                  borderRadius: BorderRadius.circular(99),
                  child: SizedBox(
                    height: 5,
                    child: Stack(
                      children: [
                        Container(color: p.tertiaryFill),
                        FractionallySizedBox(
                          widthFactor:
                              (stage.progressPercent / 100).clamp(0.0, 1.0),
                          child: Container(color: p.accent),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
        ],
      ],
    );
  }

  Widget _buildWizard(QingMeiCupertinoPalette p) {
    if (_questions.isEmpty) {
      return const CupertinoEmptyView(
        icon: CupertinoIcons.doc_text,
        title: '暂无诊断问卷',
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (int i = 0; i < _questions.length; i++) ...[
          CupertinoGroupedCard(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${i + 1}. ${_questions[i].title}',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: p.label,
                    decoration: TextDecoration.none,
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final opt in _questions[i].options)
                      GestureDetector(
                        onTap: () {
                          setState(() {
                            final set = _answers.putIfAbsent(
                              _questions[i].id,
                              () => <String>{},
                            );
                            if (_questions[i].multiSelect) {
                              if (!set.remove(opt.value)) set.add(opt.value);
                            } else {
                              set
                                ..clear()
                                ..add(opt.value);
                            }
                          });
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 7,
                          ),
                          decoration: BoxDecoration(
                            color: (_answers[_questions[i].id]
                                        ?.contains(opt.value) ??
                                    false)
                                ? p.accent
                                : p.tertiaryFill,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            opt.label,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                              color: (_answers[_questions[i].id]
                                          ?.contains(opt.value) ??
                                      false)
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
            ),
          ),
          const SizedBox(height: 10),
        ],
        const SizedBox(height: 8),
        CupertinoButton.filled(
          onPressed: _submitting ? null : _submitDiagnostic,
          child: _submitting
              ? const CupertinoActivityIndicator(color: CupertinoColors.white)
              : const Text('生成我的学习计划'),
        ),
      ],
    );
  }
}

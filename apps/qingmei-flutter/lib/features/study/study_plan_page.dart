import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/models.dart';
import '../../core/state/app_providers.dart';
import '../../core/theme/qingmei_theme.dart';
import '../../widgets/rich_content.dart';
import '../../widgets/state_views.dart';

/// 学习计划与学情诊断页。
/// - 已生成计划：展示概览指标（每日时长、起止日期、HTML 总结）、多阶段进度时间轴及“重新诊断生成计划”入口。
/// - 未生成计划或点击重新诊断：交互式多步诊断向导（单选 / 多选）并提交生成新计划。
class StudyPlanPage extends ConsumerStatefulWidget {
  const StudyPlanPage({super.key});

  @override
  ConsumerState<StudyPlanPage> createState() => _StudyPlanPageState();
}

class _StudyPlanPageState extends ConsumerState<StudyPlanPage> {
  StudyPlanSummary? _plan;
  bool _loadingPlan = true;
  Object? _planError;

  bool _inWizard = false;
  bool _loadingQuestions = false;
  Object? _questionsError;
  List<DiagnosticQuestion> _questions = const [];
  final Map<String, Set<String>> _answers = {};
  int _stepIndex = 0;
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadPlan(ref.read(activeBusinessTypeProvider));
    });
  }

  Future<void> _loadPlan(BusinessType biz) async {
    setState(() {
      _loadingPlan = true;
      _planError = null;
      _inWizard = false;
    });
    try {
      final summary = await ref.read(qingMeiApiProvider).studyGetDiagnostics(biz);
      if (!mounted) return;
      setState(() {
        _plan = summary;
        _loadingPlan = false;
      });
      if (!summary.hasPlan) {
        await _enterWizard(biz);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingPlan = false;
        _planError = e;
      });
    }
  }

  Future<void> _enterWizard(BusinessType biz) async {
    setState(() {
      _inWizard = true;
      _loadingQuestions = true;
      _questionsError = null;
      _stepIndex = 0;
    });
    try {
      final questions =
          await ref.read(qingMeiApiProvider).studyDiagnosticQuestions(biz);
      if (!mounted) return;
      _answers.clear();
      for (final q in questions) {
        _answers[q.id] = q.selectedValues.toSet();
      }
      setState(() {
        _questions = questions;
        _loadingQuestions = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingQuestions = false;
        _questionsError = e;
      });
    }
  }

  void _toggleOption(DiagnosticQuestion question, String value) {
    setState(() {
      final selected = _answers.putIfAbsent(question.id, () => <String>{});
      if (question.multiSelect) {
        if (!selected.remove(value)) {
          selected.add(value);
        }
      } else {
        selected
          ..clear()
          ..add(value);
      }
    });
  }

  Future<void> _submitWizard(BusinessType biz) async {
    final inputs = _questions
        .map(
          (q) => DiagnosticAnswerInput(
            questionId: q.id,
            selectedValues: (_answers[q.id] ?? const <String>{}).toList(),
          ),
        )
        .toList();

    setState(() => _submitting = true);
    try {
      final summary =
          await ref.read(qingMeiApiProvider).studySubmitDiagnostics(biz, inputs);
      if (!mounted) return;
      setState(() {
        _plan = summary;
        _submitting = false;
        _inWizard = false;
      });
      showQingMeiSnackBar(context, '已为您生成专属学习计划');
    } catch (e) {
      if (!mounted) return;
      setState(() => _submitting = false);
      showQingMeiSnackBar(context, '提交诊断失败：$e', isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final biz = ref.watch(activeBusinessTypeProvider);
    final fontScale = ref.watch(preferencesProvider).fontScale;

    ref.listen<BusinessType>(activeBusinessTypeProvider, (prev, next) {
      if (prev != next) {
        _loadPlan(next);
      }
    });

    final width = MediaQuery.sizeOf(context).width;
    final isPhone = QingMeiBreakpoints.isPhone(width);
    final hPad = isPhone ? 14.0 : 24.0;

    return RefreshIndicator(
      onRefresh: () => _loadPlan(biz),
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverPadding(
            padding: EdgeInsets.fromLTRB(hPad, isPhone ? 14 : 22, hPad, 12),
            sliver: SliverToBoxAdapter(
              child: QingMeiPageHeader(
                title: '学习计划',
                subtitle: '${biz.displayName}个性化备考诊断与分阶段进度路线',
                icon: Icons.route_rounded,
                actions: [
                  if (!_loadingPlan && _plan?.hasPlan == true && !_inWizard)
                    FilledButton.tonalIcon(
                      onPressed: () => _enterWizard(biz),
                      icon: const Icon(Icons.auto_fix_high_rounded, size: 18),
                      label: const Text('重新诊断生成计划'),
                    ),
                  if (_inWizard && _plan?.hasPlan == true)
                    OutlinedButton.icon(
                      onPressed: _submitting
                          ? null
                          : () => setState(() => _inWizard = false),
                      icon: const Icon(Icons.arrow_back_rounded, size: 18),
                      label: const Text('返回当前计划'),
                    ),
                ],
              ),
            ),
          ),
          if (_loadingPlan)
            const SliverFillRemaining(
              hasScrollBody: false,
              child: QingMeiLoadingView(message: '正在获取学习计划...'),
            )
          else if (_planError != null)
            SliverFillRemaining(
              hasScrollBody: false,
              child: QingMeiErrorView(
                error: _planError!,
                onRetry: () => _loadPlan(biz),
              ),
            )
          else if (_inWizard || _plan == null || !_plan!.hasPlan)
            SliverPadding(
              padding: EdgeInsets.fromLTRB(hPad, 4, hPad, 28),
              sliver: SliverToBoxAdapter(
                child: _buildDiagnosticWizard(context, biz),
              ),
            )
          else
            SliverPadding(
              padding: EdgeInsets.fromLTRB(hPad, 4, hPad, 28),
              sliver: SliverList.list(
                children: [
                  _buildOverviewCard(context, _plan!, fontScale),
                  const SizedBox(height: 18),
                  _buildStagesTimeline(context, _plan!),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildOverviewCard(
    BuildContext context,
    StudyPlanSummary plan,
    double fontScale,
  ) {
    final cs = Theme.of(context).colorScheme;
    final ext = context.qmColors;
    final avgProgress = plan.stages.isEmpty
        ? 0.0
        : plan.stages
                .map((s) => s.progressPercent)
                .reduce((a, b) => a + b) /
            plan.stages.length;

    return QingMeiSectionCard(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: cs.primaryContainer,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  plan.businessType.displayName,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: cs.onPrimaryContainer,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  plan.title?.trim().isNotEmpty == true
                      ? plan.title!
                      : '${plan.businessType.displayName}个性化学习计划',
                  style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              if (plan.dailyHours != null)
                _PlanMetricChip(
                  icon: Icons.schedule_rounded,
                  label: '每日学习时长',
                  value: '${plan.dailyHours!.toStringAsFixed(1)} 小时/天',
                ),
              if (plan.startDate != null && plan.startDate!.trim().isNotEmpty)
                _PlanMetricChip(
                  icon: Icons.flag_outlined,
                  label: '开始日期',
                  value: plan.startDate!,
                ),
              if (plan.endDate != null && plan.endDate!.trim().isNotEmpty)
                _PlanMetricChip(
                  icon: Icons.event_available_rounded,
                  label: '目标结课',
                  value: plan.endDate!,
                ),
              _PlanMetricChip(
                icon: Icons.timeline_rounded,
                label: '总体完成度',
                value: '${avgProgress.toStringAsFixed(0)}%（${plan.stages.length} 阶段）',
              ),
            ],
          ),
          if (plan.summaryHtml != null && plan.summaryHtml!.trim().isNotEmpty) ...[
            const SizedBox(height: 16),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: ext.surfacePaper,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: ext.borderSubtle),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.insights_rounded, size: 17, color: cs.primary),
                      const SizedBox(width: 6),
                      Text(
                        '备考诊断建议',
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  RichHtmlView(
                    html: plan.summaryHtml!,
                    fontSize: 14.5 * fontScale,
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildStagesTimeline(BuildContext context, StudyPlanSummary plan) {
    final cs = Theme.of(context).colorScheme;
    final ext = context.qmColors;

    if (plan.stages.isEmpty) {
      return QingMeiSectionCard(
        child: Row(
          children: [
            Icon(Icons.info_outline_rounded, color: cs.onSurfaceVariant),
            const SizedBox(width: 10),
            const Expanded(child: Text('当前计划暂无细化阶段，可点击“重新诊断生成计划”刷新。')),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 12),
          child: Text(
            '分阶段学习路线',
            style: Theme.of(context)
                .textTheme
                .titleMedium
                ?.copyWith(fontWeight: FontWeight.w700),
          ),
        ),
        for (int i = 0; i < plan.stages.length; i++)
          _StageTimelineRow(
            index: i,
            isLast: i == plan.stages.length - 1,
            stage: plan.stages[i],
            cs: cs,
            ext: ext,
          ),
      ],
    );
  }

  Widget _buildDiagnosticWizard(BuildContext context, BusinessType biz) {
    final cs = Theme.of(context).colorScheme;
    final ext = context.qmColors;

    if (_loadingQuestions) {
      return const QingMeiLoadingView(message: '正在加载学情诊断问卷...');
    }
    if (_questionsError != null) {
      return QingMeiErrorView(
        error: _questionsError!,
        onRetry: () => _enterWizard(biz),
      );
    }
    if (_questions.isEmpty) {
      return QingMeiEmptyView(
        icon: Icons.quiz_outlined,
        title: '暂无可用的诊断题目',
        subtitle: '当前业务线尚未配置诊断问卷，请稍后重试。',
        action: OutlinedButton.icon(
          onPressed: () => _enterWizard(biz),
          icon: const Icon(Icons.refresh_rounded, size: 18),
          label: const Text('重新加载'),
        ),
      );
    }

    final safeIndex = _stepIndex.clamp(0, _questions.length - 1);
    final current = _questions[safeIndex];
    final selected = _answers[current.id] ?? const <String>{};
    final isLastStep = safeIndex == _questions.length - 1;
    final progress = (safeIndex + 1) / _questions.length;

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: QingMeiSectionCard(
          padding: const EdgeInsets.all(22),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: cs.primaryContainer,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      '学情诊断 · 第 ${safeIndex + 1} / ${_questions.length} 步',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: cs.onPrimaryContainer,
                      ),
                    ),
                  ),
                  const Spacer(),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                    decoration: BoxDecoration(
                      color: ext.surfaceContainer,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      current.multiSelect ? '多选题' : '单选题',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              ClipRRect(
                borderRadius: BorderRadius.circular(99),
                child: LinearProgressIndicator(
                  value: progress,
                  minHeight: 6,
                  backgroundColor: ext.surfaceContainerHigh,
                ),
              ),
              const SizedBox(height: 20),
              Text(
                current.title,
                style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                      height: 1.35,
                    ),
              ),
              const SizedBox(height: 16),
              for (final opt in current.options) ...[
                _DiagnosticOptionTile(
                  option: opt,
                  selected: selected.contains(opt.value),
                  multiSelect: current.multiSelect,
                  onTap: _submitting ? null : () => _toggleOption(current, opt.value),
                ),
                const SizedBox(height: 10),
              ],
              const SizedBox(height: 12),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                alignment: WrapAlignment.spaceBetween,
                children: [
                  OutlinedButton.icon(
                    onPressed: safeIndex > 0 && !_submitting
                        ? () => setState(() => _stepIndex = safeIndex - 1)
                        : null,
                    icon: const Icon(Icons.arrow_back_rounded, size: 18),
                    label: const Text('上一步'),
                  ),
                  if (!isLastStep)
                    FilledButton.icon(
                      onPressed: selected.isEmpty || _submitting
                          ? null
                          : () => setState(() => _stepIndex = safeIndex + 1),
                      icon: const Icon(Icons.arrow_forward_rounded, size: 18),
                      label: const Text('下一步'),
                    )
                  else
                    FilledButton.icon(
                      onPressed: selected.isEmpty || _submitting
                          ? null
                          : () => _submitWizard(biz),
                      icon: _submitting
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.check_circle_outline_rounded,
                              size: 18),
                      label: Text(_submitting ? '正在生成计划...' : '提交并生成计划'),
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

class _PlanMetricChip extends StatelessWidget {
  const _PlanMetricChip({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ext = context.qmColors;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: ext.surfacePaper,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: ext.borderSubtle),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 18, color: cs.primary),
          const SizedBox(width: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant),
              ),
              Text(
                value,
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _StageTimelineRow extends StatelessWidget {
  const _StageTimelineRow({
    required this.index,
    required this.isLast,
    required this.stage,
    required this.cs,
    required this.ext,
  });

  final int index;
  final bool isLast;
  final StudyPlanStage stage;
  final ColorScheme cs;
  final QingMeiColors ext;

  @override
  Widget build(BuildContext context) {
    final clamped = stage.progressPercent.clamp(0.0, 100.0);
    final completed = clamped >= 100.0;
    final dateRange = [
      if (stage.startDate != null && stage.startDate!.trim().isNotEmpty)
        stage.startDate!,
      if (stage.endDate != null && stage.endDate!.trim().isNotEmpty)
        stage.endDate!,
    ].join(' ~ ');

    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 34,
            child: Column(
              children: [
                Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    color: completed ? ext.success : cs.primaryContainer,
                    shape: BoxShape.circle,
                  ),
                  alignment: Alignment.center,
                  child: completed
                      ? const Icon(Icons.check_rounded,
                          size: 16, color: Colors.white)
                      : Text(
                          '${index + 1}',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: cs.onPrimaryContainer,
                          ),
                        ),
                ),
                if (!isLast)
                  Expanded(
                    child: Container(
                      width: 2,
                      margin: const EdgeInsets.symmetric(vertical: 4),
                      color: ext.borderSubtle,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(bottom: isLast ? 0 : 14),
              child: QingMeiSectionCard(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            stage.name,
                            style: Theme.of(context)
                                .textTheme
                                .titleMedium
                                ?.copyWith(fontWeight: FontWeight.w700),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 9, vertical: 3),
                          decoration: BoxDecoration(
                            color: completed
                                ? ext.successContainer
                                : cs.secondaryContainer,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            '${clamped.toStringAsFixed(0)}%',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: completed
                                  ? ext.success
                                  : cs.onSecondaryContainer,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (dateRange.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          Icon(Icons.date_range_rounded,
                              size: 14, color: cs.onSurfaceVariant),
                          const SizedBox(width: 5),
                          Flexible(
                            child: Text(
                              dateRange,
                              style: TextStyle(
                                fontSize: 12.5,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                    if (stage.description != null &&
                        stage.description!.trim().isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text(
                        stage.description!,
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                              color: cs.onSurfaceVariant,
                              height: 1.55,
                            ),
                      ),
                    ],
                    const SizedBox(height: 12),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(99),
                      child: LinearProgressIndicator(
                        value: clamped / 100.0,
                        minHeight: 7,
                        backgroundColor: ext.surfaceContainerHigh,
                        valueColor: AlwaysStoppedAnimation<Color>(
                          completed ? ext.success : cs.primary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DiagnosticOptionTile extends StatelessWidget {
  const _DiagnosticOptionTile({
    required this.option,
    required this.selected,
    required this.multiSelect,
    required this.onTap,
  });

  final DiagnosticOption option;
  final bool selected;
  final bool multiSelect;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ext = context.qmColors;

    return Material(
      color: selected ? cs.primaryContainer.withValues(alpha: 0.55) : ext.surfacePaper,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: selected ? cs.primary : ext.borderSubtle,
              width: selected ? 1.5 : 1,
            ),
          ),
          child: Row(
            children: [
              Icon(
                multiSelect
                    ? (selected
                        ? Icons.check_box_rounded
                        : Icons.check_box_outline_blank_rounded)
                    : (selected
                        ? Icons.radio_button_checked_rounded
                        : Icons.radio_button_off_rounded),
                size: 20,
                color: selected ? cs.primary : cs.onSurfaceVariant,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  option.label,
                  style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                        fontWeight:
                            selected ? FontWeight.w600 : FontWeight.w500,
                      ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

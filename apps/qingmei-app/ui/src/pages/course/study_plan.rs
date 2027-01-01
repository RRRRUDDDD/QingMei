//! Study Plan page — displays active study diagnostics & stages plus an interactive
//! multi-step Study Diagnostics Questionnaire Wizard (owned by Worker D).

use std::collections::HashMap;

use leptos::prelude::*;
use qingmei_shared::{DiagnosticAnswerInput, DiagnosticQuestion, StudyPlanSummary};

use crate::ipc;
use crate::pages::course::helpers::sanitize_rich_html;
use crate::state::AppContext;

#[component]
pub fn StudyPlanPage() -> impl IntoView {
    let ctx = use_context::<AppContext>().unwrap_or_default();

    let loading = RwSignal::new(true);
    let error_msg = RwSignal::new(Option::<String>::None);
    let plan = RwSignal::new(Option::<StudyPlanSummary>::None);

    // Wizard state
    let wizard_open = RwSignal::new(false);
    let loading_questions = RwSignal::new(false);
    let submitting = RwSignal::new(false);
    let questions = RwSignal::new(Vec::<DiagnosticQuestion>::new());
    let step_idx = RwSignal::new(0_usize);
    let answers_map = RwSignal::new(HashMap::<String, Vec<String>>::new());
    let plan_seq = RwSignal::new(0u64);
    let wiz_seq = RwSignal::new(0u64);

    // Fetch current study plan when business_type changes (generation-guarded)
    Effect::new(move |_| {
        let biz = ctx.business_type.get();
        let seq = crate::utils::next_req_seq(plan_seq);
        loading.set(true);
        error_msg.set(None);
        wizard_open.set(false);
        leptos::task::spawn_local(async move {
            match ipc::study_get_diagnostics(biz).await {
                Ok(summary) => {
                    if crate::utils::is_current_req(plan_seq, seq) {
                        let _ = plan.try_set(Some(summary));
                    }
                }
                Err(e) => {
                    if crate::utils::is_current_req(plan_seq, seq) {
                        let _ = error_msg.try_set(Some(e.to_string()));
                    }
                }
            }
            if crate::utils::is_current_req(plan_seq, seq) {
                let _ = loading.try_set(false);
            }
        });
    });

    let open_wizard = move |_| {
        let biz = ctx.business_type.get_untracked();
        let seq = crate::utils::next_req_seq(wiz_seq);
        wizard_open.set(true);
        loading_questions.set(true);
        error_msg.set(None);
        step_idx.set(0);
        leptos::task::spawn_local(async move {
            match ipc::study_diagnostic_questions(biz).await {
                Ok(qs) => {
                    if !crate::utils::is_current_req(wiz_seq, seq) {
                        return;
                    }
                    let mut initial = HashMap::new();
                    for q in &qs {
                        if !q.selected_values.is_empty() {
                            initial.insert(q.id.clone(), q.selected_values.clone());
                        }
                    }
                    let _ = answers_map.try_set(initial);
                    let _ = questions.try_set(qs);
                }
                Err(e) => {
                    if crate::utils::is_current_req(wiz_seq, seq) {
                        let _ = error_msg.try_set(Some(format!("加载学情诊断问卷失败：{e}")));
                    }
                }
            }
            if crate::utils::is_current_req(wiz_seq, seq) {
                let _ = loading_questions.try_set(false);
            }
        });
    };

    let toggle_option = move |qid: String, val: String, multi: bool| {
        answers_map.update(|m| {
            let entry = m.entry(qid).or_default();
            if multi {
                if let Some(pos) = entry.iter().position(|v| v == &val) {
                    entry.remove(pos);
                } else {
                    entry.push(val);
                }
            } else {
                entry.clear();
                entry.push(val);
            }
        });
    };

    let submit_wizard = move |_| {
        let biz = ctx.business_type.get_untracked();
        let qs = questions.get_untracked();
        let amap = answers_map.get_untracked();
        let payload: Vec<DiagnosticAnswerInput> = qs
            .into_iter()
            .map(|q| DiagnosticAnswerInput {
                selected_values: amap.get(&q.id).cloned().unwrap_or_default(),
                question_id: q.id,
            })
            .collect();

        submitting.set(true);
        error_msg.set(None);
        leptos::task::spawn_local(async move {
            match ipc::study_submit_diagnostics(biz, payload).await {
                Ok(new_plan) => {
                    plan.set(Some(new_plan));
                    wizard_open.set(false);
                    ctx.notify("学情诊断已提交，学习计划已更新");
                }
                Err(e) => error_msg.set(Some(format!("提交学情诊断失败：{e}"))),
            }
            submitting.set(false);
        });
    };

    view! {
        <section class="qingmei-course-shell">
            <div class="qingmei-c-header">
                <div class="qingmei-c-title-group">
                    <h2 class="qingmei-c-title">"学习计划"</h2>
                    <span class="qingmei-c-badge">
                        {move || ctx.business_type.get().display_name()}
                    </span>
                </div>
                <div class="qingmei-c-row">
                    {move || {
                        if wizard_open.get() {
                            view! {
                                <button
                                    type="button"
                                    class="qingmei-c-btn"
                                    on:click=move |_| wizard_open.set(false)
                                >
                                    "返回计划总览"
                                </button>
                            }.into_any()
                        } else {
                            view! {
                                <button
                                    type="button"
                                    class="qingmei-c-btn-primary"
                                    on:click=open_wizard
                                >
                                    "学情诊断 / 定制计划"
                                </button>
                            }.into_any()
                        }
                    }}
                </div>
            </div>

            {move || {
                error_msg
                    .get()
                    .map(|err| view! { <div class="qingmei-c-error" style="margin-bottom: 14px;">{err}</div> })
            }}

            {move || {
                if wizard_open.get() {
                    if loading_questions.get() {
                        return view! { <div class="qingmei-c-loading">"正在加载学情诊断问卷..."</div> }.into_any();
                    }
                    let qs = questions.get();
                    if qs.is_empty() {
                        return view! { <div class="qingmei-c-empty">"当前考种暂无学情诊断问卷题目。"</div> }.into_any();
                    }
                    let total_steps = qs.len();
                    let cur_idx = step_idx.get().min(total_steps - 1);
                    let cur_q = qs[cur_idx].clone();
                    let pct = ((cur_idx + 1) as f32 / total_steps as f32) * 100.0;
                    let selected_vals = answers_map
                        .get()
                        .get(&cur_q.id)
                        .cloned()
                        .unwrap_or_default();

                    return view! {
                        <div class="qingmei-c-card">
                            <div class="qingmei-c-between" style="margin-bottom: 10px;">
                                <strong>{format!("学情诊断问卷 · 第 {} / {} 步", cur_idx + 1, total_steps)}</strong>
                                <span class="qingmei-c-badge">
                                    {if cur_q.multi_select { "多选题" } else { "单选题" }}
                                </span>
                            </div>
                            <div class="qingmei-c-progress" style="margin-bottom: 18px;">
                                <div class="qingmei-c-progress-fill" style=format!("width: {pct:.1}%;")></div>
                            </div>

                            <h3 style="margin: 0 0 14px; font-size: 17px;">{cur_q.title.clone()}</h3>

                            <div class="qingmei-c-stack" style="margin-bottom: 18px;">
                                {cur_q.options
                                    .into_iter()
                                    .map(|opt| {
                                        let is_sel = selected_vals.contains(&opt.value);
                                        let qid = cur_q.id.clone();
                                        let val = opt.value.clone();
                                        let multi = cur_q.multi_select;
                                        view! {
                                            <button
                                                type="button"
                                                class=if is_sel {
                                                    "qingmei-wizard-option selected"
                                                } else {
                                                    "qingmei-wizard-option"
                                                }
                                                on:click=move |_| toggle_option(qid.clone(), val.clone(), multi)
                                            >
                                                <span>{opt.label}</span>
                                                <span>{if is_sel { "✓" } else { "" }}</span>
                                            </button>
                                        }
                                    })
                                    .collect_view()}
                            </div>

                            <div class="qingmei-c-between">
                                <button
                                    type="button"
                                    class="qingmei-c-btn"
                                    disabled=cur_idx == 0
                                    on:click=move |_| step_idx.update(|i| *i = i.saturating_sub(1))
                                >
                                    "上一步"
                                </button>
                                {if cur_idx + 1 < total_steps {
                                    view! {
                                        <button
                                            type="button"
                                            class="qingmei-c-btn-primary"
                                            on:click=move |_| step_idx.update(|i| *i += 1)
                                        >
                                            "下一步"
                                        </button>
                                    }.into_any()
                                } else {
                                    view! {
                                        <button
                                            type="button"
                                            class="qingmei-c-btn-primary"
                                            disabled=move || submitting.get()
                                            on:click=submit_wizard
                                        >
                                            {move || if submitting.get() { "正在生成计划..." } else { "提交并生成学习计划" }}
                                        </button>
                                    }.into_any()
                                }}
                            </div>
                        </div>
                    }.into_any();
                }

                if loading.get() {
                    return view! { <div class="qingmei-c-loading">"正在加载学习计划..."</div> }.into_any();
                }

                match plan.get() {
                    Some(summary) if summary.has_plan => {
                        let summary_html = summary.summary_html.as_deref().map(sanitize_rich_html);
                        view! {
                            <div class="qingmei-c-stack">
                                <div class="qingmei-c-card">
                                    <div class="qingmei-c-between" style="margin-bottom: 10px;">
                                        <h3 style="margin:0; font-size: 18px;">
                                            {summary.title.unwrap_or_else(|| "专属备考学习计划".to_string())}
                                        </h3>
                                        <div class="qingmei-c-row">
                                            {summary.daily_hours.map(|h| view! {
                                                <span class="qingmei-c-badge qingmei-c-badge-emerald">
                                                    {format!("日均建议 {h:.1} 小时")}
                                                </span>
                                            })}
                                            {match (summary.start_date, summary.end_date) {
                                                (Some(s), Some(e)) => Some(view! {
                                                    <span class="qingmei-course-meta">{format!("{s} ~ {e}")}</span>
                                                }),
                                                _ => None,
                                            }}
                                        </div>
                                    </div>
                                    {summary_html.map(|html| view! {
                                        <div class="qingmei-richtext-body" inner_html=html></div>
                                    })}
                                </div>

                                <div class="qingmei-c-card">
                                    <h3 style="margin: 0 0 12px; font-size: 16px;">"备考阶段规划"</h3>
                                    {if summary.stages.is_empty() {
                                        view! { <div class="qingmei-course-meta">"暂无阶段拆分明细。"</div> }.into_any()
                                    } else {
                                        view! {
                                            <div class="qingmei-c-stack">
                                                {summary.stages
                                                    .into_iter()
                                                    .map(|stage| {
                                                        let pct = stage.progress_percent.clamp(0.0, 100.0);
                                                        view! {
                                                            <div style="padding: 12px; border: 1px solid var(--border, #e2e8f0); border-radius: 10px;">
                                                                <div class="qingmei-c-between" style="margin-bottom: 6px;">
                                                                    <strong>{stage.name}</strong>
                                                                    <span class="qingmei-c-badge">{format!("{pct:.0}%")}</span>
                                                                </div>
                                                                {match (stage.start_date, stage.end_date) {
                                                                    (Some(s), Some(e)) => Some(view! {
                                                                        <div class="qingmei-course-meta" style="margin-bottom: 6px;">{format!("{s} 至 {e}")}</div>
                                                                    }),
                                                                    _ => None,
                                                                }}
                                                                {stage.description.map(|d| view! {
                                                                    <div class="qingmei-course-meta" style="margin-bottom: 8px; line-height: 1.6;">{d}</div>
                                                                })}
                                                                <div class="qingmei-c-progress">
                                                                    <div class="qingmei-c-progress-fill" style=format!("width: {pct:.1}%;")></div>
                                                                </div>
                                                            </div>
                                                        }
                                                    })
                                                    .collect_view()}
                                            </div>
                                        }.into_any()
                                    }}
                                </div>
                            </div>
                        }.into_any()
                    }
                    _ => view! {
                        <div class="qingmei-c-card" style="text-align: center; padding: 36px 20px;">
                            <h3 style="margin: 0 0 8px;">"尚未制定学习计划"</h3>
                            <p class="qingmei-c-subtitle" style="margin-bottom: 18px;">
                                "完成几道简单的学情诊断问卷，系统将根据你的基础与每日可用时间生成专属阶段学习规划。"
                            </p>
                            <button
                                type="button"
                                class="qingmei-c-btn-primary"
                                on:click=open_wizard
                            >
                                "立即开始学情诊断"
                            </button>
                        </div>
                    }.into_any(),
                }
            }}
        </section>
    }
}

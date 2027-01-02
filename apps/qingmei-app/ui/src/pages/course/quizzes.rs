//! Learning Effect Tests page — 4 tabs (随堂测试 / 分科测试 / 模考 / 每日打卡),
//! SKU/subject/status/completion filters, jump to `/exercise/:paper_id`, and
//! check-in summary export (owned by Worker D).

use std::collections::BTreeSet;

use leptos::prelude::*;
use leptos_router::components::A;
use qingmei_shared::{PageResult, QuizCategory, QuizFilterParams, QuizItem, QuizSkuOption};

use crate::components::common::Modal;
use crate::ipc;
use crate::pages::course::helpers::PaginationBar;
use crate::state::AppContext;

fn build_checkin_summary_markdown(biz_name: &str, items: &[QuizItem]) -> String {
    let mut out = format!("# 竹马{biz_name} · 每日打卡学习汇总\n\n");
    out.push_str(&format!("- 统计条目数：{}\n", items.len()));
    let total_done: u32 = items.iter().map(|i| i.done_count).sum();
    let total_q: u32 = items.iter().map(|i| i.question_count).sum();
    out.push_str(&format!("- 累计完成题量：{total_done} / {total_q}\n\n"));
    out.push_str("| 打卡任务 | 科目/班型 | 状态 | 完成进度 | 得分 |\n");
    out.push_str("|---|---|---|---|---|\n");
    for item in items {
        let subj = item
            .subject_name
            .as_deref()
            .or(item.sku_name.as_deref())
            .unwrap_or("-");
        let score_txt = match (item.score, item.max_score) {
            (Some(s), Some(m)) => format!("{s:.1}/{m:.0}"),
            (Some(s), None) => format!("{s:.1}"),
            _ => "-".to_string(),
        };
        out.push_str(&format!(
            "| {} | {} | {} | {}/{} | {} |\n",
            item.title.replace('|', "｜"),
            subj.replace('|', "｜"),
            item.status,
            item.done_count,
            item.question_count,
            score_txt
        ));
    }
    out
}

#[component]
pub fn QuizzesPage() -> impl IntoView {
    let ctx = use_context::<AppContext>().unwrap_or_default();

    let category = RwSignal::new(QuizCategory::Classroom);
    let page = RwSignal::new(1_u32);

    // Filter state
    let sku_options = RwSignal::new(Vec::<QuizSkuOption>::new());
    let sku_id = RwSignal::new(String::new());
    let subject_id = RwSignal::new(String::new());
    let status_filter = RwSignal::new(String::new());
    let completion_filter = RwSignal::new(String::new());

    let loading = RwSignal::new(true);
    let error_msg = RwSignal::new(Option::<String>::None);
    let data = RwSignal::new(PageResult::<QuizItem>::default());

    // Check-in export preview modal
    let export_modal_open = RwSignal::new(false);
    let export_preview = RwSignal::new(String::new());
    let known_subjects = RwSignal::new(BTreeSet::<String>::new());

    let sku_seq = RwSignal::new(0u64);
    let list_seq = RwSignal::new(0u64);
    let last_list_biz = RwSignal::new(ctx.business_type.get_untracked());

    // Load SKU options when business_type changes
    Effect::new(move |_| {
        let biz = ctx.business_type.get();
        let seq = crate::utils::next_req_seq(sku_seq);
        leptos::task::spawn_local(async move {
            if let Ok(skus) = ipc::quiz_sku_list(biz).await {
                if crate::utils::is_current_req(sku_seq, seq) {
                    let _ = sku_options.try_set(skus);
                }
            }
        });
    });

    // Reset accumulated subject chips when category changes
    Effect::new(move |_| {
        let _cat = category.get();
        known_subjects.set(BTreeSet::new());
    });

    // Load quiz list (generation-guarded, without double fetch on business_type switch)
    Effect::new(move |_| {
        let biz = ctx.business_type.get();
        let cat = category.get();
        let p = page.get();
        let sku = sku_id.get();
        let subj = subject_id.get();
        let st = status_filter.get();
        let comp = completion_filter.get();

        if last_list_biz.get_untracked() != biz {
            last_list_biz.set(biz);
            known_subjects.set(BTreeSet::new());
            if !sku.is_empty() || !subj.is_empty() || p != 1 {
                sku_id.set(String::new());
                subject_id.set(String::new());
                page.set(1);
                return;
            }
        }

        let seq = crate::utils::next_req_seq(list_seq);
        loading.set(true);
        error_msg.set(None);
        let params = QuizFilterParams {
            business_type: biz,
            category: cat,
            sku_id: (!sku.is_empty()).then_some(sku),
            subject_id: (!subj.is_empty()).then_some(subj),
            status: (!st.is_empty()).then_some(st),
            completion: (!comp.is_empty()).then_some(comp),
            page_num: p,
            page_size: 12,
        };
        leptos::task::spawn_local(async move {
            let res = ipc::quiz_list(params).await;
            if !crate::utils::is_current_req(list_seq, seq) {
                return;
            }
            match res {
                Ok(page_res) => {
                    let _ = known_subjects.try_update(|set| {
                        for item in &page_res.records {
                            if let Some(s) = item
                                .subject_name
                                .as_deref()
                                .filter(|v| !v.trim().is_empty())
                            {
                                set.insert(s.to_string());
                            }
                        }
                    });
                    let _ = data.try_set(page_res);
                }
                Err(e) => {
                    let _ = error_msg.try_set(Some(e.to_string()));
                }
            }
            let _ = loading.try_set(false);
        });
    });

    let subject_options = Memo::new(move |_| known_subjects.get().into_iter().collect::<Vec<_>>());

    let has_exportable = Memo::new(move |_| {
        category.get() == QuizCategory::DailyCheckin
            || data.get().records.iter().any(|i| i.can_export_checkin)
    });

    let trigger_export = move |_| {
        let biz_name = ctx.business_type.get_untracked().display_name();
        let items = data.get_untracked().records;
        let md = build_checkin_summary_markdown(biz_name, &items);
        export_preview.set(md);
        export_modal_open.set(true);
        ctx.notify("已生成打卡汇总 Markdown，可复制保存");
    };

    let has_more = Signal::derive(move || data.get().has_more);
    let total = Signal::derive(move || data.get().total);

    view! {
        <section class="qingmei-course-shell">
            <div class="qingmei-c-header">
                <div class="qingmei-c-title-group">
                    <h2 class="qingmei-c-title">"学习效果测试"</h2>
                    <span class="qingmei-c-badge">
                        {move || ctx.business_type.get().display_name()}
                    </span>
                </div>
                {move || {
                    has_exportable.get().then(|| view! {
                        <button
                            type="button"
                            class="qingmei-c-btn-primary"
                            on:click=trigger_export
                        >
                            "导出打卡汇总"
                        </button>
                    })
                }}
            </div>

            // 4 category tabs
            <div class="qingmei-c-tabs" role="tablist">
                {[
                    (QuizCategory::Classroom, "随堂测试"),
                    (QuizCategory::Subject, "分科测试"),
                    (QuizCategory::MockExam, "模考"),
                    (QuizCategory::DailyCheckin, "每日打卡"),
                ]
                    .into_iter()
                    .map(|(cat, label)| {
                        view! {
                            <button
                                type="button"
                                class=move || {
                                    if category.get() == cat {
                                        "qingmei-c-tab active"
                                    } else {
                                        "qingmei-c-tab"
                                    }
                                }
                                on:click=move |_| {
                                    category.set(cat);
                                    page.set(1);
                                }
                            >
                                {label}
                            </button>
                        }
                    })
                    .collect_view()}
            </div>

            // Filters: SKU, Subject, Status, Completion
            <div class="qingmei-c-row" style="margin-bottom: 16px;">
                <select
                    class="qingmei-c-select"
                    prop:value=move || sku_id.get()
                    on:change=move |ev| {
                        sku_id.set(event_target_value(&ev));
                        page.set(1);
                    }
                >
                    <option value="">"全部班型 / SKU"</option>
                    {move || {
                        sku_options
                            .get()
                            .into_iter()
                            .map(|opt| view! { <option value=opt.sku_id>{opt.name}</option> })
                            .collect_view()
                    }}
                </select>

                <select
                    class="qingmei-c-select"
                    prop:value=move || subject_id.get()
                    on:change=move |ev| {
                        subject_id.set(event_target_value(&ev));
                        page.set(1);
                    }
                >
                    <option value="">"全部学科"</option>
                    {move || {
                        subject_options
                            .get()
                            .into_iter()
                            .map(|s| {
                                let val = s.clone();
                                view! { <option value=val>{s}</option> }
                            })
                            .collect_view()
                    }}
                </select>

                <select
                    class="qingmei-c-select"
                    prop:value=move || status_filter.get()
                    on:change=move |ev| {
                        status_filter.set(event_target_value(&ev));
                        page.set(1);
                    }
                >
                    <option value="">"全部状态"</option>
                    <option value="upcoming">"未开始"</option>
                    <option value="ongoing">"进行中"</option>
                    <option value="ended">"已结束"</option>
                </select>

                <select
                    class="qingmei-c-select"
                    prop:value=move || completion_filter.get()
                    on:change=move |ev| {
                        completion_filter.set(event_target_value(&ev));
                        page.set(1);
                    }
                >
                    <option value="">"全部完成度"</option>
                    <option value="done">"已完成"</option>
                    <option value="undone">"未完成"</option>
                </select>
            </div>

            {move || {
                error_msg
                    .get()
                    .map(|err| view! { <div class="qingmei-c-error">{err}</div> })
            }}

            {move || {
                if loading.get() {
                    view! { <div class="qingmei-c-loading">"正在加载测试列表..."</div> }.into_any()
                } else {
                    let list = data.get().records;
                    if list.is_empty() {
                        view! { <div class="qingmei-c-empty">"当前筛选条件下暂无学习效果测试。"</div> }.into_any()
                    } else {
                        view! {
                            <div class="qingmei-c-grid">
                                {list
                                    .into_iter()
                                    .map(|item| {
                                        let target_paper = item
                                            .paper_id
                                            .clone()
                                            .filter(|p| !p.is_empty())
                                            .unwrap_or_else(|| item.id.clone());
                                        let href = format!("/exercise/{target_paper}");
                                        let pct = if item.question_count > 0 {
                                            (item.done_count as f32 / item.question_count as f32 * 100.0)
                                                .clamp(0.0, 100.0)
                                        } else {
                                            0.0
                                        };
                                        let item_for_export = item.clone();
                                        view! {
                                            <article class="qingmei-c-card qingmei-c-stack">
                                                <div class="qingmei-c-between">
                                                    <div class="qingmei-c-row">
                                                        {item.subject_name.map(|s| view! {
                                                            <span class="qingmei-c-badge">{s}</span>
                                                        })}
                                                        {item.sku_name.map(|sku| view! {
                                                            <span class="qingmei-c-badge qingmei-c-badge-slate">{sku}</span>
                                                        })}
                                                    </div>
                                                    <span class="qingmei-c-badge qingmei-c-badge-amber">{item.status}</span>
                                                </div>

                                                <h3 style="margin: 0; font-size: 15px; line-height: 1.4;">{item.title}</h3>

                                                <div class="qingmei-c-between qingmei-course-meta">
                                                    <span>{format!("完成 {}/{} 题", item.done_count, item.question_count)}</span>
                                                    {match (item.score, item.max_score) {
                                                        (Some(s), Some(m)) => Some(view! {
                                                            <span class="qingmei-c-badge qingmei-c-badge-emerald">{format!("得分 {s:.1}/{m:.0}")}</span>
                                                        }),
                                                        (Some(s), None) => Some(view! {
                                                            <span class="qingmei-c-badge qingmei-c-badge-emerald">{format!("得分 {s:.1}")}</span>
                                                        }),
                                                        _ => None,
                                                    }}
                                                </div>

                                                <div class="qingmei-c-progress">
                                                    <div class="qingmei-c-progress-fill" style=format!("width: {pct:.1}%;")></div>
                                                </div>

                                                {match (item.start_time, item.end_time) {
                                                    (Some(s), Some(e)) => Some(view! {
                                                        <div class="qingmei-course-meta">{format!("开放时间：{s} ~ {e}")}</div>
                                                    }),
                                                    (Some(s), None) => Some(view! {
                                                        <div class="qingmei-course-meta">{format!("开始时间：{s}")}</div>
                                                    }),
                                                    _ => None,
                                                }}

                                                <div class="qingmei-c-between">
                                                    <A href=href attr:class="qingmei-c-btn-primary">"进入答题"</A>
                                                    {item.can_export_checkin.then(|| view! {
                                                        <button
                                                            type="button"
                                                            class="qingmei-c-btn"
                                                            on:click=move |_| {
                                                                let biz = ctx.business_type.get_untracked().display_name();
                                                                let md = build_checkin_summary_markdown(
                                                                    biz,
                                                                    std::slice::from_ref(&item_for_export),
                                                                );
                                                                export_preview.set(md);
                                                                export_modal_open.set(true);
                                                            }
                                                        >
                                                            "单条打卡导出"
                                                        </button>
                                                    })}
                                                </div>
                                            </article>
                                        }
                                    })
                                    .collect_view()}
                            </div>
                        }
                            .into_any()
                    }
                }
            }}

            <PaginationBar page=page has_more=has_more total=total />

            // Check-in export preview modal (reusing accessible Modal component)
            <Modal open=export_modal_open title="每日打卡汇总（Markdown）">
                <div class="qingmei-c-stack">
                    <textarea
                        class="qingmei-c-textarea"
                        rows="12"
                        readonly=true
                        prop:value=move || export_preview.get()
                    ></textarea>
                    <div class="qingmei-course-meta">
                        "可直接全选复制上方 Markdown 文本存档或打印复习。"
                    </div>
                </div>
            </Modal>
        </section>
    }
}

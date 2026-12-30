//! Professional Q&A page — My Questions / My Answers / Collected tabs,
//! unread badge, business & subject filters, and Ask Question modal (owned by Worker D).

use std::collections::BTreeSet;

use leptos::prelude::*;
use qingmei_shared::{
    BusinessType, PageResult, QaAskRequest, QaItem, QaSubjectFilter, QaTab, QaUnreadStatus,
};

use crate::ipc;
use crate::pages::course::helpers::{format_timestamp_datetime, sanitize_rich_html, PaginationBar};
use crate::state::AppContext;

#[component]
pub fn QaPage() -> impl IntoView {
    let ctx = use_context::<AppContext>().unwrap_or_default();
    let active_tab = RwSignal::new(QaTab::MyQuestions);
    let page = RwSignal::new(1_u32);
    let reload_tick = RwSignal::new(0_u32);

    // Filters
    let biz_filter = RwSignal::new(Option::<BusinessType>::None);
    let subject_filter = RwSignal::new(String::new());
    let subjects = RwSignal::new(Vec::<QaSubjectFilter>::new());
    let unread = RwSignal::new(QaUnreadStatus::default());

    let loading = RwSignal::new(true);
    let error_msg = RwSignal::new(Option::<String>::None);
    let data = RwSignal::new(PageResult::<QaItem>::default());
    let expanded_ids = RwSignal::new(BTreeSet::<String>::new());

    // Ask modal state
    let ask_open = RwSignal::new(false);
    let ask_biz = RwSignal::new(ctx.business_type.get_untracked());
    let ask_subject = RwSignal::new(String::new());
    let ask_title = RwSignal::new(String::new());
    let ask_content = RwSignal::new(String::new());
    let asking = RwSignal::new(false);

    // Load subjects & unread badge once on mount
    Effect::new(move |_| {
        leptos::task::spawn_local(async move {
            if let Ok(u) = ipc::study_qa_unread().await {
                unread.set(u);
            }
            if let Ok(subjs) = ipc::study_qa_subjects().await {
                if let Some(first) = subjs.first() {
                    if ask_subject.get_untracked().is_empty() {
                        ask_subject.set(first.subject_id.clone());
                    }
                }
                subjects.set(subjs);
            }
        });
    });

    // Load Q&A list
    Effect::new(move |_| {
        let tab = active_tab.get();
        let p = page.get();
        let subj = subject_filter.get();
        let biz = biz_filter.get().unwrap_or_else(|| ctx.business_type.get());
        let _tick = reload_tick.get();

        loading.set(true);
        error_msg.set(None);
        leptos::task::spawn_local(async move {
            let res = if tab == QaTab::Collected {
                ipc::study_qa_collect_list(biz, p, 15).await
            } else {
                ipc::study_qa_list(tab, (!subj.is_empty()).then_some(subj), p, 15).await
            };
            match res {
                Ok(page_res) => data.set(page_res),
                Err(e) => error_msg.set(Some(e.to_string())),
            }
            loading.set(false);
        });
    });

    let filtered_subjects = Memo::new(move |_| {
        let bf = biz_filter.get();
        subjects
            .get()
            .into_iter()
            .filter(|s| bf.is_none_or(|b| s.business_type == b))
            .collect::<Vec<_>>()
    });

    let submit_question = move |_| {
        let title = ask_title.get_untracked();
        let content = ask_content.get_untracked();
        let subj = ask_subject.get_untracked();
        if title.trim().is_empty() || content.trim().is_empty() {
            ctx.notify("请填写提问标题与具体问题内容");
            return;
        }
        asking.set(true);
        let req = QaAskRequest {
            business_type: ask_biz.get_untracked(),
            subject_id: subj,
            title,
            content,
        };
        leptos::task::spawn_local(async move {
            match ipc::study_qa_ask(req).await {
                Ok(_) => {
                    ask_title.set(String::new());
                    ask_content.set(String::new());
                    ask_open.set(false);
                    active_tab.set(QaTab::MyQuestions);
                    page.set(1);
                    reload_tick.update(|t| *t += 1);
                    ctx.notify("提问已提交，教研老师回复后会及时通知");
                }
                Err(e) => ctx.notify(format!("提交提问失败：{e}")),
            }
            asking.set(false);
        });
    };

    let has_more = Signal::derive(move || data.get().has_more);
    let total = Signal::derive(move || data.get().total);

    view! {
        <section class="qingmei-course-shell">
            <div class="qingmei-c-header">
                <div class="qingmei-c-title-group">
                    <h2 class="qingmei-c-title">"专业答疑"</h2>
                    {move || {
                        let u = unread.get();
                        (u.has_unread || u.unread_count > 0).then(|| view! {
                            <span class="qingmei-c-badge qingmei-c-badge-red">
                                {if u.unread_count > 0 {
                                    format!("{} 条新回复", u.unread_count)
                                } else {
                                    "有未读回复".to_string()
                                }}
                            </span>
                        })
                    }}
                </div>
                <button
                    type="button"
                    class="qingmei-c-btn-primary"
                    on:click=move |_| {
                        ask_biz.set(ctx.business_type.get_untracked());
                        ask_open.set(true);
                    }
                >
                    "+ 我要提问"
                </button>
            </div>

            <div class="qingmei-c-tabs" role="tablist">
                {[
                    (QaTab::MyQuestions, "我的提问"),
                    (QaTab::MyAnswers, "我的回答"),
                    (QaTab::Collected, "我的收藏"),
                ]
                    .into_iter()
                    .map(|(tab, label)| {
                        view! {
                            <button
                                type="button"
                                class=move || {
                                    if active_tab.get() == tab {
                                        "qingmei-c-tab active"
                                    } else {
                                        "qingmei-c-tab"
                                    }
                                }
                                on:click=move |_| {
                                    active_tab.set(tab);
                                    page.set(1);
                                }
                            >
                                {label}
                            </button>
                        }
                    })
                    .collect_view()}
            </div>

            // Business & Subject filter bar
            <div class="qingmei-c-row" style="margin-bottom: 14px;">
                <select
                    class="qingmei-c-select"
                    on:change=move |ev| {
                        let v = event_target_value(&ev);
                        biz_filter.set(match v.as_str() {
                            "104" => Some(BusinessType::Fakao),
                            "90" => Some(BusinessType::Fashuo),
                            _ => None,
                        });
                        subject_filter.set(String::new());
                        page.set(1);
                    }
                >
                    <option value="">"全部考种"</option>
                    <option value="104">"法考"</option>
                    <option value="90">"法硕"</option>
                </select>

                <select
                    class="qingmei-c-select"
                    prop:value=move || subject_filter.get()
                    on:change=move |ev| {
                        subject_filter.set(event_target_value(&ev));
                        page.set(1);
                    }
                >
                    <option value="">"全部学科"</option>
                    {move || {
                        filtered_subjects
                            .get()
                            .into_iter()
                            .map(|s| view! { <option value=s.subject_id>{s.subject_name}</option> })
                            .collect_view()
                    }}
                </select>
            </div>

            {move || {
                error_msg
                    .get()
                    .map(|err| view! { <div class="qingmei-c-error">{err}</div> })
            }}

            {move || {
                if loading.get() {
                    view! { <div class="qingmei-c-loading">"正在加载答疑列表..."</div> }.into_any()
                } else {
                    let items = data.get().records;
                    if items.is_empty() {
                        view! { <div class="qingmei-c-empty">"当前分类下暂无答疑记录。"</div> }.into_any()
                    } else {
                        view! {
                            <div class="qingmei-c-stack">
                                {items
                                    .into_iter()
                                    .map(|item| {
                                        let id_click = item.id.clone();
                                        let id_check = item.id.clone();
                                        let content_html = sanitize_rich_html(&item.content_html);
                                        let answers = item.answers.clone();
                                        view! {
                                            <article class="qingmei-c-card">
                                                <div class="qingmei-c-between" style="margin-bottom: 8px;">
                                                    <div class="qingmei-c-row">
                                                        <span class="qingmei-c-badge">{item.business_type.display_name()}</span>
                                                        {item.subject_name.map(|sn| view! {
                                                            <span class="qingmei-c-badge qingmei-c-badge-slate">{sn}</span>
                                                        })}
                                                        {item.is_resolved.then(|| view! {
                                                            <span class="qingmei-c-badge qingmei-c-badge-emerald">"已解答"</span>
                                                        })}
                                                        {item.is_unread.then(|| view! {
                                                            <span class="qingmei-c-badge qingmei-c-badge-red">"未读"</span>
                                                        })}
                                                    </div>
                                                    <span class="qingmei-course-meta">
                                                        {format!("{} · {} 条回复", format_timestamp_datetime(&item.created_at), item.reply_count)}
                                                    </span>
                                                </div>

                                                <h3 style="margin: 0 0 8px; font-size: 16px;">{item.title}</h3>
                                                <div class="qingmei-richtext-body" inner_html=content_html></div>

                                                {(!answers.is_empty()).then(|| {
                                                    let ans_count = answers.len();
                                                    view! {
                                                        <div style="margin-top: 10px;">
                                                            <button
                                                                type="button"
                                                                class="qingmei-c-btn-ghost"
                                                                on:click=move |_| {
                                                                    expanded_ids.update(|set| {
                                                                        if !set.remove(&id_click) {
                                                                            set.insert(id_click.clone());
                                                                        }
                                                                    });
                                                                }
                                                            >
                                                                {move || {
                                                                    if expanded_ids.get().contains(&id_check) {
                                                                        format!("收起教研解答 ({ans_count}) ▲")
                                                                    } else {
                                                                        format!("查看教研解答 ({ans_count}) ▼")
                                                                    }
                                                                }}
                                                            </button>

                                                            {move || {
                                                                expanded_ids.get().contains(&item.id).then(|| {
                                                                    let ans_list = answers.clone();
                                                                    view! {
                                                                        <div class="qingmei-c-stack" style="margin-top: 8px; padding-left: 12px; border-left: 3px solid var(--accent, #2563eb);">
                                                                            {ans_list
                                                                                .into_iter()
                                                                                .map(|ans| {
                                                                                    let ans_html = sanitize_rich_html(&ans.content_html);
                                                                                    view! {
                                                                                        <div style="padding: 8px 10px; background: var(--bg-primary, #f7f8fa); border-radius: 8px;">
                                                                                            <div class="qingmei-c-between qingmei-course-meta" style="margin-bottom: 4px;">
                                                                                                <strong>
                                                                                                    {ans.author_name}
                                                                                                    {ans.author_role.map(|r| format!(" ({r})")).unwrap_or_default()}
                                                                                                </strong>
                                                                                                <span>{format_timestamp_datetime(&ans.created_at)}</span>
                                                                                            </div>
                                                                                            <div class="qingmei-richtext-body" inner_html=ans_html></div>
                                                                                        </div>
                                                                                    }
                                                                                })
                                                                                .collect_view()}
                                                                        </div>
                                                                    }
                                                                })
                                                            }}
                                                        </div>
                                                    }
                                                })}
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

            // Ask Question Modal
            {move || {
                ask_open.get().then(|| view! {
                    <div
                        class="qingmei-modal-backdrop"
                        on:click=move |_| ask_open.set(false)
                    >
                        <div class="qingmei-modal-card" on:click=move |ev| ev.stop_propagation()>
                            <div class="qingmei-c-between" style="margin-bottom: 14px;">
                                <h3 style="margin: 0; font-size: 18px;">"向专业教研提问"</h3>
                                <button
                                    type="button"
                                    class="qingmei-c-btn-ghost"
                                    on:click=move |_| ask_open.set(false)
                                >
                                    "关闭"
                                </button>
                            </div>

                            <div class="qingmei-c-stack">
                                <div class="qingmei-c-row">
                                    <select
                                        class="qingmei-c-select"
                                        on:change=move |ev| {
                                            ask_biz.set(if event_target_value(&ev) == "90" {
                                                BusinessType::Fashuo
                                            } else {
                                                BusinessType::Fakao
                                            });
                                        }
                                    >
                                        <option value="104" selected=move || ask_biz.get() == BusinessType::Fakao>"法考"</option>
                                        <option value="90" selected=move || ask_biz.get() == BusinessType::Fashuo>"法硕"</option>
                                    </select>

                                    <select
                                        class="qingmei-c-select"
                                        style="flex: 1;"
                                        prop:value=move || ask_subject.get()
                                        on:change=move |ev| ask_subject.set(event_target_value(&ev))
                                    >
                                        <option value="">"选择学科"</option>
                                        {move || {
                                            let b = ask_biz.get();
                                            subjects
                                                .get()
                                                .into_iter()
                                                .filter(move |s| s.business_type == b)
                                                .map(|s| view! { <option value=s.subject_id>{s.subject_name}</option> })
                                                .collect_view()
                                        }}
                                    </select>
                                </div>

                                <input
                                    type="text"
                                    class="qingmei-c-input"
                                    placeholder="请输入问题标题（如：关于善意取得构成要件的疑问）"
                                    prop:value=move || ask_title.get()
                                    on:input=move |ev| ask_title.set(event_target_value(&ev))
                                />

                                <textarea
                                    class="qingmei-c-textarea"
                                    rows="6"
                                    placeholder="请详细描述遇到的知识点疑惑、题干背景或你的思考过程..."
                                    prop:value=move || ask_content.get()
                                    on:input=move |ev| ask_content.set(event_target_value(&ev))
                                ></textarea>

                                <div class="qingmei-c-between">
                                    <button
                                        type="button"
                                        class="qingmei-c-btn"
                                        on:click=move |_| ask_open.set(false)
                                    >
                                        "取消"
                                    </button>
                                    <button
                                        type="button"
                                        class="qingmei-c-btn-primary"
                                        disabled=move || asking.get()
                                        on:click=submit_question
                                    >
                                        {move || if asking.get() { "提交中..." } else { "提交问题" }}
                                    </button>
                                </div>
                            </div>
                        </div>
                    </div>
                })
            }}
        </section>
    }
}

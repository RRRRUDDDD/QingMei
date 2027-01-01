//! Fakao Experience Posts page — all 18 candidate-category filter tabs,
//! high-score achievement badge cards, like toggle, and Feishu rich-text detail view (owned by Worker D).

use leptos::prelude::*;
use qingmei_shared::{
    ExperienceCategoryTab, ExperiencePostDetail, ExperiencePostSummary, PageResult,
};

use crate::ipc;
use crate::pages::course::helpers::{format_timestamp_date, sanitize_rich_html, PaginationBar};
use crate::state::AppContext;

#[component]
pub fn ExperiencePage() -> impl IntoView {
    let ctx = use_context::<AppContext>().unwrap_or_default();

    let tabs = RwSignal::new(Vec::<ExperienceCategoryTab>::new());
    let selected_cat = RwSignal::new(Option::<String>::None);
    let page = RwSignal::new(1_u32);

    let loading = RwSignal::new(true);
    let error_msg = RwSignal::new(Option::<String>::None);
    let data = RwSignal::new(PageResult::<ExperiencePostSummary>::default());

    // Detail view state
    let active_post_id = RwSignal::new(Option::<String>::None);
    let detail = RwSignal::new(Option::<ExperiencePostDetail>::None);
    let loading_detail = RwSignal::new(false);
    let list_seq = RwSignal::new(0u64);
    let detail_seq = RwSignal::new(0u64);

    // Fetch all 18 candidate-category tabs on mount
    Effect::new(move |_| {
        leptos::task::spawn_local(async move {
            if let Ok(mut list) = ipc::exp_category_tabs().await {
                list.sort_by_key(|t| t.sort_order);
                let _ = tabs.try_set(list);
            }
        });
    });

    // Fetch paginated experience posts when category or page changes
    Effect::new(move |_| {
        let cat = selected_cat.get();
        let p = page.get();
        let seq = crate::utils::next_req_seq(list_seq);
        loading.set(true);
        error_msg.set(None);
        leptos::task::spawn_local(async move {
            match ipc::exp_list(cat, p, 12).await {
                Ok(res) => {
                    if crate::utils::is_current_req(list_seq, seq) {
                        let _ = data.try_set(res);
                    }
                }
                Err(e) => {
                    if crate::utils::is_current_req(list_seq, seq) {
                        let _ = error_msg.try_set(Some(e.to_string()));
                    }
                }
            }
            if crate::utils::is_current_req(list_seq, seq) {
                let _ = loading.try_set(false);
            }
        });
    });

    // Fetch detail when active_post_id changes
    Effect::new(move |_| {
        let Some(pid) = active_post_id.get() else {
            detail.set(None);
            return;
        };
        let seq = crate::utils::next_req_seq(detail_seq);
        loading_detail.set(true);
        leptos::task::spawn_local(async move {
            match ipc::exp_detail(pid).await {
                Ok(d) => {
                    if crate::utils::is_current_req(detail_seq, seq) {
                        let _ = detail.try_set(Some(d));
                    }
                }
                Err(e) => {
                    if crate::utils::is_current_req(detail_seq, seq) {
                        let _ = detail.try_set(None);
                        ctx.notify(format!("加载经验贴详情失败：{e}"));
                    }
                }
            }
            if crate::utils::is_current_req(detail_seq, seq) {
                let _ = loading_detail.try_set(false);
            }
        });
    });

    let toggle_like = move |post_id: String, current_liked: bool| {
        let next_liked = !current_liked;
        // Optimistic update on both list and open detail
        data.update(|res| {
            if let Some(item) = res.records.iter_mut().find(|p| p.id == post_id) {
                item.is_liked = next_liked;
                if next_liked {
                    item.like_count = item.like_count.saturating_add(1);
                } else {
                    item.like_count = item.like_count.saturating_sub(1);
                }
            }
        });
        detail.update(|d_opt| {
            if let Some(d) = d_opt.as_mut().filter(|d| d.summary.id == post_id) {
                d.summary.is_liked = next_liked;
                if next_liked {
                    d.summary.like_count = d.summary.like_count.saturating_add(1);
                } else {
                    d.summary.like_count = d.summary.like_count.saturating_sub(1);
                }
            }
        });

        leptos::task::spawn_local(async move {
            if let Err(e) = ipc::exp_like(post_id.clone(), next_liked).await {
                // Roll back both list and detail on error
                let _ = data.try_update(|res| {
                    if let Some(item) = res.records.iter_mut().find(|p| p.id == post_id) {
                        item.is_liked = current_liked;
                        if next_liked {
                            item.like_count = item.like_count.saturating_sub(1);
                        } else {
                            item.like_count = item.like_count.saturating_add(1);
                        }
                    }
                });
                let _ = detail.try_update(|d_opt| {
                    if let Some(d) = d_opt.as_mut().filter(|d| d.summary.id == post_id) {
                        d.summary.is_liked = current_liked;
                        if next_liked {
                            d.summary.like_count = d.summary.like_count.saturating_sub(1);
                        } else {
                            d.summary.like_count = d.summary.like_count.saturating_add(1);
                        }
                    }
                });
                ctx.notify(format!("点赞操作失败：{e}"));
            }
        });
    };

    let has_more = Signal::derive(move || data.get().has_more);
    let total = Signal::derive(move || data.get().total);

    view! {
        <section class="qingmei-course-shell">
            <div class="qingmei-c-header">
                <div class="qingmei-c-title-group">
                    <h2 class="qingmei-c-title">"法考经验贴"</h2>
                    <span class="qingmei-c-badge qingmei-c-badge-amber">"高分上岸经验分享"</span>
                </div>
                {move || {
                    active_post_id.get().is_some().then(|| view! {
                        <button
                            type="button"
                            class="qingmei-c-btn"
                            on:click=move |_| active_post_id.set(None)
                        >
                            "← 返回经验贴列表"
                        </button>
                    })
                }}
            </div>

            {move || {
                if active_post_id.get().is_some() {
                    if loading_detail.get() {
                        return view! { <div class="qingmei-c-loading">"正在加载飞书富文本正文..."</div> }.into_any();
                    }
                    let Some(d) = detail.get() else {
                        return view! { <div class="qingmei-c-empty">"未获取到该经验贴详情。"</div> }.into_any();
                    };
                    let s = d.summary;
                    let html = sanitize_rich_html(&d.content_html);
                    let pid = s.id.clone();
                    let liked = s.is_liked;

                    return view! {
                        <article class="qingmei-c-card qingmei-c-stack">
                            <h1 style="margin: 0; font-size: 22px; line-height: 1.4;">{s.title}</h1>

                            <div class="qingmei-c-between">
                                <div class="qingmei-c-row qingmei-course-meta">
                                    {s.author_name.map(|a| view! { <strong>{a}</strong> })}
                                    {s.exam_year.map(|y| view! { <span class="qingmei-c-badge">{format!("{y} 考季")}</span> })}
                                    {s.published_at.map(|t| view! { <span>{format_timestamp_date(&t)}</span> })}
                                    <span>{format!("阅读 {}", s.views_display.unwrap_or_else(|| s.read_count.to_string()))}</span>
                                </div>
                                <button
                                    type="button"
                                    class=if liked { "qingmei-c-btn-primary" } else { "qingmei-c-btn" }
                                    on:click=move |_| toggle_like(pid.clone(), liked)
                                >
                                    {format!("{} {}", if liked { "♥ 已赞" } else { "♡ 点赞" }, s.like_count)}
                                </button>
                            </div>

                            {render_score_badges(&s.objective_score, &s.subjective_score, &s.score_badge)}

                            {(!d.tags.is_empty()).then(|| view! {
                                <div class="qingmei-c-row">
                                    {d.tags
                                        .into_iter()
                                        .map(|tag| view! { <span class="qingmei-c-badge qingmei-c-badge-slate">{format!("#{tag}")}</span> })
                                        .collect_view()}
                                </div>
                            })}

                            <div
                                class="qingmei-richtext-body"
                                style="padding-top: 12px; border-top: 1px solid var(--border, #e2e8f0);"
                                inner_html=html
                            ></div>
                        </article>
                    }.into_any();
                }

                view! {
                    <div>
                        // Scrollable 18-category chip bar
                        <div class="qingmei-c-chip-bar" role="tablist" aria-label="备考人群分类">
                            <button
                                type="button"
                                class=move || {
                                    if selected_cat.get().is_none() {
                                        "qingmei-c-chip active"
                                    } else {
                                        "qingmei-c-chip"
                                    }
                                }
                                on:click=move |_| {
                                    selected_cat.set(None);
                                    page.set(1);
                                }
                            >
                                "全部人群"
                            </button>
                            {move || {
                                tabs.get()
                                    .into_iter()
                                    .map(|tab| {
                                        let id_cmp = tab.id.clone();
                                        let id_set = tab.id.clone();
                                        view! {
                                            <button
                                                type="button"
                                                class=move || {
                                                    if selected_cat.get().as_deref() == Some(id_cmp.as_str()) {
                                                        "qingmei-c-chip active"
                                                    } else {
                                                        "qingmei-c-chip"
                                                    }
                                                }
                                                on:click=move |_| {
                                                    selected_cat.set(Some(id_set.clone()));
                                                    page.set(1);
                                                }
                                            >
                                                {tab.name}
                                            </button>
                                        }
                                    })
                                    .collect_view()
                            }}
                        </div>

                        {move || {
                            error_msg
                                .get()
                                .map(|err| view! { <div class="qingmei-c-error">{err}</div> })
                        }}

                        {move || {
                            if loading.get() {
                                view! { <div class="qingmei-c-loading">"正在加载法考高分经验贴..."</div> }.into_any()
                            } else {
                                let list = data.get().records;
                                if list.is_empty() {
                                    view! { <div class="qingmei-c-empty">"当前分类下暂无经验贴。"</div> }.into_any()
                                } else {
                                    view! {
                                        <div class="qingmei-c-grid">
                                            {list
                                                .into_iter()
                                                .map(|post| {
                                                    let pid_open = post.id.clone();
                                                    let pid_like = post.id.clone();
                                                    let liked = post.is_liked;
                                                    let views_txt = post
                                                        .views_display
                                                        .clone()
                                                        .unwrap_or_else(|| post.read_count.to_string());
                                                    view! {
                                                        <article class="qingmei-c-card qingmei-c-stack" style="justify-content: space-between;">
                                                            <div class="qingmei-c-stack" style="gap: 8px;">
                                                                {render_score_badges(
                                                                    &post.objective_score,
                                                                    &post.subjective_score,
                                                                    &post.score_badge,
                                                                )}

                                                                <h3 style="margin: 0; font-size: 16px; line-height: 1.45;">
                                                                    <button
                                                                        type="button"
                                                                        class="qingmei-title-btn"
                                                                        on:click=move |_| active_post_id.set(Some(pid_open.clone()))
                                                                    >
                                                                        {post.title}
                                                                    </button>
                                                                </h3>

                                                                {post.summary.map(|sum| view! {
                                                                    <p class="qingmei-course-meta" style="margin: 0; line-height: 1.6; display: -webkit-box; -webkit-line-clamp: 3; -webkit-box-orient: vertical; overflow: hidden;">
                                                                        {sum}
                                                                    </p>
                                                                })}

                                                                {(!post.category_names.is_empty()).then(|| view! {
                                                                    <div class="qingmei-c-row">
                                                                        {post.category_names
                                                                            .into_iter()
                                                                            .take(3)
                                                                            .map(|cn| view! { <span class="qingmei-c-badge qingmei-c-badge-slate">{cn}</span> })
                                                                            .collect_view()}
                                                                    </div>
                                                                })}
                                                            </div>

                                                            <div class="qingmei-c-between" style="padding-top: 8px; border-top: 1px solid var(--border, #e2e8f0);">
                                                                <span class="qingmei-course-meta">
                                                                    {post.author_name.unwrap_or_else(|| "上岸考生".to_string())}
                                                                    " · 阅读 " {views_txt}
                                                                </span>
                                                                <div class="qingmei-c-row">
                                                                    <button
                                                                        type="button"
                                                                        class=if liked { "qingmei-c-btn-primary" } else { "qingmei-c-btn" }
                                                                        on:click=move |_| toggle_like(pid_like.clone(), liked)
                                                                    >
                                                                        {format!("{} {}", if liked { "♥" } else { "♡" }, post.like_count)}
                                                                    </button>
                                                                    <button
                                                                        type="button"
                                                                        class="qingmei-c-btn"
                                                                        on:click=move |_| active_post_id.set(Some(post.id.clone()))
                                                                    >
                                                                        "阅读全文"
                                                                    </button>
                                                                </div>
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
                    </div>
                }
                    .into_any()
            }}
        </section>
    }
}

fn render_score_badges(
    objective: &Option<String>,
    subjective: &Option<String>,
    badge: &Option<String>,
) -> impl IntoView {
    let has_any = objective.as_deref().is_some_and(|s| !s.is_empty())
        || subjective.as_deref().is_some_and(|s| !s.is_empty())
        || badge.as_deref().is_some_and(|s| !s.is_empty());

    has_any.then(|| {
        let obj = objective.clone().filter(|s| !s.is_empty());
        let sub = subjective.clone().filter(|s| !s.is_empty());
        let b = badge.clone().filter(|s| !s.is_empty());
        view! {
            <div class="qingmei-exp-score-strip">
                {obj.map(|v| view! { <span class="qingmei-score-badge">{format!("客观题 {v}")}</span> })}
                {sub.map(|v| view! { <span class="qingmei-score-badge qingmei-score-badge-sub">{format!("主观题 {v}")}</span> })}
                {b.map(|v| view! { <span class="qingmei-score-badge">{v}</span> })}
            </div>
        }
    })
}

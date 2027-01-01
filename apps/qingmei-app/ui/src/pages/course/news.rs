//! Exam Preparation News page — category stream, Feishu rich-text detail view,
//! plus Hot News & Hot Tags sidebar (strictly zero mall/commercial links; owned by Worker D).

use leptos::prelude::*;
use qingmei_shared::{HotTagItem, NewsCategory, NewsDetail, NewsSummary, PageResult};

use crate::ipc;
use crate::pages::course::helpers::{
    format_timestamp_date, format_timestamp_datetime, sanitize_rich_html, PaginationBar,
};
use crate::state::AppContext;

#[component]
pub fn NewsPage() -> impl IntoView {
    let ctx = use_context::<AppContext>().unwrap_or_default();

    let categories = RwSignal::new(Vec::<NewsCategory>::new());
    let selected_cat = RwSignal::new(Option::<String>::None);
    let selected_tag = RwSignal::new(Option::<String>::None);
    let page = RwSignal::new(1_u32);

    let loading = RwSignal::new(true);
    let error_msg = RwSignal::new(Option::<String>::None);
    let list_data = RwSignal::new(PageResult::<NewsSummary>::default());
    let hot_news = RwSignal::new(Vec::<NewsSummary>::new());
    let hot_tags = RwSignal::new(Vec::<HotTagItem>::new());

    // Detail view state
    let active_news_id = RwSignal::new(Option::<String>::None);
    let detail = RwSignal::new(Option::<NewsDetail>::None);
    let loading_detail = RwSignal::new(false);

    let meta_seq = RwSignal::new(0u64);
    let list_seq = RwSignal::new(0u64);
    let detail_seq = RwSignal::new(0u64);
    let last_list_biz = RwSignal::new(ctx.business_type.get_untracked());

    // Load categories, hot news, and hot tags concurrently whenever business_type changes
    Effect::new(move |_| {
        let biz = ctx.business_type.get();
        let seq = crate::utils::next_req_seq(meta_seq);
        leptos::task::spawn_local(async move {
            let (cats_res, hot_res, tags_res) = crate::utils::join3(
                ipc::news_categories(biz),
                ipc::news_hot(biz),
                ipc::news_hot_tags(biz),
            )
            .await;
            if !crate::utils::is_current_req(meta_seq, seq) {
                return;
            }
            if let Ok(mut cats) = cats_res {
                cats.sort_by_key(|c| c.sort_order);
                let _ = categories.try_set(cats);
            }
            if let Ok(hot) = hot_res {
                let _ = hot_news.try_set(hot);
            }
            if let Ok(tags) = tags_res {
                let _ = hot_tags.try_set(tags);
            }
        });
    });

    // Load news list whenever business_type, category, tag, or page changes (without double fetch)
    Effect::new(move |_| {
        let biz = ctx.business_type.get();
        let cat = selected_cat.get();
        let tag = selected_tag.get();
        let p = page.get();
        if last_list_biz.get_untracked() != biz {
            last_list_biz.set(biz);
            if active_news_id.get_untracked().is_some() {
                active_news_id.set(None);
            }
            if cat.is_some() || tag.is_some() || p != 1 {
                selected_cat.set(None);
                selected_tag.set(None);
                page.set(1);
                return;
            }
        }
        let seq = crate::utils::next_req_seq(list_seq);
        loading.set(true);
        error_msg.set(None);
        leptos::task::spawn_local(async move {
            match ipc::news_list(biz, cat, tag, p, 12).await {
                Ok(res) => {
                    if crate::utils::is_current_req(list_seq, seq) {
                        let _ = list_data.try_set(res);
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

    // Load news detail when active_news_id is set
    Effect::new(move |_| {
        let Some(nid) = active_news_id.get() else {
            detail.set(None);
            return;
        };
        let seq = crate::utils::next_req_seq(detail_seq);
        loading_detail.set(true);
        leptos::task::spawn_local(async move {
            match ipc::news_detail(nid).await {
                Ok(d) => {
                    if crate::utils::is_current_req(detail_seq, seq) {
                        let _ = detail.try_set(Some(d));
                    }
                }
                Err(e) => {
                    if crate::utils::is_current_req(detail_seq, seq) {
                        let _ = detail.try_set(None);
                        ctx.notify(format!("加载资讯详情失败：{e}"));
                    }
                }
            }
            if crate::utils::is_current_req(detail_seq, seq) {
                let _ = loading_detail.try_set(false);
            }
        });
    });

    let has_more = Signal::derive(move || list_data.get().has_more);
    let total = Signal::derive(move || list_data.get().total);

    view! {
        <section class="qingmei-course-shell">
            <div class="qingmei-c-header">
                <div class="qingmei-c-title-group">
                    <h2 class="qingmei-c-title">"备考资讯"</h2>
                    <span class="qingmei-c-badge">
                        {move || ctx.business_type.get().display_name()}
                    </span>
                    {move || {
                        selected_tag.get().map(|t| view! {
                            <button
                                type="button"
                                class="qingmei-c-chip active"
                                on:click=move |_| {
                                    selected_tag.set(None);
                                    page.set(1);
                                }
                            >
                                {format!("标签：#{t} ×")}
                            </button>
                        })
                    }}
                </div>
                {move || {
                    active_news_id.get().is_some().then(|| view! {
                        <button
                            type="button"
                            class="qingmei-c-btn"
                            on:click=move |_| active_news_id.set(None)
                        >
                            "← 返回资讯列表"
                        </button>
                    })
                }}
            </div>

            <div class="qingmei-news-layout">
                // Main column: either Detail view or Category stream
                <div>
                    {move || {
                        if active_news_id.get().is_some() {
                            if loading_detail.get() {
                                return view! { <div class="qingmei-c-loading">"正在加载资讯正文..."</div> }.into_any();
                            }
                            let Some(d) = detail.get() else {
                                return view! { <div class="qingmei-c-empty">"未找到该资讯正文。"</div> }.into_any();
                            };
                            let html = sanitize_rich_html(&d.content_html);
                            let s = d.summary;
                            return view! {
                                <article class="qingmei-c-card qingmei-c-stack">
                                    <h1 style="margin: 0; font-size: 22px; line-height: 1.4;">{s.title}</h1>
                                    <div class="qingmei-c-row qingmei-course-meta">
                                        {s.category_name.map(|c| view! { <span class="qingmei-c-badge">{c}</span> })}
                                        {d.author.map(|a| view! { <span>"作者：" {a}</span> })}
                                        {d.source.map(|src| view! { <span>"来源：" {src}</span> })}
                                        {s.published_at.map(|t| view! { <span>{format_timestamp_datetime(&t)}</span> })}
                                        <span>{format!("阅读 {}", s.read_count)}</span>
                                    </div>
                                    {(!s.tags.is_empty()).then(|| view! {
                                        <div class="qingmei-c-row">
                                            {s.tags
                                                .into_iter()
                                                .map(|tg| {
                                                    let tg_click = tg.clone();
                                                    view! {
                                                        <button
                                                            type="button"
                                                            class="qingmei-c-chip"
                                                            on:click=move |_| {
                                                                selected_tag.set(Some(tg_click.clone()));
                                                                active_news_id.set(None);
                                                                page.set(1);
                                                            }
                                                        >
                                                            {format!("#{tg}")}
                                                        </button>
                                                    }
                                                })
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
                                <div class="qingmei-c-chip-bar" role="tablist">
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
                                        "全部资讯"
                                    </button>
                                    {move || {
                                        categories
                                            .get()
                                            .into_iter()
                                            .map(|cat| {
                                                let cid_cmp = cat.id.clone();
                                                let cid_set = cat.id.clone();
                                                view! {
                                                    <button
                                                        type="button"
                                                        class=move || {
                                                            if selected_cat.get().as_deref() == Some(cid_cmp.as_str()) {
                                                                "qingmei-c-chip active"
                                                            } else {
                                                                "qingmei-c-chip"
                                                            }
                                                        }
                                                        on:click=move |_| {
                                                            selected_cat.set(Some(cid_set.clone()));
                                                            page.set(1);
                                                        }
                                                    >
                                                        {cat.name}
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
                                        view! { <div class="qingmei-c-loading">"正在加载备考资讯..."</div> }.into_any()
                                    } else {
                                        let list = list_data.get().records;
                                        if list.is_empty() {
                                            view! { <div class="qingmei-c-empty">"当前分类下暂无资讯文章。"</div> }.into_any()
                                        } else {
                                            view! {
                                                <div class="qingmei-c-stack">
                                                    {list
                                                        .into_iter()
                                                        .map(|item| {
                                                            let nid_open = item.id.clone();
                                                            let nid_btn = item.id.clone();
                                                            view! {
                                                                <article class="qingmei-c-card">
                                                                    <div class="qingmei-c-between" style="margin-bottom: 6px;">
                                                                        <div class="qingmei-c-row">
                                                                            {item.category_name.map(|c| view! {
                                                                                <span class="qingmei-c-badge">{c}</span>
                                                                            })}
                                                                            {item.published_at.map(|t| view! {
                                                                                <span class="qingmei-course-meta">{format_timestamp_date(&t)}</span>
                                                                            })}
                                                                        </div>
                                                                        <span class="qingmei-course-meta">{format!("阅读 {}", item.read_count)}</span>
                                                                    </div>
                                                                    <h3 style="margin: 0 0 8px; font-size: 16px; line-height: 1.45;">
                                                                        <button
                                                                            type="button"
                                                                            class="qingmei-title-btn"
                                                                            on:click=move |_| active_news_id.set(Some(nid_open.clone()))
                                                                        >
                                                                            {item.title}
                                                                        </button>
                                                                    </h3>
                                                                    {item.summary.map(|sum| view! {
                                                                        <p class="qingmei-course-meta" style="margin: 0 0 10px; line-height: 1.6;">{sum}</p>
                                                                    })}
                                                                    <div class="qingmei-c-between">
                                                                        <div class="qingmei-c-row">
                                                                            {item.tags
                                                                                .into_iter()
                                                                                .take(3)
                                                                                .map(|t| view! { <span class="qingmei-c-badge qingmei-c-badge-slate">{format!("#{t}")}</span> })
                                                                                .collect_view()}
                                                                        </div>
                                                                        <button
                                                                            type="button"
                                                                            class="qingmei-c-btn"
                                                                            on:click=move |_| active_news_id.set(Some(nid_btn.clone()))
                                                                        >
                                                                            "阅读详情"
                                                                        </button>
                                                                    </div>
                                                                </article>
                                                            }
                                                        })
                                                        .collect_view()}
                                                </div>
                                            }.into_any()
                                        }
                                    }
                                }}

                                <PaginationBar page=page has_more=has_more total=total />
                            </div>
                        }.into_any()
                    }}
                </div>

                // Sidebar: Hot News & Hot Tags (strictly non-commercial)
                <aside class="qingmei-c-stack">
                    <div class="qingmei-c-card">
                        <h3 style="margin: 0 0 12px; font-size: 16px;">"热门资讯"</h3>
                        {move || {
                            let list = hot_news.get();
                            if list.is_empty() {
                                view! { <div class="qingmei-course-meta">"暂无热门资讯。"</div> }.into_any()
                            } else {
                                view! {
                                    <div class="qingmei-c-stack" style="gap: 8px;">
                                        {list
                                            .into_iter()
                                            .enumerate()
                                            .map(|(idx, item)| {
                                                let nid = item.id.clone();
                                                view! {
                                                    <button
                                                        type="button"
                                                        class="qingmei-ai-node-btn"
                                                        on:click=move |_| active_news_id.set(Some(nid.clone()))
                                                    >
                                                        <div class="qingmei-c-row" style="align-items: flex-start;">
                                                            <span class="qingmei-c-badge">{format!("{}", idx + 1)}</span>
                                                            <span style="font-size: 13px; line-height: 1.45; font-weight: 500;">{item.title}</span>
                                                        </div>
                                                    </button>
                                                }
                                            })
                                            .collect_view()}
                                    </div>
                                }.into_any()
                            }
                        }}
                    </div>

                    <div class="qingmei-c-card">
                        <h3 style="margin: 0 0 12px; font-size: 16px;">"热门标签"</h3>
                        {move || {
                            let tags = hot_tags.get();
                            if tags.is_empty() {
                                view! { <div class="qingmei-course-meta">"暂无热门标签。"</div> }.into_any()
                            } else {
                                view! {
                                    <div class="qingmei-c-row">
                                        {tags
                                            .into_iter()
                                            .map(|tag| {
                                                let name_cmp = tag.name.clone();
                                                let name_set = tag.name.clone();
                                                view! {
                                                    <button
                                                        type="button"
                                                        class=move || {
                                                            if selected_tag.get().as_deref() == Some(name_cmp.as_str()) {
                                                                "qingmei-c-chip active"
                                                            } else {
                                                                "qingmei-c-chip"
                                                            }
                                                        }
                                                        on:click=move |_| {
                                                            selected_tag.set(Some(name_set.clone()));
                                                            active_news_id.set(None);
                                                            page.set(1);
                                                        }
                                                    >
                                                        {format!("#{}", tag.name)}
                                                        {tag.count.map(|c| format!(" ({c})")).unwrap_or_default()}
                                                    </button>
                                                }
                                            })
                                            .collect_view()}
                                    </div>
                                }.into_any()
                            }
                        }}
                    </div>
                </aside>
            </div>
        </section>
    }
}

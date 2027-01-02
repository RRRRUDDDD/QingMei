//! Electronic Statutes & 985 Recite Cards (`/laws-recite`):
//! - Tab 1: Electronic Statutes《法律法规汇编》with version check (`ipc::law_check_version`),
//!   one-click sync (`ipc::law_sync_statutes`), and instant offline SQLite FTS5 multi-keyword highlighted search (`ipc::law_search_offline`).
//! - Tab 2: 985 Recite Cards (`ipc::law_recite_stats`, `ipc::law_recite_cards`, `ipc::law_mark_recite_card`)
//!   with flip-card UI and button/keyboard mastery marking (Grasped / NotGrasped / Important).

use leptos::prelude::*;
use leptos::task::spawn_local;
use qingmei_shared::{
    LawSearchHit, LawSearchQuery, LawVersionInfo, ReciteCardItem, ReciteGraspStats,
    ReciteGraspStatus, UpdateReciteCardStatusRequest,
};

use crate::components::common::RichText;
use crate::ipc;
use crate::state::AppContext;

#[derive(Clone, Copy, PartialEq, Eq)]
enum LawsTab {
    Statutes,
    ReciteCards,
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum CardFilter {
    All,
    UnlearnedOrNotGrasped,
    Grasped,
    Important,
}

#[component]
pub fn LawsRecitePage() -> impl IntoView {
    let ctx = expect_context::<AppContext>();

    let active_tab = RwSignal::new(LawsTab::Statutes);

    // Tab 1: Electronic Statutes state
    let law_version = RwSignal::new(Option::<LawVersionInfo>::None);
    let syncing_laws = RwSignal::new(false);
    let search_kw = RwSignal::new(String::new());
    let search_hits = RwSignal::new(Vec::<LawSearchHit>::new());
    let searching_laws = RwSignal::new(false);
    let searched_once = RwSignal::new(false);

    // Tab 2: 985 Recite Cards state
    let recite_stats = RwSignal::new(ReciteGraspStats::default());
    let all_cards = RwSignal::new(Vec::<ReciteCardItem>::new());
    let card_filter = RwSignal::new(CardFilter::All);
    let card_index = RwSignal::new(0usize);
    let flipped = RwSignal::new(false);
    let loading_cards = RwSignal::new(false);
    let search_seq = RwSignal::new(0u64);
    let cards_seq = RwSignal::new(0u64);

    // Initial concurrent load of statute version + recite stats
    Effect::new(move |_| {
        spawn_local(async move {
            let (ver_res, stats_res) =
                crate::utils::join2(ipc::law_check_version(), ipc::law_recite_stats()).await;
            if let Ok(ver) = ver_res {
                let _ = law_version.try_set(Some(ver));
            }
            if let Ok(st) = stats_res {
                let _ = recite_stats.try_set(st);
            }
        });
    });

    // Load recite cards when switching to ReciteCards tab
    Effect::new(move |_| {
        if active_tab.get() != LawsTab::ReciteCards || !all_cards.get_untracked().is_empty() {
            return;
        }
        let seq = crate::utils::next_req_seq(cards_seq);
        loading_cards.set(true);
        spawn_local(async move {
            match ipc::law_recite_cards(None).await {
                Ok(cards) => {
                    if crate::utils::is_current_req(cards_seq, seq) {
                        let _ = all_cards.try_set(cards);
                    }
                }
                Err(err) => {
                    if crate::utils::is_current_req(cards_seq, seq) {
                        ctx.notify(format!("加载 985 背诵卡片失败：{}", err.message));
                    }
                }
            }
            if crate::utils::is_current_req(cards_seq, seq) {
                let _ = loading_cards.try_set(false);
            }
        });
    });

    let on_sync_statutes = move |_| {
        syncing_laws.set(true);
        spawn_local(async move {
            match ipc::law_sync_statutes().await {
                Ok(ver) => {
                    ctx.notify(format!(
                        "《法律法规汇编》已同步至版本 {}（共 {} 条法条）",
                        ver.version, ver.total_articles
                    ));
                    law_version.set(Some(ver));
                }
                Err(err) => ctx.notify(format!("法条同步失败：{}", err.message)),
            }
            syncing_laws.set(false);
        });
    };

    let run_law_search = move || {
        let kw = search_kw.get_untracked().trim().to_string();
        if kw.is_empty() {
            search_hits.set(Vec::new());
            return;
        }
        let seq = crate::utils::next_req_seq(search_seq);
        searching_laws.set(true);
        searched_once.set(true);
        spawn_local(async move {
            let query = LawSearchQuery {
                keywords: kw,
                law_id: None,
                limit: 50,
                offset: 0,
            };
            match ipc::law_search_offline(query).await {
                Ok(hits) => {
                    if crate::utils::is_current_req(search_seq, seq) {
                        let _ = search_hits.try_set(hits);
                    }
                }
                Err(err) => {
                    if crate::utils::is_current_req(search_seq, seq) {
                        ctx.notify(format!("离线检索失败：{}", err.message));
                    }
                }
            }
            if crate::utils::is_current_req(search_seq, seq) {
                let _ = searching_laws.try_set(false);
            }
        });
    };

    let filtered_cards = Memo::new(move |_| {
        let f = card_filter.get();
        all_cards
            .get()
            .into_iter()
            .filter(|c| match f {
                CardFilter::All => true,
                CardFilter::UnlearnedOrNotGrasped => c.grasp_status != ReciteGraspStatus::Grasped,
                CardFilter::Grasped => c.grasp_status == ReciteGraspStatus::Grasped,
                CardFilter::Important => c.is_important,
            })
            .collect::<Vec<_>>()
    });

    let current_card = Memo::new(move |_| {
        let list = filtered_cards.get();
        if list.is_empty() {
            None
        } else {
            let idx = card_index.get().min(list.len().saturating_sub(1));
            list.get(idx).cloned()
        }
    });

    let mark_card =
        move |status: Option<ReciteGraspStatus>, important: Option<bool>, advance_if_kept: bool| {
            let Some(card) = current_card.get_untracked() else {
                return;
            };
            let cid = card.id.clone();
            let prev_status = card.grasp_status;
            let prev_important = card.is_important;
            let active_filter = card_filter.get_untracked();
            let new_status = status.unwrap_or(prev_status);
            let new_important = important.unwrap_or(prev_important);

            let stays_in_filter = match active_filter {
                CardFilter::All => true,
                CardFilter::UnlearnedOrNotGrasped => new_status != ReciteGraspStatus::Grasped,
                CardFilter::Grasped => new_status == ReciteGraspStatus::Grasped,
                CardFilter::Important => new_important,
            };

            all_cards.update(|list| {
                if let Some(item) = list.iter_mut().find(|c| c.id == cid) {
                    item.grasp_status = new_status;
                    item.is_important = new_important;
                }
            });

            let new_len = filtered_cards.get_untracked().len();
            if advance_if_kept {
                if stays_in_filter {
                    card_index.update(|i| {
                        if *i + 1 < new_len {
                            *i += 1;
                        }
                    });
                } else {
                    card_index.update(|i| *i = (*i).min(new_len.saturating_sub(1)));
                }
                flipped.set(false);
            } else if !stays_in_filter {
                card_index.update(|i| *i = (*i).min(new_len.saturating_sub(1)));
            }

            let req = UpdateReciteCardStatusRequest {
                card_id: cid.clone(),
                grasp_status: status,
                is_important: important,
            };
            spawn_local(async move {
                match ipc::law_mark_recite_card(req).await {
                    Ok(()) => {
                        if let Ok(st) = ipc::law_recite_stats().await {
                            let _ = recite_stats.try_set(st);
                        }
                    }
                    Err(err) => {
                        // Roll back optimistic state on IPC failure
                        let _ = all_cards.try_update(|list| {
                            if let Some(item) = list.iter_mut().find(|c| c.id == cid) {
                                item.grasp_status = prev_status;
                                item.is_important = prev_important;
                            }
                        });
                        ctx.notify(format!("标记卡片失败：{}", err.message));
                    }
                }
            });
        };

    let on_recite_keydown = move |ev: leptos::ev::KeyboardEvent| {
        if active_tab.get_untracked() != LawsTab::ReciteCards {
            return;
        }
        if let Some(target) = ev.target() {
            if let Ok(el) = wasm_bindgen::JsCast::dyn_into::<web_sys::Element>(target) {
                let tag = el.tag_name().to_ascii_uppercase();
                if matches!(
                    tag.as_str(),
                    "INPUT" | "TEXTAREA" | "SELECT" | "BUTTON" | "A"
                ) {
                    return;
                }
            }
        }
        let len = filtered_cards.get_untracked().len();
        if len == 0 {
            return;
        }
        match ev.key().as_str() {
            " " => {
                ev.prevent_default();
                flipped.update(|v| *v = !*v);
            }
            "ArrowLeft" => {
                card_index.update(|i| *i = i.saturating_sub(1));
                flipped.set(false);
            }
            "ArrowRight" => {
                card_index.update(|i| {
                    if *i + 1 < len {
                        *i += 1;
                    }
                });
                flipped.set(false);
            }
            "1" => {
                mark_card(Some(ReciteGraspStatus::NotGrasped), None, true);
            }
            "2" => {
                mark_card(Some(ReciteGraspStatus::Grasped), None, true);
            }
            "3" => {
                if let Some(c) = current_card.get_untracked() {
                    mark_card(None, Some(!c.is_important), false);
                }
            }
            _ => {}
        }
    };

    view! {
        <section class="qingmei-page" tabindex="0" style="outline:none;" on:keydown=on_recite_keydown>
            <div class="qingmei-page-header">
                <div>
                    <h1 class="qingmei-page-title">"电子法条与 985 背诵卡片"</h1>
                    <p class="qingmei-page-subtitle">
                        "内置 SQLite FTS5《法律法规汇编》离线多关键词毫秒级检索，以及 985 张法硕高频背诵卡片。"
                    </p>
                </div>
            </div>

            <div class="qingmei-tabs">
                <button
                    type="button"
                    class=move || if active_tab.get() == LawsTab::Statutes { "qingmei-tab qingmei-tab--active" } else { "qingmei-tab" }
                    on:click=move |_| active_tab.set(LawsTab::Statutes)
                >
                    "§ 电子法条《法律法规汇编》"
                </button>
                <button
                    type="button"
                    class=move || if active_tab.get() == LawsTab::ReciteCards { "qingmei-tab qingmei-tab--active" } else { "qingmei-tab" }
                    on:click=move |_| active_tab.set(LawsTab::ReciteCards)
                >
                    {move || format!("❖ 985 背诵卡片 ({}/{})", recite_stats.get().grasped_count, recite_stats.get().total_cards.max(985))}
                </button>
            </div>

            // ================================================================
            // TAB 1: Offline FTS5 Electronic Statutes
            // ================================================================
            <Show when=move || active_tab.get() == LawsTab::Statutes>
                <div class="qingmei-card qingmei-row-between">
                    <div class="qingmei-stack" style="gap:4px;">
                        <strong>"本地离线法条库状态"</strong>
                        <div style="font-size:13px;color:var(--text-secondary);">
                            {move || {
                                if let Some(v) = law_version.get() {
                                    format!(
                                        "版本 {} · 共 {} 部法规 / {} 条法条{}",
                                        v.version,
                                        v.total_laws,
                                        v.total_articles,
                                        v.updated_at.map(|u| format!(" · 更新于 {u}")).unwrap_or_default()
                                    )
                                } else {
                                    "尚未检测到本地法条版本，点击右侧按钮一键同步离线法条索引。".to_string()
                                }
                            }}
                        </div>
                    </div>
                    <button
                        type="button"
                        class="qingmei-btn qingmei-btn--primary"
                        disabled=move || syncing_laws.get()
                        on:click=on_sync_statutes
                    >
                        {move || if syncing_laws.get() { "同步并构建 FTS5 索引中..." } else { "一键同步最新法条库" }}
                    </button>
                </div>

                <form
                    class="qingmei-card qingmei-row"
                    style="flex-wrap:nowrap;"
                    on:submit=move |ev| {
                        ev.prevent_default();
                        run_law_search();
                    }
                >
                    <input
                        type="search"
                        class="qingmei-input"
                        style="min-width:0;flex:1;"
                        placeholder="输入多关键词（空格分隔），例如：民法典 合同 违约金 / 刑法 正当防卫"
                        prop:value=move || search_kw.get()
                        on:input=move |ev| search_kw.set(event_target_value(&ev))
                    />
                    <button
                        type="submit"
                        class="qingmei-btn qingmei-btn--primary"
                        style="white-space:nowrap;"
                        disabled=move || searching_laws.get()
                    >
                        {move || if searching_laws.get() { "检索中..." } else { "离线 FTS5 检索" }}
                    </button>
                </form>

                <Show when=move || searched_once.get()>
                    <div class="qingmei-card qingmei-stack">
                        <div class="qingmei-row-between">
                            <strong>{move || format!("检索命中 {} 条法条", search_hits.get().len())}</strong>
                            <span class="qingmei-badge qingmei-badge--success">"本地 SQLite FTS5 零网络延迟"</span>
                        </div>
                        <Show
                            when=move || !search_hits.get().is_empty()
                            fallback=|| view! {
                                <div class="qingmei-empty">"未匹配到法条，请尝试精简关键词或先同步离线法条库。"</div>
                            }
                        >
                            <For
                                each=move || search_hits.get()
                                key=|h| h.article_id.clone()
                                children=move |hit| {
                                    let snip_sig = Signal::derive(move || hit.snippet_html.clone());
                                    view! {
                                        <div class="qingmei-tree-node" style="padding:14px 16px;">
                                            <div class="qingmei-row-between" style="margin-bottom:6px;">
                                                <div class="qingmei-row">
                                                    <strong style="color:var(--accent);">
                                                        {format!("《{}》{}", hit.law_title, hit.article_no)}
                                                    </strong>
                                                    {hit.chapter_title.map(|ch| view! {
                                                        <span class="qingmei-badge">{ch}</span>
                                                    })}
                                                </div>
                                                <div class="qingmei-row">
                                                    {hit.matched_terms
                                                        .into_iter()
                                                        .map(|term| view! { <span class="qingmei-badge qingmei-badge--warning">{term}</span> })
                                                        .collect_view()}
                                                </div>
                                            </div>
                                            <RichText html=snip_sig />
                                        </div>
                                    }
                                }
                            />
                        </Show>
                    </div>
                </Show>
            </Show>

            // ================================================================
            // TAB 2: 985 Recite Flashcards
            // ================================================================
            <Show when=move || active_tab.get() == LawsTab::ReciteCards>
                <div class="qingmei-grid-4">
                    <div class="qingmei-stat-card">
                        <span class="qingmei-stat-label">"已掌握"</span>
                        <span class="qingmei-stat-value" style="color:var(--success);">
                            {move || recite_stats.get().grasped_count}
                        </span>
                    </div>
                    <div class="qingmei-stat-card">
                        <span class="qingmei-stat-label">"未掌握 / 待巩固"</span>
                        <span class="qingmei-stat-value" style="color:var(--warning);">
                            {move || recite_stats.get().not_grasped_count}
                        </span>
                    </div>
                    <div class="qingmei-stat-card">
                        <span class="qingmei-stat-label">"重点卡片"</span>
                        <span class="qingmei-stat-value" style="color:var(--accent);">
                            {move || recite_stats.get().important_count}
                        </span>
                    </div>
                    <div class="qingmei-stat-card">
                        <span class="qingmei-stat-label">"今日复习"</span>
                        <span class="qingmei-stat-value">
                            {move || recite_stats.get().today_reviewed}
                        </span>
                    </div>
                </div>

                <div class="qingmei-chip-bar">
                    {[
                        (CardFilter::All, "全部卡片"),
                        (CardFilter::UnlearnedOrNotGrasped, "未掌握 / 未学"),
                        (CardFilter::Grasped, "已掌握"),
                        (CardFilter::Important, "重点卡片 ★"),
                    ]
                        .into_iter()
                        .map(|(f, lbl)| {
                            view! {
                                <button
                                    type="button"
                                    class=move || if card_filter.get() == f { "qingmei-chip qingmei-chip--active" } else { "qingmei-chip" }
                                    on:click=move |_| {
                                        card_filter.set(f);
                                        card_index.set(0);
                                        flipped.set(false);
                                    }
                                >
                                    {lbl}
                                </button>
                            }
                        })
                        .collect_view()}
                </div>

                <Show
                    when=move || !loading_cards.get()
                    fallback=|| view! { <div class="qingmei-empty">"正在加载 985 背诵卡片..."</div> }
                >
                    {move || {
                        let list_len = filtered_cards.get().len();
                        if let Some(card) = current_card.get() {
                            let idx = card_index.get().min(list_len.saturating_sub(1));
                            let front_sig = Signal::derive({
                                let h = card.front_html.clone();
                                move || h.clone()
                            });
                            let back_sig = Signal::derive({
                                let h = card.back_html.clone();
                                move || h.clone()
                            });
                            let is_imp = card.is_important;
                            let status_lbl = match card.grasp_status {
                                ReciteGraspStatus::Grasped => ("已掌握", "qingmei-badge qingmei-badge--success"),
                                ReciteGraspStatus::NotGrasped => ("未掌握", "qingmei-badge qingmei-badge--warning"),
                                ReciteGraspStatus::Unlearned => ("未学习", "qingmei-badge"),
                            };
                            view! {
                                <div class="qingmei-flashcard">
                                    <div class="qingmei-row-between">
                                        <div class="qingmei-row">
                                            <span class="qingmei-badge qingmei-badge--accent">{card.subject_name}</span>
                                            {card.chapter_name.map(|c| view! { <span class="qingmei-badge">{c}</span> })}
                                            <span class=status_lbl.1>{status_lbl.0}</span>
                                        </div>
                                        <span class="qingmei-badge">{format!("{} / {}", idx + 1, list_len)}</span>
                                    </div>

                                    <div class="qingmei-stack" style="gap:10px;">
                                        <h2 style="margin:0;font-size:19px;">{card.title}</h2>
                                        <RichText html=front_sig />

                                        <Show
                                            when=move || flipped.get()
                                            fallback=move || view! {
                                                <div>
                                                    <button
                                                        type="button"
                                                        class="qingmei-btn qingmei-btn--soft"
                                                        on:click=move |_| flipped.set(true)
                                                    >
                                                        "点击翻转查看背诵要点（Space）"
                                                    </button>
                                                </div>
                                            }
                                        >
                                            <hr class="qingmei-flashcard-divider" />
                                            <RichText html=back_sig />
                                            {if !card.key_points.is_empty() {
                                                view! {
                                                    <div class="qingmei-chip-bar">
                                                        {card.key_points
                                                            .iter()
                                                            .map(|kp| view! { <span class="qingmei-badge qingmei-badge--warning">{kp.clone()}</span> })
                                                            .collect_view()}
                                                    </div>
                                                }.into_any()
                                            } else {
                                                ().into_any()
                                            }}
                                        </Show>
                                    </div>

                                    <div class="qingmei-row-between" style="padding-top:12px;border-top:1px solid var(--border);">
                                        <div class="qingmei-row">
                                            <button
                                                type="button"
                                                class="qingmei-btn qingmei-btn--sm"
                                                disabled=move || card_index.get() == 0
                                                on:click=move |_| {
                                                    card_index.update(|i| *i = i.saturating_sub(1));
                                                    flipped.set(false);
                                                }
                                            >
                                                "← 上一张"
                                            </button>
                                            <button
                                                type="button"
                                                class="qingmei-btn qingmei-btn--sm"
                                                disabled=move || card_index.get() + 1 >= list_len
                                                on:click=move |_| {
                                                    card_index.update(|i| if *i + 1 < list_len { *i += 1 });
                                                    flipped.set(false);
                                                }
                                            >
                                                "下一张 →"
                                            </button>
                                        </div>

                                        <div class="qingmei-row">
                                            <button
                                                type="button"
                                                class="qingmei-btn qingmei-btn--sm qingmei-btn--danger"
                                                on:click=move |_| {
                                                    mark_card(Some(ReciteGraspStatus::NotGrasped), None, true);
                                                }
                                            >
                                                "未掌握 (1)"
                                            </button>
                                            <button
                                                type="button"
                                                class="qingmei-btn qingmei-btn--sm qingmei-btn--primary"
                                                on:click=move |_| {
                                                    mark_card(Some(ReciteGraspStatus::Grasped), None, true);
                                                }
                                            >
                                                "已掌握 (2)"
                                            </button>
                                            <button
                                                type="button"
                                                class=if is_imp { "qingmei-btn qingmei-btn--sm qingmei-btn--soft" } else { "qingmei-btn qingmei-btn--sm" }
                                                on:click=move |_| mark_card(None, Some(!is_imp), false)
                                            >
                                                {if is_imp { "★ 已标记重点 (3)" } else { "☆ 标记重点 (3)" }}
                                            </button>
                                        </div>
                                    </div>
                                </div>
                            }.into_any()
                        } else {
                            view! {
                                <div class="qingmei-card qingmei-empty">
                                    "当前筛选条件下暂无背诵卡片，登录后将自动同步 985 背诵卡片库。"
                                </div>
                            }.into_any()
                        }
                    }}
                </Show>
            </Show>
        </section>
    }
}

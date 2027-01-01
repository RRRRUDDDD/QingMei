//! Fakao Subjective Selected Cases (`精选案例`) with Comprehensive / Breakdown mode toggle.

use std::collections::BTreeSet;

use leptos::prelude::*;
use leptos::task::spawn_local;
use leptos_router::components::A;
use qingmei_shared::{BusinessType, SelectedCaseCatalogItem, SelectedCaseMode};

use crate::ipc;
use crate::state::AppContext;

#[component]
pub fn SelectedCasePage() -> impl IntoView {
    let ctx = expect_context::<AppContext>();

    let mode = RwSignal::new(SelectedCaseMode::Comprehensive);
    let items = RwSignal::new(Vec::<SelectedCaseCatalogItem>::new());
    let expanded = RwSignal::new(BTreeSet::<String>::new());
    let loading = RwSignal::new(false);
    let error = RwSignal::new(Option::<String>::None);
    let req_seq = RwSignal::new(0u64);

    Effect::new(move |_| {
        let m = mode.get();
        let _biz = ctx.business_type.get();
        let seq = crate::utils::next_req_seq(req_seq);
        loading.set(true);
        error.set(None);
        spawn_local(async move {
            match ipc::qb_selected_cases(m, None).await {
                Ok(list) => {
                    if crate::utils::is_current_req(req_seq, seq) {
                        let _ = items.try_set(list);
                    }
                }
                Err(err) => {
                    if crate::utils::is_current_req(req_seq, seq) {
                        let _ = error.try_set(Some(err.message));
                    }
                }
            }
            if crate::utils::is_current_req(req_seq, seq) {
                let _ = loading.try_set(false);
            }
        });
    });

    let switch_to_fakao = move |_| {
        ctx.business_type.set(BusinessType::Fakao);
        spawn_local(async move {
            let _ = ipc::session_switch_business_type(BusinessType::Fakao).await;
            ctx.notify("已切换为法考模式");
        });
    };

    view! {
        <section class="qingmei-page">
            <div class="qingmei-page-header">
                <div>
                    <h1 class="qingmei-page-title">"法考主观题 · 精选案例"</h1>
                    <p class="qingmei-page-subtitle">
                        "支持「综合版」全真大案例与「拆解版」逐问精练，配套主观题机考模拟器与内嵌法条检索。"
                    </p>
                </div>
                <div class="qingmei-row">
                    <button
                        type="button"
                        class=move || {
                            if mode.get() == SelectedCaseMode::Comprehensive {
                                "qingmei-btn qingmei-btn--primary"
                            } else {
                                "qingmei-btn"
                            }
                        }
                        on:click=move |_| mode.set(SelectedCaseMode::Comprehensive)
                    >
                        "综合版"
                    </button>
                    <button
                        type="button"
                        class=move || {
                            if mode.get() == SelectedCaseMode::Breakdown {
                                "qingmei-btn qingmei-btn--primary"
                            } else {
                                "qingmei-btn"
                            }
                        }
                        on:click=move |_| mode.set(SelectedCaseMode::Breakdown)
                    >
                        "拆解版"
                    </button>
                </div>
            </div>

            <Show when=move || ctx.business_type.get() != BusinessType::Fakao>
                <div class="qingmei-alert qingmei-alert--info qingmei-row-between">
                    <span>"「精选案例」为法考主观题专属专项模块，当前考种为法硕。"</span>
                    <button type="button" class="qingmei-btn qingmei-btn--sm qingmei-btn--primary" on:click=switch_to_fakao>
                        "切换至法考"
                    </button>
                </div>
            </Show>

            <Show when=move || error.get().is_some()>
                <div class="qingmei-alert qingmei-alert--danger">
                    {move || error.get().unwrap_or_default()}
                </div>
            </Show>

            <div class="qingmei-card">
                <Show
                    when=move || !loading.get()
                    fallback=|| view! { <div class="qingmei-empty">"正在加载精选案例目录..."</div> }
                >
                    <Show
                        when=move || !items.get().is_empty()
                        fallback=|| view! {
                            <div class="qingmei-empty">"当前模式下暂无精选案例数据，请确认已登录并选择法考。"</div>
                        }
                    >
                        <For
                            each=move || items.get()
                            key=|item| item.id.clone()
                            children=move |item| {
                                let id_toggle = item.id.clone();
                                let id_check = item.id.clone();
                                let has_children = !item.children.is_empty();
                                let pct = if item.total_count > 0 {
                                    ((item.done_count as f32 / item.total_count as f32) * 100.0).min(100.0)
                                } else {
                                    0.0
                                };
                                let exercise_href = format!("/exercise/{}", item.id);
                                let children = item.children.clone();
                                view! {
                                    <div class="qingmei-tree-node">
                                        <div class="qingmei-tree-row">
                                            <div class="qingmei-stack" style="gap:6px;flex:1;min-width:0;">
                                                <div class="qingmei-row">
                                                    {if has_children {
                                                        let id_t = id_toggle.clone();
                                                        let id_c = id_check.clone();
                                                        view! {
                                                            <button
                                                                type="button"
                                                                class="qingmei-btn qingmei-btn--sm qingmei-btn--ghost"
                                                                on:click=move |_| {
                                                                    expanded.update(|set| {
                                                                        if !set.remove(&id_t) {
                                                                            set.insert(id_t.clone());
                                                                        }
                                                                    });
                                                                }
                                                            >
                                                                {move || if expanded.get().contains(&id_c) { "▾" } else { "▸" }}
                                                            </button>
                                                        }.into_any()
                                                    } else {
                                                        ().into_any()
                                                    }}
                                                    <strong>{item.title}</strong>
                                                    <span class="qingmei-badge">
                                                        {format!("已练 {}/{}", item.done_count, item.total_count)}
                                                    </span>
                                                </div>
                                                <div class="qingmei-progress" style="max-width:340px;">
                                                    <div class="qingmei-progress-fill" style=format!("width:{pct:.1}%;")></div>
                                                </div>
                                            </div>
                                            <A href=exercise_href attr:class="qingmei-btn qingmei-btn--sm qingmei-btn--primary">
                                                "开始案例训练"
                                            </A>
                                        </div>

                                        <Show when=move || has_children && expanded.get().contains(&id_check)>
                                            <div class="qingmei-tree-children">
                                                {children
                                                    .iter()
                                                    .map(|child| {
                                                        let ch_href = format!("/exercise/{}", child.id);
                                                        view! {
                                                            <div class="qingmei-tree-row" style="padding:8px 6px;">
                                                                <div>
                                                                    <div style="font-weight:600;">{child.title.clone()}</div>
                                                                    <div style="font-size:12px;color:var(--text-muted);">
                                                                        {format!("已完成 {} / {} 题", child.done_count, child.total_count)}
                                                                    </div>
                                                                </div>
                                                                <A href=ch_href attr:class="qingmei-btn qingmei-btn--sm qingmei-btn--soft">
                                                                    "进入作答"
                                                                </A>
                                                            </div>
                                                        }
                                                    })
                                                    .collect_view()}
                                            </div>
                                        </Show>
                                    </div>
                                }
                            }
                        />
                    </Show>
                </Show>
            </div>
        </section>
    }
}

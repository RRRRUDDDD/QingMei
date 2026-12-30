//! Live offline draft sync queue badge.

use leptos::prelude::*;
use leptos::task::spawn_local;
use leptos_router::hooks::use_navigate;

use crate::ipc;
use crate::state::AppContext;

#[component]
pub fn SyncBadge() -> impl IntoView {
    let ctx = expect_context::<AppContext>();
    let navigate = use_navigate();
    let flushing = RwSignal::new(false);

    let badge_class = move || {
        let s = ctx.sync_summary.get();
        if s.is_syncing || flushing.get() {
            "qingmei-sync-badge qingmei-sync-badge--syncing"
        } else if s.failed_count > 0 {
            "qingmei-sync-badge qingmei-sync-badge--failed"
        } else if s.pending_count > 0 {
            "qingmei-sync-badge qingmei-sync-badge--pending"
        } else {
            "qingmei-sync-badge qingmei-sync-badge--synced"
        }
    };

    let label = move || {
        let s = ctx.sync_summary.get();
        if s.is_syncing || flushing.get() {
            "同步中...".to_string()
        } else if s.failed_count > 0 {
            format!("同步失败 {} 条", s.failed_count)
        } else if s.pending_count > 0 {
            format!("待同步 {} 条", s.pending_count)
        } else {
            "已同步".to_string()
        }
    };

    let on_click = move |_| {
        let s = ctx.sync_summary.get_untracked();
        if s.pending_count > 0 || s.failed_count > 0 {
            if flushing.get_untracked() {
                return;
            }
            flushing.set(true);
            spawn_local(async move {
                match ipc::sync_flush_now().await {
                    Ok(summary) => {
                        ctx.sync_summary.set(summary.clone());
                        if summary.pending_count == 0 && summary.failed_count == 0 {
                            ctx.notify("离线作答草稿已全部同步");
                        } else {
                            ctx.notify(format!(
                                "同步完成：待同步 {} 条，失败 {} 条",
                                summary.pending_count, summary.failed_count
                            ));
                        }
                    }
                    Err(err) => {
                        ctx.notify(format!("同步暂未完成：{}", err.message));
                    }
                }
                flushing.set(false);
            });
        } else {
            navigate("/settings", Default::default());
        }
    };

    view! {
        <button
            type="button"
            class=badge_class
            title="点击立即同步离线草稿，或前往设置查看同步队列"
            on:click=on_click
        >
            <span class="qingmei-sync-dot"></span>
            <span>{label}</span>
        </button>
    }
}

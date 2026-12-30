//! Local Client Settings Page (`/settings`):
//! - Session account summary & Logout (`ipc::auth_logout`)
//! - Default exam type, 5 CBT themes, font scale, default question count & auto-sync preferences (`ipc::prefs_save`)
//! - Offline Draft Sync Queue table (`ipc::sync_list_pending`) & Manual Sync Now (`ipc::sync_flush_now`)
//! - Local SQLite Cache stats & Clear Cache (`ipc::cache_get_stats`, `ipc::cache_clear`)

use leptos::prelude::*;
use leptos::task::spawn_local;
use leptos_router::components::A;
use leptos_router::hooks::use_navigate;
use zhuma_shared::{BusinessType, CacheStats, CbtTheme, OfflineDraftItem, SyncState};

use crate::ipc;
use crate::state::AppContext;

fn format_bytes(bytes: u64) -> String {
    if bytes < 1024 {
        format!("{bytes} B")
    } else if bytes < 1024 * 1024 {
        format!("{:.1} KB", bytes as f64 / 1024.0)
    } else {
        format!("{:.2} MB", bytes as f64 / (1024.0 * 1024.0))
    }
}

fn theme_swatch_color(theme: CbtTheme) -> &'static str {
    match theme {
        CbtTheme::Theme1 => "#2563eb",
        CbtTheme::Theme2 => "#15803d",
        CbtTheme::Theme3 => "#b45309",
        CbtTheme::Theme4 => "#334155",
        CbtTheme::Theme5 => "#0f172a",
    }
}

fn sync_state_badge(state: SyncState) -> (&'static str, &'static str) {
    match state {
        SyncState::Synced => ("已同步", "zhuma-badge zhuma-badge--success"),
        SyncState::Pending => ("待同步", "zhuma-badge zhuma-badge--warning"),
        SyncState::Syncing => ("同步中", "zhuma-badge zhuma-badge--info"),
        SyncState::Failed => ("失败", "zhuma-badge zhuma-badge--danger"),
    }
}

#[component]
pub fn SettingsPage() -> impl IntoView {
    let ctx = expect_context::<AppContext>();
    let navigate = use_navigate();

    let pending_drafts = RwSignal::new(Vec::<OfflineDraftItem>::new());
    let cache_stats = RwSignal::new(CacheStats::default());
    let flushing = RwSignal::new(false);
    let clearing_cache = RwSignal::new(false);
    let saving_prefs = RwSignal::new(false);
    let logging_out = RwSignal::new(false);

    let reload_local_data = move || {
        spawn_local(async move {
            if let Ok(summary) = ipc::sync_get_summary().await {
                ctx.sync_summary.set(summary);
            }
            if let Ok(drafts) = ipc::sync_list_pending().await {
                pending_drafts.set(drafts);
            }
            if let Ok(stats) = ipc::cache_get_stats().await {
                cache_stats.set(stats);
            }
        });
    };

    Effect::new(move |_| {
        reload_local_data();
    });

    let save_current_prefs = move || {
        let prefs = ctx.prefs.get_untracked();
        saving_prefs.set(true);
        spawn_local(async move {
            match ipc::prefs_save(prefs).await {
                Ok(()) => ctx.notify("本地偏好设置已保存"),
                Err(err) => ctx.notify(format!("保存偏好失败：{}", err.message)),
            }
            saving_prefs.set(false);
        });
    };

    let on_flush_sync = move |_| {
        flushing.set(true);
        spawn_local(async move {
            match ipc::sync_flush_now().await {
                Ok(summary) => {
                    ctx.sync_summary.set(summary);
                    ctx.notify("已执行离线草稿同步");
                }
                Err(err) => ctx.notify(format!("同步失败：{}", err.message)),
            }
            if let Ok(drafts) = ipc::sync_list_pending().await {
                pending_drafts.set(drafts);
            }
            flushing.set(false);
        });
    };

    let on_clear_cache = move |_| {
        clearing_cache.set(true);
        spawn_local(async move {
            match ipc::cache_clear().await {
                Ok(stats) => {
                    cache_stats.set(stats);
                    ctx.notify("本地离线缓存已清理（离线草稿队列与登录凭据已保留）");
                }
                Err(err) => ctx.notify(format!("清理缓存失败：{}", err.message)),
            }
            clearing_cache.set(false);
        });
    };

    let nav_logout = navigate.clone();
    let on_logout = Callback::new(move |_: leptos::ev::MouseEvent| {
        logging_out.set(true);
        let nav = nav_logout.clone();
        spawn_local(async move {
            match ipc::auth_logout().await {
                Ok(()) => {
                    ctx.auth.set(None);
                    ctx.notify("已安全退出登录并清除本地会话凭证");
                    nav("/login", Default::default());
                }
                Err(err) => ctx.notify(format!("退出登录失败：{}", err.message)),
            }
            logging_out.set(false);
        });
    });

    view! {
        <section class="zhuma-page">
            <div class="zhuma-page-header">
                <div>
                    <h1 class="zhuma-page-title">"客户端设置与离线管理"</h1>
                    <p class="zhuma-page-subtitle">
                        "管理本地加密会话、默认考种、机考主题与字体、断网草稿同步队列及 SQLite 缓存。"
                    </p>
                </div>
            </div>

            // Account & Session Card
            <div class="zhuma-card zhuma-row-between">
                <div class="zhuma-stack" style="gap:4px;">
                    <h2 class="zhuma-card-title">"当前登录账号"</h2>
                    {move || {
                        match ctx.auth.get() {
                            Some(info) if info.is_authenticated => {
                                let name = info.nickname.unwrap_or_else(|| "竹马备考学员".to_string());
                                let phone = info.masked_phone.unwrap_or_else(|| "已验证账号".to_string());
                                view! {
                                    <div style="font-size:14px;color:var(--text-secondary);">
                                        <strong>{name}</strong>
                                        <span>" · " {phone}</span>
                                        {info.device_id.map(|d| view! {
                                            <span class="zhuma-badge" style="margin-left:8px;">{format!("设备标识 {}", &d[..d.len().min(8)])}</span>
                                        })}
                                    </div>
                                }.into_any()
                            }
                            _ => view! {
                                <div style="font-size:14px;color:var(--text-muted);">
                                    "当前未登录，离线法条与本地功能仍可使用；登录后可同步题库与课程。"
                                </div>
                            }.into_any()
                        }
                    }}
                </div>
                <div class="zhuma-row">
                    {move || {
                        let authed = ctx.auth.get().map(|a| a.is_authenticated).unwrap_or(false);
                        if authed {
                            view! {
                                <button
                                    type="button"
                                    class="zhuma-btn zhuma-btn--danger"
                                    disabled=move || logging_out.get()
                                    on:click=move |ev| on_logout.run(ev)
                                >
                                    {move || if logging_out.get() { "退出中..." } else { "退出登录" }}
                                </button>
                            }.into_any()
                        } else {
                            view! {
                                <A href="/login" attr:class="zhuma-btn zhuma-btn--primary">"前往登录"</A>
                            }.into_any()
                        }
                    }}
                </div>
            </div>

            // Preferences Card
            <div class="zhuma-card zhuma-stack">
                <div class="zhuma-card-header" style="margin-bottom:0;">
                    <h2 class="zhuma-card-title">"刷题与机考偏好"</h2>
                    <button
                        type="button"
                        class="zhuma-btn zhuma-btn--sm zhuma-btn--primary"
                        disabled=move || saving_prefs.get()
                        on:click=move |_| save_current_prefs()
                    >
                        {move || if saving_prefs.get() { "保存中..." } else { "保存设置" }}
                    </button>
                </div>

                <div class="zhuma-grid-2">
                    <div class="zhuma-field">
                        <span class="zhuma-field-label">"默认启动考种"</span>
                        <div class="zhuma-row">
                            <button
                                type="button"
                                class=move || if ctx.prefs.get().default_business_type == BusinessType::Fakao { "zhuma-chip zhuma-chip--active" } else { "zhuma-chip" }
                                on:click=move |_| {
                                    ctx.prefs.update(|p| p.default_business_type = BusinessType::Fakao);
                                    ctx.business_type.set(BusinessType::Fakao);
                                }
                            >
                                "法考 (104)"
                            </button>
                            <button
                                type="button"
                                class=move || if ctx.prefs.get().default_business_type == BusinessType::Fashuo { "zhuma-chip zhuma-chip--active" } else { "zhuma-chip" }
                                on:click=move |_| {
                                    ctx.prefs.update(|p| p.default_business_type = BusinessType::Fashuo);
                                    ctx.business_type.set(BusinessType::Fashuo);
                                }
                            >
                                "法硕 (90)"
                            </button>
                        </div>
                    </div>

                    <div class="zhuma-field">
                        <span class="zhuma-field-label">
                            {move || format!("默认机考字体缩放：{:.0}%", ctx.prefs.get().font_scale * 100.0)}
                        </span>
                        <input
                            type="range"
                            min="85"
                            max="140"
                            step="5"
                            prop:value=move || (ctx.prefs.get().font_scale * 100.0).round() as i32
                            on:input=move |ev| {
                                if let Ok(v) = event_target_value(&ev).parse::<f32>() {
                                    ctx.prefs.update(|p| p.font_scale = (v / 100.0).clamp(0.85, 1.40));
                                }
                            }
                        />
                    </div>
                </div>

                <div class="zhuma-field">
                    <span class="zhuma-field-label">"默认 5 套官方机考主题配色"</span>
                    <div class="zhuma-chip-bar">
                        {CbtTheme::ALL
                            .into_iter()
                            .map(|theme| {
                                let dot_color = theme_swatch_color(theme);
                                view! {
                                    <button
                                        type="button"
                                        class=move || {
                                            if ctx.prefs.get().cbt_theme == theme {
                                                "zhuma-theme-swatch zhuma-theme-swatch--active"
                                            } else {
                                                "zhuma-theme-swatch"
                                            }
                                        }
                                        on:click=move |_| ctx.prefs.update(|p| p.cbt_theme = theme)
                                    >
                                        <span class="zhuma-swatch-dot" style=format!("background:{dot_color};")></span>
                                        <span>{theme.label()}</span>
                                    </button>
                                }
                            })
                            .collect_view()}
                    </div>
                </div>

                <div class="zhuma-grid-2">
                    <div class="zhuma-field">
                        <span class="zhuma-field-label">"默认单次出题量"</span>
                        <div class="zhuma-chip-bar">
                            {[5u32, 10, 15, 20, 30]
                                .into_iter()
                                .map(|cnt| {
                                    view! {
                                        <button
                                            type="button"
                                            class=move || if ctx.prefs.get().default_question_count == cnt { "zhuma-chip zhuma-chip--active" } else { "zhuma-chip" }
                                            on:click=move |_| ctx.prefs.update(|p| p.default_question_count = cnt)
                                        >
                                            {format!("{cnt} 题")}
                                        </button>
                                    }
                                })
                                .collect_view()}
                        </div>
                    </div>

                    <div class="zhuma-field">
                        <span class="zhuma-field-label">"断网草稿自动同步"</span>
                        <label class="zhuma-row" style="cursor:pointer;">
                            <input
                                type="checkbox"
                                prop:checked=move || ctx.prefs.get().auto_sync_enabled
                                on:change=move |ev| {
                                    let checked = event_target_checked(&ev);
                                    ctx.prefs.update(|p| p.auto_sync_enabled = checked);
                                }
                            />
                            <span style="font-size:14px;">"联网恢复后自动回放离线作答草稿"</span>
                        </label>
                    </div>
                </div>
            </div>

            // Offline Draft Sync Queue Table
            <div class="zhuma-card zhuma-stack">
                <div class="zhuma-card-header" style="margin-bottom:0;">
                    <div>
                        <h2 class="zhuma-card-title">"离线作答草稿同步队列"</h2>
                        <div style="font-size:12.5px;color:var(--text-muted);margin-top:2px;">
                            {move || {
                                let s = ctx.sync_summary.get();
                                format!("待同步 {} 条 · 失败 {} 条", s.pending_count, s.failed_count)
                            }}
                        </div>
                    </div>
                    <div class="zhuma-row">
                        <button
                            type="button"
                            class="zhuma-btn zhuma-btn--sm"
                            on:click=move |_| reload_local_data()
                        >
                            "刷新队列"
                        </button>
                        <button
                            type="button"
                            class="zhuma-btn zhuma-btn--sm zhuma-btn--primary"
                            disabled=move || flushing.get()
                            on:click=on_flush_sync
                        >
                            {move || if flushing.get() { "同步中..." } else { "立即同步" }}
                        </button>
                    </div>
                </div>

                <Show
                    when=move || !pending_drafts.get().is_empty()
                    fallback=|| view! {
                        <div class="zhuma-empty" style="padding:18px;">
                            "当前队列为空，所有刷题作答草稿均已同步至云端。"
                        </div>
                    }
                >
                    <div class="zhuma-table-wrap">
                        <table class="zhuma-table">
                            <thead>
                                <tr>
                                    <th>"试卷 ID"</th>
                                    <th>"题目 ID"</th>
                                    <th>"类型"</th>
                                    <th>"状态"</th>
                                    <th>"重试次数"</th>
                                    <th>"错误信息"</th>
                                </tr>
                            </thead>
                            <tbody>
                                <For
                                    each=move || pending_drafts.get()
                                    key=|d| d.id
                                    children=move |draft| {
                                        let (lbl, cls) = sync_state_badge(draft.sync_state);
                                        view! {
                                            <tr>
                                                <td><code>{draft.paper_id}</code></td>
                                                <td><code>{draft.question_id}</code></td>
                                                <td>{if draft.is_final_submit { "整卷交卷" } else { "单题草稿" }}</td>
                                                <td><span class=cls>{lbl}</span></td>
                                                <td>{draft.retry_count}</td>
                                                <td style="color:var(--danger);">{draft.last_error.unwrap_or_else(|| "-".to_string())}</td>
                                            </tr>
                                        }
                                    }
                                />
                            </tbody>
                        </table>
                    </div>
                </Show>
            </div>

            // Local SQLite Cache Management
            <div class="zhuma-card zhuma-stack">
                <div class="zhuma-card-header" style="margin-bottom:0;">
                    <h2 class="zhuma-card-title">"本地 SQLite 离线缓存"</h2>
                    <button
                        type="button"
                        class="zhuma-btn zhuma-btn--sm zhuma-btn--danger"
                        disabled=move || clearing_cache.get()
                        on:click=on_clear_cache
                    >
                        {move || if clearing_cache.get() { "清理中..." } else { "清理本地缓存" }}
                    </button>
                </div>

                <div class="zhuma-grid-4">
                    <div class="zhuma-stat-card">
                        <span class="zhuma-stat-label">"电子法条版本"</span>
                        <span class="zhuma-stat-value" style="font-size:18px;">
                            {move || cache_stats.get().statute_version.unwrap_or_else(|| "未同步".to_string())}
                        </span>
                    </div>
                    <div class="zhuma-stat-card">
                        <span class="zhuma-stat-label">"离线法条索引数"</span>
                        <span class="zhuma-stat-value">
                            {move || cache_stats.get().statute_article_count}
                        </span>
                    </div>
                    <div class="zhuma-stat-card">
                        <span class="zhuma-stat-label">"缓存题目 / 讲义"</span>
                        <span class="zhuma-stat-value" style="font-size:20px;">
                            {move || {
                                let s = cache_stats.get();
                                format!("{} 题 / {} 份", s.cached_question_count, s.cached_ware_count)
                            }}
                        </span>
                    </div>
                    <div class="zhuma-stat-card">
                        <span class="zhuma-stat-label">"数据库占用空间"</span>
                        <span class="zhuma-stat-value" style="font-size:20px;">
                            {move || format_bytes(cache_stats.get().db_size_bytes)}
                        </span>
                    </div>
                </div>
            </div>

            <div class="zhuma-alert zhuma-alert--info">
                "纯净声明：本客户端严格剥离商城、图书/课程选购、积分商城、购物车、订单、优惠券、会员中心及第三方营销/埋点脚本，专注法考与法硕高效备考。"
            </div>
        </section>
    }
}

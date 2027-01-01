//! Responsive Application Shell:
//! - Desktop (>= 960px): collapsible left sidebar + top status bar
//! - Mobile / Android (< 960px): bottom 5-tab bar + slide-out drawer for secondary pages
//! - Exam Type switcher (Fakao / Fashuo) calling `ipc::session_switch_business_type`
//! - Pure-study navigation with ZERO mall/store/cart/orders/coupons/VIP links.

use gloo_timers::future::TimeoutFuture;
use leptos::prelude::*;
use leptos::task::spawn_local;
use leptos_router::components::A;
use leptos_router::hooks::use_location;
use qingmei_shared::BusinessType;

use crate::components::common::SyncBadge;
use crate::ipc;
use crate::state::AppContext;

#[derive(Clone, Copy)]
struct NavItem {
    href: &'static str,
    icon: &'static str,
    label: &'static str,
}

const GROUP_QUESTION: &[NavItem] = &[
    NavItem {
        href: "/",
        icon: "⌂",
        label: "工作台",
    },
    NavItem {
        href: "/question-bank",
        icon: "✎",
        label: "题库大厅",
    },
    NavItem {
        href: "/selected-case",
        icon: "⚖",
        label: "精选案例",
    },
    NavItem {
        href: "/search-question",
        icon: "⌕",
        label: "搜题直达",
    },
    NavItem {
        href: "/personal-bank",
        icon: "▤",
        label: "我的题库",
    },
    NavItem {
        href: "/laws-recite",
        icon: "§",
        label: "法条与背诵",
    },
];

const GROUP_COURSE: &[NavItem] = &[
    NavItem {
        href: "/courses",
        icon: "▶",
        label: "我的课程",
    },
    NavItem {
        href: "/schedule",
        icon: "▦",
        label: "课程表",
    },
    NavItem {
        href: "/watch-history",
        icon: "◷",
        label: "观看历史",
    },
    NavItem {
        href: "/course-notes",
        icon: "☰",
        label: "课程笔记",
    },
    NavItem {
        href: "/study-plan",
        icon: "◎",
        label: "学习计划",
    },
    NavItem {
        href: "/qa",
        icon: "?",
        label: "专业答疑",
    },
    NavItem {
        href: "/notices",
        icon: "◉",
        label: "我的通知",
    },
];

const GROUP_DISCOVER: &[NavItem] = &[
    NavItem {
        href: "/quizzes",
        icon: "✓",
        label: "效果测试",
    },
    NavItem {
        href: "/experience",
        icon: "★",
        label: "经验贴",
    },
    NavItem {
        href: "/news",
        icon: "❖",
        label: "备考资讯",
    },
    NavItem {
        href: "/settings",
        icon: "⚙",
        label: "客户端设置",
    },
];

const MOBILE_BOTTOM_TABS: &[NavItem] = &[
    NavItem {
        href: "/question-bank",
        icon: "✎",
        label: "题库",
    },
    NavItem {
        href: "/courses",
        icon: "▶",
        label: "课程",
    },
    NavItem {
        href: "/personal-bank",
        icon: "▤",
        label: "错题本",
    },
    NavItem {
        href: "/laws-recite",
        icon: "§",
        label: "法条",
    },
    NavItem {
        href: "/settings",
        icon: "⚙",
        label: "我的",
    },
];

#[component]
fn ExamSwitcher(#[prop(optional)] compact: bool) -> impl IntoView {
    let ctx = expect_context::<AppContext>();
    let switching = RwSignal::new(false);

    let on_switch = move |target: BusinessType| {
        let prev = ctx.business_type.get_untracked();
        if prev == target || switching.get_untracked() {
            return;
        }
        switching.set(true);
        ctx.business_type.set(target);
        spawn_local(async move {
            match ipc::session_switch_business_type(target).await {
                Ok(()) => {
                    let mut prefs = ctx.prefs.try_get_untracked().unwrap_or_default();
                    prefs.default_business_type = target;
                    let _ = ctx.prefs.try_set(prefs.clone());
                    let _ = ipc::prefs_save(prefs).await;
                    ctx.notify(format!("已切换考种：{}", target.display_name()));
                }
                Err(err) => {
                    let _ = ctx.business_type.try_set(prev);
                    ctx.notify(format!("切换考种失败：{}", err.message));
                }
            }
            let _ = switching.try_set(false);
        });
    };

    let cls = if compact {
        "qingmei-exam-switcher qingmei-exam-switcher--compact"
    } else {
        "qingmei-exam-switcher"
    };

    view! {
        <div class=cls role="group" aria-label="考种切换">
            <button
                type="button"
                class=move || {
                    if ctx.business_type.get() == BusinessType::Fakao {
                        "qingmei-exam-btn qingmei-exam-btn--active"
                    } else {
                        "qingmei-exam-btn"
                    }
                }
                disabled=move || switching.get()
                on:click=move |_| on_switch(BusinessType::Fakao)
            >
                "法考"
            </button>
            <button
                type="button"
                class=move || {
                    if ctx.business_type.get() == BusinessType::Fashuo {
                        "qingmei-exam-btn qingmei-exam-btn--active"
                    } else {
                        "qingmei-exam-btn"
                    }
                }
                disabled=move || switching.get()
                on:click=move |_| on_switch(BusinessType::Fashuo)
            >
                "法硕"
            </button>
        </div>
    }
}

fn page_title_for_path(path: &str) -> &'static str {
    if path == "/" {
        "学习工作台"
    } else if path.starts_with("/question-bank") {
        "题库大厅"
    } else if path.starts_with("/selected-case") {
        "精选案例"
    } else if path.starts_with("/search-question") {
        "搜题检索"
    } else if path.starts_with("/personal-bank") {
        "我的题库"
    } else if path.starts_with("/laws-recite") {
        "电子法条与背诵卡片"
    } else if path.starts_with("/settings") {
        "客户端设置"
    } else if path.starts_with("/courses") {
        "课程学习"
    } else if path.starts_with("/schedule") {
        "课程表"
    } else if path.starts_with("/watch-history") {
        "观看历史"
    } else if path.starts_with("/course-notes") {
        "课程笔记"
    } else if path.starts_with("/study-plan") {
        "学习计划"
    } else if path.starts_with("/qa") {
        "专业答疑"
    } else if path.starts_with("/notices") {
        "我的通知"
    } else if path.starts_with("/quizzes") {
        "学习效果测试"
    } else if path.starts_with("/experience") {
        "法考经验贴"
    } else if path.starts_with("/news") {
        "备考资讯"
    } else {
        "QingMei 青梅"
    }
}

#[component]
fn NavSection(
    label: &'static str,
    items: &'static [NavItem],
    #[prop(optional)] on_item_click: Option<Callback<()>>,
) -> impl IntoView {
    let location = use_location();
    view! {
        <div class="qingmei-nav-group">
            <div class="qingmei-nav-group-label">{label}</div>
            {items
                .iter()
                .map(|item| {
                    let href = item.href;
                    let is_active = move || {
                        let p = location.pathname.get();
                        if href == "/" {
                            p == "/"
                        } else {
                            p == href || p.starts_with(&format!("{href}/"))
                        }
                    };
                    let on_click = move |_| {
                        if let Some(cb) = on_item_click {
                            cb.run(());
                        }
                    };
                    view! {
                        <A
                            href=href
                            attr:class=move || {
                                if is_active() {
                                    "qingmei-nav-link qingmei-nav-link--active"
                                } else {
                                    "qingmei-nav-link"
                                }
                            }
                            on:click=on_click
                        >
                            <span class="qingmei-nav-icon">{item.icon}</span>
                            <span class="qingmei-nav-text">{item.label}</span>
                        </A>
                    }
                })
                .collect_view()}
        </div>
    }
}

#[component]
pub fn AppShell(children: Children) -> impl IntoView {
    let ctx = expect_context::<AppContext>();
    let location = use_location();
    let sidebar_collapsed = RwSignal::new(false);
    let drawer_open = RwSignal::new(false);

    let is_fullscreen_route = move || {
        let p = location.pathname.get();
        p == "/login" || p.starts_with("/exercise/")
    };

    let user_label = move || match ctx.auth.get() {
        Some(info) if info.is_authenticated => info
            .nickname
            .or(info.masked_phone)
            .unwrap_or_else(|| "已登录".to_string()),
        _ => "去登录".to_string(),
    };

    let user_href = move || match ctx.auth.get() {
        Some(info) if info.is_authenticated => "/settings".to_string(),
        _ => "/login".to_string(),
    };

    // Close the mobile drawer automatically after navigation settles.
    Effect::new(move |_| {
        let _ = location.pathname.get();
        if drawer_open.get_untracked() {
            drawer_open.set(false);
        }
    });

    // Auto-dismiss global toast after 4 seconds (generation-guarded).
    let toast_seq = RwSignal::new(0u64);
    Effect::new(move |_| {
        if ctx.toast.get().is_some() {
            let seq = toast_seq.get_untracked().wrapping_add(1);
            toast_seq.set(seq);
            spawn_local(async move {
                TimeoutFuture::new(4000).await;
                if toast_seq.try_get_untracked() == Some(seq) {
                    let _ = ctx.toast.try_set(None);
                }
            });
        }
    });

    // Defer closing the drawer past the current DOM click dispatch so `<Show>`
    // never unmounts an active event listener closure synchronously, without leaking a Timeout closure.
    let defer_close_drawer = move || {
        spawn_local(async move {
            TimeoutFuture::new(0).await;
            if drawer_open.try_get_untracked().unwrap_or(false) {
                let _ = drawer_open.try_set(false);
            }
        });
    };

    let close_drawer = Callback::new(move |()| defer_close_drawer());

    view! {
        <div class=move || {
            if is_fullscreen_route() {
                "qingmei-shell qingmei-shell--fullscreen"
            } else {
                "qingmei-shell"
            }
        }>
            <Show when=move || !is_fullscreen_route()>
                <aside class=move || {
                    if sidebar_collapsed.get() {
                        "qingmei-sidebar qingmei-sidebar--collapsed"
                    } else {
                        "qingmei-sidebar"
                    }
                }>
                    <div class="qingmei-sidebar-header">
                        <A href="/" attr:class="qingmei-brand">
                            <span class="qingmei-brand-mark">"梅"</span>
                            <span class="qingmei-brand-text">"QingMei 青梅"</span>
                        </A>
                        <button
                            type="button"
                            class="qingmei-sidebar-toggle"
                            title="折叠或展开侧边栏"
                            on:click=move |_| sidebar_collapsed.update(|v| *v = !*v)
                        >
                            {move || if sidebar_collapsed.get() { "»" } else { "«" }}
                        </button>
                    </div>

                    <ExamSwitcher />

                    <nav class="qingmei-sidebar-nav" aria-label="主导航">
                        <NavSection label="刷题与法条" items=GROUP_QUESTION />
                        <NavSection label="课程与学习中心" items=GROUP_COURSE />
                        <NavSection label="测试与资讯" items=GROUP_DISCOVER />
                    </nav>
                </aside>
            </Show>

            <div class="qingmei-main-wrap">
                <Show when=move || !is_fullscreen_route()>
                    <header class="qingmei-topbar">
                        <div class="qingmei-topbar-left">
                            <button
                                type="button"
                                class="qingmei-mobile-menu-btn"
                                aria-label="打开导航抽屉"
                                on:click=move |_| drawer_open.set(true)
                            >
                                "☰"
                            </button>
                            <span class="qingmei-topbar-title">
                                {move || page_title_for_path(&location.pathname.get())}
                            </span>
                            <span class="qingmei-badge qingmei-badge--accent qingmei-desktop-only">
                                {move || ctx.business_type.get().display_name()}
                            </span>
                        </div>

                        <div class="qingmei-topbar-right">
                            <div class="qingmei-mobile-exam-wrap">
                                <ExamSwitcher compact=true />
                            </div>
                            <SyncBadge />
                            <A href=user_href attr:class="qingmei-user-pill">
                                <span>{user_label}</span>
                            </A>
                        </div>
                    </header>
                </Show>

                <main class=move || {
                    if is_fullscreen_route() {
                        ""
                    } else {
                        "qingmei-content"
                    }
                }>
                    {children()}
                </main>
            </div>

            // Mobile bottom 5-tab bar
            <Show when=move || !is_fullscreen_route()>
                <nav class="qingmei-bottom-nav" aria-label="底部导航">
                    {MOBILE_BOTTOM_TABS
                        .iter()
                        .map(|tab| {
                            let href = tab.href;
                            let is_active = move || {
                                let p = location.pathname.get();
                                p == href || p.starts_with(&format!("{href}/"))
                            };
                            view! {
                                <A
                                    href=href
                                    attr:class=move || {
                                        if is_active() {
                                            "qingmei-bottom-tab qingmei-bottom-tab--active"
                                        } else {
                                            "qingmei-bottom-tab"
                                        }
                                    }
                                >
                                    <span class="qingmei-bottom-tab-icon">{tab.icon}</span>
                                    <span>{tab.label}</span>
                                </A>
                            }
                        })
                        .collect_view()}
                </nav>
            </Show>

            // Mobile slide-out drawer
            <Show when=move || drawer_open.get()>
                <div
                    class="qingmei-drawer-backdrop"
                    on:click=move |_| defer_close_drawer()
                >
                    <div
                        class="qingmei-drawer"
                        on:click=move |ev| ev.stop_propagation()
                    >
                        <div class="qingmei-drawer-header">
                            <span class="qingmei-brand">
                                <span class="qingmei-brand-mark">"梅"</span>
                                <span>"QingMei 青梅"</span>
                            </span>
                            <button
                                type="button"
                                class="qingmei-btn qingmei-btn--sm qingmei-btn--ghost"
                                on:click=move |_| defer_close_drawer()
                            >
                                "✕"
                            </button>
                        </div>

                        <ExamSwitcher />
                        <NavSection label="刷题与法条" items=GROUP_QUESTION on_item_click=close_drawer />
                        <NavSection label="课程与学习中心" items=GROUP_COURSE on_item_click=close_drawer />
                        <NavSection label="测试与资讯" items=GROUP_DISCOVER on_item_click=close_drawer />
                    </div>
                </div>
            </Show>

            // Global toast notification
            <Show when=move || ctx.toast.get().is_some()>
                <div class="qingmei-toast" role="status" aria-live="polite">
                    <span>{move || ctx.toast.get().unwrap_or_default()}</span>
                    <button
                        type="button"
                        class="qingmei-toast-close"
                        aria-label="关闭提示"
                        on:click=move |_| ctx.clear_toast()
                    >
                        "✕"
                    </button>
                </div>
            </Show>
        </div>
    }
}

//! Course Schedule page — Week/Month switcher, 4-status color dots legend,
//! per-day calendar cards, and Today Tasks drawer (owned by Worker D).

use std::collections::HashMap;

use leptos::prelude::*;
use leptos_router::components::A;
use qingmei_shared::{
    ScheduleDayCard, ScheduleStatus, ScheduleViewMode, TaskCalendarDay, TodayTaskItem,
};

use crate::ipc;
use crate::pages::course::helpers::{format_duration, schedule_status_meta, SimpleDate};
use crate::state::AppContext;

const WEEKDAYS: [&str; 7] = ["一", "二", "三", "四", "五", "六", "日"];

#[component]
pub fn SchedulePage() -> impl IntoView {
    let _ctx = use_context::<AppContext>();
    let today = SimpleDate::today();

    let view_mode = RwSignal::new(ScheduleViewMode::Week);
    let anchor_date = RwSignal::new(today);
    let selected_date = RwSignal::new(today.format_ymd());

    let loading = RwSignal::new(true);
    let error_msg = RwSignal::new(Option::<String>::None);
    let day_cards = RwSignal::new(Vec::<ScheduleDayCard>::new());
    let task_cal_days = RwSignal::new(Vec::<TaskCalendarDay>::new());
    let selected_card = RwSignal::new(Option::<ScheduleDayCard>::None);

    // Today Tasks drawer
    let show_today_drawer = RwSignal::new(false);
    let today_tasks = RwSignal::new(Vec::<TodayTaskItem>::new());
    let loading_tasks = RwSignal::new(false);

    // Fetch week/month schedule & task calendar dots
    Effect::new(move |_| {
        let mode = view_mode.get();
        let anchor = anchor_date.get();
        let anchor_str = anchor.format_ymd();
        let ym = anchor.format_ym();

        loading.set(true);
        error_msg.set(None);
        leptos::task::spawn_local(async move {
            let res = match mode {
                ScheduleViewMode::Week => ipc::study_schedule_week(anchor_str).await,
                ScheduleViewMode::Month => ipc::study_schedule_month(anchor_str).await,
            };
            match res {
                Ok(cards) => day_cards.set(cards),
                Err(e) => error_msg.set(Some(e.to_string())),
            }
            if let Ok(cal) = ipc::study_task_calendar(ym).await {
                task_cal_days.set(cal);
            }
            loading.set(false);
        });
    });

    // Fetch selected day's schedule card
    Effect::new(move |_| {
        let date_str = selected_date.get();
        leptos::task::spawn_local(async move {
            match ipc::study_schedule_cards(date_str).await {
                Ok(card) => selected_card.set(Some(card)),
                Err(_) => selected_card.set(None),
            }
        });
    });

    // Fetch today tasks on mount / when drawer opens
    Effect::new(move |_| {
        let _open = show_today_drawer.get();
        loading_tasks.set(true);
        leptos::task::spawn_local(async move {
            if let Ok(tasks) = ipc::study_today_tasks(None).await {
                today_tasks.set(tasks);
            }
            loading_tasks.set(false);
        });
    });

    let cards_by_date = Memo::new(move |_| {
        let mut map = HashMap::<String, Vec<ScheduleStatus>>::new();
        for c in day_cards.get() {
            let entry = map.entry(c.date).or_default();
            for st in c.statuses {
                if !entry.contains(&st) {
                    entry.push(st);
                }
            }
            for item in c.items {
                if !entry.contains(&item.status) {
                    entry.push(item.status);
                }
            }
        }
        for td in task_cal_days.get() {
            let entry = map.entry(td.date).or_default();
            if !entry.contains(&td.status) {
                entry.push(td.status);
            }
        }
        map
    });

    let calendar_cells = Memo::new(move |_| {
        let mode = view_mode.get();
        let anchor = anchor_date.get();
        match mode {
            ScheduleViewMode::Week => {
                let offset = anchor.weekday_mon0() as i32;
                let monday = anchor.add_days(-offset);
                (0..7).map(|i| Some(monday.add_days(i))).collect::<Vec<_>>()
            }
            ScheduleViewMode::Month => {
                let first = SimpleDate {
                    year: anchor.year,
                    month: anchor.month,
                    day: 1,
                };
                let lead = first.weekday_mon0() as usize;
                let days = SimpleDate::days_in_month(anchor.year, anchor.month);
                let mut cells = vec![None; lead];
                for d in 1..=days {
                    cells.push(Some(SimpleDate {
                        year: anchor.year,
                        month: anchor.month,
                        day: d,
                    }));
                }
                cells
            }
        }
    });

    let today_ymd = today.format_ymd();

    view! {
        <section class="qingmei-course-shell">
            <div class="qingmei-c-header">
                <div class="qingmei-c-title-group">
                    <h2 class="qingmei-c-title">"课程表"</h2>
                    <span class="qingmei-c-badge">
                        {move || {
                            let a = anchor_date.get();
                            format!("{}年{:02}月", a.year, a.month)
                        }}
                    </span>
                </div>
                <div class="qingmei-c-row">
                    <button
                        type="button"
                        class=move || {
                            if view_mode.get() == ScheduleViewMode::Week {
                                "qingmei-c-btn-primary"
                            } else {
                                "qingmei-c-btn"
                            }
                        }
                        on:click=move |_| view_mode.set(ScheduleViewMode::Week)
                    >
                        "周视图"
                    </button>
                    <button
                        type="button"
                        class=move || {
                            if view_mode.get() == ScheduleViewMode::Month {
                                "qingmei-c-btn-primary"
                            } else {
                                "qingmei-c-btn"
                            }
                        }
                        on:click=move |_| view_mode.set(ScheduleViewMode::Month)
                    >
                        "月视图"
                    </button>
                    <button
                        type="button"
                        class="qingmei-c-btn"
                        on:click=move |_| show_today_drawer.update(|v| *v = !*v)
                    >
                        {move || format!("今日任务 ({})", today_tasks.get().len())}
                    </button>
                </div>
            </div>

            // 4-status color dots legend + navigation controls
            <div class="qingmei-c-card" style="margin-bottom: 16px;">
                <div class="qingmei-c-between">
                    <div class="qingmei-c-row">
                        <button
                            type="button"
                            class="qingmei-c-btn"
                            on:click=move |_| {
                                anchor_date.update(|d| {
                                    *d = match view_mode.get_untracked() {
                                        ScheduleViewMode::Week => d.add_days(-7),
                                        ScheduleViewMode::Month => d.shift_month(-1),
                                    };
                                });
                            }
                        >
                            "◀ 上一周期"
                        </button>
                        <button
                            type="button"
                            class="qingmei-c-btn"
                            on:click=move |_| {
                                anchor_date.set(today);
                                selected_date.set(today.format_ymd());
                            }
                        >
                            "回到今天"
                        </button>
                        <button
                            type="button"
                            class="qingmei-c-btn"
                            on:click=move |_| {
                                anchor_date.update(|d| {
                                    *d = match view_mode.get_untracked() {
                                        ScheduleViewMode::Week => d.add_days(7),
                                        ScheduleViewMode::Month => d.shift_month(1),
                                    };
                                });
                            }
                        >
                            "下一周期 ▶"
                        </button>
                    </div>

                    <div class="qingmei-c-row" aria-label="学习状态色点图例">
                        {[
                            ScheduleStatus::Learned,
                            ScheduleStatus::Unlearned,
                            ScheduleStatus::Pending,
                            ScheduleStatus::LiveUpcoming,
                        ]
                            .into_iter()
                            .map(|st| {
                                let (label, dot_cls, _) = schedule_status_meta(st);
                                view! {
                                    <span class="qingmei-c-row qingmei-course-meta" style="gap: 5px;">
                                        <span class=format!("qingmei-dot {dot_cls}")></span>
                                        {label}
                                    </span>
                                }
                            })
                            .collect_view()}
                    </div>
                </div>
            </div>

            {move || {
                error_msg
                    .get()
                    .map(|err| view! { <div class="qingmei-c-error" style="margin-bottom:14px;">{err}</div> })
            }}

            <div class="qingmei-schedule-layout">
                <div class="qingmei-c-card">
                    <div class="qingmei-cal-grid" style="margin-bottom: 6px;">
                        {WEEKDAYS
                            .into_iter()
                            .map(|w| view! { <div class="qingmei-cal-weekday">{format!("周{w}")}</div> })
                            .collect_view()}
                    </div>

                    {move || {
                        if loading.get() {
                            view! { <div class="qingmei-c-loading">"正在加载课程表..."</div> }.into_any()
                        } else {
                            let status_map = cards_by_date.get();
                            let sel = selected_date.get();
                            let t_ymd = today_ymd.clone();
                            view! {
                                <div class="qingmei-cal-grid">
                                    {calendar_cells
                                        .get()
                                        .into_iter()
                                        .map(|cell| {
                                            let Some(date) = cell else {
                                                return view! { <div></div> }.into_any();
                                            };
                                            let ymd = date.format_ymd();
                                            let is_sel = ymd == sel;
                                            let is_today = ymd == t_ymd;
                                            let dots = status_map.get(&ymd).cloned().unwrap_or_default();
                                            let ymd_click = ymd.clone();
                                            let cls = format!(
                                                "qingmei-cal-cell{}{}",
                                                if is_sel { " selected" } else { "" },
                                                if is_today { " today" } else { "" }
                                            );
                                            view! {
                                                <button
                                                    type="button"
                                                    class=cls
                                                    on:click=move |_| selected_date.set(ymd_click.clone())
                                                >
                                                    <span style="font-weight: 600; font-size: 14px;">{date.day}</span>
                                                    <span class="qingmei-cal-dots">
                                                        {dots
                                                            .into_iter()
                                                            .map(|st| {
                                                                let (_, dot_cls, _) = schedule_status_meta(st);
                                                                view! { <span class=format!("qingmei-dot {dot_cls}")></span> }
                                                            })
                                                            .collect_view()}
                                                    </span>
                                                </button>
                                            }
                                                .into_any()
                                        })
                                        .collect_view()}
                                </div>
                            }
                                .into_any()
                        }
                    }}
                </div>

                // Selected Day Schedule Cards
                <aside class="qingmei-c-card">
                    <h3 style="margin: 0 0 12px; font-size: 16px;">
                        {move || format!("{} 课表安排", selected_date.get())}
                    </h3>
                    {move || {
                        let sel = selected_date.get();
                        let card_opt = selected_card.get().or_else(|| {
                            day_cards.get().into_iter().find(|c| c.date == sel)
                        });
                        let items = card_opt.map(|c| c.items).unwrap_or_default();
                        if items.is_empty() {
                            view! {
                                <div class="qingmei-c-empty">"当日暂无排课计划。"</div>
                            }.into_any()
                        } else {
                            view! {
                                <div class="qingmei-c-stack">
                                    {items
                                        .into_iter()
                                        .map(|item| {
                                            let (label, dot_cls, badge_cls) = schedule_status_meta(item.status);
                                            let href = match item.lesson_id {
                                                Some(lid) if !lid.is_empty() => {
                                                    format!("/courses/{}/lesson/{lid}", item.course_id)
                                                }
                                                _ => format!("/courses/{}", item.course_id),
                                            };
                                            let time_range = match (item.start_time, item.end_time) {
                                                (Some(s), Some(e)) => Some(format!("{s} - {e}")),
                                                (Some(s), None) => Some(s),
                                                _ => None,
                                            };
                                            view! {
                                                <div class="qingmei-c-card" style="padding: 12px;">
                                                    <div class="qingmei-c-between" style="margin-bottom: 6px;">
                                                        <span class="qingmei-c-row qingmei-course-meta">
                                                            <span class=format!("qingmei-dot {dot_cls}")></span>
                                                            {time_range.unwrap_or_else(|| "全天可学".to_string())}
                                                        </span>
                                                        <span class=format!("qingmei-c-badge {badge_cls}")>{label}</span>
                                                    </div>
                                                    <div style="font-weight: 600; font-size: 14px;">{item.lesson_title}</div>
                                                    <div class="qingmei-course-meta" style="margin: 4px 0 8px;">
                                                        {item.course_title}
                                                        {item.teacher_name.map(|t| format!(" · {t}")).unwrap_or_default()}
                                                    </div>
                                                    <A href=href attr:class="qingmei-c-btn-primary">"进入学习"</A>
                                                </div>
                                            }
                                        })
                                        .collect_view()}
                                </div>
                            }.into_any()
                        }
                    }}
                </aside>
            </div>

            // Today Tasks Drawer modal
            {move || {
                show_today_drawer.get().then(|| view! {
                    <div
                        class="qingmei-modal-backdrop"
                        on:click=move |_| show_today_drawer.set(false)
                    >
                        <div
                            class="qingmei-modal-card"
                            on:click=move |ev| ev.stop_propagation()
                        >
                            <div class="qingmei-c-between" style="margin-bottom: 14px;">
                                <h3 style="margin: 0; font-size: 18px;">"今日学习任务"</h3>
                                <button
                                    type="button"
                                    class="qingmei-c-btn-ghost"
                                    on:click=move |_| show_today_drawer.set(false)
                                >
                                    "关闭"
                                </button>
                            </div>
                            {move || {
                                if loading_tasks.get() {
                                    view! { <div class="qingmei-c-loading">"正在加载今日任务..."</div> }.into_any()
                                } else {
                                    let list = today_tasks.get();
                                    if list.is_empty() {
                                        view! { <div class="qingmei-c-empty">"今日暂无学习任务。"</div> }.into_any()
                                    } else {
                                        view! {
                                            <div class="qingmei-c-stack">
                                                {list
                                                    .into_iter()
                                                    .map(|t| {
                                                        let (label, dot_cls, badge_cls) = schedule_status_meta(t.status);
                                                        let href = match (t.course_id, t.lesson_id) {
                                                            (Some(c), Some(l)) => Some(format!("/courses/{c}/lesson/{l}")),
                                                            (Some(c), None) => Some(format!("/courses/{c}")),
                                                            _ => None,
                                                        };
                                                        view! {
                                                            <div class="qingmei-c-card" style="padding:12px;">
                                                                <div class="qingmei-c-between">
                                                                    <span class="qingmei-c-row">
                                                                        <span class=format!("qingmei-dot {dot_cls}")></span>
                                                                        <strong>{t.title}</strong>
                                                                    </span>
                                                                    <span class=format!("qingmei-c-badge {badge_cls}")>{label}</span>
                                                                </div>
                                                                <div class="qingmei-course-meta" style="margin: 6px 0;">
                                                                    {t.course_title.unwrap_or_default()}
                                                                    {t.scheduled_time.map(|tm| format!(" · {tm}")).unwrap_or_default()}
                                                                    {t.duration_secs.map(|d| format!(" · {}", format_duration(d))).unwrap_or_default()}
                                                                </div>
                                                                {href.map(|url| view! {
                                                                    <A href=url attr:class="qingmei-c-btn-primary">"立即学习"</A>
                                                                })}
                                                            </div>
                                                        }
                                                    })
                                                    .collect_view()}
                                            </div>
                                        }.into_any()
                                    }
                                }
                            }}
                        </div>
                    </div>
                })
            }}
        </section>
    }
}

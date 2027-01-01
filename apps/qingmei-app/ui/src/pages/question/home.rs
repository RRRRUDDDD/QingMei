//! Pure Dual-Exam Home Workbench (`/`):
//! - Fakao objective exam countdown banner / Fashuo motivational banner (`session_navbar_express`)
//! - Continue Last Practice card (`qb_lobby`)
//! - Personal Bank 4-stat cards (`pb_stats`)
//! - Today Tasks summary card (`study_today_tasks`)
//! - Exam-specific quick tools & knowledge-net/subject entry
//! - Fakao Experience Posts preview (`exp_list`)
//!
//! Strictly zero mall, store, ads, QR checkin, or App download popups.

use leptos::prelude::*;
use leptos::task::spawn_local;
use leptos_router::components::A;
use qingmei_shared::{
    BusinessType, ExperiencePostSummary, NavbarExpressInfo, PersonalBankStats, QuestionBankLobby,
    ScheduleStatus, TodayTaskItem,
};

use crate::ipc;
use crate::state::AppContext;

fn schedule_status_badge(status: ScheduleStatus) -> (&'static str, &'static str) {
    match status {
        ScheduleStatus::Learned => ("已学习", "qingmei-badge qingmei-badge--success"),
        ScheduleStatus::Unlearned => ("未学习", "qingmei-badge qingmei-badge--warning"),
        ScheduleStatus::Pending => ("待学习", "qingmei-badge qingmei-badge--info"),
        ScheduleStatus::LiveUpcoming => ("即将开播", "qingmei-badge qingmei-badge--accent"),
    }
}

fn default_banner_motto(is_fakao: bool) -> &'static str {
    if is_fakao {
        "专注真题、知识网、主观机考与法条检索，零干扰高效提分。"
    } else {
        "法条离线检索 + 985 背诵卡片 + 历年真题，稳步夯实专业基础。"
    }
}

fn format_banner_motto(motto: Option<&str>, countdown_days: Option<i64>, is_fakao: bool) -> String {
    let Some(raw) = motto.map(str::trim).filter(|m| !m.is_empty()) else {
        return default_banner_motto(is_fakao).to_string();
    };
    const PLACEHOLDERS: [&str; 4] = ["【】", "【 】", "[]", "[ ]"];
    let has_placeholder = PLACEHOLDERS.iter().any(|p| raw.contains(p));
    if !has_placeholder {
        return raw.to_string();
    }
    if let Some(days) = countdown_days {
        let days_str = days.to_string();
        let mut rendered = raw.to_string();
        for pat in PLACEHOLDERS {
            if rendered.contains(pat) {
                rendered = rendered.replace(pat, &days_str);
            }
        }
        rendered
    } else {
        default_banner_motto(is_fakao).to_string()
    }
}

#[component]
pub fn HomePage() -> impl IntoView {
    let ctx = expect_context::<AppContext>();

    let express = RwSignal::new(Option::<NavbarExpressInfo>::None);
    let lobby = RwSignal::new(Option::<QuestionBankLobby>::None);
    let pb_stats = RwSignal::new(Option::<PersonalBankStats>::None);
    let today_tasks = RwSignal::new(Vec::<TodayTaskItem>::new());
    let exp_posts = RwSignal::new(Vec::<ExperiencePostSummary>::new());
    let loading = RwSignal::new(true);
    let load_error = RwSignal::new(Option::<String>::None);
    let req_seq = RwSignal::new(0u64);

    // Reload workbench data concurrently whenever exam type changes (generation-guarded).
    Effect::new(move |_| {
        let biz = ctx.business_type.get();
        let seq = crate::utils::next_req_seq(req_seq);
        loading.set(true);
        load_error.set(None);
        spawn_local(async move {
            let exp_fut = async move {
                if biz == BusinessType::Fakao {
                    ipc::exp_list(None, 1, 4).await.ok().map(|p| p.records)
                } else {
                    Some(Vec::new())
                }
            };
            let (express_res, lobby_res, stats_res, tasks_res, exp_res) = crate::utils::join5(
                ipc::session_navbar_express(biz),
                ipc::qb_lobby(biz),
                ipc::pb_stats(biz),
                ipc::study_today_tasks(None),
                exp_fut,
            )
            .await;

            if !crate::utils::is_current_req(req_seq, seq) {
                return;
            }
            match express_res {
                Ok(info) => {
                    let _ = express.try_set(Some(info));
                }
                Err(err) => {
                    if err.session_expired {
                        let _ = load_error
                            .try_set(Some("登录会话已过期，请重新登录。".to_string()));
                    }
                }
            }
            if let Ok(data) = lobby_res {
                let _ = lobby.try_set(Some(data));
            }
            if let Ok(stats) = stats_res {
                let _ = pb_stats.try_set(Some(stats));
            }
            if let Ok(tasks) = tasks_res {
                let _ = today_tasks.try_set(tasks);
            }
            if let Some(posts) = exp_res {
                let _ = exp_posts.try_set(posts);
            }
            let _ = loading.try_set(false);
        });
    });

    let is_fakao = move || ctx.business_type.get() == BusinessType::Fakao;

    view! {
        <section class="qingmei-page">
            // Hero countdown / motivational banner
            <div class=move || {
                if is_fakao() {
                    "qingmei-hero-banner"
                } else {
                    "qingmei-hero-banner qingmei-hero-banner--fashuo"
                }
            }>
                <div class="qingmei-stack" style="gap:6px; flex:1; min-width:220px;">
                    <div class="qingmei-row">
                        <span class="qingmei-badge" style="background:rgba(255,255,255,0.18);color:#fff;border-color:rgba(255,255,255,0.3);">
                            {move || format!("{}纯净备考空间", ctx.business_type.get().display_name())}
                        </span>
                        <Show when=move || loading.get()>
                            <span style="font-size:12px;opacity:0.85;">"正在刷新学习数据..."</span>
                        </Show>
                    </div>
                    <h1 style="margin:0;font-size:22px;font-weight:800;">
                        {move || {
                            express
                                .get()
                                .map(|e| e.title)
                                .filter(|t| !t.is_empty())
                                .unwrap_or_else(|| {
                                    if is_fakao() {
                                        "国家统一法律职业资格考试备考工作台".to_string()
                                    } else {
                                        "法律硕士联考高效刷题与背诵工作台".to_string()
                                    }
                                })
                        }}
                    </h1>
                    <p style="margin:0;font-size:14px;opacity:0.92;">
                        {move || {
                            let info = express.get();
                            let motto = info.as_ref().and_then(|e| e.motto.as_deref());
                            let days = info.as_ref().and_then(|e| e.countdown_days);
                            format_banner_motto(motto, days, is_fakao())
                        }}
                    </p>
                </div>

                // Countdown box for Fakao or quick action for Fashuo
                {move || {
                    let info = express.get();
                    if is_fakao() {
                        let days = info.as_ref().and_then(|i| i.countdown_days);
                        let date = info.as_ref().and_then(|i| i.exam_date.clone());
                        view! {
                            <div class="qingmei-countdown-box">
                                <div style="font-size:12px;opacity:0.88;">"距法考客观题"</div>
                                <div class="qingmei-countdown-num">
                                    {days.map(|d| format!("{d} 天")).unwrap_or_else(|| "备考中".to_string())}
                                </div>
                                {date.map(|d| view! { <div style="font-size:11.5px;opacity:0.82;">{d}</div> })}
                            </div>
                        }.into_any()
                    } else {
                        view! {
                            <div class="qingmei-countdown-box">
                                <div style="font-size:12px;opacity:0.88;">"法硕每日背诵"</div>
                                <div class="qingmei-countdown-num">"985 卡片"</div>
                                <A href="/laws-recite" attr:style="font-size:12px;text-decoration:underline;color:#fff;">
                                    "立即进入背诵 →"
                                </A>
                            </div>
                        }.into_any()
                    }
                }}
            </div>

            <Show when=move || load_error.get().is_some()>
                <div class="qingmei-alert qingmei-alert--warning qingmei-row-between">
                    <span>{move || load_error.get().unwrap_or_default()}</span>
                    <A href="/login" attr:class="qingmei-btn qingmei-btn--sm qingmei-btn--primary">"去登录"</A>
                </div>
            </Show>

            // Continue Last Practice + Quick Tools Row
            <div class="qingmei-grid-2">
                <div class="qingmei-card qingmei-stack">
                    <div class="qingmei-card-header" style="margin-bottom:0;">
                        <h2 class="qingmei-card-title">"继续上次练习"</h2>
                        <A href="/question-bank" attr:class="qingmei-btn qingmei-btn--sm qingmei-btn--ghost">"全部题库 →"</A>
                    </div>
                    {move || {
                        if let Some(lb) = lobby.get() {
                            if let Some(pid) = lb.continue_paper_id {
                                let title = lb
                                    .continue_paper_title
                                    .unwrap_or_else(|| "上次未完成的专项练习".to_string());
                                let href = format!("/exercise/{pid}");
                                return view! {
                                    <div class="qingmei-row-between">
                                        <div>
                                            <div style="font-weight:700;font-size:15px;">{title}</div>
                                            <div style="font-size:12.5px;color:var(--text-muted);">
                                                "支持离线暂存草稿与联网自动同步"
                                            </div>
                                        </div>
                                        <A href=href attr:class="qingmei-btn qingmei-btn--primary">"继续刷题"</A>
                                    </div>
                                }.into_any();
                            }
                        }
                        view! {
                            <div class="qingmei-row-between">
                                <span style="color:var(--text-secondary);font-size:14px;">
                                    "暂无进行中的练习，前往题库大厅开启知识网或真题练习。"
                                </span>
                                <A href="/question-bank" attr:class="qingmei-btn qingmei-btn--primary">"去题库刷题"</A>
                            </div>
                        }.into_any()
                    }}
                </div>

                <div class="qingmei-card qingmei-stack">
                    <div class="qingmei-card-header" style="margin-bottom:0;">
                        <h2 class="qingmei-card-title">
                            {move || format!("{}快捷工具", ctx.business_type.get().display_name())}
                        </h2>
                    </div>
                    <div class="qingmei-chip-bar">
                        <A href="/question-bank" attr:class="qingmei-btn qingmei-btn--sm qingmei-btn--soft">"✎ 知识网/章节"</A>
                        <A href="/search-question" attr:class="qingmei-btn qingmei-btn--sm">"⌕ 题号搜题"</A>
                        <Show when=is_fakao>
                            <A href="/selected-case" attr:class="qingmei-btn qingmei-btn--sm">"⚖ 精选案例"</A>
                        </Show>
                        <A href="/laws-recite" attr:class="qingmei-btn qingmei-btn--sm">"§ 电子法条/背诵"</A>
                        <A href="/courses" attr:class="qingmei-btn qingmei-btn--sm">"▶ 我的课程"</A>
                        <A href="/quizzes" attr:class="qingmei-btn qingmei-btn--sm">"✓ 效果测试"</A>
                    </div>
                </div>
            </div>

            // Personal Bank 4-Stat Cards
            <div class="qingmei-grid-4">
                <A href="/personal-bank" attr:class="qingmei-stat-card">
                    <span class="qingmei-stat-label">"错题本"</span>
                    <span class="qingmei-stat-value">
                        {move || pb_stats.get().map(|s| s.wrong_count).unwrap_or(0)}
                    </span>
                    <span style="font-size:12px;color:var(--accent);">"支持 4 档自动移除规则"</span>
                </A>
                <A href="/personal-bank" attr:class="qingmei-stat-card">
                    <span class="qingmei-stat-label">"我的收藏"</span>
                    <span class="qingmei-stat-value">
                        {move || pb_stats.get().map(|s| s.favorite_count).unwrap_or(0)}
                    </span>
                    <span style="font-size:12px;color:var(--text-muted);">"按知识点 / 试卷回看"</span>
                </A>
                <A href="/personal-bank" attr:class="qingmei-stat-card">
                    <span class="qingmei-stat-label">"题库笔记"</span>
                    <span class="qingmei-stat-value">
                        {move || pb_stats.get().map(|s| s.note_count).unwrap_or(0)}
                    </span>
                    <span style="font-size:12px;color:var(--text-muted);">"独立于课程笔记 · 支持导出"</span>
                </A>
                <A href="/personal-bank" attr:class="qingmei-stat-card">
                    <span class="qingmei-stat-label">"做题历史 / 正确率"</span>
                    <span class="qingmei-stat-value">
                        {move || {
                            pb_stats
                                .get()
                                .map(|s| format!("{} 次", s.history_count))
                                .unwrap_or_else(|| "0 次".to_string())
                        }}
                    </span>
                    <span style="font-size:12px;color:var(--success);">
                        {move || {
                            pb_stats
                                .get()
                                .map(|s| format!("累计 {} 题 · 正确率 {:.1}%", s.total_done_count, s.accuracy_rate))
                                .unwrap_or_else(|| "累计 0 题".to_string())
                        }}
                    </span>
                </A>
            </div>

            // Today Tasks + Subjects Mastery Preview
            <div class="qingmei-grid-2">
                <div class="qingmei-card">
                    <div class="qingmei-card-header">
                        <h2 class="qingmei-card-title">"今日学习任务"</h2>
                        <A href="/schedule" attr:class="qingmei-btn qingmei-btn--sm qingmei-btn--ghost">"查看课程表 →"</A>
                    </div>
                    <Show
                        when=move || !today_tasks.get().is_empty()
                        fallback=|| view! {
                            <div class="qingmei-empty" style="padding:20px 10px;">
                                "今日暂无排课任务，可前往题库大厅或背诵卡片自主安排练习。"
                            </div>
                        }
                    >
                        <div class="qingmei-stack" style="gap:8px;">
                            <For
                                each=move || {
                                    let list: Vec<_> = today_tasks.get().into_iter().take(5).collect();
                                    list
                                }
                                key=|t| t.id.clone()
                                children=move |task| {
                                    let (status_txt, status_cls) = schedule_status_badge(task.status);
                                    let dest = match (&task.course_id, &task.lesson_id) {
                                        (Some(cid), Some(lid)) => format!("/courses/{cid}/lesson/{lid}"),
                                        (Some(cid), None) => format!("/courses/{cid}"),
                                        _ => "/schedule".to_string(),
                                    };
                                    view! {
                                        <A href=dest attr:class="qingmei-tree-row" attr:style="border:1px solid var(--border);border-radius:var(--radius-sm);">
                                            <div style="min-width:0;">
                                                <div style="font-weight:600;font-size:14px;">{task.title}</div>
                                                <div style="font-size:12px;color:var(--text-muted);">
                                                    {task.course_title.unwrap_or_default()}
                                                    {task.scheduled_time.map(|t| format!(" · {t}")).unwrap_or_default()}
                                                </div>
                                            </div>
                                            <span class=status_cls>{status_txt}</span>
                                        </A>
                                    }
                                }
                            />
                        </div>
                    </Show>
                </div>

                <div class="qingmei-card">
                    <div class="qingmei-card-header">
                        <h2 class="qingmei-card-title">"学科知识网进度"</h2>
                        <A href="/question-bank" attr:class="qingmei-btn qingmei-btn--sm qingmei-btn--ghost">"进入题库 →"</A>
                    </div>
                    <Show
                        when=move || lobby.get().map(|l| !l.subjects.is_empty()).unwrap_or(false)
                        fallback=|| view! {
                            <div class="qingmei-empty" style="padding:20px 10px;">
                                "登录同步后将展示各学科知识网与章节练习熟练度。"
                            </div>
                        }
                    >
                        <div class="qingmei-stack" style="gap:10px;">
                            <For
                                each=move || {
                                    lobby
                                        .get()
                                        .map(|l| l.subjects.into_iter().take(6).collect::<Vec<_>>())
                                        .unwrap_or_default()
                                }
                                key=|s| s.id.clone()
                                children=move |subj| {
                                    let pct = if subj.total_count > 0 {
                                        ((subj.done_count as f32 / subj.total_count as f32) * 100.0).min(100.0)
                                    } else {
                                        subj.mastery_rate.clamp(0.0, 100.0)
                                    };
                                    let href = format!("/exercise/{}", subj.id);
                                    view! {
                                        <div class="qingmei-stack" style="gap:4px;">
                                            <div class="qingmei-row-between">
                                                <span style="font-weight:600;font-size:14px;">{subj.name}</span>
                                                <div class="qingmei-row" style="gap:8px;">
                                                    <span style="font-size:12px;color:var(--text-muted);">
                                                        {format!("{}/{} 题", subj.done_count, subj.total_count)}
                                                    </span>
                                                    <A href=href attr:class="qingmei-btn qingmei-btn--sm qingmei-btn--soft">"速练"</A>
                                                </div>
                                            </div>
                                            <div class="qingmei-progress">
                                                <div class="qingmei-progress-fill" style=format!("width:{pct:.1}%;")></div>
                                            </div>
                                        </div>
                                    }
                                }
                            />
                        </div>
                    </Show>
                </div>
            </div>

            // Fakao Experience Posts Preview
            <Show when=is_fakao>
                <div class="qingmei-card">
                    <div class="qingmei-card-header">
                        <h2 class="qingmei-card-title">"法考高分经验贴精选"</h2>
                        <A href="/experience" attr:class="qingmei-btn qingmei-btn--sm qingmei-btn--ghost">"全部 18 分类 →"</A>
                    </div>
                    <Show
                        when=move || !exp_posts.get().is_empty()
                        fallback=|| view! {
                            <div class="qingmei-empty" style="padding:16px;">
                                "前往「经验贴」查看法考 18 类备考人群高分心得。"
                            </div>
                        }
                    >
                        <div class="qingmei-grid-2">
                            <For
                                each=move || exp_posts.get()
                                key=|p| p.id.clone()
                                children=move |post| {
                                    view! {
                                        <A href="/experience" attr:class="qingmei-stat-card">
                                            <div class="qingmei-row-between">
                                                <span style="font-weight:700;font-size:14.5px;">{post.title}</span>
                                                {post.score_badge.map(|b| view! {
                                                    <span class="qingmei-badge qingmei-badge--success">{b}</span>
                                                })}
                                            </div>
                                            <p style="margin:0;font-size:13px;color:var(--text-secondary);">
                                                {post.summary.unwrap_or_default()}
                                            </p>
                                            <div class="qingmei-row-between" style="font-size:12px;color:var(--text-muted);">
                                                <span>{post.author_name.unwrap_or_else(|| "过关学员".to_string())}</span>
                                                <span>{format!("阅读 {} · 点赞 {}", post.read_count, post.like_count)}</span>
                                            </div>
                                        </A>
                                    }
                                }
                            />
                        </div>
                    </Show>
                </div>
            </Show>
        </section>
    }
}

#[cfg(test)]
mod tests {
    use super::format_banner_motto;

    #[test]
    fn replaces_fullwidth_and_ascii_bracket_placeholders() {
        assert_eq!(
            format_banner_motto(Some("距2027年客观题考试还有 【】 天"), Some(255), true),
            "距2027年客观题考试还有 255 天"
        );
        assert_eq!(
            format_banner_motto(Some("距考试还有 [] 天"), Some(99), true),
            "距考试还有 99 天"
        );
    }

    #[test]
    fn falls_back_without_raw_brackets_when_days_missing() {
        let rendered = format_banner_motto(Some("距2027年客观题考试还有 【】 天"), None, true);
        assert!(!rendered.contains("【】"));
        assert!(!rendered.contains("[]"));
        assert!(!rendered.is_empty());
    }

    #[test]
    fn keeps_plain_motto_unchanged() {
        assert_eq!(
            format_banner_motto(Some("星光不问赶路人"), None, false),
            "星光不问赶路人"
        );
    }
}

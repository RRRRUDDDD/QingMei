//! Lesson Player page with Official TCPlayer & 5 interactive side/bottom tabs:
//! 1. 课程目录 (catalog with AI knowledge node counts & switching)
//! 2. AI 课程总结 (timestamped knowledge markers seeking player)
//! 3. 随堂课程笔记 (course note editor, distinct from question notes)
//! 4. 配套讲义 (wares list + offline PDF cache)
//! 5. 课程播放榜单 (Daily / Weekly / Monthly / Total tabs + My Rank)

use leptos::prelude::*;
use leptos_router::components::A;
use leptos_router::hooks::{use_navigate, use_params_map};
use qingmei_shared::{
    AiVideoSummary, CourseChapterNode, CourseDurationRankBoard, CourseLessonNode, CourseNoteItem,
    LessonPlayInfo, LessonWareItem, RankPeriod, SaveCourseNoteRequest,
};

use crate::components::tcplayer::{seek_lesson_player, TcPlayerView};
use crate::ipc;
use crate::pages::course::helpers::{
    format_duration, format_file_size, format_study_duration, sanitize_rich_html,
};
use crate::state::AppContext;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum SideTab {
    Catalog,
    AiSummary,
    Note,
    Wares,
    Rank,
}

fn flatten_lessons(chapters: &[CourseChapterNode]) -> Vec<CourseLessonNode> {
    let mut out = Vec::new();
    for ch in chapters {
        out.extend(ch.lessons.iter().cloned());
        out.extend(flatten_lessons(&ch.children));
    }
    out
}

#[component]
pub fn LessonPlayerPage() -> impl IntoView {
    let ctx = use_context::<AppContext>().unwrap_or_default();
    let navigate = use_navigate();
    let params = use_params_map();
    let course_id = Memo::new(move |_| {
        let map = params.read();
        map.get("course_id")
            .or_else(|| map.get("package_id"))
            .unwrap_or_default()
    });
    let lesson_id = Memo::new(move |_| params.read().get("lesson_id").unwrap_or_default());

    let active_tab = RwSignal::new(SideTab::Catalog);
    let audio_only = RwSignal::new(false);
    let current_pos = RwSignal::new(0.0_f64);

    // Core lesson play info & catalog
    let loading_play = RwSignal::new(true);
    let play_error = RwSignal::new(Option::<String>::None);
    let play_info = RwSignal::new(Option::<LessonPlayInfo>::None);
    let catalog = RwSignal::new(Vec::<CourseChapterNode>::new());

    // Tab 2: AI Summary
    let ai_summary = RwSignal::new(Option::<AiVideoSummary>::None);
    let loading_ai = RwSignal::new(false);

    // Tab 3: In-class Course Note
    let existing_note = RwSignal::new(Option::<CourseNoteItem>::None);
    let note_draft = RwSignal::new(String::new());
    let saving_note = RwSignal::new(false);
    let note_status = RwSignal::new(Option::<String>::None);

    // Tab 4: Wares + PDF cache
    let wares = RwSignal::new(Vec::<LessonWareItem>::new());
    let caching_ware_id = RwSignal::new(Option::<String>::None);

    // Tab 5: Play Duration Rank (lazy-loaded on tab activation)
    let rank_period = RwSignal::new(RankPeriod::Daily);
    let rank_board = RwSignal::new(Option::<CourseDurationRankBoard>::None);
    let loading_rank = RwSignal::new(false);

    // Request generation counters
    let lesson_seq = RwSignal::new(0u64);
    let rank_seq = RwSignal::new(0u64);

    // Load lesson play info, catalog, note, and wares concurrently whenever route params change
    Effect::new(move |_| {
        let cid = course_id.get();
        let lid = lesson_id.get();
        if lid.is_empty() {
            return;
        }
        let seq = crate::utils::next_req_seq(lesson_seq);
        loading_play.set(true);
        play_error.set(None);
        ai_summary.set(None);
        note_status.set(None);

        leptos::task::spawn_local(async move {
            let play_fut = ipc::course_lesson_play_info(
                lid.clone(),
                (!cid.is_empty()).then_some(cid.clone()),
                None,
                false,
            );
            let catalog_fut = {
                let cid_c = cid.clone();
                async move {
                    if cid_c.is_empty() {
                        return None;
                    }
                    if let Ok(main_list) = ipc::course_main_videos(cid_c.clone(), None).await {
                        if !main_list.is_empty() {
                            return Some(main_list);
                        }
                        if let Ok(pkg) = ipc::course_package_detail(cid_c).await {
                            return Some(pkg.chapters);
                        }
                    }
                    None
                }
            };
            let note_fut = ipc::course_get_note(cid.clone(), lid.clone(), None);
            let wares_fut = ipc::course_lesson_wares(lid.clone());

            let (play_res, catalog_opt, note_res, wares_res) =
                crate::utils::join4(play_fut, catalog_fut, note_fut, wares_fut).await;

            if !crate::utils::is_current_req(lesson_seq, seq) {
                return;
            }

            if let Some(chs) = catalog_opt {
                let _ = catalog.try_set(chs);
            }
            if let Ok(note_opt) = note_res {
                if let Some(n) = note_opt {
                    let _ = note_draft.try_set(n.content.clone());
                    let _ = existing_note.try_set(Some(n));
                } else {
                    let _ = note_draft.try_set(String::new());
                    let _ = existing_note.try_set(None);
                }
            }
            if let Ok(ware_list) = wares_res {
                let _ = wares.try_set(ware_list);
            }

            let mut file_id_for_ai = None;
            match play_res {
                Ok(info) => {
                    let _ = current_pos.try_set(info.last_play_position as f64);
                    let fid = info.file_id.clone().unwrap_or_default();
                    let _ = play_info.try_set(Some(info));
                    if !fid.is_empty() {
                        file_id_for_ai = Some(fid);
                    }
                }
                Err(e) => {
                    let _ = play_info.try_set(None);
                    let _ = play_error.try_set(Some(e.to_string()));
                }
            }
            let _ = loading_play.try_set(false);

            if let Some(fid) = file_id_for_ai {
                let _ = loading_ai.try_set(true);
                if let Ok(summary) = ipc::course_ai_summary(fid).await {
                    if crate::utils::is_current_req(lesson_seq, seq) {
                        let _ = ai_summary.try_set(Some(summary));
                    }
                }
                if crate::utils::is_current_req(lesson_seq, seq) {
                    let _ = loading_ai.try_set(false);
                }
            }
        });
    });

    // Lazy-load play duration leaderboard only when Rank tab is active
    Effect::new(move |_| {
        let cid = course_id.get();
        let period = rank_period.get();
        if cid.is_empty() || active_tab.get() != SideTab::Rank {
            return;
        }
        let seq = crate::utils::next_req_seq(rank_seq);
        loading_rank.set(true);
        leptos::task::spawn_local(async move {
            let res = ipc::course_play_rank(cid, None, period).await;
            if !crate::utils::is_current_req(rank_seq, seq) {
                return;
            }
            match res {
                Ok(board) => {
                    let _ = rank_board.try_set(Some(board));
                }
                Err(_) => {
                    let _ = rank_board.try_set(None);
                }
            }
            let _ = loading_rank.try_set(false);
        });
    });

    let on_progress = Callback::new(move |secs: f64| {
        let _ = current_pos.try_set(secs);
    });

    let flat_lessons = Memo::new(move |_| flatten_lessons(&catalog.get()));
    let prev_next_links = Memo::new(move |_| {
        let list = flat_lessons.get();
        let lid = lesson_id.get();
        let cid = course_id.get();
        let idx = list.iter().position(|l| l.lesson_id == lid);
        let prev = idx
            .and_then(|i| i.checked_sub(1))
            .and_then(|i| list.get(i))
            .map(|l| format!("/courses/{cid}/lesson/{}", l.lesson_id));
        let next = idx
            .and_then(|i| list.get(i + 1))
            .map(|l| format!("/courses/{cid}/lesson/{}", l.lesson_id));
        (prev, next)
    });

    let nav_next = navigate.clone();
    let on_lesson_ended = Callback::new(move |()| {
        if let Some((_, Some(next_href))) = prev_next_links.try_get_untracked() {
            ctx.notify("当前课时已播完，自动连播下一节");
            nav_next(&next_href, Default::default());
        }
    });

    let handle_save_note = move |_| {
        let cid = course_id.get_untracked();
        let lid = lesson_id.get_untracked();
        let content = note_draft.get_untracked();
        if content.trim().is_empty() {
            note_status.set(Some("笔记内容不能为空".to_string()));
            return;
        }
        let note_id = existing_note.get_untracked().map(|n| n.id);
        let pos = current_pos.get_untracked().max(0.0) as u64;
        saving_note.set(true);
        note_status.set(None);
        leptos::task::spawn_local(async move {
            let req = SaveCourseNoteRequest {
                note_id,
                course_id: cid,
                spec_id: None,
                lesson_id: lid,
                video_position_secs: Some(pos),
                content,
            };
            match ipc::course_save_note(req).await {
                Ok(saved) => {
                    existing_note.set(Some(saved));
                    note_status.set(Some("随堂课程笔记已保存".to_string()));
                    ctx.notify("随堂课程笔记已保存");
                }
                Err(e) => note_status.set(Some(format!("保存失败：{e}"))),
            }
            saving_note.set(false);
        });
    };

    let handle_cache_ware = move |ware: LessonWareItem| {
        let wid = ware.id.clone();
        caching_ware_id.set(Some(wid.clone()));
        leptos::task::spawn_local(async move {
            match ipc::course_cache_ware_pdf(ware).await {
                Ok(updated) => {
                    wares.update(|list| {
                        if let Some(item) = list.iter_mut().find(|w| w.id == updated.id) {
                            *item = updated.clone();
                        }
                    });
                    ctx.notify(format!("讲义《{}》已缓存到本地", updated.title));
                }
                Err(e) => ctx.notify(format!("讲义缓存失败：{e}")),
            }
            caching_ware_id.set(None);
        });
    };

    view! {
        <section class="qingmei-course-shell">
            <div class="qingmei-c-header">
                <div class="qingmei-c-row">
                    <A
                        href=move || format!("/courses/{}", course_id.get())
                        attr:class="qingmei-c-btn"
                    >
                        "← 返回课程详情"
                    </A>
                    <h2 class="qingmei-c-title" style="font-size: 18px;">
                        {move || {
                            play_info
                                .get()
                                .map(|p| p.title)
                                .filter(|t| !t.is_empty())
                                .unwrap_or_else(|| format!("课时 {}", lesson_id.get()))
                        }}
                    </h2>
                </div>
                <div class="qingmei-c-row">
                    {move || {
                        let (prev, next) = prev_next_links.get();
                        view! {
                            <>
                                {prev.map(|href| view! { <A href=href attr:class="qingmei-c-btn">"上一节"</A> })}
                                {next.map(|href| view! { <A href=href attr:class="qingmei-c-btn-primary">"下一节"</A> })}
                            </>
                        }
                    }}
                </div>
            </div>

            <div class="qingmei-player-layout">
                <div class="qingmei-player-main">
                    {move || {
                        if loading_play.get() {
                            view! {
                                <div class="qingmei-c-loading" style="aspect-ratio: 16 / 9; display:flex; align-items:center; justify-content:center;">
                                    "正在获取官方课时播放凭证与授权..."
                                </div>
                            }
                                .into_any()
                        } else if let Some(err) = play_error.get() {
                            view! {
                                <div class="qingmei-c-error">
                                    <div>"课时播放信息加载失败：" {err}</div>
                                </div>
                            }
                                .into_any()
                        } else if let Some(info) = play_info.get() {
                            view! {
                                <TcPlayerView
                                    play_info=info
                                    audio_only=audio_only
                                    on_progress=on_progress
                                    on_ended=on_lesson_ended
                                />
                            }
                                .into_any()
                        } else {
                            view! { <div class="qingmei-c-empty">"暂无播放内容。"</div> }.into_any()
                        }
                    }}
                </div>

                <aside class="qingmei-player-sidebar">
                    <div class="qingmei-player-side-tabs" role="tablist">
                        {[
                            (SideTab::Catalog, "目录"),
                            (SideTab::AiSummary, "AI总结"),
                            (SideTab::Note, "随堂笔记"),
                            (SideTab::Wares, "讲义"),
                            (SideTab::Rank, "榜单"),
                        ]
                            .into_iter()
                            .map(|(tab, label)| {
                                view! {
                                    <button
                                        type="button"
                                        class=move || {
                                            if active_tab.get() == tab {
                                                "qingmei-player-side-tab active"
                                            } else {
                                                "qingmei-player-side-tab"
                                            }
                                        }
                                        on:click=move |_| active_tab.set(tab)
                                    >
                                        {label}
                                    </button>
                                }
                            })
                            .collect_view()}
                    </div>

                    <div class="qingmei-player-side-body">
                        {move || match active_tab.get() {
                            SideTab::Catalog => {
                                let lessons = flat_lessons.get();
                                let cur_lid = lesson_id.get();
                                let cid = course_id.get();
                                if lessons.is_empty() {
                                    view! { <div class="qingmei-c-empty">"暂无课程目录数据。"</div> }.into_any()
                                } else {
                                    view! {
                                        <div class="qingmei-c-stack">
                                            {lessons
                                                .into_iter()
                                                .map(|item| {
                                                    let is_cur = item.lesson_id == cur_lid;
                                                    let href = format!("/courses/{cid}/lesson/{}", item.lesson_id);
                                                    view! {
                                                        <A
                                                            href=href
                                                            attr:class=if is_cur {
                                                                "qingmei-lesson-row active"
                                                            } else {
                                                                "qingmei-lesson-row"
                                                            }
                                                            attr:style="text-decoration:none; color:inherit; border:1px solid var(--border,#e2e8f0); border-radius:8px;"
                                                        >
                                                            <div>
                                                                <div style="font-size:13px; font-weight:600;">{item.title}</div>
                                                                <div class="qingmei-c-row qingmei-course-meta" style="margin-top:4px;">
                                                                    <span>{format_duration(item.duration_secs)}</span>
                                                                    {(item.ai_knowledge_count > 0).then(|| view! {
                                                                        <span class="qingmei-c-badge">{format!("AI {} 考点", item.ai_knowledge_count)}</span>
                                                                    })}
                                                                    {item.is_learned.then(|| view! {
                                                                        <span class="qingmei-c-badge qingmei-c-badge-emerald">"已学"</span>
                                                                    })}
                                                                </div>
                                                            </div>
                                                        </A>
                                                    }
                                                })
                                                .collect_view()}
                                        </div>
                                    }
                                        .into_any()
                                }
                            }

                            SideTab::AiSummary => {
                                if loading_ai.get() {
                                    view! { <div class="qingmei-c-loading">"正在加载 AI 课程总结..."</div> }.into_any()
                                } else if let Some(summary) = ai_summary.get() {
                                    let lid = lesson_id.get();
                                    let outline_html = summary.outline_html.as_deref().map(sanitize_rich_html);
                                    view! {
                                        <div class="qingmei-c-stack">
                                            {summary.summary_text.map(|txt| view! {
                                                <div class="qingmei-c-card" style="padding:12px;">
                                                    <div style="font-weight:600; margin-bottom:6px;">"AI 课堂提要"</div>
                                                    <div class="qingmei-course-meta" style="line-height:1.6;">{txt}</div>
                                                </div>
                                            })}
                                            {outline_html.map(|html| view! {
                                                <div class="qingmei-richtext-body" inner_html=html></div>
                                            })}
                                            <div style="font-weight:600; font-size:13px;">
                                                {format!("知识点时间轴（{} 个，点击跳转）", summary.knowledge_nodes.len())}
                                            </div>
                                            {if summary.knowledge_nodes.is_empty() {
                                                view! { <div class="qingmei-course-meta">"暂无 AI 时间轴标记点。"</div> }.into_any()
                                            } else {
                                                view! {
                                                    <div class="qingmei-c-stack">
                                                        {summary.knowledge_nodes
                                                            .into_iter()
                                                            .map(|node| {
                                                                let lid_seek = lid.clone();
                                                                let start = node.start_secs;
                                                                view! {
                                                                    <button
                                                                        type="button"
                                                                        class="qingmei-ai-node-btn"
                                                                        on:click=move |_| {
                                                                            seek_lesson_player(&lid_seek, start as f64);
                                                                            current_pos.set(start as f64);
                                                                        }
                                                                    >
                                                                        <div class="qingmei-c-between">
                                                                            <span style="font-weight:600; font-size:13px;">{node.title}</span>
                                                                            <span class="qingmei-c-badge">{format_duration(start)}</span>
                                                                        </div>
                                                                        {node.summary.map(|s| view! {
                                                                            <span class="qingmei-course-meta">{s}</span>
                                                                        })}
                                                                    </button>
                                                                }
                                                            })
                                                            .collect_view()}
                                                    </div>
                                                }.into_any()
                                            }}
                                        </div>
                                    }
                                        .into_any()
                                } else {
                                    view! {
                                        <div class="qingmei-c-empty">"当前课时暂无 AI 课程总结数据。"</div>
                                    }
                                        .into_any()
                                }
                            }

                            SideTab::Note => {
                                view! {
                                    <div class="qingmei-c-stack">
                                        <div class="qingmei-c-between">
                                            <span class="qingmei-c-badge qingmei-c-badge-emerald">"课程笔记（独立于题库笔记）"</span>
                                            <button
                                                type="button"
                                                class="qingmei-c-btn-ghost"
                                                on:click=move |_| {
                                                    let stamp = format_duration(current_pos.get_untracked().max(0.0) as u64);
                                                    note_draft.update(|s| {
                                                        if !s.is_empty() && !s.ends_with('\n') {
                                                            s.push('\n');
                                                        }
                                                        s.push_str(&format!("[{stamp}] "));
                                                    });
                                                }
                                            >
                                                "+ 插入当前时间点"
                                            </button>
                                        </div>
                                        <textarea
                                            class="qingmei-c-textarea"
                                            rows="9"
                                            placeholder="记录本节课程重点、老师口诀与疑难点..."
                                            prop:value=move || note_draft.get()
                                            on:input=move |ev| note_draft.set(event_target_value(&ev))
                                        ></textarea>
                                        <div class="qingmei-c-between">
                                            <span class="qingmei-course-meta">
                                                {move || note_status.get().unwrap_or_else(|| {
                                                    existing_note
                                                        .get()
                                                        .map(|n| format!("上次保存：{}", n.updated_at))
                                                        .unwrap_or_else(|| "自动绑定至当前课程与课时".to_string())
                                                })}
                                            </span>
                                            <button
                                                type="button"
                                                class="qingmei-c-btn-primary"
                                                disabled=move || saving_note.get()
                                                on:click=handle_save_note
                                            >
                                                {move || if saving_note.get() { "保存中..." } else { "保存课程笔记" }}
                                            </button>
                                        </div>
                                        <A href="/course-notes" attr:class="qingmei-c-btn-ghost">"查看全部课程笔记 →"</A>
                                    </div>
                                }
                                    .into_any()
                            }

                            SideTab::Wares => {
                                let list = wares.get();
                                if list.is_empty() {
                                    view! { <div class="qingmei-c-empty">"当前课时暂无配套讲义资料。"</div> }.into_any()
                                } else {
                                    view! {
                                        <div class="qingmei-c-stack">
                                            {list
                                                .into_iter()
                                                .map(|ware| {
                                                    let w_clone = ware.clone();
                                                    let wid = ware.id.clone();
                                                    let wid_disabled = wid.clone();
                                                    let cached = ware.local_cached_path.clone();
                                                    view! {
                                                        <div class="qingmei-c-card" style="padding:12px;">
                                                            <div style="font-weight:600; font-size:13px; margin-bottom:4px;">{ware.title}</div>
                                                            <div class="qingmei-c-row qingmei-course-meta" style="margin-bottom:8px;">
                                                                {ware.file_type.map(|ft| view! { <span class="qingmei-c-badge">{ft}</span> })}
                                                                {ware.file_size_bytes.map(|sz| view! { <span>{format_file_size(sz)}</span> })}
                                                            </div>
                                                            {if let Some(path) = cached {
                                                                view! {
                                                                    <div class="qingmei-c-badge qingmei-c-badge-emerald" style="max-width:100%; overflow:hidden; text-overflow:ellipsis;">
                                                                        "已离线缓存：" {path}
                                                                    </div>
                                                                }.into_any()
                                                            } else {
                                                                view! {
                                                                    <button
                                                                        type="button"
                                                                        class="qingmei-c-btn-primary"
                                                                        disabled=move || caching_ware_id.get().as_deref() == Some(wid_disabled.as_str())
                                                                        on:click=move |_| handle_cache_ware(w_clone.clone())
                                                                    >
                                                                        {move || {
                                                                            if caching_ware_id.get().as_deref() == Some(wid.as_str()) {
                                                                                "缓存中..."
                                                                            } else {
                                                                                "缓存讲义 PDF"
                                                                            }
                                                                        }}
                                                                    </button>
                                                                }.into_any()
                                                            }}
                                                        </div>
                                                    }
                                                })
                                                .collect_view()}
                                        </div>
                                    }
                                        .into_any()
                                }
                            }

                            SideTab::Rank => {
                                view! {
                                    <div class="qingmei-c-stack">
                                        <div class="qingmei-c-chip-bar" style="margin-bottom: 4px;">
                                            {[
                                                (RankPeriod::Daily, "日榜"),
                                                (RankPeriod::Weekly, "周榜"),
                                                (RankPeriod::Monthly, "月榜"),
                                                (RankPeriod::Total, "总榜"),
                                            ]
                                                .into_iter()
                                                .map(|(p, label)| {
                                                    view! {
                                                        <button
                                                            type="button"
                                                            class=move || {
                                                                if rank_period.get() == p {
                                                                    "qingmei-c-chip active"
                                                                } else {
                                                                    "qingmei-c-chip"
                                                                }
                                                            }
                                                            on:click=move |_| rank_period.set(p)
                                                        >
                                                            {label}
                                                        </button>
                                                    }
                                                })
                                                .collect_view()}
                                        </div>

                                        {move || {
                                            if loading_rank.get() {
                                                view! { <div class="qingmei-c-loading">"正在加载播放榜单..."</div> }.into_any()
                                            } else if let Some(board) = rank_board.get() {
                                                view! {
                                                    <div class="qingmei-c-stack">
                                                        {board.my_rank.map(|me| view! {
                                                            <div class="qingmei-rank-row is-me">
                                                                <div>
                                                                    <strong>{format!("我的排名 #{}", me.rank)}</strong>
                                                                    <div class="qingmei-course-meta">{me.nickname}</div>
                                                                </div>
                                                                <span class="qingmei-c-badge qingmei-c-badge-emerald">
                                                                    {format_study_duration(me.duration_secs)}
                                                                </span>
                                                            </div>
                                                        })}

                                                        {if board.entries.is_empty() {
                                                            view! { <div class="qingmei-c-empty">"当前周期暂无榜单数据。"</div> }.into_any()
                                                        } else {
                                                            view! {
                                                                <div class="qingmei-c-stack">
                                                                    {board.entries
                                                                        .into_iter()
                                                                        .map(|entry| {
                                                                            let cls = if entry.is_me {
                                                                                "qingmei-rank-row is-me"
                                                                            } else {
                                                                                "qingmei-rank-row"
                                                                            };
                                                                            view! {
                                                                                <div class=cls>
                                                                                    <div class="qingmei-c-row">
                                                                                        <span class="qingmei-c-badge">{format!("#{}", entry.rank)}</span>
                                                                                        <span style="font-size:13px; font-weight:500;">{entry.nickname}</span>
                                                                                    </div>
                                                                                    <span class="qingmei-course-meta">{format_study_duration(entry.duration_secs)}</span>
                                                                                </div>
                                                                            }
                                                                        })
                                                                        .collect_view()}
                                                                </div>
                                                            }.into_any()
                                                        }}
                                                    </div>
                                                }.into_any()
                                            } else {
                                                view! { <div class="qingmei-c-empty">"暂无榜单信息。"</div> }.into_any()
                                            }
                                        }}
                                    </div>
                                }
                                    .into_any()
                            }
                        }}
                    </div>
                </aside>
            </div>
        </section>
    }
}

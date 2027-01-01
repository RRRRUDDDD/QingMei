//! Personal Question Bank (`/personal-bank`):
//! - 4 Tabs:
//!   1. Wrong Book (with 4-tier removal rule selector: Never / Correct 1x / 2x / 3x via `ipc::pb_set_wrong_removal_rule`)
//!   2. Favorites
//!   3. Question Notes (1000-char counter, explicitly distinct from Course Notes)
//!   4. Practice History (exam-aware sub-tabs: Chapter / Paper / AfterClass / SubjectPastExam / SelectedCase / Objective / Subjective)
//! - Single-Question Review Modal showing site accuracy, top wrong option, rich-text explanation,
//!   考点 tags, note editor (`ipc::pb_save_note`), teacher video explanation (`ipc::pb_teacher_video_sign` + `TcPlayerView`),
//!   and local Markdown / HTML print export (`ipc::pb_export_notes_or_wrong`).

use leptos::prelude::*;
use leptos::task::spawn_local;
use leptos_router::components::A;
use qingmei_shared::{
    BusinessType, ExportFormat, ExportQuestionsRequest, ExportQuestionsResult, LessonPlayInfo,
    PersonalBankGroupMode, PersonalBankGroupNode, PersonalBankSection, PersonalBankStats,
    PracticeHistoryItem, PracticeHistoryTab, QuestionItem, SaveQuestionNoteRequest,
    TeacherVideoSignRequest, WrongRemovalRule,
};

use crate::components::common::{Modal, RichText};
use crate::components::tcplayer::TcPlayerView;
use crate::ipc;
use crate::pages::question::teacher_sign_to_play_info;
use crate::state::AppContext;

#[derive(Clone, Copy, PartialEq, Eq)]
enum PersonalTab {
    Wrong,
    Favorite,
    Note,
    History,
}

fn removal_rule_label(rule: WrongRemovalRule) -> &'static str {
    match rule {
        WrongRemovalRule::Never => "不自动移除",
        WrongRemovalRule::CorrectOnce => "做对 1 次移除",
        WrongRemovalRule::CorrectTwice => "连续做对 2 次移除",
        WrongRemovalRule::CorrectThreeTimes => "连续做对 3 次移除",
    }
}

fn history_tabs_for(biz: BusinessType) -> Vec<(PracticeHistoryTab, &'static str)> {
    match biz {
        BusinessType::Fakao => vec![
            (PracticeHistoryTab::All, "全部"),
            (PracticeHistoryTab::Chapter, "章节/知识网"),
            (PracticeHistoryTab::Paper, "历年真题/试卷"),
            (PracticeHistoryTab::AfterClass, "课后练习"),
            (PracticeHistoryTab::SubjectPastExam, "分科真题"),
            (PracticeHistoryTab::SelectedCase, "精选案例"),
        ],
        BusinessType::Fashuo => vec![
            (PracticeHistoryTab::All, "全部"),
            (PracticeHistoryTab::Objective, "客观题"),
            (PracticeHistoryTab::Subjective, "主观题"),
            (PracticeHistoryTab::Chapter, "章节练习"),
            (PracticeHistoryTab::Paper, "历年真题"),
            (PracticeHistoryTab::AfterClass, "课后练习"),
        ],
    }
}

#[component]
pub fn PersonalBankPage() -> impl IntoView {
    let ctx = expect_context::<AppContext>();

    let active_tab = RwSignal::new(PersonalTab::Wrong);
    let group_mode = RwSignal::new(PersonalBankGroupMode::ByKnowledgePoint);
    let history_tab = RwSignal::new(PracticeHistoryTab::All);

    let stats = RwSignal::new(PersonalBankStats::default());
    let wrong_rule = RwSignal::new(WrongRemovalRule::Never);
    let groups = RwSignal::new(Vec::<PersonalBankGroupNode>::new());
    let selected_group_id = RwSignal::new(String::new());
    let selected_group_name = RwSignal::new(String::new());

    let questions = RwSignal::new(Vec::<QuestionItem>::new());
    let q_page = RwSignal::new(1u32);
    let q_has_more = RwSignal::new(false);
    let loading_questions = RwSignal::new(false);

    let history_items = RwSignal::new(Vec::<PracticeHistoryItem>::new());
    let history_page = RwSignal::new(1u32);
    let history_has_more = RwSignal::new(false);
    let loading_history = RwSignal::new(false);

    // Single-Question Review Modal
    let review_modal_open = RwSignal::new(false);
    let active_question = RwSignal::new(Option::<QuestionItem>::None);
    let note_draft = RwSignal::new(String::new());
    let saving_note = RwSignal::new(false);
    let video_play_info = RwSignal::new(Option::<LessonPlayInfo>::None);
    let video_loading = RwSignal::new(false);
    let video_audio_only = RwSignal::new(false);

    // Local Export Modal
    let export_modal_open = RwSignal::new(false);
    let export_result = RwSignal::new(Option::<ExportQuestionsResult>::None);
    let exporting = RwSignal::new(false);

    // Request generation counters
    let stats_seq = RwSignal::new(0u64);
    let groups_seq = RwSignal::new(0u64);
    let questions_seq = RwSignal::new(0u64);
    let history_seq = RwSignal::new(0u64);
    let video_seq = RwSignal::new(0u64);

    // Load stats when business type changes
    Effect::new(move |_| {
        let biz = ctx.business_type.get();
        history_tab.set(PracticeHistoryTab::All);
        let seq = crate::utils::next_req_seq(stats_seq);
        spawn_local(async move {
            if let Ok(st) = ipc::pb_stats(biz).await {
                if crate::utils::is_current_req(stats_seq, seq) {
                    let _ = wrong_rule.try_set(st.wrong_removal_rule);
                    let _ = stats.try_set(st);
                }
            }
        });
    });

    // Load group tree when section or group mode changes
    Effect::new(move |_| {
        let biz = ctx.business_type.get();
        let tab = active_tab.get();
        let mode = group_mode.get();
        let section = match tab {
            PersonalTab::Wrong => PersonalBankSection::Wrong,
            PersonalTab::Favorite => PersonalBankSection::Favorite,
            PersonalTab::Note => PersonalBankSection::Note,
            PersonalTab::History => return,
        };
        let seq = crate::utils::next_req_seq(groups_seq);
        selected_group_id.set(String::new());
        selected_group_name.set(String::new());
        questions.set(Vec::new());
        spawn_local(async move {
            if let Ok(nodes) = ipc::pb_list_by_knowledge(biz, section, mode).await {
                if !crate::utils::is_current_req(groups_seq, seq) {
                    return;
                }
                if let Some(first) = nodes.first() {
                    let _ = selected_group_id.try_set(first.id.clone());
                    let _ = selected_group_name.try_set(first.name.clone());
                }
                let _ = groups.try_set(nodes);
            }
        });
    });

    // Load questions for selected group
    let load_group_questions = move |group_id: String, page: u32| {
        if group_id.is_empty() {
            return;
        }
        let biz = ctx.business_type.get_untracked();
        let section = match active_tab.get_untracked() {
            PersonalTab::Wrong => PersonalBankSection::Wrong,
            PersonalTab::Favorite => PersonalBankSection::Favorite,
            PersonalTab::Note => PersonalBankSection::Note,
            PersonalTab::History => return,
        };
        let seq = crate::utils::next_req_seq(questions_seq);
        q_page.set(page);
        loading_questions.set(true);
        spawn_local(async move {
            if let Ok(res) = ipc::pb_detail_by_knowledge(biz, section, group_id, page, 20).await {
                if !crate::utils::is_current_req(questions_seq, seq) {
                    return;
                }
                let _ = q_has_more.try_set(res.has_more);
                let _ = questions.try_set(res.records);
            }
            if crate::utils::is_current_req(questions_seq, seq) {
                let _ = loading_questions.try_set(false);
            }
        });
    };

    Effect::new(move |_| {
        let gid = selected_group_id.get();
        if !gid.is_empty() {
            load_group_questions(gid, 1);
        }
    });

    // Load Practice History when History tab or sub-tab changes
    Effect::new(move |_| {
        let biz = ctx.business_type.get();
        let htab = history_tab.get();
        if active_tab.get() != PersonalTab::History {
            return;
        }
        let p = history_page.get();
        let seq = crate::utils::next_req_seq(history_seq);
        loading_history.set(true);
        spawn_local(async move {
            if let Ok(res) = ipc::pb_practice_history(biz, htab, p, 20).await {
                if !crate::utils::is_current_req(history_seq, seq) {
                    return;
                }
                let _ = history_has_more.try_set(res.has_more);
                let _ = history_items.try_set(res.records);
            }
            if crate::utils::is_current_req(history_seq, seq) {
                let _ = loading_history.try_set(false);
            }
        });
    });

    let on_change_removal_rule = move |rule: WrongRemovalRule| {
        let biz = ctx.business_type.get_untracked();
        wrong_rule.set(rule);
        spawn_local(async move {
            match ipc::pb_set_wrong_removal_rule(biz, rule).await {
                Ok(()) => ctx.notify(format!(
                    "错题自动移除规则已更新：{}",
                    removal_rule_label(rule)
                )),
                Err(err) => ctx.notify(format!("设置错题移除规则失败：{}", err.message)),
            }
        });
    };

    let open_review = move |q: QuestionItem| {
        note_draft.set(q.note_content.clone().unwrap_or_default());
        video_play_info.set(None);
        active_question.set(Some(q));
        review_modal_open.set(true);
    };

    let on_save_note = move |_| {
        let Some(q) = active_question.get_untracked() else {
            return;
        };
        let content = note_draft.get_untracked();
        let req = SaveQuestionNoteRequest {
            question_id: q.id.clone(),
            content: content.clone(),
        };
        if !req.is_valid_len() {
            ctx.notify("题库笔记最多支持 1000 字，请精简后再保存");
            return;
        }
        saving_note.set(true);
        let qid = q.id;
        spawn_local(async move {
            match ipc::pb_save_note(req).await {
                Ok(saved) => {
                    questions.update(|list| {
                        if let Some(item) = list.iter_mut().find(|it| it.id == qid) {
                            item.note_content = Some(saved.content.clone());
                        }
                    });
                    active_question.update(|opt| {
                        if let Some(item) = opt {
                            item.note_content = Some(saved.content.clone());
                        }
                    });
                    ctx.notify("题库笔记已保存");
                }
                Err(err) => ctx.notify(format!("保存题库笔记失败：{}", err.message)),
            }
            saving_note.set(false);
        });
    };

    let on_load_teacher_video = move |_| {
        let Some(q) = active_question.get_untracked() else {
            return;
        };
        let qid = q.id.clone();
        let vid = q.video_id.unwrap_or_else(|| q.id.clone());
        let seq = crate::utils::next_req_seq(video_seq);
        video_loading.set(true);
        spawn_local(async move {
            let req = TeacherVideoSignRequest {
                question_id: qid.clone(),
                video_id: vid,
            };
            match ipc::pb_teacher_video_sign(req).await {
                Ok(sign) => {
                    if crate::utils::is_current_req(video_seq, seq) {
                        let _ = video_play_info.try_set(Some(teacher_sign_to_play_info(qid, sign)));
                    }
                }
                Err(err) => ctx.notify(format!("获取名师视频解析失败：{}", err.message)),
            }
            if crate::utils::is_current_req(video_seq, seq) {
                let _ = video_loading.try_set(false);
            }
        });
    };

    let on_export = move |format: ExportFormat| {
        let ids: Vec<String> = questions
            .get_untracked()
            .iter()
            .map(|q| q.id.clone())
            .collect();
        if ids.is_empty() {
            ctx.notify("当前分组下没有可导出的题目");
            return;
        }
        let title = {
            let gname = selected_group_name.get_untracked();
            if gname.is_empty() {
                "竹马个人题库导出".to_string()
            } else {
                format!("竹马题库导出 - {gname}")
            }
        };
        exporting.set(true);
        spawn_local(async move {
            let req = ExportQuestionsRequest {
                title,
                question_ids: ids,
                include_analysis: true,
                include_notes: true,
                format,
            };
            match ipc::pb_export_notes_or_wrong(req).await {
                Ok(res) => {
                    export_result.set(Some(res));
                    export_modal_open.set(true);
                }
                Err(err) => ctx.notify(format!("导出失败：{}", err.message)),
            }
            exporting.set(false);
        });
    };

    view! {
        <section class="qingmei-page">
            <div class="qingmei-page-header">
                <div>
                    <h1 class="qingmei-page-title">"我的题库与复习中心"</h1>
                    <p class="qingmei-page-subtitle">
                        "错题本（含 4 档自动移除规则）、收藏、题库笔记（1000 字，独立于课程笔记）与做题历史。"
                    </p>
                </div>
                <div class="qingmei-row">
                    <button
                        type="button"
                        class="qingmei-btn qingmei-btn--sm"
                        disabled=move || exporting.get()
                        on:click=move |_| on_export(ExportFormat::Markdown)
                    >
                        "导出 Markdown"
                    </button>
                    <button
                        type="button"
                        class="qingmei-btn qingmei-btn--sm qingmei-btn--soft"
                        disabled=move || exporting.get()
                        on:click=move |_| on_export(ExportFormat::Html)
                    >
                        "导出 HTML 打印版"
                    </button>
                </div>
            </div>

            // 4-Stat Summary Cards
            <div class="qingmei-grid-4">
                <div class="qingmei-stat-card">
                    <span class="qingmei-stat-label">"错题数"</span>
                    <span class="qingmei-stat-value">{move || stats.get().wrong_count}</span>
                </div>
                <div class="qingmei-stat-card">
                    <span class="qingmei-stat-label">"收藏数"</span>
                    <span class="qingmei-stat-value">{move || stats.get().favorite_count}</span>
                </div>
                <div class="qingmei-stat-card">
                    <span class="qingmei-stat-label">"题库笔记"</span>
                    <span class="qingmei-stat-value">{move || stats.get().note_count}</span>
                </div>
                <div class="qingmei-stat-card">
                    <span class="qingmei-stat-label">"累计做题 / 正确率"</span>
                    <span class="qingmei-stat-value" style="font-size:20px;">
                        {move || format!("{} 题 · {:.1}%", stats.get().total_done_count, stats.get().accuracy_rate)}
                    </span>
                </div>
            </div>

            // Main Tabs
            <div class="qingmei-tabs">
                <button
                    type="button"
                    class=move || if active_tab.get() == PersonalTab::Wrong { "qingmei-tab qingmei-tab--active" } else { "qingmei-tab" }
                    on:click=move |_| active_tab.set(PersonalTab::Wrong)
                >
                    "错题本"
                </button>
                <button
                    type="button"
                    class=move || if active_tab.get() == PersonalTab::Favorite { "qingmei-tab qingmei-tab--active" } else { "qingmei-tab" }
                    on:click=move |_| active_tab.set(PersonalTab::Favorite)
                >
                    "我的收藏"
                </button>
                <button
                    type="button"
                    class=move || if active_tab.get() == PersonalTab::Note { "qingmei-tab qingmei-tab--active" } else { "qingmei-tab" }
                    on:click=move |_| active_tab.set(PersonalTab::Note)
                >
                    "题库笔记（1000字）"
                </button>
                <button
                    type="button"
                    class=move || if active_tab.get() == PersonalTab::History { "qingmei-tab qingmei-tab--active" } else { "qingmei-tab" }
                    on:click=move |_| active_tab.set(PersonalTab::History)
                >
                    "做题历史"
                </button>
            </div>

            // Wrong Removal 4-tier rule bar
            <Show when=move || active_tab.get() == PersonalTab::Wrong>
                <div class="qingmei-card qingmei-row-between" style="padding:12px 16px;">
                    <span style="font-size:13.5px;font-weight:600;">"错题自动移除规则："</span>
                    <div class="qingmei-chip-bar">
                        {[
                            WrongRemovalRule::Never,
                            WrongRemovalRule::CorrectOnce,
                            WrongRemovalRule::CorrectTwice,
                            WrongRemovalRule::CorrectThreeTimes,
                        ]
                            .into_iter()
                            .map(|rule| {
                                view! {
                                    <button
                                        type="button"
                                        class=move || if wrong_rule.get() == rule { "qingmei-chip qingmei-chip--active" } else { "qingmei-chip" }
                                        on:click=move |_| on_change_removal_rule(rule)
                                    >
                                        {removal_rule_label(rule)}
                                    </button>
                                }
                            })
                            .collect_view()}
                    </div>
                </div>
            </Show>

            <Show when=move || active_tab.get() == PersonalTab::Note>
                <div class="qingmei-alert qingmei-alert--info qingmei-row-between">
                    <span>"此处为「题库笔记」（绑定具体题目，单题上限 1000 字），与「课程笔记」相互独立。"</span>
                    <A href="/course-notes" attr:class="qingmei-btn qingmei-btn--sm">"查看课程笔记 →"</A>
                </div>
            </Show>

            // Wrong / Favorite / Note Grouped Layout
            <Show when=move || active_tab.get() != PersonalTab::History>
                <div class="qingmei-grid-2" style="grid-template-columns: minmax(220px, 310px) minmax(0, 1fr);">
                    // Left: Group Tree
                    <div class="qingmei-card qingmei-stack">
                        <div class="qingmei-row-between">
                            <strong>"分组视图"</strong>
                            <div class="qingmei-row" style="gap:4px;">
                                <button
                                    type="button"
                                    class=move || if group_mode.get() == PersonalBankGroupMode::ByKnowledgePoint { "qingmei-btn qingmei-btn--sm qingmei-btn--primary" } else { "qingmei-btn qingmei-btn--sm" }
                                    on:click=move |_| group_mode.set(PersonalBankGroupMode::ByKnowledgePoint)
                                >
                                    "按知识点"
                                </button>
                                <button
                                    type="button"
                                    class=move || if group_mode.get() == PersonalBankGroupMode::ByPaper { "qingmei-btn qingmei-btn--sm qingmei-btn--primary" } else { "qingmei-btn qingmei-btn--sm" }
                                    on:click=move |_| group_mode.set(PersonalBankGroupMode::ByPaper)
                                >
                                    "按试卷"
                                </button>
                            </div>
                        </div>

                        <Show
                            when=move || !groups.get().is_empty()
                            fallback=|| view! { <div class="qingmei-empty">"当前分类暂无记录"</div> }
                        >
                            <div class="qingmei-stack" style="gap:6px;">
                                <For
                                    each=move || groups.get()
                                    key=|g| (g.id.clone(), g.name.clone(), g.count)
                                    children=move |node| {
                                        let gid = node.id.clone();
                                        let gid_chk = node.id.clone();
                                        let gname = node.name.clone();
                                        view! {
                                            <button
                                                type="button"
                                                class=move || {
                                                    if selected_group_id.get() == gid_chk {
                                                        "qingmei-nav-link qingmei-nav-link--active"
                                                    } else {
                                                        "qingmei-nav-link"
                                                    }
                                                }
                                                style="justify-content:space-between;width:100%;border:1px solid var(--border);"
                                                on:click=move |_| {
                                                    selected_group_id.set(gid.clone());
                                                    selected_group_name.set(gname.clone());
                                                }
                                            >
                                                <span style="overflow:hidden;text-overflow:ellipsis;">{node.name}</span>
                                                <span class="qingmei-badge">{node.count}</span>
                                            </button>
                                        }
                                    }
                                />
                            </div>
                        </Show>
                    </div>

                    // Right: Question List
                    <div class="qingmei-card qingmei-stack">
                        <div class="qingmei-row-between">
                            <strong>
                                {move || {
                                    let n = selected_group_name.get();
                                    if n.is_empty() { "题目列表".to_string() } else { n }
                                }}
                            </strong>
                            <span class="qingmei-badge">{move || format!("本页 {} 题", questions.get().len())}</span>
                        </div>

                        <Show
                            when=move || !loading_questions.get()
                            fallback=|| view! { <div class="qingmei-empty">"正在加载题目列表..."</div> }
                        >
                            <Show
                                when=move || !questions.get().is_empty()
                                fallback=|| view! { <div class="qingmei-empty">"请选择左侧知识点或试卷查看题目详情"</div> }
                            >
                                <For
                                    each=move || questions.get()
                                    key=|q| (q.id.clone(), q.note_content.clone(), q.user_answer.clone())
                                    children=move |q| {
                                        let q_review = q.clone();
                                        let stem_sig = Signal::derive(move || q.stem_html.clone());
                                        view! {
                                            <div class="qingmei-tree-node" style="padding:14px;">
                                                <div class="qingmei-row-between" style="margin-bottom:8px;">
                                                    <div class="qingmei-row">
                                                        {q.year.clone().map(|y| view! { <span class="qingmei-badge">{y}</span> })}
                                                        {q.global_accuracy.map(|acc| view! {
                                                            <span class="qingmei-badge qingmei-badge--info">{format!("全站正确率 {:.0}%", acc)}</span>
                                                        })}
                                                        {q.most_wrong_option.clone().map(|opt| view! {
                                                            <span class="qingmei-badge qingmei-badge--danger">{format!("易错项 {opt}")}</span>
                                                        })}
                                                        {if q.has_video_analysis {
                                                            view! { <span class="qingmei-badge qingmei-badge--accent">"名师视频"</span> }.into_any()
                                                        } else {
                                                            ().into_any()
                                                        }}
                                                    </div>
                                                    <button
                                                        type="button"
                                                        class="qingmei-btn qingmei-btn--sm qingmei-btn--primary"
                                                        on:click=move |_| open_review(q_review.clone())
                                                    >
                                                        "单题精析 / 笔记"
                                                    </button>
                                                </div>
                                                <RichText html=stem_sig />
                                                {q.note_content.clone().filter(|n| !n.is_empty()).map(|note| {
                                                    view! {
                                                        <div class="qingmei-alert" style="margin-top:8px;padding:8px 10px;">
                                                            <strong>"我的笔记："</strong> {note}
                                                        </div>
                                                    }
                                                })}
                                            </div>
                                        }
                                    }
                                />

                                <div class="qingmei-row-between">
                                    <button
                                        type="button"
                                        class="qingmei-btn qingmei-btn--sm"
                                        disabled=move || q_page.get() <= 1
                                        on:click=move |_| load_group_questions(selected_group_id.get_untracked(), q_page.get_untracked().saturating_sub(1))
                                    >
                                        "← 上一页"
                                    </button>
                                    <span style="font-size:13px;">{move || format!("第 {} 页", q_page.get())}</span>
                                    <button
                                        type="button"
                                        class="qingmei-btn qingmei-btn--sm"
                                        disabled=move || !q_has_more.get()
                                        on:click=move |_| load_group_questions(selected_group_id.get_untracked(), q_page.get_untracked() + 1)
                                    >
                                        "下一页 →"
                                    </button>
                                </div>
                            </Show>
                        </Show>
                    </div>
                </div>
            </Show>

            // Practice History Tab
            <Show when=move || active_tab.get() == PersonalTab::History>
                <div class="qingmei-card qingmei-stack">
                    <div class="qingmei-chip-bar">
                        {move || {
                            history_tabs_for(ctx.business_type.get())
                                .into_iter()
                                .map(|(ht, lbl)| {
                                    view! {
                                        <button
                                            type="button"
                                            class=move || if history_tab.get() == ht { "qingmei-chip qingmei-chip--active" } else { "qingmei-chip" }
                                            on:click=move |_| {
                                                history_tab.set(ht);
                                                history_page.set(1);
                                            }
                                        >
                                            {lbl}
                                        </button>
                                    }
                                })
                                .collect_view()
                        }}
                    </div>

                    <Show
                        when=move || !loading_history.get()
                        fallback=|| view! { <div class="qingmei-empty">"正在加载做题历史..."</div> }
                    >
                        <Show
                            when=move || !history_items.get().is_empty()
                            fallback=|| view! { <div class="qingmei-empty">"当前分类暂无做题历史"</div> }
                        >
                            <div class="qingmei-stack" style="gap:8px;">
                                <For
                                    each=move || history_items.get()
                                    key=|h| (h.record_id.clone(), h.done_count, h.is_finished, h.updated_at.clone())
                                    children=move |item| {
                                        let href = format!("/exercise/{}", item.paper_id);
                                        view! {
                                            <div class="qingmei-tree-row" style="border:1px solid var(--border);border-radius:var(--radius-sm);">
                                                <div>
                                                    <div style="font-weight:700;">{item.title}</div>
                                                    <div style="font-size:12.5px;color:var(--text-muted);">
                                                        {format!("进度 {}/{} 题 · 答对 {} 题", item.done_count, item.total_count, item.correct_count)}
                                                        {item.accuracy.map(|a| format!(" · 正确率 {:.1}%", a)).unwrap_or_default()}
                                                        {" · "}
                                                        {item.updated_at}
                                                    </div>
                                                </div>
                                                <div class="qingmei-row">
                                                    <span class=if item.is_finished { "qingmei-badge qingmei-badge--success" } else { "qingmei-badge qingmei-badge--warning" }>
                                                        {if item.is_finished { "已完成" } else { "未交卷" }}
                                                    </span>
                                                    <A href=href attr:class="qingmei-btn qingmei-btn--sm qingmei-btn--primary">
                                                        {if item.is_finished { "重做 / 复盘" } else { "继续作答" }}
                                                    </A>
                                                </div>
                                            </div>
                                        }
                                    }
                                />
                            </div>

                            <div class="qingmei-row-between">
                                <button
                                    type="button"
                                    class="qingmei-btn qingmei-btn--sm"
                                    disabled=move || history_page.get() <= 1
                                    on:click=move |_| history_page.update(|p| *p = p.saturating_sub(1))
                                >
                                    "← 上一页"
                                </button>
                                <span>{move || format!("第 {} 页", history_page.get())}</span>
                                <button
                                    type="button"
                                    class="qingmei-btn qingmei-btn--sm"
                                    disabled=move || !history_has_more.get()
                                    on:click=move |_| history_page.update(|p| *p += 1)
                                >
                                    "下一页 →"
                                </button>
                            </div>
                        </Show>
                    </Show>
                </div>
            </Show>

            // Single-Question Review Modal
            <Modal open=review_modal_open title="单题深度复盘 · 题库笔记与名师视频" wide=true>
                {move || {
                    let Some(q) = active_question.get() else {
                        return view! { <div class="qingmei-empty">"未选择题目"</div> }.into_any();
                    };
                    let stem_sig = Signal::derive({
                        let s = q.stem_html.clone();
                        move || s.clone()
                    });
                    let analysis_sig = Signal::derive({
                        let a = q.analysis_html.clone().unwrap_or_else(|| "暂无文字解析".to_string());
                        move || a.clone()
                    });
                    let char_len = move || note_draft.get().chars().count();
                    let over_limit = move || char_len() > SaveQuestionNoteRequest::MAX_NOTE_CHARS;

                    view! {
                        <div class="qingmei-stack">
                            // Metadata & Global Accuracy / Top Wrong Option
                            <div class="qingmei-row">
                                {q.global_accuracy.map(|acc| view! {
                                    <span class="qingmei-badge qingmei-badge--info">{format!("全站正确率：{:.1}%", acc)}</span>
                                })}
                                {q.most_wrong_option.clone().map(|opt| view! {
                                    <span class="qingmei-badge qingmei-badge--danger">{format!("全站易错项：{opt}")}</span>
                                })}
                                {q.correct_answer.clone().map(|ans| view! {
                                    <span class="qingmei-badge qingmei-badge--success">{format!("正确答案：{ans}")}</span>
                                })}
                                {q.user_answer.clone().map(|ua| view! {
                                    <span class="qingmei-badge">{format!("我的作答：{ua}")}</span>
                                })}
                            </div>

                            <div class="qingmei-card">
                                <RichText html=stem_sig />
                                <div style="margin-top:12px;">
                                    {q.options
                                        .iter()
                                        .map(|opt| {
                                            let opt_sig = Signal::derive({
                                                let h = opt.content_html.clone();
                                                move || h.clone()
                                            });
                                            view! {
                                                <div class="qingmei-row" style="align-items:flex-start;margin-bottom:6px;">
                                                    <strong>{format!("{}.", opt.key)}</strong>
                                                    <RichText html=opt_sig />
                                                </div>
                                            }
                                        })
                                        .collect_view()}
                                </div>
                            </div>

                            // Knowledge Point Tags & Rich Text Explanation
                            <div class="qingmei-card qingmei-stack" style="background:var(--bg-subtle);">
                                <strong>"文字解析与考点标签"</strong>
                                {if !q.knowledge_points.is_empty() {
                                    view! {
                                        <div class="qingmei-chip-bar">
                                            {q.knowledge_points
                                                .iter()
                                                .map(|kp| view! { <span class="qingmei-badge qingmei-badge--accent">{kp.clone()}</span> })
                                                .collect_view()}
                                        </div>
                                    }.into_any()
                                } else {
                                    ().into_any()
                                }}
                                <RichText html=analysis_sig />
                            </div>

                            // Teacher Video Explanation (`pb_teacher_video_sign` + `TcPlayerView`)
                            <Show when=move || q.has_video_analysis>
                                <div class="qingmei-card qingmei-stack">
                                    <div class="qingmei-row-between">
                                        <strong>"名师视频解析（腾讯云点播正版播放）"</strong>
                                        <button
                                            type="button"
                                            class="qingmei-btn qingmei-btn--sm qingmei-btn--primary"
                                            disabled=move || video_loading.get()
                                            on:click=on_load_teacher_video
                                        >
                                            {move || if video_loading.get() { "签名获取中..." } else { "▶ 播放名师视频解析" }}
                                        </button>
                                    </div>
                                    {move || {
                                        video_play_info.get().map(|info| {
                                            let on_prog = Callback::new(move |_s: f64| {});
                                            view! {
                                                <TcPlayerView
                                                    play_info=info
                                                    audio_only=video_audio_only
                                                    on_progress=on_prog
                                                />
                                            }
                                        })
                                    }}
                                </div>
                            </Show>

                            // Question Note Editor (1000-char limit)
                            <div class="qingmei-card qingmei-stack">
                                <div class="qingmei-row-between">
                                    <strong>"题库笔记（单题最多 1000 字）"</strong>
                                    <span class=move || if over_limit() { "qingmei-badge qingmei-badge--danger" } else { "qingmei-badge" }>
                                        {move || format!("{} / {}", char_len(), SaveQuestionNoteRequest::MAX_NOTE_CHARS)}
                                    </span>
                                </div>
                                <textarea
                                    class="qingmei-textarea"
                                    placeholder="记录本题核心考点、法条辨析或易错陷阱（与课程笔记相互独立）..."
                                    prop:value=move || note_draft.get()
                                    on:input=move |ev| note_draft.set(event_target_value(&ev))
                                ></textarea>
                                <div class="qingmei-row" style="justify-content:flex-end;">
                                    <button
                                        type="button"
                                        class="qingmei-btn qingmei-btn--primary"
                                        disabled=move || saving_note.get() || over_limit()
                                        on:click=on_save_note
                                    >
                                        {move || if saving_note.get() { "保存中..." } else { "保存题库笔记" }}
                                    </button>
                                </div>
                            </div>
                        </div>
                    }.into_any()
                }}
            </Modal>

            // Local Export Preview Modal
            <Modal open=export_modal_open title="本地导出预览（Markdown / HTML 打印版）" wide=true>
                {move || {
                    if let Some(res) = export_result.get() {
                        view! {
                            <div class="qingmei-stack">
                                <div class="qingmei-row-between">
                                    <span class="qingmei-badge qingmei-badge--success">
                                        {format!("已导出 {} 题 · 建议文件名：{}", res.exported_count, res.suggested_filename)}
                                    </span>
                                    <span style="font-size:12.5px;color:var(--text-muted);">
                                        "可全选下方导出文本保存或打印复习"
                                    </span>
                                </div>
                                <textarea
                                    class="qingmei-textarea"
                                    style="min-height:320px;font-family:ui-monospace,Consolas,monospace;font-size:12.5px;"
                                    readonly
                                    prop:value=res.content
                                ></textarea>
                            </div>
                        }.into_any()
                    } else {
                        view! { <div class="qingmei-empty">"暂无导出内容"</div> }.into_any()
                    }
                }}
            </Modal>
        </section>
    }
}

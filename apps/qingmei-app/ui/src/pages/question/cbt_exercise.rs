//! Full Objective & Subjective CBT Exam Simulator (`/exercise/:paper_id`):
//! - Objective: single/multi/indefinite selection, flag `?`, answer sheet panel/modal,
//!   elapsed timer, 5 official CBT themes (`theme-cbt-1`..`theme-cbt-5`), font zoom (`--cbt-font-scale`),
//!   desktop keyboard shortcuts (`1-4`/`A-D`/ArrowLeft/ArrowRight/`M`), live auto-save (`ipc::exercise_save_answer`)
//!   with Online / Offline-Draft-Queued indicator, submit (`ipc::exercise_submit_paper`) & Practice Report view.
//! - Subjective: Desktop split-pane / Mobile tab switcher between Case Material (`HighlightableMaterial`)
//!   and Answer Workspace (multi-sub-question tabs, undo/redo stack, live word count, embedded slide-over
//!   Offline FTS5《法律法规汇编》statute search drawer, AI subjective grading report via `ipc::exercise_ai_score`).

use std::collections::{BTreeMap, BTreeSet};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;

use gloo_timers::future::TimeoutFuture;
use leptos::prelude::*;
use leptos::task::spawn_local;
use leptos_router::components::A;
use leptos_router::hooks::{use_params_map, use_query_map};
use qingmei_shared::{
    AiSubjectiveScoreRequest, AiSubjectiveScoreResult, AnswerItemPayload, CbtTheme, ExercisePaper,
    LawSearchHit, LawSearchQuery, LessonPlayInfo, PracticeReport, PracticeSettings, QuestionItem,
    QuestionKind, SaveAnswerRequest, SubmitPracticeRequest, TeacherVideoSignRequest,
};

use crate::components::common::{
    AnswerSheet, AnswerSheetItem, HighlightableMaterial, Modal, RichText, SyncBadge,
};
use crate::components::tcplayer::TcPlayerView;
use crate::ipc;
use crate::pages::question::teacher_sign_to_play_info;
use crate::state::AppContext;

#[derive(Clone, Copy, PartialEq, Eq)]
enum MobileSubjTab {
    Material,
    Workspace,
}

#[derive(Clone, Default)]
struct UndoStack {
    history: Vec<String>,
    cursor: usize,
}

impl UndoStack {
    fn new(initial: String) -> Self {
        Self {
            history: vec![initial],
            cursor: 0,
        }
    }

    fn current(&self) -> String {
        self.history.get(self.cursor).cloned().unwrap_or_default()
    }

    fn push(&mut self, value: String) {
        if self.current() == value {
            return;
        }
        self.history.truncate(self.cursor + 1);
        self.history.push(value);
        if self.history.len() > 80 {
            self.history.remove(0);
        }
        self.cursor = self.history.len().saturating_sub(1);
    }

    fn can_undo(&self) -> bool {
        self.cursor > 0
    }

    fn can_redo(&self) -> bool {
        self.cursor + 1 < self.history.len()
    }

    fn undo(&mut self) -> Option<String> {
        if self.can_undo() {
            self.cursor -= 1;
            Some(self.current())
        } else {
            None
        }
    }

    fn redo(&mut self) -> Option<String> {
        if self.can_redo() {
            self.cursor += 1;
            Some(self.current())
        } else {
            None
        }
    }
}

fn cbt_theme_class(theme: CbtTheme) -> &'static str {
    match theme {
        CbtTheme::Theme1 => "theme-cbt-1",
        CbtTheme::Theme2 => "theme-cbt-2",
        CbtTheme::Theme3 => "theme-cbt-3",
        CbtTheme::Theme4 => "theme-cbt-4",
        CbtTheme::Theme5 => "theme-cbt-5",
    }
}

fn kind_badge_label(kind: QuestionKind) -> &'static str {
    match kind {
        QuestionKind::SingleChoice => "单选题",
        QuestionKind::MultiChoice => "多选题",
        QuestionKind::IndefiniteChoice => "不定项选择",
        QuestionKind::Subjective => "主观题",
        QuestionKind::CaseAnalysis => "案例分析",
        QuestionKind::Unknown => "综合题",
    }
}

fn format_timer(secs: u64) -> String {
    let h = secs / 3600;
    let m = (secs % 3600) / 60;
    let s = secs % 60;
    if h > 0 {
        format!("{h:02}:{m:02}:{s:02}")
    } else {
        format!("{m:02}:{s:02}")
    }
}

fn is_subjective_question(paper: &ExercisePaper, q: &QuestionItem) -> bool {
    paper.is_subjective
        || matches!(
            q.kind,
            QuestionKind::Subjective | QuestionKind::CaseAnalysis
        )
        || !q.sub_questions.is_empty()
}

fn toggle_multi_answer(existing: &str, key: &str) -> String {
    let mut keys: BTreeSet<String> = existing
        .split(|c: char| c == ',' || c.is_whitespace())
        .filter(|s| !s.is_empty())
        .map(ToOwned::to_owned)
        .collect();
    if !keys.remove(key) {
        keys.insert(key.to_string());
    }
    keys.into_iter().collect::<Vec<_>>().join(",")
}

#[component]
pub fn CbtExercisePage() -> impl IntoView {
    let ctx = expect_context::<AppContext>();
    let params = use_params_map();
    let query = use_query_map();

    let paper_id = move || params.read().get("paper_id").unwrap_or_default();

    let paper = RwSignal::new(Option::<ExercisePaper>::None);
    let loading = RwSignal::new(true);
    let error = RwSignal::new(Option::<String>::None);

    let current_idx = RwSignal::new(0usize);
    let current_sub_idx = RwSignal::new(0usize);
    let elapsed_secs = RwSignal::new(0u64);
    let timer_active = RwSignal::new(true);

    // Objective answers: question_id -> answer string ("A" or "A,C")
    let answers = RwSignal::new(BTreeMap::<String, String>::new());
    // Subjective answers with undo/redo stacks: (question_id, sub_question_id_or_empty) -> UndoStack
    let subj_stacks = RwSignal::new(BTreeMap::<(String, String), UndoStack>::new());
    // Flagged question IDs (`?`)
    let flagged = RwSignal::new(BTreeSet::<String>::new());
    let favorited = RwSignal::new(BTreeSet::<String>::new());

    // Save status indicator
    let save_status = RwSignal::new("就绪".to_string());
    let submitting = RwSignal::new(false);
    let report = RwSignal::new(Option::<PracticeReport>::None);
    let review_mode = RwSignal::new(false);

    // Subjective AI grading results: (question_id, sub_id) -> AiSubjectiveScoreResult
    let ai_scores = RwSignal::new(BTreeMap::<(String, String), AiSubjectiveScoreResult>::new());
    let ai_scoring = RwSignal::new(false);

    // UI overlays
    let mobile_sheet_open = RwSignal::new(false);
    let mobile_subj_tab = RwSignal::new(MobileSubjTab::Material);
    let statute_drawer_open = RwSignal::new(false);
    let statute_kw = RwSignal::new(String::new());
    let statute_hits = RwSignal::new(Vec::<LawSearchHit>::new());
    let statute_searching = RwSignal::new(false);

    // Teacher video modal (post-submit review)
    let video_modal_open = RwSignal::new(false);
    let video_play_info = RwSignal::new(Option::<LessonPlayInfo>::None);
    let video_loading = RwSignal::new(false);
    let video_error = RwSignal::new(Option::<String>::None);
    let video_audio_only = RwSignal::new(false);

    // Component liveness flag & request generation counters
    let alive = Arc::new(AtomicBool::new(true));
    let paper_req_seq = RwSignal::new(0u64);
    let statute_req_seq = RwSignal::new(0u64);
    let video_req_seq = RwSignal::new(0u64);
    let subj_save_seqs = RwSignal::new(BTreeMap::<(String, String), u64>::new());

    // Load paper when `paper_id` changes
    Effect::new(move |_| {
        let pid = paper_id();
        if pid.is_empty() {
            return;
        }
        let biz = ctx.business_type.get_untracked();
        let qmap = query.get_untracked();
        let default_cnt = ctx.prefs.get_untracked().default_question_count.max(5);
        let settings = PracticeSettings {
            question_count: qmap
                .get("count")
                .and_then(|s| s.parse::<u32>().ok())
                .unwrap_or(default_cnt),
            start_year: qmap.get("start_year").and_then(|s| s.parse::<u32>().ok()),
            end_year: qmap.get("end_year").and_then(|s| s.parse::<u32>().ok()),
            difficulty: qmap.get("difficulty"),
            exclude_done: qmap.get("exclude_done").as_deref() == Some("1"),
            only_wrong: qmap.get("only_wrong").as_deref() == Some("1"),
            deduplicate_knowledge: qmap.get("dedup").as_deref() == Some("1"),
            ..PracticeSettings::default()
        };

        let seq = crate::utils::next_req_seq(paper_req_seq);
        loading.set(true);
        error.set(None);
        report.set(None);
        review_mode.set(false);
        timer_active.set(true);
        ai_scores.set(BTreeMap::new());
        save_status.set("就绪".to_string());
        current_idx.set(0);
        current_sub_idx.set(0);

        spawn_local(async move {
            match ipc::exercise_get_paper(biz, pid, settings).await {
                Ok(p) => {
                    if !crate::utils::is_current_req(paper_req_seq, seq) {
                        return;
                    }
                    let _ = elapsed_secs.try_set(p.elapsed_secs);
                    let mut ans_map = BTreeMap::new();
                    let mut stack_map = BTreeMap::new();
                    let mut flag_set = BTreeSet::new();
                    let mut fav_set = BTreeSet::new();
                    for q in &p.questions {
                        if let Some(ref ua) = q.user_answer {
                            if !ua.is_empty() {
                                ans_map.insert(q.id.clone(), ua.clone());
                                stack_map.insert(
                                    (q.id.clone(), String::new()),
                                    UndoStack::new(ua.clone()),
                                );
                            }
                        }
                        for sq in &q.sub_questions {
                            let initial = sq.user_answer.clone().unwrap_or_default();
                            stack_map
                                .insert((q.id.clone(), sq.id.clone()), UndoStack::new(initial));
                        }
                        if q.is_marked {
                            flag_set.insert(q.id.clone());
                        }
                        if q.is_favorited {
                            fav_set.insert(q.id.clone());
                        }
                    }
                    let _ = answers.try_set(ans_map);
                    let _ = subj_stacks.try_set(stack_map);
                    let _ = flagged.try_set(flag_set);
                    let _ = favorited.try_set(fav_set);
                    let _ = paper.try_set(Some(p));
                }
                Err(err) => {
                    if !crate::utils::is_current_req(paper_req_seq, seq) {
                        return;
                    }
                    let _ = error.try_set(Some(format!("加载试卷失败：{}", err.message)));
                }
            }
            if crate::utils::is_current_req(paper_req_seq, seq) {
                let _ = loading.try_set(false);
            }
        });
    });

    // Elapsed timer ticking every 1s (unmount-safe via alive flag & try_*)
    let timer_epoch = RwSignal::new(1u64);
    {
        let alive_eff = Arc::clone(&alive);
        Effect::new(move |_| {
            let Some(ep) = timer_epoch.try_get_untracked() else {
                return;
            };
            let alive_task = Arc::clone(&alive_eff);
            spawn_local(async move {
                while alive_task.load(Ordering::Acquire)
                    && timer_epoch.try_get_untracked() == Some(ep)
                {
                    TimeoutFuture::new(1000).await;
                    if !alive_task.load(Ordering::Acquire)
                        || timer_epoch.try_get_untracked() != Some(ep)
                    {
                        break;
                    }
                    let active = timer_active.try_get_untracked() == Some(true);
                    let no_report = report
                        .try_get_untracked()
                        .map(|r| r.is_none())
                        .unwrap_or(false);
                    let has_paper = paper
                        .try_get_untracked()
                        .map(|p| p.is_some())
                        .unwrap_or(false);
                    if active
                        && no_report
                        && has_paper
                        && elapsed_secs.try_update(|s| *s += 1).is_none()
                    {
                        break;
                    }
                }
            });
        });
    }
    {
        let alive_cleanup = Arc::clone(&alive);
        on_cleanup(move || {
            alive_cleanup.store(false, Ordering::Release);
            let _ = timer_epoch.try_update(|e| *e = e.wrapping_add(1));
        });
    }

    // Helper: persist single answer via `ipc::exercise_save_answer` (handles online + SQLite offline queue)
    let persist_answer =
        move |qid: String, sub_qid: Option<String>, ans: String, is_marked: bool| {
            let Some(Some(p)) = paper.try_get_untracked() else {
                return;
            };
            let req = SaveAnswerRequest {
                paper_id: p.paper_id.clone(),
                record_id: p.record_id.clone(),
                item: AnswerItemPayload {
                    question_id: qid,
                    sub_question_id: sub_qid,
                    answer: ans,
                    elapsed_ms: (elapsed_secs.try_get_untracked().unwrap_or(0) * 1000) as i64,
                    is_marked,
                },
            };
            let _ = save_status.try_set("正在保存...".to_string());
            spawn_local(async move {
                match ipc::exercise_save_answer(req).await {
                    Ok(summary) => {
                        let queued = summary.pending_count > 0 || summary.failed_count > 0;
                        let _ = ctx.sync_summary.try_set(summary);
                        if queued {
                            let _ = save_status
                                .try_set("离线草稿已暂存（联网自动同步）".to_string());
                        } else {
                            let _ = save_status.try_set("已实时云端保存".to_string());
                        }
                    }
                    Err(_) => {
                        let _ = save_status.try_set("暂存待同步".to_string());
                    }
                }
            });
        };

    // Debounced (800ms) subjective answer saver shared by typing, undo/redo, and statute citation
    let alive_deb = Arc::clone(&alive);
    let schedule_subj_save = Callback::new(move |(qid, sub_id, val): (String, String, String)| {
        let key = (qid.clone(), sub_id.clone());
        let mut seq = 0u64;
        let _ = subj_save_seqs.try_update(|map| {
            let entry = map.entry(key.clone()).or_insert(0);
            *entry = entry.wrapping_add(1);
            seq = *entry;
        });
        let _ = save_status.try_set("待自动保存...".to_string());
        let alive_task = Arc::clone(&alive_deb);
        spawn_local(async move {
            TimeoutFuture::new(800).await;
            if !alive_task.load(Ordering::Acquire) {
                return;
            }
            let latest = subj_save_seqs
                .try_get_untracked()
                .and_then(|m| m.get(&key).copied());
            if latest != Some(seq) {
                return;
            }
            let is_marked = flagged
                .try_get_untracked()
                .map(|s| s.contains(&qid))
                .unwrap_or(false);
            let sub_opt = if sub_id.is_empty() {
                None
            } else {
                Some(sub_id)
            };
            persist_answer(qid, sub_opt, val, is_marked);
        });
    });

    let current_question = Memo::new(move |_| {
        paper
            .get()
            .and_then(|p| p.questions.get(current_idx.get()).cloned())
    });

    let select_objective_option = move |key: String| {
        if report.get_untracked().is_some() {
            return;
        }
        let Some(p) = paper.get_untracked() else {
            return;
        };
        let Some(q) = current_question.get_untracked() else {
            return;
        };
        if is_subjective_question(&p, &q) {
            return;
        }
        let next_ans = match q.kind {
            QuestionKind::MultiChoice | QuestionKind::IndefiniteChoice => {
                let prev = answers
                    .get_untracked()
                    .get(&q.id)
                    .cloned()
                    .unwrap_or_default();
                toggle_multi_answer(&prev, &key)
            }
            _ => key,
        };
        answers.update(|m| {
            m.insert(q.id.clone(), next_ans.clone());
        });
        let is_marked = flagged.get_untracked().contains(&q.id);
        persist_answer(q.id, None, next_ans, is_marked);
    };

    let toggle_flag_current = move || {
        let Some(q) = current_question.get_untracked() else {
            return;
        };
        let mut now_marked = false;
        flagged.update(|s| {
            if !s.remove(&q.id) {
                s.insert(q.id.clone());
                now_marked = true;
            }
        });
        let ans = answers
            .get_untracked()
            .get(&q.id)
            .cloned()
            .unwrap_or_default();
        persist_answer(q.id, None, ans, now_marked);
    };

    let toggle_favorite_current = move |_| {
        let Some(q) = current_question.get_untracked() else {
            return;
        };
        let mut next_fav = false;
        favorited.update(|s| {
            if !s.remove(&q.id) {
                s.insert(q.id.clone());
                next_fav = true;
            }
        });
        let qid = q.id;
        spawn_local(async move {
            match ipc::pb_toggle_favorite(qid, next_fav).await {
                Ok(()) => ctx.notify(if next_fav {
                    "已加入收藏"
                } else {
                    "已取消收藏"
                }),
                Err(err) => ctx.notify(format!("收藏操作失败：{}", err.message)),
            }
        });
    };

    // Desktop keyboard shortcuts: 1-4 / A-D / ArrowLeft / ArrowRight / M (flag)
    let on_global_keydown = move |ev: leptos::ev::KeyboardEvent| {
        if let Some(target) = ev.target() {
            if let Ok(el) = wasm_bindgen::JsCast::dyn_into::<web_sys::Element>(target) {
                let tag = el.tag_name().to_ascii_uppercase();
                if tag == "INPUT" || tag == "TEXTAREA" || tag == "SELECT" {
                    return;
                }
            }
        }
        let Some(p) = paper.get_untracked() else {
            return;
        };
        let total = p.questions.len();
        if total == 0 {
            return;
        }
        match ev.key().as_str() {
            "ArrowLeft" => {
                current_idx.update(|i| *i = i.saturating_sub(1));
                current_sub_idx.set(0);
            }
            "ArrowRight" => {
                current_idx.update(|i| {
                    if *i + 1 < total {
                        *i += 1;
                    }
                });
                current_sub_idx.set(0);
            }
            "m" | "M" => toggle_flag_current(),
            "1" | "a" | "A" => select_objective_option("A".to_string()),
            "2" | "b" | "B" => select_objective_option("B".to_string()),
            "3" | "c" | "C" => select_objective_option("C".to_string()),
            "4" | "d" | "D" => select_objective_option("D".to_string()),
            _ => {}
        }
    };

    // Answer sheet reactive items
    let sheet_items = Signal::derive(move || {
        let Some(p) = paper.get() else {
            return Vec::new();
        };
        let ans_map = answers.get();
        let stacks = subj_stacks.get();
        let flags = flagged.get();
        let rep = report.get();
        p.questions
            .iter()
            .enumerate()
            .map(|(index, q)| {
                let has_obj = ans_map
                    .get(&q.id)
                    .map(|v| !v.trim().is_empty())
                    .unwrap_or(false);
                let has_subj = stacks
                    .iter()
                    .any(|((qid, _), st)| qid == &q.id && !st.current().trim().is_empty());
                let is_correct = rep.as_ref().and_then(|r| {
                    r.items
                        .iter()
                        .find(|it| it.question_id == q.id)
                        .and_then(|it| it.is_correct)
                });
                AnswerSheetItem {
                    index,
                    question_id: q.id.clone(),
                    kind: q.kind,
                    answered: has_obj || has_subj,
                    flagged: flags.contains(&q.id),
                    is_correct,
                }
            })
            .collect()
    });

    let on_select_sheet = Callback::new(move |idx: usize| {
        current_idx.set(idx);
        current_sub_idx.set(0);
        mobile_sheet_open.set(false);
    });

    // Submit full paper
    let on_submit_paper = move |_| {
        let Some(p) = paper.get_untracked() else {
            return;
        };
        let ans_map = answers.get_untracked();
        let stacks = subj_stacks.get_untracked();
        let flags = flagged.get_untracked();
        let elapsed = elapsed_secs.get_untracked();

        let mut payload_items = Vec::new();
        for q in &p.questions {
            if is_subjective_question(&p, q) && !q.sub_questions.is_empty() {
                for sq in &q.sub_questions {
                    let ans = stacks
                        .get(&(q.id.clone(), sq.id.clone()))
                        .map(UndoStack::current)
                        .unwrap_or_default();
                    payload_items.push(AnswerItemPayload {
                        question_id: q.id.clone(),
                        sub_question_id: Some(sq.id.clone()),
                        answer: ans,
                        elapsed_ms: (elapsed * 1000) as i64,
                        is_marked: flags.contains(&q.id),
                    });
                }
            } else {
                let ans = ans_map
                    .get(&q.id)
                    .cloned()
                    .or_else(|| {
                        stacks
                            .get(&(q.id.clone(), String::new()))
                            .map(UndoStack::current)
                    })
                    .unwrap_or_default();
                payload_items.push(AnswerItemPayload {
                    question_id: q.id.clone(),
                    sub_question_id: None,
                    answer: ans,
                    elapsed_ms: (elapsed * 1000) as i64,
                    is_marked: flags.contains(&q.id),
                });
            }
        }

        submitting.set(true);
        let req = SubmitPracticeRequest {
            paper_id: p.paper_id.clone(),
            record_id: p.record_id.clone(),
            elapsed_secs: elapsed,
            answers: payload_items,
        };
        spawn_local(async move {
            match ipc::exercise_submit_paper(req).await {
                Ok(rep) => {
                    let _ = report.try_set(Some(rep));
                    let _ = timer_active.try_set(false);
                    ctx.notify("交卷成功，已生成答题报告");
                    if let Ok(summary) = ipc::sync_get_summary().await {
                        let _ = ctx.sync_summary.try_set(summary);
                    }
                }
                Err(err) => {
                    ctx.notify(format!("交卷暂未完成（已本地保留草稿）：{}", err.message));
                }
            }
            let _ = submitting.try_set(false);
        });
    };

    // Theme & font scale mutators (persisted to local preferences)
    let set_cbt_theme = move |theme: CbtTheme| {
        ctx.prefs.update(|p| p.cbt_theme = theme);
        let prefs = ctx.prefs.get_untracked();
        spawn_local(async move {
            let _ = ipc::prefs_save(prefs).await;
        });
    };

    let adjust_font_scale = move |delta: f32| {
        ctx.prefs.update(|p| {
            p.font_scale = ((p.font_scale + delta) * 20.0).round() / 20.0;
            p.font_scale = p.font_scale.clamp(0.85, 1.40);
        });
        let prefs = ctx.prefs.get_untracked();
        spawn_local(async move {
            let _ = ipc::prefs_save(prefs).await;
        });
    };

    // Embedded offline FTS5 statute search inside subjective workspace
    let run_statute_search = move || {
        let kw = statute_kw.get_untracked().trim().to_string();
        if kw.is_empty() {
            statute_hits.set(Vec::new());
            return;
        }
        let seq = crate::utils::next_req_seq(statute_req_seq);
        statute_searching.set(true);
        spawn_local(async move {
            let q = LawSearchQuery {
                keywords: kw,
                law_id: None,
                limit: 30,
                offset: 0,
            };
            if let Ok(hits) = ipc::law_search_offline(q).await {
                if crate::utils::is_current_req(statute_req_seq, seq) {
                    let _ = statute_hits.try_set(hits);
                }
            }
            if crate::utils::is_current_req(statute_req_seq, seq) {
                let _ = statute_searching.try_set(false);
            }
        });
    };

    let root_class = move || {
        format!(
            "qingmei-cbt-root {}",
            cbt_theme_class(ctx.prefs.get().cbt_theme)
        )
    };
    let font_style = move || format!("--cbt-font-scale: {:.2};", ctx.prefs.get().font_scale);

    let open_teacher_video = move |qid: String, vid: String| {
        let seq = crate::utils::next_req_seq(video_req_seq);
        video_play_info.set(None);
        video_error.set(None);
        video_loading.set(true);
        video_modal_open.set(true);
        spawn_local(async move {
            let req = TeacherVideoSignRequest {
                question_id: qid.clone(),
                video_id: vid,
            };
            match ipc::pb_teacher_video_sign(req).await {
                Ok(sign) => {
                    if crate::utils::is_current_req(video_req_seq, seq) {
                        let _ = video_play_info.try_set(Some(teacher_sign_to_play_info(qid, sign)));
                    }
                }
                Err(err) => {
                    if crate::utils::is_current_req(video_req_seq, seq) {
                        let _ = video_error
                            .try_set(Some(format!("获取名师视频解析失败：{}", err.message)));
                    }
                }
            }
            if crate::utils::is_current_req(video_req_seq, seq) {
                let _ = video_loading.try_set(false);
            }
        });
    };

    view! {
        <div
            class=root_class
            style=font_style
            tabindex="0"
            on:keydown=on_global_keydown
        >
            // CBT Top Exam Bar
            <header class="qingmei-cbt-header">
                <div class="qingmei-row">
                    <A href="/question-bank" attr:class="qingmei-btn qingmei-btn--sm">"← 返回题库"</A>
                    <strong style="font-size:15px;">
                        {move || paper.get().map(|p| p.title).unwrap_or_else(|| "CBT 机考模拟器".to_string())}
                    </strong>
                    <span class="qingmei-badge" style="background:rgba(255,255,255,0.14);color:#fff;border-color:rgba(255,255,255,0.25);">
                        {move || format!("⏱ {}", format_timer(elapsed_secs.get()))}
                    </span>
                    <span class="qingmei-badge" style="background:rgba(255,255,255,0.14);color:#fff;border-color:rgba(255,255,255,0.25);">
                        {move || save_status.get()}
                    </span>
                </div>

                <div class="qingmei-row">
                    // 5 Official CBT Themes switcher
                    <select
                        class="qingmei-select"
                        style="width:auto;min-height:32px;padding:3px 8px;background:rgba(255,255,255,0.14);color:#fff;border-color:rgba(255,255,255,0.28);"
                        aria-label="切换机考配色主题"
                        on:change=move |ev| {
                            let val = event_target_value(&ev);
                            let theme = match val.as_str() {
                                "2" => CbtTheme::Theme2,
                                "3" => CbtTheme::Theme3,
                                "4" => CbtTheme::Theme4,
                                "5" => CbtTheme::Theme5,
                                _ => CbtTheme::Theme1,
                            };
                            set_cbt_theme(theme);
                        }
                    >
                        <option value="1" selected=move || ctx.prefs.get().cbt_theme == CbtTheme::Theme1 style="color:#0f172a;">"风格一（默认蓝）"</option>
                        <option value="2" selected=move || ctx.prefs.get().cbt_theme == CbtTheme::Theme2 style="color:#0f172a;">"风格二（护眼绿）"</option>
                        <option value="3" selected=move || ctx.prefs.get().cbt_theme == CbtTheme::Theme3 style="color:#0f172a;">"风格三（暖纸黄）"</option>
                        <option value="4" selected=move || ctx.prefs.get().cbt_theme == CbtTheme::Theme4 style="color:#0f172a;">"风格四（经典灰）"</option>
                        <option value="5" selected=move || ctx.prefs.get().cbt_theme == CbtTheme::Theme5 style="color:#0f172a;">"风格五（深色夜览）"</option>
                    </select>

                    // Font zoom controls
                    <button type="button" class="qingmei-btn qingmei-btn--sm" title="缩小字号" on:click=move |_| adjust_font_scale(-0.1)>"A-"</button>
                    <button type="button" class="qingmei-btn qingmei-btn--sm" title="放大字号" on:click=move |_| adjust_font_scale(0.1)>"A+"</button>

                    <button
                        type="button"
                        class="qingmei-btn qingmei-btn--sm"
                        on:click=move |_| statute_drawer_open.set(true)
                    >
                        "§ 法律法规汇编"
                    </button>

                    <button
                        type="button"
                        class="qingmei-btn qingmei-btn--sm qingmei-mobile-only"
                        on:click=move |_| mobile_sheet_open.set(true)
                    >
                        "答题卡"
                    </button>

                    <SyncBadge />

                    <Show when=move || report.get().is_none()>
                        <button
                            type="button"
                            class="qingmei-btn qingmei-btn--sm qingmei-btn--primary"
                            disabled=move || submitting.get() || paper.get().is_none()
                            on:click=on_submit_paper
                        >
                            {move || if submitting.get() { "交卷中..." } else { "交卷" }}
                        </button>
                    </Show>
                </div>
            </header>

            // Loading / Error states
            <Show when=move || loading.get()>
                <div class="qingmei-empty" style="padding:60px 20px;">"正在加载 CBT 试卷题目..."</div>
            </Show>

            <Show when=move || error.get().is_some()>
                <div style="padding:24px;max-width:720px;margin:0 auto;width:100%;">
                    <div class="qingmei-alert qingmei-alert--danger qingmei-stack">
                        <strong>{move || error.get().unwrap_or_default()}</strong>
                        <A href="/question-bank" attr:class="qingmei-btn qingmei-btn--sm">"返回题库大厅"</A>
                    </div>
                </div>
            </Show>

            // Practice Report Summary View (shown after submit unless user enters detailed review)
            <Show when=move || report.get().is_some() && !review_mode.get()>
                {move || {
                    let rep = report.get().unwrap_or_default();
                    view! {
                        <div style="max-width:860px;margin:24px auto;padding:0 16px;width:100%;">
                            <div class="qingmei-cbt-pane qingmei-stack">
                                <div class="qingmei-row-between">
                                    <h2 style="margin:0;">{format!("交卷报告 · {}", rep.title)}</h2>
                                    <div class="qingmei-row">
                                        <button
                                            type="button"
                                            class="qingmei-btn qingmei-btn--primary"
                                            on:click=move |_| review_mode.set(true)
                                        >
                                            "查看逐题解析"
                                        </button>
                                        <A href="/question-bank" attr:class="qingmei-btn">"返回题库"</A>
                                    </div>
                                </div>

                                <div class="qingmei-grid-4">
                                    <div class="qingmei-stat-card">
                                        <span class="qingmei-stat-label">"正确率"</span>
                                        <span class="qingmei-stat-value" style="color:var(--accent);">
                                            {format!("{:.1}%", rep.accuracy)}
                                        </span>
                                    </div>
                                    <div class="qingmei-stat-card">
                                        <span class="qingmei-stat-label">"答对 / 答错"</span>
                                        <span class="qingmei-stat-value">
                                            {format!("{} / {}", rep.correct_count, rep.wrong_count)}
                                        </span>
                                    </div>
                                    <div class="qingmei-stat-card">
                                        <span class="qingmei-stat-label">"已答 / 总题数"</span>
                                        <span class="qingmei-stat-value">
                                            {format!("{} / {}", rep.answered_count, rep.total_count)}
                                        </span>
                                    </div>
                                    <div class="qingmei-stat-card">
                                        <span class="qingmei-stat-label">"用时"</span>
                                        <span class="qingmei-stat-value">
                                            {format_timer(rep.elapsed_secs)}
                                        </span>
                                    </div>
                                </div>

                                <AnswerSheet
                                    items=sheet_items
                                    current_index=current_idx
                                    on_select=Callback::new(move |idx| {
                                        current_idx.set(idx);
                                        review_mode.set(true);
                                    })
                                />
                            </div>
                        </div>
                    }
                }}
            </Show>

            // Active Exercise / Review Workspace
            <Show when=move || !loading.get() && paper.get().is_some() && (report.get().is_none() || review_mode.get())>
                {move || {
                    let p = paper.get().unwrap_or_default();
                    let total = p.questions.len();
                    let Some(q) = current_question.get() else {
                        return view! { <div class="qingmei-empty">"该试卷暂无题目"</div> }.into_any();
                    };
                    let idx = current_idx.get();
                    let is_subj = is_subjective_question(&p, &q);
                    let qid = q.id.clone();
                    let qid_flag = q.id.clone();
                    let qid_fav = q.id.clone();

                    if is_subj {
                        // ====================================================
                        // SUBJECTIVE CBT WORKSPACE (Split Pane / Mobile Tabs)
                        // Note: `current_sub_idx` is intentionally read ONLY inside
                        // the right pane so switching sub-questions never destroys
                        // `HighlightableMaterial` on the left pane.
                        // ====================================================
                        let material_html = Signal::derive({
                            let mat = q.material_html.clone().unwrap_or_else(|| q.stem_html.clone());
                            move || mat.clone()
                        });
                        let sub_questions_sv = StoredValue::new(q.sub_questions.clone());
                        let q_id_sv = StoredValue::new(q.id.clone());
                        let q_stem_sv = StoredValue::new(q.stem_html.clone());
                        let q_analysis_sv = StoredValue::new(q.analysis_html.clone());

                        let active_sub_id = move || {
                            let sidx = current_sub_idx.get();
                            sub_questions_sv.with_value(|list| {
                                list.get(sidx).map(|s| s.id.clone()).unwrap_or_default()
                            })
                        };
                        let active_sub_id_untracked = move || {
                            let sidx = current_sub_idx.get_untracked();
                            sub_questions_sv.with_value(|list| {
                                list.get(sidx).map(|s| s.id.clone()).unwrap_or_default()
                            })
                        };

                        let current_char_count = move || {
                            let key = (q_id_sv.get_value(), active_sub_id());
                            subj_stacks
                                .get()
                                .get(&key)
                                .map(|st| st.current().chars().count())
                                .unwrap_or(0)
                        };

                        let on_text_input = move |ev: leptos::ev::Event| {
                            if report.get_untracked().is_some() {
                                return;
                            }
                            let val = event_target_value(&ev);
                            let qid_now = q_id_sv.get_value();
                            let sub_id_now = active_sub_id_untracked();
                            let key = (qid_now.clone(), sub_id_now.clone());
                            subj_stacks.update(|map| {
                                map.entry(key)
                                    .or_insert_with(|| UndoStack::new(String::new()))
                                    .push(val.clone());
                            });
                            schedule_subj_save.run((qid_now, sub_id_now, val));
                        };

                        let on_undo = move |_| {
                            if report.get_untracked().is_some() {
                                return;
                            }
                            let qid_now = q_id_sv.get_value();
                            let sub_id_now = active_sub_id_untracked();
                            let key = (qid_now.clone(), sub_id_now.clone());
                            let mut next_val = None;
                            subj_stacks.update(|map| {
                                if let Some(st) = map.get_mut(&key) {
                                    next_val = st.undo();
                                }
                            });
                            if let Some(val) = next_val {
                                schedule_subj_save.run((qid_now, sub_id_now, val));
                            }
                        };

                        let on_redo = move |_| {
                            if report.get_untracked().is_some() {
                                return;
                            }
                            let qid_now = q_id_sv.get_value();
                            let sub_id_now = active_sub_id_untracked();
                            let key = (qid_now.clone(), sub_id_now.clone());
                            let mut next_val = None;
                            subj_stacks.update(|map| {
                                if let Some(st) = map.get_mut(&key) {
                                    next_val = st.redo();
                                }
                            });
                            if let Some(val) = next_val {
                                schedule_subj_save.run((qid_now, sub_id_now, val));
                            }
                        };

                        let on_ai_score = move |_| {
                            let qid_now = q_id_sv.get_value();
                            let sub_id_now = active_sub_id_untracked();
                            let key_store = (qid_now.clone(), sub_id_now.clone());
                            let text = subj_stacks
                                .get_untracked()
                                .get(&key_store)
                                .map(UndoStack::current)
                                .unwrap_or_default();
                            if text.trim().is_empty() {
                                ctx.notify("请先输入作答内容后再触发 AI 主观题判分");
                                return;
                            }
                            ai_scoring.set(true);
                            let cur_paper = paper.get_untracked();
                            let req = AiSubjectiveScoreRequest {
                                question_id: qid_now,
                                sub_question_id: (!sub_id_now.is_empty()).then_some(sub_id_now),
                                user_answer: text,
                                paper_id: cur_paper.as_ref().map(|p| p.paper_id.clone()),
                                record_id: cur_paper.and_then(|p| p.record_id),
                            };
                            spawn_local(async move {
                                match ipc::exercise_ai_score(req).await {
                                    Ok(res) => {
                                        let _ = ai_scores.try_update(|m| {
                                            m.insert(key_store, res);
                                        });
                                        ctx.notify("AI 主观题判分已完成");
                                    }
                                    Err(err) => ctx.notify(format!("AI 判分失败：{}", err.message)),
                                }
                                let _ = ai_scoring.try_set(false);
                            });
                        };

                        view! {
                            <div style="padding:10px 16px 0;" class="qingmei-mobile-only">
                                <div class="qingmei-tabs" style="width:100%;">
                                    <button
                                        type="button"
                                        class=move || if mobile_subj_tab.get() == MobileSubjTab::Material { "qingmei-tab qingmei-tab--active" } else { "qingmei-tab" }
                                        on:click=move |_| mobile_subj_tab.set(MobileSubjTab::Material)
                                    >
                                        "案情材料（标记文字）"
                                    </button>
                                    <button
                                        type="button"
                                        class=move || if mobile_subj_tab.get() == MobileSubjTab::Workspace { "qingmei-tab qingmei-tab--active" } else { "qingmei-tab" }
                                        on:click=move |_| mobile_subj_tab.set(MobileSubjTab::Workspace)
                                    >
                                        "作答与 AI 判分"
                                    </button>
                                </div>
                            </div>

                            <div class="qingmei-cbt-body qingmei-cbt-body--subjective">
                                // Left Pane: Case Material with `标记文字`
                                <div
                                    class=move || {
                                        if mobile_subj_tab.get() == MobileSubjTab::Workspace {
                                            "qingmei-cbt-pane qingmei-stack qingmei-mobile-hidden"
                                        } else {
                                            "qingmei-cbt-pane qingmei-stack"
                                        }
                                    }
                                >
                                    <div class="qingmei-row-between">
                                        <div class="qingmei-row">
                                            <span class="qingmei-badge qingmei-badge--accent">
                                                {format!("第 {} / {} 题 · {}", idx + 1, total, kind_badge_label(q.kind))}
                                            </span>
                                            {q.year.clone().map(|y| view! { <span class="qingmei-badge">{y}</span> })}
                                        </div>
                                        <div class="qingmei-row">
                                            <button
                                                type="button"
                                                class=move || if flagged.get().contains(&qid_flag) { "qingmei-btn qingmei-btn--sm qingmei-btn--primary" } else { "qingmei-btn qingmei-btn--sm" }
                                                on:click=move |_| toggle_flag_current()
                                            >
                                                "? 标记疑难"
                                            </button>
                                            <button
                                                type="button"
                                                class="qingmei-btn qingmei-btn--sm"
                                                on:click=toggle_favorite_current
                                            >
                                                {move || if favorited.get().contains(&qid_fav) { "★ 已收藏" } else { "☆ 收藏" }}
                                            </button>
                                        </div>
                                    </div>

                                    <HighlightableMaterial html=material_html />
                                </div>

                                // Right Pane: Sub-question tabs, Undo/Redo, Word count, AI score
                                <div class=move || {
                                    if mobile_subj_tab.get() == MobileSubjTab::Material {
                                        "qingmei-cbt-pane qingmei-stack qingmei-mobile-hidden"
                                    } else {
                                        "qingmei-cbt-pane qingmei-stack"
                                    }
                                }>
                                    {sub_questions_sv.with_value(|list| {
                                        if !list.is_empty() {
                                            view! {
                                                <div class="qingmei-tabs">
                                                    {list
                                                        .iter()
                                                        .enumerate()
                                                        .map(|(s_idx, sq)| {
                                                            let num = sq.index.max((s_idx + 1) as u32);
                                                            view! {
                                                                <button
                                                                    type="button"
                                                                    class=move || if current_sub_idx.get() == s_idx { "qingmei-tab qingmei-tab--active" } else { "qingmei-tab" }
                                                                    on:click=move |_| current_sub_idx.set(s_idx)
                                                                >
                                                                    {format!("第 {num} 问")}
                                                                </button>
                                                            }
                                                        })
                                                        .collect_view()}
                                                </div>
                                            }.into_any()
                                        } else {
                                            ().into_any()
                                        }
                                    })}

                                    {move || {
                                        let sidx = current_sub_idx.get();
                                        let active_sq = sub_questions_sv
                                            .with_value(|list| list.get(sidx).cloned());
                                        if let Some(sq) = active_sq {
                                            let prompt_sig = Signal::derive(move || sq.prompt_html.clone());
                                            view! {
                                                <div class="qingmei-stack" style="gap:6px;">
                                                    <div class="qingmei-row-between">
                                                        <strong>"设问要求"</strong>
                                                        {sq.max_score.map(|ms| view! { <span class="qingmei-badge">{format!("满分 {:.1} 分", ms)}</span> })}
                                                    </div>
                                                    <RichText html=prompt_sig />
                                                </div>
                                            }.into_any()
                                        } else {
                                            let stem_sig = Signal::derive(move || q_stem_sv.get_value());
                                            view! { <RichText html=stem_sig /> }.into_any()
                                        }
                                    }}

                                    // Editor Toolbar: Undo / Redo / Statute Drawer / Word count
                                    <div class="qingmei-row-between">
                                        <div class="qingmei-row">
                                            <button
                                                type="button"
                                                class="qingmei-btn qingmei-btn--sm"
                                                disabled=move || {
                                                    let key = (q_id_sv.get_value(), active_sub_id());
                                                    report.get().is_some()
                                                        || !subj_stacks.get().get(&key).map(UndoStack::can_undo).unwrap_or(false)
                                                }
                                                on:click=on_undo
                                            >
                                                "↶ 撤销"
                                            </button>
                                            <button
                                                type="button"
                                                class="qingmei-btn qingmei-btn--sm"
                                                disabled=move || {
                                                    let key = (q_id_sv.get_value(), active_sub_id());
                                                    report.get().is_some()
                                                        || !subj_stacks.get().get(&key).map(UndoStack::can_redo).unwrap_or(false)
                                                }
                                                on:click=on_redo
                                            >
                                                "↷ 恢复"
                                            </button>
                                            <button
                                                type="button"
                                                class="qingmei-btn qingmei-btn--sm qingmei-btn--soft"
                                                on:click=move |_| statute_drawer_open.set(true)
                                            >
                                                "§ 查法条并引用"
                                            </button>
                                        </div>
                                        <span class="qingmei-badge">
                                            {move || format!("字数：{}", current_char_count())}
                                        </span>
                                    </div>

                                    <textarea
                                        class="qingmei-textarea"
                                        style="min-height:220px;font-size:inherit;"
                                        placeholder="请按「结论 + 法律依据 + 案情分析」三段论规范作答，系统将防抖自动保存（断网自动入本地队列）..."
                                        readonly=move || report.get().is_some()
                                        prop:value=move || {
                                            let key = (q_id_sv.get_value(), active_sub_id());
                                            subj_stacks
                                                .get()
                                                .get(&key)
                                                .map(UndoStack::current)
                                                .unwrap_or_default()
                                        }
                                        on:input=on_text_input
                                    ></textarea>

                                    <div class="qingmei-row-between">
                                        <div class="qingmei-row">
                                            <button
                                                type="button"
                                                class="qingmei-btn qingmei-btn--sm"
                                                disabled=move || current_idx.get() == 0
                                                on:click=move |_| {
                                                    current_idx.update(|i| *i = i.saturating_sub(1));
                                                    current_sub_idx.set(0);
                                                }
                                            >
                                                "← 上一题"
                                            </button>
                                            <button
                                                type="button"
                                                class="qingmei-btn qingmei-btn--sm"
                                                disabled=move || current_idx.get() + 1 >= total
                                                on:click=move |_| {
                                                    current_idx.update(|i| if *i + 1 < total { *i += 1 });
                                                    current_sub_idx.set(0);
                                                }
                                            >
                                                "下一题 →"
                                            </button>
                                        </div>

                                        <button
                                            type="button"
                                            class="qingmei-btn qingmei-btn--primary"
                                            disabled=move || ai_scoring.get()
                                            on:click=on_ai_score
                                        >
                                            {move || if ai_scoring.get() { "AI 判分中..." } else { "✦ AI 主观题智能判分" }}
                                        </button>
                                    </div>

                                    // AI Subjective Grading Report Card
                                    {move || {
                                        let key = (q_id_sv.get_value(), active_sub_id());
                                        ai_scores.get().get(&key).cloned().map(|res| {
                                            view! {
                                                <div class="qingmei-card qingmei-stack" style="background:var(--bg-subtle);">
                                                    <div class="qingmei-row-between">
                                                        <strong>"AI 主观题评分报告"</strong>
                                                        <span class="qingmei-badge qingmei-badge--success">
                                                            {format!("得分 {:.1} / {:.1}", res.earned_score, res.max_score)}
                                                        </span>
                                                    </div>
                                                    <p style="margin:0;font-size:13.5px;">{res.overall_comment}</p>
                                                    <div class="qingmei-stack" style="gap:6px;">
                                                        {res.points
                                                            .into_iter()
                                                            .map(|pt| {
                                                                view! {
                                                                    <div class="qingmei-tree-row" style="background:var(--bg-surface);border:1px solid var(--border);border-radius:var(--radius-sm);padding:8px 10px;">
                                                                        <div>
                                                                            <div style="font-weight:600;font-size:13.5px;">{pt.point}</div>
                                                                            {pt.feedback.map(|f| view! { <div style="font-size:12.5px;color:var(--text-secondary);">{f}</div> })}
                                                                        </div>
                                                                        <span class=if pt.hit { "qingmei-badge qingmei-badge--success" } else { "qingmei-badge qingmei-badge--danger" }>
                                                                            {format!("{:.1}/{:.1}", pt.earned_score, pt.max_score)}
                                                                        </span>
                                                                    </div>
                                                                }
                                                            })
                                                            .collect_view()}
                                                    </div>
                                                </div>
                                            }
                                        })
                                    }}

                                    // Reference answer shown in review mode
                                    <Show when=move || review_mode.get()>
                                        {move || {
                                            let sidx = current_sub_idx.get();
                                            let ref_html = sub_questions_sv
                                                .with_value(|list| {
                                                    list.get(sidx)
                                                        .and_then(|s| s.reference_answer_html.clone())
                                                })
                                                .or_else(|| q_analysis_sv.get_value());
                                            if let Some(html) = ref_html {
                                                let sig = Signal::derive(move || html.clone());
                                                view! {
                                                    <div class="qingmei-alert qingmei-alert--info qingmei-stack">
                                                        <strong>"参考答案与采分点解析"</strong>
                                                        <RichText html=sig />
                                                    </div>
                                                }.into_any()
                                            } else {
                                                ().into_any()
                                            }
                                        }}
                                    </Show>
                                </div>
                            </div>
                        }.into_any()
                    } else {
                        // ====================================================
                        // OBJECTIVE CBT WORKSPACE
                        // ====================================================
                        let stem_sig = Signal::derive({
                            let s = q.stem_html.clone();
                            move || s.clone()
                        });
                        let options = q.options.clone();
                        let analysis_opt = q.analysis_html.clone();
                        let correct_ans = q.correct_answer.clone();
                        let kps = q.knowledge_points.clone();
                        let has_vid = q.has_video_analysis;
                        let vid_id = q.video_id.clone().unwrap_or_else(|| q.id.clone());
                        let qid_vid = q.id.clone();

                        view! {
                            <div class="qingmei-cbt-body">
                                <div class="qingmei-cbt-pane qingmei-stack">
                                    <div class="qingmei-row-between">
                                        <div class="qingmei-row">
                                            <span class="qingmei-badge qingmei-badge--accent">
                                                {format!("第 {} / {} 题 · {}", idx + 1, total, kind_badge_label(q.kind))}
                                            </span>
                                            {q.year.clone().map(|y| view! { <span class="qingmei-badge">{y}</span> })}
                                            {q.source_name.clone().map(|s| view! { <span class="qingmei-badge">{s}</span> })}
                                        </div>
                                        <div class="qingmei-row">
                                            <button
                                                type="button"
                                                class={
                                                    let qf = qid_flag.clone();
                                                    move || if flagged.get().contains(&qf) { "qingmei-btn qingmei-btn--sm qingmei-btn--primary" } else { "qingmei-btn qingmei-btn--sm" }
                                                }
                                                on:click=move |_| toggle_flag_current()
                                            >
                                                {
                                                    let qf = qid_flag.clone();
                                                    move || if flagged.get().contains(&qf) { "? 已标记 (M)" } else { "? 标记 (M)" }
                                                }
                                            </button>
                                            <button
                                                type="button"
                                                class="qingmei-btn qingmei-btn--sm"
                                                on:click=toggle_favorite_current
                                            >
                                                {move || if favorited.get().contains(&qid_fav) { "★ 已收藏" } else { "☆ 收藏" }}
                                            </button>
                                        </div>
                                    </div>

                                    <RichText html=stem_sig />

                                    <div>
                                        {options
                                            .into_iter()
                                            .map(|opt| {
                                                let key = opt.key.clone();
                                                let key_click = opt.key.clone();
                                                let qid_sel = qid.clone();
                                                let opt_sig = Signal::derive(move || opt.content_html.clone());
                                                let is_selected = move || {
                                                    let cur = answers.get().get(&qid_sel).cloned().unwrap_or_default();
                                                    cur.split(',').any(|k| k == key)
                                                };
                                                view! {
                                                    <button
                                                        type="button"
                                                        class=move || {
                                                            if is_selected() {
                                                                "qingmei-cbt-option qingmei-cbt-option--selected"
                                                            } else {
                                                                "qingmei-cbt-option"
                                                            }
                                                        }
                                                        on:click=move |_| select_objective_option(key_click.clone())
                                                    >
                                                        <span class="qingmei-cbt-option-key">{opt.key}</span>
                                                        <div style="flex:1;">
                                                            <RichText html=opt_sig />
                                                        </div>
                                                    </button>
                                                }
                                            })
                                            .collect_view()}
                                    </div>

                                    // Post-submit explanation panel in review mode
                                    <Show when=move || review_mode.get()>
                                        <div class="qingmei-alert qingmei-alert--info qingmei-stack">
                                            <div class="qingmei-row-between">
                                                <strong>
                                                    {format!(
                                                        "参考答案：{}",
                                                        correct_ans.clone().unwrap_or_else(|| "见解析".to_string())
                                                    )}
                                                </strong>
                                                {if has_vid {
                                                    let qv = qid_vid.clone();
                                                    let vv = vid_id.clone();
                                                    view! {
                                                        <button
                                                            type="button"
                                                            class="qingmei-btn qingmei-btn--sm qingmei-btn--primary"
                                                            on:click=move |_| open_teacher_video(qv.clone(), vv.clone())
                                                        >
                                                            "▶ 名师视频解析"
                                                        </button>
                                                    }.into_any()
                                                } else {
                                                    ().into_any()
                                                }}
                                            </div>
                                            {if !kps.is_empty() {
                                                view! {
                                                    <div class="qingmei-chip-bar">
                                                        {kps.iter().map(|kp| view! { <span class="qingmei-badge qingmei-badge--accent">{kp.clone()}</span> }).collect_view()}
                                                    </div>
                                                }.into_any()
                                            } else {
                                                ().into_any()
                                            }}
                                            {analysis_opt.clone().map(|html| {
                                                let sig = Signal::derive(move || html.clone());
                                                view! { <RichText html=sig /> }
                                            })}
                                        </div>
                                    </Show>

                                    <div class="qingmei-row-between" style="padding-top:10px;border-top:1px solid var(--cbt-border);">
                                        <button
                                            type="button"
                                            class="qingmei-btn"
                                            disabled=move || current_idx.get() == 0
                                            on:click=move |_| current_idx.update(|i| *i = i.saturating_sub(1))
                                        >
                                            "← 上一题"
                                        </button>
                                        <span class="qingmei-desktop-only" style="font-size:12px;color:var(--cbt-muted);">
                                            "快捷键：1-4 / A-D 选答 · ←/→ 切题 · M 标记疑难"
                                        </span>
                                        <button
                                            type="button"
                                            class="qingmei-btn qingmei-btn--primary"
                                            disabled=move || current_idx.get() + 1 >= total
                                            on:click=move |_| current_idx.update(|i| if *i + 1 < total { *i += 1 })
                                        >
                                            "下一题 →"
                                        </button>
                                    </div>
                                </div>

                                // Desktop Right Answer Sheet Sidebar
                                <aside class="qingmei-cbt-pane qingmei-cbt-desktop-sheet">
                                    <AnswerSheet
                                        items=sheet_items
                                        current_index=current_idx
                                        on_select=on_select_sheet
                                    />
                                </aside>
                            </div>
                        }.into_any()
                    }
                }}
            </Show>

            // Mobile Answer Sheet Modal
            <Modal open=mobile_sheet_open title="机考答题卡">
                <AnswerSheet
                    items=sheet_items
                    current_index=current_idx
                    on_select=on_select_sheet
                />
            </Modal>

            // Embedded Slide-Over Offline FTS5《法律法规汇编》Statute Search Drawer
            <Show when=move || statute_drawer_open.get()>
                <div
                    class="qingmei-statute-drawer-backdrop"
                    on:click=move |_| statute_drawer_open.set(false)
                >
                    <div
                        class="qingmei-statute-drawer qingmei-stack"
                        on:click=move |ev| ev.stop_propagation()
                    >
                        <div class="qingmei-row-between">
                            <h3 style="margin:0;">"§ 离线《法律法规汇编》速查"</h3>
                            <button
                                type="button"
                                class="qingmei-btn qingmei-btn--sm qingmei-btn--ghost"
                                on:click=move |_| statute_drawer_open.set(false)
                            >
                                "✕"
                            </button>
                        </div>

                        <form
                            class="qingmei-row"
                            style="flex-wrap:nowrap;"
                            on:submit=move |ev| {
                                ev.prevent_default();
                                run_statute_search();
                            }
                        >
                            <input
                                type="search"
                                class="qingmei-input"
                                placeholder="多关键词空格分隔，如：民法典 善意取得"
                                prop:value=move || statute_kw.get()
                                on:input=move |ev| statute_kw.set(event_target_value(&ev))
                            />
                            <button type="submit" class="qingmei-btn qingmei-btn--primary" style="white-space:nowrap;">
                                "检索"
                            </button>
                        </form>

                        <div style="flex:1;overflow-y:auto;" class="qingmei-stack">
                            <Show
                                when=move || !statute_searching.get()
                                fallback=|| view! { <div class="qingmei-empty">"正在检索本地 SQLite FTS5 法条索引..."</div> }
                            >
                                <Show
                                    when=move || !statute_hits.get().is_empty()
                                    fallback=|| view! {
                                        <div class="qingmei-empty">
                                            "输入关键词即可离线毫秒级检索《法律法规汇编》。若尚未同步法条，请前往「法条与背诵」一键同步。"
                                        </div>
                                    }
                                >
                                    <For
                                        each=move || statute_hits.get()
                                        key=|h| h.article_id.clone()
                                        children=move |hit| {
                                            let citation = format!("《{}》{}", hit.law_title, hit.article_no);
                                            let snip_sig = Signal::derive(move || hit.snippet_html.clone());
                                            view! {
                                                <div class="qingmei-card qingmei-stack" style="padding:12px 14px;gap:6px;">
                                                    <div class="qingmei-row-between">
                                                        <strong style="font-size:13.5px;color:var(--accent);">{citation.clone()}</strong>
                                                        <button
                                                            type="button"
                                                            class="qingmei-btn qingmei-btn--sm qingmei-btn--soft"
                                                            disabled=move || report.get().is_some()
                                                            on:click=move |_| {
                                                                if report.get_untracked().is_some() {
                                                                    return;
                                                                }
                                                                if let Some(q) = current_question.get_untracked() {
                                                                    let sub_id = q
                                                                        .sub_questions
                                                                        .get(current_sub_idx.get_untracked())
                                                                        .map(|s| s.id.clone())
                                                                        .unwrap_or_default();
                                                                    let key = (q.id.clone(), sub_id.clone());
                                                                    let mut next_val = String::new();
                                                                    subj_stacks.update(|map| {
                                                                        let st = map
                                                                            .entry(key)
                                                                            .or_insert_with(|| UndoStack::new(String::new()));
                                                                        next_val = format!("{}根据{}，", st.current(), citation);
                                                                        st.push(next_val.clone());
                                                                    });
                                                                    schedule_subj_save.run((q.id, sub_id, next_val));
                                                                    ctx.notify("已插入法条引用至作答区");
                                                                }
                                                            }
                                                        >
                                                            "引用至作答区"
                                                        </button>
                                                    </div>
                                                    <RichText html=snip_sig />
                                                </div>
                                            }
                                        }
                                    />
                                </Show>
                            </Show>
                        </div>
                    </div>
                </div>
            </Show>

            // Teacher Video Explanation Modal
            <Modal open=video_modal_open title="名师视频解析" wide=true>
                {move || {
                    if video_loading.get() {
                        view! { <div class="qingmei-empty">"正在加载名师视频解析..."</div> }.into_any()
                    } else if let Some(err) = video_error.get() {
                        view! { <div class="qingmei-alert qingmei-alert--danger">{err}</div> }.into_any()
                    } else if let Some(info) = video_play_info.get() {
                        let on_prog = Callback::new(move |_secs: f64| {});
                        view! {
                            <TcPlayerView
                                play_info=info
                                audio_only=video_audio_only
                                on_progress=on_prog
                            />
                        }.into_any()
                    } else {
                        view! { <div class="qingmei-empty">"暂无名师视频解析"</div> }.into_any()
                    }
                }}
            </Modal>
        </div>
    }
}

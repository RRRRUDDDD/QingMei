//! Course Notes page — grouped by course/productspec, explicitly distinct from
//! Question Bank Notes, with inline edit/save (owned by Worker D).

use std::collections::BTreeMap;

use leptos::prelude::*;
use leptos_router::components::A;
use qingmei_shared::{CourseNoteItem, PageResult, SaveCourseNoteRequest};

use crate::ipc;
use crate::pages::course::helpers::{format_duration, format_timestamp_datetime, PaginationBar};
use crate::state::AppContext;

#[component]
pub fn CourseNotesPage() -> impl IntoView {
    let ctx = use_context::<AppContext>().unwrap_or_default();
    let page = RwSignal::new(1_u32);
    let course_filter = RwSignal::new(Option::<String>::None);
    let req_seq = RwSignal::new(0u64);

    let loading = RwSignal::new(true);
    let error_msg = RwSignal::new(Option::<String>::None);
    let data = RwSignal::new(PageResult::<CourseNoteItem>::default());

    // Inline editor state
    let editing_note_id = RwSignal::new(Option::<String>::None);
    let edit_draft = RwSignal::new(String::new());
    let saving = RwSignal::new(false);

    Effect::new(move |_| {
        let p = page.get();
        let cf = course_filter.get();
        let seq = crate::utils::next_req_seq(req_seq);
        loading.set(true);
        error_msg.set(None);
        leptos::task::spawn_local(async move {
            match ipc::course_list_notes(cf, p, 20).await {
                Ok(res) => {
                    if crate::utils::is_current_req(req_seq, seq) {
                        let _ = data.try_set(res);
                    }
                }
                Err(e) => {
                    if crate::utils::is_current_req(req_seq, seq) {
                        let _ = error_msg.try_set(Some(e.to_string()));
                    }
                }
            }
            if crate::utils::is_current_req(req_seq, seq) {
                let _ = loading.try_set(false);
            }
        });
    });

    // Group notes by (course_id, spec_id)
    let grouped_notes = Memo::new(move |_| {
        let mut groups: BTreeMap<(String, String), (String, Vec<CourseNoteItem>)> = BTreeMap::new();
        for note in data.get().records {
            let spec = note.spec_id.clone().unwrap_or_default();
            let title = note
                .course_title
                .clone()
                .filter(|s| !s.is_empty())
                .unwrap_or_else(|| format!("课程 {}", note.course_id));
            groups
                .entry((note.course_id.clone(), spec))
                .or_insert_with(|| (title, Vec::new()))
                .1
                .push(note);
        }
        groups
            .into_iter()
            .map(|((cid, spec), (title, items))| (cid, spec, title, items))
            .collect::<Vec<_>>()
    });

    let save_inline_edit = move |note: CourseNoteItem| {
        let content = edit_draft.get_untracked();
        if content.trim().is_empty() {
            ctx.notify("课程笔记内容不能为空");
            return;
        }
        saving.set(true);
        leptos::task::spawn_local(async move {
            let req = SaveCourseNoteRequest {
                note_id: Some(note.id.clone()),
                course_id: note.course_id.clone(),
                spec_id: note.spec_id.clone(),
                lesson_id: note.lesson_id.clone(),
                video_position_secs: note.video_position_secs,
                content,
            };
            match ipc::course_save_note(req).await {
                Ok(updated) => {
                    let _ = data.try_update(|page_res| {
                        if let Some(target) =
                            page_res.records.iter_mut().find(|n| n.id == updated.id)
                        {
                            *target = updated.clone();
                        }
                    });
                    let _ = editing_note_id.try_set(None);
                    ctx.notify("课程笔记已更新");
                }
                Err(e) => ctx.notify(format!("保存失败：{e}")),
            }
            let _ = saving.try_set(false);
        });
    };

    let has_more = Signal::derive(move || data.get().has_more);
    let total = Signal::derive(move || data.get().total);

    view! {
        <section class="qingmei-course-shell">
            <div class="qingmei-c-header">
                <div>
                    <div class="qingmei-c-title-group">
                        <h2 class="qingmei-c-title">"课程笔记"</h2>
                        <span class="qingmei-c-badge qingmei-c-badge-emerald">"按课程 / 班型归档"</span>
                        <span class="qingmei-c-badge qingmei-c-badge-slate">"独立于题库笔记"</span>
                    </div>
                    <p class="qingmei-c-subtitle">
                        "记录在课程学习与视频播放过程中整理的随堂笔记，与个人题库中的题目笔记相互独立。"
                    </p>
                </div>
                <div class="qingmei-c-row">
                    {move || {
                        course_filter.get().is_some().then(|| view! {
                            <button
                                type="button"
                                class="qingmei-c-btn"
                                on:click=move |_| {
                                    course_filter.set(None);
                                    page.set(1);
                                }
                            >
                                "查看全部课程"
                            </button>
                        })
                    }}
                    <A href="/courses" attr:class="qingmei-c-btn">"去听课记笔记"</A>
                </div>
            </div>

            {move || {
                error_msg
                    .get()
                    .map(|err| view! { <div class="qingmei-c-error">{err}</div> })
            }}

            {move || {
                if loading.get() {
                    view! { <div class="qingmei-c-loading">"正在加载课程笔记..."</div> }.into_any()
                } else {
                    let groups = grouped_notes.get();
                    if groups.is_empty() {
                        view! {
                            <div class="qingmei-c-empty">
                                "暂无课程笔记，可在课时播放页右侧「随堂笔记」标签中随时记录。"
                            </div>
                        }
                            .into_any()
                    } else {
                        view! {
                            <div class="qingmei-c-stack">
                                {groups
                                    .into_iter()
                                    .map(|(cid, spec, course_title, notes)| {
                                        let cid_filter = cid.clone();
                                        let course_href = format!("/courses/{cid}");
                                        view! {
                                            <div class="qingmei-c-card">
                                                <div class="qingmei-c-between" style="margin-bottom: 12px; padding-bottom: 8px; border-bottom: 1px solid var(--border, #e2e8f0);">
                                                    <div class="qingmei-c-row">
                                                        <strong style="font-size: 16px;">{course_title}</strong>
                                                        {(!spec.is_empty()).then(|| view! {
                                                            <span class="qingmei-c-badge">{format!("规格 {spec}")}</span>
                                                        })}
                                                        <span class="qingmei-course-meta">{format!("{} 条课程笔记", notes.len())}</span>
                                                    </div>
                                                    <div class="qingmei-c-row">
                                                        <button
                                                            type="button"
                                                            class="qingmei-c-btn-ghost"
                                                            on:click=move |_| {
                                                                course_filter.set(Some(cid_filter.clone()));
                                                                page.set(1);
                                                            }
                                                        >
                                                            "只看此课程"
                                                        </button>
                                                        <A href=course_href attr:class="qingmei-c-btn">"进入课程"</A>
                                                    </div>
                                                </div>

                                                <div class="qingmei-c-stack">
                                                    {notes
                                                        .into_iter()
                                                        .map(|note| {
                                                            let note_id = note.id.clone();
                                                            let note_id_cmp = note_id.clone();
                                                            let note_id_btn = note_id.clone();
                                                            let note_for_save = note.clone();
                                                            let init_content = note.content.clone();
                                                            let play_href = format!(
                                                                "/courses/{}/lesson/{}",
                                                                note.course_id, note.lesson_id
                                                            );
                                                            let lesson_label = note
                                                                .lesson_title
                                                                .clone()
                                                                .unwrap_or_else(|| format!("课时 {}", note.lesson_id));
                                                            view! {
                                                                <article style="padding: 12px; border: 1px solid var(--border, #e2e8f0); border-radius: 10px; background: var(--bg-primary, #f7f8fa);">
                                                                    <div class="qingmei-c-between" style="margin-bottom: 8px;">
                                                                        <div class="qingmei-c-row">
                                                                            <span style="font-weight: 600; font-size: 14px;">{lesson_label}</span>
                                                                            {note.video_position_secs.map(|pos| view! {
                                                                                <span class="qingmei-c-badge">{format!("视频 {}", format_duration(pos))}</span>
                                                                            })}
                                                                            <span class="qingmei-course-meta">{format_timestamp_datetime(&note.updated_at)}</span>
                                                                        </div>
                                                                        <div class="qingmei-c-row">
                                                                            <A href=play_href attr:class="qingmei-c-btn-ghost">"回看课时"</A>
                                                                            <button
                                                                                type="button"
                                                                                class="qingmei-c-btn"
                                                                                on:click=move |_| {
                                                                                    edit_draft.set(init_content.clone());
                                                                                    editing_note_id.set(Some(note_id_btn.clone()));
                                                                                }
                                                                            >
                                                                                "编辑"
                                                                            </button>
                                                                        </div>
                                                                    </div>

                                                                    {move || {
                                                                        if editing_note_id.get().as_deref() == Some(note_id_cmp.as_str()) {
                                                                            let nf = note_for_save.clone();
                                                                            view! {
                                                                                <div class="qingmei-c-stack">
                                                                                    <textarea
                                                                                        class="qingmei-c-textarea"
                                                                                        rows="5"
                                                                                        prop:value=move || edit_draft.get()
                                                                                        on:input=move |ev| edit_draft.set(event_target_value(&ev))
                                                                                    ></textarea>
                                                                                    <div class="qingmei-c-row">
                                                                                        <button
                                                                                            type="button"
                                                                                            class="qingmei-c-btn-primary"
                                                                                            disabled=move || saving.get()
                                                                                            on:click=move |_| save_inline_edit(nf.clone())
                                                                                        >
                                                                                            {move || if saving.get() { "保存中..." } else { "保存修改" }}
                                                                                        </button>
                                                                                        <button
                                                                                            type="button"
                                                                                            class="qingmei-c-btn"
                                                                                            on:click=move |_| editing_note_id.set(None)
                                                                                        >
                                                                                            "取消"
                                                                                        </button>
                                                                                    </div>
                                                                                </div>
                                                                            }.into_any()
                                                                        } else {
                                                                            view! {
                                                                                <div style="white-space: pre-wrap; line-height: 1.65; font-size: 14px;">
                                                                                    {note.content.clone()}
                                                                                </div>
                                                                            }.into_any()
                                                                        }
                                                                    }}
                                                                </article>
                                                            }
                                                        })
                                                        .collect_view()}
                                                </div>
                                            </div>
                                        }
                                    })
                                    .collect_view()}
                            </div>
                        }
                            .into_any()
                    }
                }
            }}

            <PaginationBar page=page has_more=has_more total=total />
        </section>
    }
}

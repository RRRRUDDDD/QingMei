//! Question Search Page (`/search-question`):
//! - Keyword & official question-ID search (`ipc::qb_search_questions`)
//! - Collapsible official Fakao / Fashuo question-ID format rules helper
//! - Paginated results -> direct jump to CBT exercise or Teacher Video explanation modal (`TcPlayerView`).

use leptos::prelude::*;
use leptos::task::spawn_local;
use leptos_router::components::A;
use qingmei_shared::{
    LessonPlayInfo, QuestionKind, QuestionSearchItem, QuestionSearchRequest,
    TeacherVideoSignRequest,
};

use crate::components::common::{Modal, RichText};
use crate::components::tcplayer::TcPlayerView;
use crate::ipc;
use crate::pages::question::teacher_sign_to_play_info;
use crate::state::AppContext;

fn kind_label(kind: QuestionKind) -> &'static str {
    match kind {
        QuestionKind::SingleChoice => "单选题",
        QuestionKind::MultiChoice => "多选题",
        QuestionKind::IndefiniteChoice => "不定项",
        QuestionKind::Subjective => "主观题",
        QuestionKind::CaseAnalysis => "案例分析",
        QuestionKind::Unknown => "题目",
    }
}

/// Detects whether input tokens look like official question IDs (e.g. `2023-01-001`, `10420220101`).
fn parse_question_ids(raw: &str) -> Vec<String> {
    raw.split(|c: char| c.is_whitespace() || c == ',' || c == '，' || c == ';')
        .map(str::trim)
        .filter(|tok| {
            !tok.is_empty()
                && tok
                    .chars()
                    .all(|c| c.is_ascii_alphanumeric() || c == '-' || c == '_')
                && tok.chars().any(|c| c.is_ascii_digit())
        })
        .map(ToOwned::to_owned)
        .collect()
}

#[component]
pub fn SearchQuestionPage() -> impl IntoView {
    let ctx = expect_context::<AppContext>();

    let query_input = RwSignal::new(String::new());
    let show_rules = RwSignal::new(false);
    let page_num = RwSignal::new(1u32);
    let total = RwSignal::new(0u64);
    let has_more = RwSignal::new(false);
    let results = RwSignal::new(Vec::<QuestionSearchItem>::new());
    let loading = RwSignal::new(false);
    let searched = RwSignal::new(false);
    let error = RwSignal::new(Option::<String>::None);

    // Detail & teacher video modal
    let detail_modal_open = RwSignal::new(false);
    let selected_item = RwSignal::new(Option::<QuestionSearchItem>::None);
    let video_play_info = RwSignal::new(Option::<LessonPlayInfo>::None);
    let video_loading = RwSignal::new(false);
    let video_audio_only = RwSignal::new(false);
    let search_seq = RwSignal::new(0u64);
    let video_seq = RwSignal::new(0u64);

    let run_search = move |target_page: u32| {
        let kw = query_input.get_untracked().trim().to_string();
        if kw.is_empty() {
            error.set(Some("请输入关键词或官方题号后再搜索".to_string()));
            return;
        }
        let ids = parse_question_ids(&kw);
        let biz = ctx.business_type.get_untracked();
        let seq = crate::utils::next_req_seq(search_seq);
        loading.set(true);
        searched.set(true);
        error.set(None);
        page_num.set(target_page);

        spawn_local(async move {
            let req = QuestionSearchRequest {
                business_type: biz,
                keyword: kw,
                question_ids: ids,
                page_num: target_page,
                page_size: 20,
            };
            match ipc::qb_search_questions(req).await {
                Ok(page) => {
                    if !crate::utils::is_current_req(search_seq, seq) {
                        return;
                    }
                    let _ = total.try_set(page.total);
                    let _ = has_more.try_set(page.has_more);
                    let _ = results.try_set(page.records);
                }
                Err(err) => {
                    if crate::utils::is_current_req(search_seq, seq) {
                        let _ = error.try_set(Some(format!("搜题失败：{}", err.message)));
                    }
                }
            }
            if crate::utils::is_current_req(search_seq, seq) {
                let _ = loading.try_set(false);
            }
        });
    };

    let open_detail = move |item: QuestionSearchItem| {
        let qid = item.question_id.clone();
        let has_video = item.has_video_analysis;
        selected_item.set(Some(item));
        video_play_info.set(None);
        detail_modal_open.set(true);
        if has_video {
            let seq = crate::utils::next_req_seq(video_seq);
            video_loading.set(true);
            spawn_local(async move {
                let req = TeacherVideoSignRequest {
                    question_id: qid.clone(),
                    video_id: qid.clone(),
                };
                if let Ok(sign) = ipc::pb_teacher_video_sign(req).await {
                    if crate::utils::is_current_req(video_seq, seq) {
                        let _ = video_play_info.try_set(Some(teacher_sign_to_play_info(qid, sign)));
                    }
                }
                if crate::utils::is_current_req(video_seq, seq) {
                    let _ = video_loading.try_set(false);
                }
            });
        }
    };

    view! {
        <section class="qingmei-page">
            <div class="qingmei-page-header">
                <div>
                    <h1 class="qingmei-page-title">"搜题检索与题号直达"</h1>
                    <p class="qingmei-page-subtitle">
                        "支持题干关键词模糊检索及法考 / 法硕官方题号直达题目与名师视频解析。"
                    </p>
                </div>
                <button
                    type="button"
                    class="qingmei-btn qingmei-btn--soft"
                    on:click=move |_| show_rules.update(|v| *v = !*v)
                >
                    {move || if show_rules.get() { "收起题号规则说明 ▴" } else { "查看法考 / 法硕题号规则 ▾" }}
                </button>
            </div>

            // Collapsible Official Question-ID Rules Helper
            <Show when=move || show_rules.get()>
                <div class="qingmei-card qingmei-stack" style="background:var(--bg-subtle);">
                    <h3 class="qingmei-card-title">"官方题号格式规则说明"</h3>
                    <div class="qingmei-grid-2">
                        <div class="qingmei-card">
                            <strong>"法考题号规则（businessTypeId = 104）"</strong>
                            <ul style="margin:8px 0 0;padding-left:18px;font-size:13.5px;color:var(--text-secondary);">
                                <li>"客观题示例：" <code>"2023-01-001"</code> "（年份-卷一/卷二-题号）"</li>
                                <li>"主观题示例：" <code>"2023-04-002"</code> "（年份-主观卷-第 2 题）"</li>
                                <li>"多题号检索：用空格或逗号分隔多个题号，系统将自动按题号精准匹配。"</li>
                            </ul>
                        </div>
                        <div class="qingmei-card">
                            <strong>"法硕题号规则（businessTypeId = 90）"</strong>
                            <ul style="margin:8px 0 0;padding-left:18px;font-size:13.5px;color:var(--text-secondary);">
                                <li>"专业基础课 / 综合课：支持按「年份 + 科目标识 + 题号」（如 " <code>"2023-FX-012"</code> " / " <code>"2023-FFX-035"</code> "）直达。"</li>
                                <li>"关键词检索：输入案情关键词或法条术语（如“表见代理”“正当防卫”），支持分页浏览。"</li>
                            </ul>
                        </div>
                    </div>
                </div>
            </Show>

            // Search Bar
            <form
                class="qingmei-card qingmei-row"
                style="flex-wrap:nowrap;"
                on:submit=move |ev| {
                    ev.prevent_default();
                    run_search(1);
                }
            >
                <input
                    type="search"
                    class="qingmei-input"
                    placeholder="输入题干关键词或官方题号（如 2023-01-001、善意取得）..."
                    prop:value=move || query_input.get()
                    on:input=move |ev| query_input.set(event_target_value(&ev))
                />
                <button
                    type="submit"
                    class="qingmei-btn qingmei-btn--primary"
                    style="white-space:nowrap;"
                    disabled=move || loading.get()
                >
                    {move || if loading.get() { "搜索中..." } else { "搜索题目" }}
                </button>
            </form>

            <Show when=move || error.get().is_some()>
                <div class="qingmei-alert qingmei-alert--danger">
                    {move || error.get().unwrap_or_default()}
                </div>
            </Show>

            // Search Results
            <Show when=move || searched.get()>
                <div class="qingmei-card qingmei-stack">
                    <div class="qingmei-row-between">
                        <strong>{move || format!("共找到 {} 道匹配题目", total.get())}</strong>
                        <span class="qingmei-badge">{move || format!("第 {} 页", page_num.get())}</span>
                    </div>

                    <Show
                        when=move || !loading.get()
                        fallback=|| view! { <div class="qingmei-empty">"正在检索题库..."</div> }
                    >
                        <Show
                            when=move || !results.get().is_empty()
                            fallback=|| view! {
                                <div class="qingmei-empty">"未找到符合条件的题目，请尝试更换关键词或核对题号格式。"</div>
                            }
                        >
                            <div class="qingmei-stack">
                                <For
                                    each=move || results.get()
                                    key=|item| item.question_id.clone()
                                    children=move |item| {
                                        let item_detail = item.clone();
                                        let ex_href = format!("/exercise/{}", item.question_id);
                                        let snippet = Signal::derive(move || item.stem_snippet_html.clone());
                                        view! {
                                            <div class="qingmei-tree-node" style="padding:14px 16px;">
                                                <div class="qingmei-row-between" style="margin-bottom:8px;">
                                                    <div class="qingmei-row">
                                                        <span class="qingmei-badge qingmei-badge--accent">
                                                            {kind_label(item.kind)}
                                                        </span>
                                                        {item.question_no.clone().map(|no| view! {
                                                            <span class="qingmei-badge">{format!("题号 {no}")}</span>
                                                        })}
                                                        {item.year.clone().map(|y| view! {
                                                            <span class="qingmei-badge">{y}</span>
                                                        })}
                                                        {item.subject_name.clone().map(|s| view! {
                                                            <span class="qingmei-badge">{s}</span>
                                                        })}
                                                        {if item.has_video_analysis {
                                                            view! { <span class="qingmei-badge qingmei-badge--info">"含名师视频解析"</span> }.into_any()
                                                        } else {
                                                            ().into_any()
                                                        }}
                                                    </div>
                                                    <div class="qingmei-row">
                                                        <button
                                                            type="button"
                                                            class="qingmei-btn qingmei-btn--sm qingmei-btn--soft"
                                                            on:click=move |_| open_detail(item_detail.clone())
                                                        >
                                                            "详情 / 视频"
                                                        </button>
                                                        <A href=ex_href attr:class="qingmei-btn qingmei-btn--sm qingmei-btn--primary">
                                                            "进入做题"
                                                        </A>
                                                    </div>
                                                </div>
                                                <RichText html=snippet />
                                                {item.source_name.map(|src| view! {
                                                    <div style="margin-top:6px;font-size:12px;color:var(--text-muted);">
                                                        "来源：" {src}
                                                    </div>
                                                })}
                                            </div>
                                        }
                                    }
                                />
                            </div>

                            <div class="qingmei-row-between">
                                <button
                                    type="button"
                                    class="qingmei-btn qingmei-btn--sm"
                                    disabled=move || page_num.get() <= 1 || loading.get()
                                    on:click=move |_| run_search(page_num.get_untracked().saturating_sub(1))
                                >
                                    "← 上一页"
                                </button>
                                <span style="font-size:13px;color:var(--text-secondary);">
                                    {move || format!("第 {} 页", page_num.get())}
                                </span>
                                <button
                                    type="button"
                                    class="qingmei-btn qingmei-btn--sm"
                                    disabled=move || !has_more.get() || loading.get()
                                    on:click=move |_| run_search(page_num.get_untracked() + 1)
                                >
                                    "下一页 →"
                                </button>
                            </div>
                        </Show>
                    </Show>
                </div>
            </Show>

            // Question Detail & Teacher Video Modal
            <Modal open=detail_modal_open title="题目详情与名师视频解析" wide=true>
                {move || {
                    if let Some(item) = selected_item.get() {
                        let snippet = Signal::derive(move || item.stem_snippet_html.clone());
                        let ex_href = format!("/exercise/{}", item.question_id);
                        view! {
                            <div class="qingmei-stack">
                                <div class="qingmei-row-between">
                                    <div class="qingmei-row">
                                        <span class="qingmei-badge qingmei-badge--accent">{kind_label(item.kind)}</span>
                                        {item.question_no.map(|no| view! { <span class="qingmei-badge">{no}</span> })}
                                        {item.subject_name.map(|s| view! { <span class="qingmei-badge">{s}</span> })}
                                    </div>
                                    <A href=ex_href attr:class="qingmei-btn qingmei-btn--sm qingmei-btn--primary">
                                        "在机考模拟器中练习"
                                    </A>
                                </div>
                                <div class="qingmei-card">
                                    <RichText html=snippet />
                                </div>
                                <Show when=move || item.has_video_analysis>
                                    <div class="qingmei-card qingmei-stack">
                                        <strong>"名师视频解析"</strong>
                                        {move || {
                                            if video_loading.get() {
                                                view! { <p class="qingmei-empty">"正在获取腾讯云点播正版签名..."</p> }.into_any()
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
                                                view! {
                                                    <p style="font-size:13px;color:var(--text-muted);">
                                                        "未获取到该题视频签名，请确认已登录并具备访问权限。"
                                                    </p>
                                                }.into_any()
                                            }
                                        }}
                                    </div>
                                </Show>
                            </div>
                        }.into_any()
                    } else {
                        view! { <div class="qingmei-empty">"未选择题目"</div> }.into_any()
                    }
                }}
            </Modal>
        </section>
    }
}

//! Watch History page — paginated recently watched lessons with resume button (owned by Worker D).

use leptos::prelude::*;
use leptos_router::components::A;
use qingmei_shared::{PageResult, WatchHistoryItem};

use crate::ipc;
use crate::pages::course::helpers::{format_duration, format_timestamp_datetime, PaginationBar};
use crate::state::AppContext;

#[component]
pub fn WatchHistoryPage() -> impl IntoView {
    let _ctx = use_context::<AppContext>();
    let page = RwSignal::new(1_u32);
    let loading = RwSignal::new(true);
    let error_msg = RwSignal::new(Option::<String>::None);
    let data = RwSignal::new(PageResult::<WatchHistoryItem>::default());
    let req_seq = RwSignal::new(0u64);

    Effect::new(move |_| {
        let p = page.get();
        let seq = crate::utils::next_req_seq(req_seq);
        loading.set(true);
        error_msg.set(None);
        leptos::task::spawn_local(async move {
            match ipc::study_watch_history(p, 20).await {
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

    let has_more = Signal::derive(move || data.get().has_more);
    let total = Signal::derive(move || data.get().total);

    view! {
        <section class="qingmei-course-shell">
            <div class="qingmei-c-header">
                <div class="qingmei-c-title-group">
                    <h2 class="qingmei-c-title">"观看历史"</h2>
                    <span class="qingmei-c-badge">
                        {move || format!("共 {} 条记录", data.get().total)}
                    </span>
                </div>
                <A href="/courses" attr:class="qingmei-c-btn">"返回我的课程"</A>
            </div>

            {move || {
                error_msg
                    .get()
                    .map(|err| view! { <div class="qingmei-c-error">{err}</div> })
            }}

            {move || {
                if loading.get() {
                    view! { <div class="qingmei-c-loading">"正在加载观看历史..."</div> }.into_any()
                } else {
                    let items = data.get().records;
                    if items.is_empty() {
                        view! {
                            <div class="qingmei-c-empty">"暂无观看历史记录，去课程页面开始学习吧。"</div>
                        }
                            .into_any()
                    } else {
                        view! {
                            <div class="qingmei-c-stack">
                                {items
                                    .into_iter()
                                    .map(|item| {
                                        let pct = if item.duration_secs > 0 {
                                            (item.last_play_position as f32 / item.duration_secs as f32 * 100.0)
                                                .clamp(0.0, 100.0)
                                        } else {
                                            0.0
                                        };
                                        let play_href = format!(
                                            "/courses/{}/lesson/{}",
                                            item.course_id, item.lesson_id
                                        );
                                        let course_href = format!("/courses/{}", item.course_id);
                                        view! {
                                            <article class="qingmei-c-card">
                                                <div class="qingmei-c-between">
                                                    <div style="flex: 1; min-width: 220px;">
                                                        <div class="qingmei-c-row" style="margin-bottom: 4px;">
                                                            <A href=course_href attr:class="qingmei-c-badge" attr:style="text-decoration:none;">
                                                                {item.course_title}
                                                            </A>
                                                            <span class="qingmei-course-meta">{format_timestamp_datetime(&item.watched_at)}</span>
                                                        </div>
                                                        <div style="font-weight: 600; font-size: 15px; margin-bottom: 6px;">
                                                            {item.lesson_title}
                                                        </div>
                                                        <div class="qingmei-c-between qingmei-course-meta" style="margin-bottom: 4px;">
                                                            <span>
                                                                {format!(
                                                                    "上次观看至 {} / {}",
                                                                    format_duration(item.last_play_position),
                                                                    format_duration(item.duration_secs)
                                                                )}
                                                            </span>
                                                            <span>{format!("{pct:.0}%")}</span>
                                                        </div>
                                                        <div class="qingmei-c-progress">
                                                            <div class="qingmei-c-progress-fill" style=format!("width: {pct:.1}%;")></div>
                                                        </div>
                                                    </div>
                                                    <A href=play_href attr:class="qingmei-c-btn-primary">"继续观看"</A>
                                                </div>
                                            </article>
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

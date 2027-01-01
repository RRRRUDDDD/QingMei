//! Notices page — System Messages & Mock Exam Contest tabs + "全部已读" action (owned by Worker D).

use leptos::prelude::*;
use qingmei_shared::{NoticeGroupType, NoticeItem, PageResult};

use crate::ipc;
use crate::pages::course::helpers::{format_timestamp_datetime, sanitize_rich_html, PaginationBar};
use crate::state::AppContext;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum NoticeTab {
    All,
    System,
    MockContest,
}

impl NoticeTab {
    fn group_id(self) -> Option<String> {
        match self {
            Self::All => None,
            Self::System => Some("system".to_string()),
            Self::MockContest => Some("mock_contest".to_string()),
        }
    }
}

#[component]
pub fn NoticesPage() -> impl IntoView {
    let ctx = use_context::<AppContext>().unwrap_or_default();
    let active_tab = RwSignal::new(NoticeTab::All);
    let page = RwSignal::new(1_u32);
    let loading = RwSignal::new(true);
    let marking = RwSignal::new(false);
    let error_msg = RwSignal::new(Option::<String>::None);
    let data = RwSignal::new(PageResult::<NoticeItem>::default());
    let req_seq = RwSignal::new(0u64);

    Effect::new(move |_| {
        let tab = active_tab.get();
        let p = page.get();
        let seq = crate::utils::next_req_seq(req_seq);
        loading.set(true);
        error_msg.set(None);
        leptos::task::spawn_local(async move {
            match ipc::study_notices_list(tab.group_id(), p, 20).await {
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

    let mark_all_read = move |_| {
        marking.set(true);
        leptos::task::spawn_local(async move {
            match ipc::study_notices_mark_all_read().await {
                Ok(()) => {
                    data.update(|res| {
                        for n in &mut res.records {
                            n.is_read = true;
                        }
                    });
                    ctx.notify("所有通知已标记为已读");
                }
                Err(e) => ctx.notify(format!("操作失败：{e}")),
            }
            marking.set(false);
        });
    };

    let unread_count = Memo::new(move |_| data.get().records.iter().filter(|n| !n.is_read).count());
    let has_more = Signal::derive(move || data.get().has_more);
    let total = Signal::derive(move || data.get().total);

    view! {
        <section class="qingmei-course-shell">
            <div class="qingmei-c-header">
                <div class="qingmei-c-title-group">
                    <h2 class="qingmei-c-title">"我的通知"</h2>
                    {move || {
                        let u = unread_count.get();
                        (u > 0).then(|| view! {
                            <span class="qingmei-c-badge qingmei-c-badge-red">{format!("{u} 条未读")}</span>
                        })
                    }}
                </div>
                <button
                    type="button"
                    class="qingmei-c-btn-primary"
                    disabled=move || marking.get()
                    on:click=mark_all_read
                >
                    {move || if marking.get() { "处理中..." } else { "全部已读" }}
                </button>
            </div>

            <div class="qingmei-c-tabs" role="tablist">
                {[
                    (NoticeTab::All, "全部通知"),
                    (NoticeTab::System, "系统消息"),
                    (NoticeTab::MockContest, "模考大赛"),
                ]
                    .into_iter()
                    .map(|(tab, label)| {
                        view! {
                            <button
                                type="button"
                                class=move || {
                                    if active_tab.get() == tab {
                                        "qingmei-c-tab active"
                                    } else {
                                        "qingmei-c-tab"
                                    }
                                }
                                on:click=move |_| {
                                    active_tab.set(tab);
                                    page.set(1);
                                }
                            >
                                {label}
                            </button>
                        }
                    })
                    .collect_view()}
            </div>

            {move || {
                error_msg
                    .get()
                    .map(|err| view! { <div class="qingmei-c-error">{err}</div> })
            }}

            {move || {
                if loading.get() {
                    view! { <div class="qingmei-c-loading">"正在加载通知消息..."</div> }.into_any()
                } else {
                    let list = data.get().records;
                    if list.is_empty() {
                        view! { <div class="qingmei-c-empty">"当前分类下暂无通知。"</div> }.into_any()
                    } else {
                        view! {
                            <div class="qingmei-c-stack">
                                {list
                                    .into_iter()
                                    .map(|notice| {
                                        let (group_label, group_cls) = match notice.group_type {
                                            NoticeGroupType::System => ("系统消息", "qingmei-c-badge"),
                                            NoticeGroupType::MockContest => ("模考大赛", "qingmei-c-badge qingmei-c-badge-amber"),
                                            NoticeGroupType::Other => ("学习提醒", "qingmei-c-badge qingmei-c-badge-slate"),
                                        };
                                        let body_html = sanitize_rich_html(&notice.content_html);
                                        view! {
                                            <article class="qingmei-c-card">
                                                <div class="qingmei-c-between" style="margin-bottom: 6px;">
                                                    <div class="qingmei-c-row">
                                                        {(!notice.is_read).then(|| view! {
                                                            <span class="qingmei-dot qingmei-dot-unlearned" title="未读"></span>
                                                        })}
                                                        <span class=group_cls>{group_label}</span>
                                                        <strong style="font-size: 15px;">{notice.title}</strong>
                                                    </div>
                                                    <span class="qingmei-course-meta">{format_timestamp_datetime(&notice.created_at)}</span>
                                                </div>
                                                <div class="qingmei-richtext-body" inner_html=body_html></div>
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

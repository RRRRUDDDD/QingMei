//! My Courses, Open Courses & Course Package Detail pages (owned by Worker D).

use std::collections::{BTreeSet, HashMap};

use leptos::prelude::*;
use leptos_router::components::A;
use leptos_router::hooks::use_params_map;
use qingmei_shared::{
    AfterClassExerciseItem, BusinessType, CourseChapterNode, CourseFilterTab, CourseLessonNode,
    CoursePackageDetail, CourseSummary, OpenCourseQuery, PageResult, TodayTaskItem,
};

use crate::ipc;
use crate::pages::course::helpers::{
    format_duration, sanitize_rich_html, schedule_status_meta, PaginationBar,
};
use crate::state::AppContext;

const FASHUO_OPEN_CATEGORIES: [(&str, &str); 5] = [
    ("", "全部分类"),
    ("fashuo-基础", "法硕基础导学"),
    ("fashuo-刑法", "刑法精讲"),
    ("fashuo-民法", "民法精讲"),
    ("fashuo-综合", "综合课串讲"),
];

const FAKAO_OPEN_CATEGORIES: [(&str, &str); 5] = [
    ("", "全部分类"),
    ("fakao-导学", "备考导学"),
    ("fakao-客观", "客观题精讲"),
    ("fakao-主观", "主观题案例"),
    ("fakao-新法", "新法速递"),
];

#[component]
pub fn MyCoursesPage() -> impl IntoView {
    let ctx = use_context::<AppContext>().unwrap_or_default();
    let main_tab = RwSignal::new(0_u8); // 0 = 我的课程, 1 = 公开课
    let my_filter = RwSignal::new(CourseFilterTab::Active);
    let page = RwSignal::new(1_u32);

    // Open course filters
    let open_category = RwSignal::new(String::new());
    let open_teacher = RwSignal::new(String::new());

    let loading = RwSignal::new(false);
    let error_msg = RwSignal::new(Option::<String>::None);
    let page_data = RwSignal::new(PageResult::<CourseSummary>::default());
    let known_teachers = RwSignal::new(BTreeSet::<String>::new());
    let list_seq = RwSignal::new(0u64);

    // Reset teacher pool when exam type or open category changes
    Effect::new(move |_| {
        let _biz = ctx.business_type.get();
        let _cat = open_category.get();
        known_teachers.set(BTreeSet::new());
    });

    Effect::new(move |_| {
        let biz = ctx.business_type.get();
        let tab_idx = main_tab.get();
        let filter = my_filter.get();
        let cur_page = page.get();
        let cat = open_category.get();
        let teacher = open_teacher.get();

        let seq = crate::utils::next_req_seq(list_seq);
        loading.set(true);
        error_msg.set(None);
        leptos::task::spawn_local(async move {
            let res = if tab_idx == 0 {
                ipc::course_my_list(biz, filter, None, cur_page, 12).await
            } else {
                ipc::course_open_list(OpenCourseQuery {
                    business_type: biz,
                    category_id: (!cat.is_empty()).then_some(cat),
                    teacher_id: (!teacher.is_empty()).then_some(teacher),
                    page_num: cur_page,
                    page_size: 12,
                })
                .await
            };
            if !crate::utils::is_current_req(list_seq, seq) {
                return;
            }
            match res {
                Ok(data) => {
                    if tab_idx == 1 {
                        let _ = known_teachers.try_update(|set| {
                            for c in &data.records {
                                for t in &c.teacher_names {
                                    if !t.trim().is_empty() {
                                        set.insert(t.clone());
                                    }
                                }
                            }
                        });
                    }
                    let _ = page_data.try_set(data);
                }
                Err(e) => {
                    let _ = error_msg.try_set(Some(e.to_string()));
                }
            }
            let _ = loading.try_set(false);
        });
    });

    let teacher_options = Memo::new(move |_| {
        known_teachers.get().into_iter().collect::<Vec<_>>()
    });

    let has_more = Signal::derive(move || page_data.get().has_more);
    let total = Signal::derive(move || page_data.get().total);

    view! {
        <section class="qingmei-course-shell">
            <div class="qingmei-c-header">
                <div class="qingmei-c-title-group">
                    <h2 class="qingmei-c-title">"课程学习"</h2>
                    <span class="qingmei-c-badge">
                        {move || ctx.business_type.get().display_name()}
                    </span>
                </div>
                <div class="qingmei-c-row">
                    <A href="/schedule" attr:class="qingmei-c-btn">"课程表"</A>
                    <A href="/watch-history" attr:class="qingmei-c-btn">"观看历史"</A>
                    <A href="/course-notes" attr:class="qingmei-c-btn">"课程笔记"</A>
                </div>
            </div>

            <div class="qingmei-c-tabs" role="tablist">
                <button
                    type="button"
                    class=move || if main_tab.get() == 0 { "qingmei-c-tab active" } else { "qingmei-c-tab" }
                    on:click=move |_| {
                        main_tab.set(0);
                        page.set(1);
                    }
                >
                    "我的课程"
                </button>
                <button
                    type="button"
                    class=move || if main_tab.get() == 1 { "qingmei-c-tab active" } else { "qingmei-c-tab" }
                    on:click=move |_| {
                        main_tab.set(1);
                        page.set(1);
                    }
                >
                    "公开课"
                </button>
            </div>

            {move || {
                if main_tab.get() == 0 {
                    view! {
                        <div class="qingmei-c-chip-bar">
                            {[
                                (CourseFilterTab::Active, "学习中（有效）"),
                                (CourseFilterTab::All, "全部课程"),
                                (CourseFilterTab::Expired, "已过期"),
                            ]
                                .into_iter()
                                .map(|(tab_val, label)| {
                                    view! {
                                        <button
                                            type="button"
                                            class=move || {
                                                if my_filter.get() == tab_val {
                                                    "qingmei-c-chip active"
                                                } else {
                                                    "qingmei-c-chip"
                                                }
                                            }
                                            on:click=move |_| {
                                                my_filter.set(tab_val);
                                                page.set(1);
                                            }
                                        >
                                            {label}
                                        </button>
                                    }
                                })
                                .collect_view()}
                        </div>
                    }
                        .into_any()
                } else {
                    let biz = ctx.business_type.get();
                    let categories = match biz {
                        BusinessType::Fashuo => FASHUO_OPEN_CATEGORIES,
                        BusinessType::Fakao => FAKAO_OPEN_CATEGORIES,
                    };
                    view! {
                        <div class="qingmei-c-stack" style="margin-bottom: 14px;">
                            <div class="qingmei-c-chip-bar" style="margin-bottom: 0;">
                                <span class="qingmei-course-meta" style="flex:0 0 auto;">"分类："</span>
                                {categories
                                    .into_iter()
                                    .map(|(cat_id, label)| {
                                        let id_str = cat_id.to_string();
                                        let id_cmp = id_str.clone();
                                        view! {
                                            <button
                                                type="button"
                                                class=move || {
                                                    if open_category.get() == id_cmp {
                                                        "qingmei-c-chip active"
                                                    } else {
                                                        "qingmei-c-chip"
                                                    }
                                                }
                                                on:click=move |_| {
                                                    open_category.set(id_str.clone());
                                                    page.set(1);
                                                }
                                            >
                                                {label}
                                            </button>
                                        }
                                    })
                                    .collect_view()}
                            </div>

                            <div class="qingmei-c-chip-bar" style="margin-bottom: 0;">
                                <span class="qingmei-course-meta" style="flex:0 0 auto;">"名师："</span>
                                <button
                                    type="button"
                                    class=move || {
                                        if open_teacher.get().is_empty() {
                                            "qingmei-c-chip active"
                                        } else {
                                            "qingmei-c-chip"
                                        }
                                    }
                                    on:click=move |_| {
                                        open_teacher.set(String::new());
                                        page.set(1);
                                    }
                                >
                                    "全部名师"
                                </button>
                                {move || {
                                    teacher_options
                                        .get()
                                        .into_iter()
                                        .map(|teacher| {
                                            let t_cmp = teacher.clone();
                                            let t_set = teacher.clone();
                                            view! {
                                                <button
                                                    type="button"
                                                    class=move || {
                                                        if open_teacher.get() == t_cmp {
                                                            "qingmei-c-chip active"
                                                        } else {
                                                            "qingmei-c-chip"
                                                        }
                                                    }
                                                    on:click=move |_| {
                                                        open_teacher.set(t_set.clone());
                                                        page.set(1);
                                                    }
                                                >
                                                    {teacher}
                                                </button>
                                            }
                                        })
                                        .collect_view()
                                }}
                            </div>
                        </div>
                    }
                        .into_any()
                }
            }}

            {move || {
                error_msg
                    .get()
                    .map(|err| view! { <div class="qingmei-c-error">{err}</div> })
            }}

            {move || {
                if loading.get() {
                    view! { <div class="qingmei-c-loading">"正在加载课程列表..."</div> }.into_any()
                } else {
                    let items = page_data.get().records;
                    if items.is_empty() {
                        view! {
                            <div class="qingmei-c-empty">
                                {if main_tab.get() == 0 {
                                    "当前筛选条件下暂无已加入的课程，可切换「公开课」浏览免费课程。"
                                } else {
                                    "当前分类下暂无公开课，请尝试切换其他分类或考种。"
                                }}
                            </div>
                        }
                            .into_any()
                    } else {
                        view! {
                            <div class="qingmei-c-grid">
                                {items
                                    .into_iter()
                                    .map(render_course_card)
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

fn render_course_card(course: CourseSummary) -> impl IntoView {
    let target_course_id = if !course.package_id.is_empty() {
        course.package_id.clone()
    } else {
        course.course_id.clone()
    };
    let detail_href = format!("/courses/{target_course_id}");
    let resume_href = course
        .last_lesson_id
        .as_deref()
        .filter(|s| !s.is_empty())
        .map(|lid| format!("/courses/{target_course_id}/lesson/{lid}"));
    let pct = course.progress_percent.clamp(0.0, 100.0);
    let teachers_text = if course.teacher_names.is_empty() {
        "众合名师团队".to_string()
    } else {
        course.teacher_names.join(" / ")
    };

    view! {
        <article class="qingmei-course-card">
            <div>
                <div class="qingmei-course-cover">
                    {match course.cover_url {
                        Some(url) if !url.is_empty() => view! {
                            <img src=url alt=course.title.clone() loading="lazy" />
                        }
                            .into_any(),
                        _ => view! {
                            <div class="qingmei-course-cover-placeholder">{course.title.clone()}</div>
                        }
                            .into_any(),
                    }}
                    <div class="qingmei-course-cover-tags">
                        <span class="qingmei-c-badge">{course.business_type.display_name()}</span>
                        {course.is_open_course.then(|| view! {
                            <span class="qingmei-c-badge qingmei-c-badge-emerald">"公开课"</span>
                        })}
                        {course.is_expired.then(|| view! {
                            <span class="qingmei-c-badge qingmei-c-badge-slate">"已过期"</span>
                        })}
                    </div>
                </div>

                <div class="qingmei-course-card-body">
                    <h3 class="qingmei-course-card-title">{course.title}</h3>
                    <div class="qingmei-course-meta">"主讲：" {teachers_text}</div>
                    {course.category_name.map(|cat| view! {
                        <div class="qingmei-course-meta">"分类：" {cat}</div>
                    })}
                    <div class="qingmei-c-between qingmei-course-meta">
                        <span>{format!("已学 {}/{} 节", course.learned_lessons, course.total_lessons)}</span>
                        <span>{format!("{pct:.0}%")}</span>
                    </div>
                    <div class="qingmei-c-progress">
                        <div class="qingmei-c-progress-fill" style=format!("width: {pct:.1}%;")></div>
                    </div>
                    {course.expire_date.map(|exp| view! {
                        <div class="qingmei-course-meta">"有效期至：" {exp}</div>
                    })}
                    {course.last_lesson_title.map(|lt| view! {
                        <div class="qingmei-course-meta">"上次学到：" {lt}</div>
                    })}
                </div>
            </div>

            <div class="qingmei-c-between" style="padding: 0 14px 14px;">
                <A href=detail_href attr:class="qingmei-c-btn-primary">"进入课程"</A>
                {resume_href.map(|href| view! {
                    <A href=href attr:class="qingmei-c-btn">"继续播放"</A>
                })}
            </div>
        </article>
    }
}

#[component]
pub fn CourseDetailPage() -> impl IntoView {
    let _ctx = use_context::<AppContext>();
    let params = use_params_map();
    let course_id = Memo::new(move |_| {
        let map = params.read();
        map.get("course_id")
            .or_else(|| map.get("package_id"))
            .unwrap_or_default()
    });

    let loading = RwSignal::new(true);
    let error_msg = RwSignal::new(Option::<String>::None);
    let detail = RwSignal::new(Option::<CoursePackageDetail>::None);
    let chapters = RwSignal::new(Vec::<CourseChapterNode>::new());
    let today_tasks = RwSignal::new(Vec::<TodayTaskItem>::new());
    let show_rule_popover = RwSignal::new(false);
    let show_intro = RwSignal::new(false);

    // Expanded chapters & lazy-loaded sub-videos
    let expanded_chapters = RwSignal::new(BTreeSet::<String>::new());
    let sub_videos_map = RwSignal::new(HashMap::<String, Vec<CourseLessonNode>>::new());
    let loading_sub_for = RwSignal::new(Option::<String>::None);

    // After-class exercises for selected lesson
    let selected_ex_lesson = RwSignal::new(Option::<(String, String)>::None);
    let exercises = RwSignal::new(Vec::<AfterClassExerciseItem>::new());
    let loading_exercises = RwSignal::new(false);
    let detail_seq = RwSignal::new(0u64);
    let ex_seq = RwSignal::new(0u64);

    Effect::new(move |_| {
        let cid = course_id.get();
        if cid.is_empty() {
            return;
        }
        let seq = crate::utils::next_req_seq(detail_seq);
        loading.set(true);
        error_msg.set(None);
        leptos::task::spawn_local(async move {
            let (pkg_res, main_res, tasks_res) = crate::utils::join3(
                ipc::course_package_detail(cid.clone()),
                ipc::course_main_videos(cid.clone(), None),
                ipc::study_today_tasks(None),
            )
            .await;

            if !crate::utils::is_current_req(detail_seq, seq) {
                return;
            }
            match pkg_res {
                Ok(pkg) => {
                    let initial_chapters = match main_res {
                        Ok(list) if !list.is_empty() => list,
                        _ => pkg.chapters.clone(),
                    };
                    if let Some(first_ch) = initial_chapters.first() {
                        let _ = expanded_chapters.try_update(|set| {
                            set.insert(first_ch.id.clone());
                        });
                        if let Some(first_lesson) = first_ch.lessons.first() {
                            let _ = selected_ex_lesson.try_set(Some((
                                first_lesson.lesson_id.clone(),
                                first_lesson.title.clone(),
                            )));
                        }
                    }
                    let _ = chapters.try_set(initial_chapters);
                    let _ = detail.try_set(Some(pkg));
                }
                Err(e) => {
                    let _ = error_msg.try_set(Some(e.to_string()));
                }
            }

            if let Ok(tasks) = tasks_res {
                let _ = today_tasks.try_set(tasks);
            }
            let _ = loading.try_set(false);
        });
    });

    // Load after-class exercises whenever selected_ex_lesson changes
    Effect::new(move |_| {
        let Some((lid, _)) = selected_ex_lesson.get() else {
            exercises.set(Vec::new());
            return;
        };
        let seq = crate::utils::next_req_seq(ex_seq);
        loading_exercises.set(true);
        leptos::task::spawn_local(async move {
            let res = ipc::course_after_class_exercises(lid).await;
            if !crate::utils::is_current_req(ex_seq, seq) {
                return;
            }
            match res {
                Ok(list) => {
                    let _ = exercises.try_set(list);
                }
                Err(_) => {
                    let _ = exercises.try_set(Vec::new());
                }
            }
            let _ = loading_exercises.try_set(false);
        });
    });

    let toggle_chapter = move |chapter_id: String| {
        expanded_chapters.update(|set| {
            if !set.remove(&chapter_id) {
                set.insert(chapter_id);
            }
        });
    };

    let load_sub_videos = move |lesson_id: String| {
        if sub_videos_map.get_untracked().contains_key(&lesson_id) {
            sub_videos_map.update(|m| {
                m.remove(&lesson_id);
            });
            return;
        }
        let cid = course_id.get_untracked();
        loading_sub_for.set(Some(lesson_id.clone()));
        leptos::task::spawn_local(async move {
            if let Ok(subs) = ipc::course_sub_videos(cid, lesson_id.clone()).await {
                sub_videos_map.update(|m| {
                    m.insert(lesson_id, subs);
                });
            }
            loading_sub_for.set(None);
        });
    };

    view! {
        <section class="qingmei-course-shell">
            <div class="qingmei-c-header">
                <div class="qingmei-c-row">
                    <A href="/courses" attr:class="qingmei-c-btn">"← 返回我的课程"</A>
                    <h2 class="qingmei-c-title">"课程详情"</h2>
                </div>
                <div class="qingmei-c-row">
                    <button
                        type="button"
                        class="qingmei-c-btn"
                        on:click=move |_| show_rule_popover.update(|v| *v = !*v)
                    >
                        "ⓘ 已学习判定规则"
                    </button>
                    <A href="/schedule" attr:class="qingmei-c-btn">"查看课程表"</A>
                </div>
            </div>

            {move || {
                error_msg
                    .get()
                    .map(|err| view! { <div class="qingmei-c-error">{err}</div> })
            }}

            {move || {
                if loading.get() {
                    return view! { <div class="qingmei-c-loading">"正在加载课程目录与学习进度..."</div> }.into_any();
                }

                let Some(pkg) = detail.get() else {
                    return view! { <div class="qingmei-c-empty">"未找到该课程信息。"</div> }.into_any();
                };

                let pct = if pkg.total_lessons > 0 {
                    (pkg.learned_lessons as f32 / pkg.total_lessons as f32 * 100.0).clamp(0.0, 100.0)
                } else {
                    0.0
                };
                let rule_text = pkg.learned_rule_desc.clone().unwrap_or_else(|| {
                    "已学习判定规则：累计观看单个课时达到系统规定时长或完成 80% 以上播放进度后，自动标记为「已学习」；纯音频模式与倍速播放同样计入学习进度。".to_string()
                });
                let intro_sanitized = pkg.intro_html.as_deref().map(sanitize_rich_html);
                let cid_now = course_id.get();
                let cid_tasks = cid_now.clone();

                view! {
                    <div class="qingmei-c-stack">
                        <div class="qingmei-c-card">
                            <div class="qingmei-course-detail-hero">
                                <div class="qingmei-course-cover" style="border-radius: 10px;">
                                    {match pkg.cover_url.clone() {
                                        Some(url) if !url.is_empty() => view! {
                                            <img src=url alt=pkg.title.clone() />
                                        }.into_any(),
                                        _ => view! {
                                            <div class="qingmei-course-cover-placeholder">{pkg.title.clone()}</div>
                                        }.into_any(),
                                    }}
                                </div>
                                <div class="qingmei-c-stack">
                                    <div>
                                        <h3 class="qingmei-c-title" style="font-size: 20px;">{pkg.title.clone()}</h3>
                                        {pkg.subtitle.clone().map(|sub| view! {
                                            <p class="qingmei-c-subtitle">{sub}</p>
                                        })}
                                    </div>

                                    <div class="qingmei-c-between qingmei-course-meta">
                                        <span>{format!("课程进度：{}/{} 课时", pkg.learned_lessons, pkg.total_lessons)}</span>
                                        <span>{format!("{pct:.0}%")}</span>
                                    </div>
                                    <div class="qingmei-c-progress">
                                        <div class="qingmei-c-progress-fill" style=format!("width: {pct:.1}%;")></div>
                                    </div>

                                    {(!pkg.teachers.is_empty()).then(|| view! {
                                        <div>
                                            <div class="qingmei-course-meta">"授课名师："</div>
                                            <div class="qingmei-teacher-list">
                                                {pkg.teachers
                                                    .iter()
                                                    .map(|t| {
                                                        let avatar = t.avatar_url.clone();
                                                        let name = t.name.clone();
                                                        let title = t.title.clone();
                                                        view! {
                                                            <div class="qingmei-teacher-pill">
                                                                {avatar.filter(|a| !a.is_empty()).map(|url| view! {
                                                                    <img class="qingmei-teacher-avatar" src=url alt=name.clone() />
                                                                })}
                                                                <span>{name}</span>
                                                                {title.map(|tt| view! {
                                                                    <span class="qingmei-course-meta">{tt}</span>
                                                                })}
                                                            </div>
                                                        }
                                                    })
                                                    .collect_view()}
                                            </div>
                                        </div>
                                    })}

                                    {intro_sanitized.is_some().then(|| view! {
                                        <div>
                                            <button
                                                type="button"
                                                class="qingmei-c-btn-ghost"
                                                on:click=move |_| show_intro.update(|v| *v = !*v)
                                            >
                                                {move || if show_intro.get() { "收起课程简介 ▲" } else { "展开课程简介 ▼" }}
                                            </button>
                                        </div>
                                    })}
                                </div>
                            </div>

                            {move || {
                                show_rule_popover.get().then(|| view! {
                                    <div class="qingmei-course-popover" role="note">
                                        <strong>"已学习判定规则说明："</strong>
                                        <div>{rule_text.clone()}</div>
                                    </div>
                                })
                            }}

                            {move || {
                                if show_intro.get() {
                                    intro_sanitized.clone().map(|html| view! {
                                        <div
                                            class="qingmei-richtext-body"
                                            style="margin-top: 12px; padding-top: 12px; border-top: 1px solid var(--border, #e2e8f0);"
                                            inner_html=html
                                        ></div>
                                    })
                                } else {
                                    None
                                }
                            }}
                        </div>

                        // Today Tasks block
                        <div class="qingmei-c-card">
                            <div class="qingmei-c-between" style="margin-bottom: 10px;">
                                <h3 style="margin:0; font-size: 16px;">"今日任务"</h3>
                                <A href="/schedule" attr:class="qingmei-c-btn-ghost">"完整课程表 →"</A>
                            </div>
                            {move || {
                                let tasks = today_tasks.get();
                                if tasks.is_empty() {
                                    view! {
                                        <div class="qingmei-course-meta">"今日暂无待办学习任务，可按下方课程目录自由学习。"</div>
                                    }.into_any()
                                } else {
                                    view! {
                                        <div class="qingmei-c-stack">
                                            {tasks
                                                .into_iter()
                                                .map(|task| {
                                                    let (label, dot_cls, badge_cls) = schedule_status_meta(task.status);
                                                    let link = task.lesson_id.as_deref().map(|lid| {
                                                        let target_c = task.course_id.as_deref().unwrap_or(&cid_tasks);
                                                        format!("/courses/{target_c}/lesson/{lid}")
                                                    });
                                                    view! {
                                                        <div class="qingmei-c-between" style="padding: 8px 10px; border-radius: 8px; background: var(--bg-primary, #f7f8fa);">
                                                            <div class="qingmei-c-row">
                                                                <span class=format!("qingmei-dot {dot_cls}")></span>
                                                                <span>{task.title}</span>
                                                                <span class=format!("qingmei-c-badge {badge_cls}")>{label}</span>
                                                            </div>
                                                            {link.map(|href| view! {
                                                                <A href=href attr:class="qingmei-c-btn">"去学习"</A>
                                                            })}
                                                        </div>
                                                    }
                                                })
                                                .collect_view()}
                                        </div>
                                    }.into_any()
                                }
                            }}
                        </div>

                        // Hierarchical Main / Sub Video Catalog
                        <div class="qingmei-c-card">
                            <h3 style="margin: 0 0 12px; font-size: 16px;">"课程目录（主视频 / 子视频）"</h3>
                            {move || {
                                let chs = chapters.get();
                                if chs.is_empty() {
                                    view! { <div class="qingmei-c-empty">"暂无课程章节目录。"</div> }.into_any()
                                } else {
                                    view! {
                                        <div class="qingmei-c-stack">
                                            {chs
                                                .into_iter()
                                                .map(|ch| {
                                                    render_chapter_node(
                                                        ch,
                                                        cid_now.clone(),
                                                        expanded_chapters,
                                                        sub_videos_map,
                                                        loading_sub_for,
                                                        selected_ex_lesson,
                                                        toggle_chapter,
                                                        load_sub_videos,
                                                    )
                                                })
                                                .collect_view()}
                                        </div>
                                    }.into_any()
                                }
                            }}
                        </div>

                        // After-Class Exercises section
                        <div class="qingmei-c-card">
                            <div class="qingmei-c-between" style="margin-bottom: 10px;">
                                <h3 style="margin:0; font-size: 16px;">
                                    "课后练习"
                                    {move || selected_ex_lesson.get().map(|(_, t)| format!(" · {t}")).unwrap_or_default()}
                                </h3>
                                <A href="/quizzes" attr:class="qingmei-c-btn-ghost">"学习效果测试 →"</A>
                            </div>
                            {move || {
                                if loading_exercises.get() {
                                    view! { <div class="qingmei-c-loading">"正在加载课后练习..."</div> }.into_any()
                                } else {
                                    let list = exercises.get();
                                    if list.is_empty() {
                                        view! {
                                            <div class="qingmei-course-meta">
                                                "当前课时暂无配套课后练习，点击目录中其他课时的「课后题」按钮可切换查看。"
                                            </div>
                                        }.into_any()
                                    } else {
                                        view! {
                                            <div class="qingmei-c-stack">
                                                {list
                                                    .into_iter()
                                                    .map(|ex| {
                                                        let href = format!("/exercise/{}", ex.paper_id);
                                                        view! {
                                                            <div class="qingmei-c-between" style="padding: 10px 12px; border: 1px solid var(--border, #e2e8f0); border-radius: 10px;">
                                                                <div>
                                                                    <div style="font-weight: 600;">{ex.title}</div>
                                                                    <div class="qingmei-course-meta">
                                                                        {format!("已完成 {}/{} 题", ex.done_count, ex.question_count)}
                                                                        {ex.accuracy.map(|acc| format!(" · 正确率 {acc:.0}%")).unwrap_or_default()}
                                                                    </div>
                                                                </div>
                                                                <A href=href attr:class="qingmei-c-btn-primary">"去做题"</A>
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
                }
                    .into_any()
            }}
        </section>
    }
}

#[allow(clippy::too_many_arguments)]
fn render_chapter_node(
    chapter: CourseChapterNode,
    course_id: String,
    expanded_chapters: RwSignal<BTreeSet<String>>,
    sub_videos_map: RwSignal<HashMap<String, Vec<CourseLessonNode>>>,
    loading_sub_for: RwSignal<Option<String>>,
    selected_ex_lesson: RwSignal<Option<(String, String)>>,
    toggle_chapter: impl Fn(String) + Copy + Send + Sync + 'static,
    load_sub_videos: impl Fn(String) + Copy + Send + Sync + 'static,
) -> AnyView {
    let ch_id = chapter.id.clone();
    let ch_id_check = ch_id.clone();
    let ch_id_click = ch_id.clone();
    let lessons = chapter.lessons;
    let children = chapter.children;

    view! {
        <div class="qingmei-chapter-card">
            <button
                type="button"
                class="qingmei-chapter-head"
                on:click=move |_| toggle_chapter(ch_id_click.clone())
            >
                <span>{chapter.title}</span>
                <span class="qingmei-course-meta">
                    {format!("{}/{} 节 ", chapter.learned_count, chapter.lesson_count)}
                    {move || if expanded_chapters.get().contains(&ch_id_check) { "▲" } else { "▼" }}
                </span>
            </button>

            {move || {
                if !expanded_chapters.get().contains(&ch_id) {
                    return None;
                }
                let lessons_clone = lessons.clone();
                let children_clone = children.clone();
                let cid_clone = course_id.clone();
                Some(view! {
                    <div>
                        {lessons_clone
                            .into_iter()
                            .map(|lesson| {
                                let lid = lesson.lesson_id.clone();
                                let lid_sub = lid.clone();
                                let lid_check = lid.clone();
                                let lid_loading = lid.clone();
                                let lid_ex = lid.clone();
                                let ltitle_ex = lesson.title.clone();
                                let play_href = format!("/courses/{cid_clone}/lesson/{lid}");
                                let cid_for_sub = cid_clone.clone();

                                view! {
                                    <div>
                                        <div class="qingmei-lesson-row">
                                            <div>
                                                <div style="font-weight: 500;">{lesson.title.clone()}</div>
                                                <div class="qingmei-c-row qingmei-course-meta" style="margin-top: 4px;">
                                                    <span>{format!("时长 {}", format_duration(lesson.duration_secs))}</span>
                                                    {if lesson.is_learned {
                                                        view! { <span class="qingmei-c-badge qingmei-c-badge-emerald">"已学习"</span> }.into_any()
                                                    } else if lesson.learned_secs > 0 {
                                                        view! { <span class="qingmei-c-badge qingmei-c-badge-amber">{format!("已看 {}", format_duration(lesson.learned_secs))}</span> }.into_any()
                                                    } else {
                                                        view! { <span class="qingmei-c-badge qingmei-c-badge-slate">"未学习"</span> }.into_any()
                                                    }}
                                                    {lesson.is_live.then(|| view! { <span class="qingmei-c-badge">"直播"</span> })}
                                                    {lesson.has_ware.then(|| view! { <span class="qingmei-c-badge">"含讲义"</span> })}
                                                    {(lesson.ai_knowledge_count > 0).then(|| view! {
                                                        <span class="qingmei-c-badge">{format!("AI {} 考点", lesson.ai_knowledge_count)}</span>
                                                    })}
                                                </div>
                                            </div>
                                            <div class="qingmei-c-row">
                                                <button
                                                    type="button"
                                                    class="qingmei-c-btn-ghost"
                                                    on:click=move |_| load_sub_videos(lid_sub.clone())
                                                >
                                                    {move || {
                                                        if loading_sub_for.get().as_deref() == Some(lid_loading.as_str()) {
                                                            "加载中..."
                                                        } else if sub_videos_map.get().contains_key(&lid_check) {
                                                            "收起子视频"
                                                        } else {
                                                            "子视频"
                                                        }
                                                    }}
                                                </button>
                                                <button
                                                    type="button"
                                                    class="qingmei-c-btn-ghost"
                                                    on:click=move |_| {
                                                        selected_ex_lesson.set(Some((lid_ex.clone(), ltitle_ex.clone())));
                                                    }
                                                >
                                                    "课后题"
                                                </button>
                                                <A href=play_href attr:class="qingmei-c-btn-primary">"播放"</A>
                                            </div>
                                        </div>

                                        {move || {
                                            sub_videos_map.get().get(&lid).cloned().map(|subs| {
                                                let cid_s = cid_for_sub.clone();
                                                view! {
                                                    <div class="qingmei-subvideo-list">
                                                        {if subs.is_empty() {
                                                            view! { <div class="qingmei-course-meta">"该课时无拆分分段子视频。"</div> }.into_any()
                                                        } else {
                                                            subs.into_iter()
                                                                .map(|sv| {
                                                                    let sv_href = format!("/courses/{cid_s}/lesson/{}", sv.lesson_id);
                                                                    view! {
                                                                        <div class="qingmei-c-between">
                                                                            <span class="qingmei-course-meta">
                                                                                "↳ " {sv.title} " (" {format_duration(sv.duration_secs)} ")"
                                                                            </span>
                                                                            <A href=sv_href attr:class="qingmei-c-btn">"播放分段"</A>
                                                                        </div>
                                                                    }
                                                                })
                                                                .collect_view()
                                                                .into_any()
                                                        }}
                                                    </div>
                                                }
                                            })
                                        }}
                                    </div>
                                }
                            })
                            .collect_view()}

                        {(!children_clone.is_empty()).then(|| view! {
                            <div style="padding: 8px 12px 12px 20px;" class="qingmei-c-stack">
                                {children_clone
                                    .into_iter()
                                    .map(|child| {
                                        render_chapter_node(
                                            child,
                                            cid_clone.clone(),
                                            expanded_chapters,
                                            sub_videos_map,
                                            loading_sub_for,
                                            selected_ex_lesson,
                                            toggle_chapter,
                                            load_sub_videos,
                                        )
                                    })
                                    .collect_view()}
                            </div>
                        })}
                    </div>
                })
            }}
        </div>
    }
    .into_any()
}

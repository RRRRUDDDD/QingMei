//! Courses, TCPlayer Lesson Player, Study Center, Quizzes, Experience Posts & News (owned by Worker D).
//!
//! All 12 page entrypoints below are frozen zero-prop Leptos components reading
//! shared state from `use_context::<AppContext>()` and route params via `use_params_map()`.

use leptos::prelude::*;
use leptos_router::hooks::use_params_map;

use crate::state::AppContext;

#[component]
pub fn MyCoursesPage() -> impl IntoView {
    let _ctx = use_context::<AppContext>();
    view! { <section class="zhuma-course-shell"><h2>"我的课程"</h2></section> }
}

#[component]
pub fn CourseDetailPage() -> impl IntoView {
    let _ctx = use_context::<AppContext>();
    let params = use_params_map();
    let package_id = move || params.read().get("package_id").unwrap_or_default();
    view! { <section class="zhuma-course-shell"><h2>"课程详情：" {package_id}</h2></section> }
}

#[component]
pub fn LessonPlayerPage() -> impl IntoView {
    let _ctx = use_context::<AppContext>();
    let params = use_params_map();
    let lesson_id = move || params.read().get("lesson_id").unwrap_or_default();
    view! { <section class="zhuma-course-shell"><h2>"课时播放：" {lesson_id}</h2></section> }
}

#[component]
pub fn SchedulePage() -> impl IntoView {
    let _ctx = use_context::<AppContext>();
    view! { <section class="zhuma-course-shell"><h2>"课程表"</h2></section> }
}

#[component]
pub fn WatchHistoryPage() -> impl IntoView {
    let _ctx = use_context::<AppContext>();
    view! { <section class="zhuma-course-shell"><h2>"观看历史"</h2></section> }
}

#[component]
pub fn CourseNotesPage() -> impl IntoView {
    let _ctx = use_context::<AppContext>();
    view! { <section class="zhuma-course-shell"><h2>"课程笔记"</h2></section> }
}

#[component]
pub fn StudyPlanPage() -> impl IntoView {
    let _ctx = use_context::<AppContext>();
    view! { <section class="zhuma-course-shell"><h2>"学习计划"</h2></section> }
}

#[component]
pub fn QaPage() -> impl IntoView {
    let _ctx = use_context::<AppContext>();
    view! { <section class="zhuma-course-shell"><h2>"专业答疑"</h2></section> }
}

#[component]
pub fn NoticesPage() -> impl IntoView {
    let _ctx = use_context::<AppContext>();
    view! { <section class="zhuma-course-shell"><h2>"我的通知"</h2></section> }
}

#[component]
pub fn QuizzesPage() -> impl IntoView {
    let _ctx = use_context::<AppContext>();
    view! { <section class="zhuma-course-shell"><h2>"学习效果测试"</h2></section> }
}

#[component]
pub fn ExperiencePage() -> impl IntoView {
    let _ctx = use_context::<AppContext>();
    view! { <section class="zhuma-course-shell"><h2>"法考经验贴"</h2></section> }
}

#[component]
pub fn NewsPage() -> impl IntoView {
    let _ctx = use_context::<AppContext>();
    view! { <section class="zhuma-course-shell"><h2>"备考资讯"</h2></section> }
}

//! Root Leptos application & router (owned by Worker C).

use leptos::prelude::*;
use leptos_router::components::{Route, Router, Routes};
use leptos_router::path;

use crate::pages::course::{
    CourseDetailPage, CourseNotesPage, ExperiencePage, LessonPlayerPage, MyCoursesPage, NewsPage,
    NoticesPage, QaPage, QuizzesPage, SchedulePage, StudyPlanPage, WatchHistoryPage,
};
use crate::pages::question::QuestionHomePlaceholder;
use crate::state::AppContext;

#[component]
pub fn App() -> impl IntoView {
    let ctx = AppContext::new();
    provide_context(ctx);

    view! {
        <Router>
            <main class="zhuma-root">
                <Routes fallback=|| view! { <p>"页面未找到"</p> }>
                    <Route path=path!("/") view=QuestionHomePlaceholder />
                    <Route path=path!("/courses") view=MyCoursesPage />
                    <Route path=path!("/courses/:package_id") view=CourseDetailPage />
                    <Route path=path!("/courses/:package_id/lessons/:lesson_id") view=LessonPlayerPage />
                    <Route path=path!("/study/schedule") view=SchedulePage />
                    <Route path=path!("/study/history") view=WatchHistoryPage />
                    <Route path=path!("/study/notes") view=CourseNotesPage />
                    <Route path=path!("/study/plan") view=StudyPlanPage />
                    <Route path=path!("/study/qa") view=QaPage />
                    <Route path=path!("/study/notices") view=NoticesPage />
                    <Route path=path!("/quizzes") view=QuizzesPage />
                    <Route path=path!("/experience") view=ExperiencePage />
                    <Route path=path!("/news") view=NewsPage />
                </Routes>
            </main>
        </Router>
    }
}

//! Root Leptos application & canonical router (owned by Worker C).
//!
//! Provides `AppContext`, auto-hydrates auth status, local preferences, and
//! offline sync summary on startup, and mounts all 9 Question/Tools pages plus
//! Worker D's 12 zero-prop Course/StudyCenter/Quiz/Experience/News pages.

use leptos::prelude::*;
use leptos::task::spawn_local;
use leptos_router::components::{Route, Router, Routes, A};
use leptos_router::path;

use crate::components::common::AppShell;
use crate::ipc;
use crate::pages::course::{
    CourseDetailPage, CourseNotesPage, ExperiencePage, LessonPlayerPage, MyCoursesPage, NewsPage,
    NoticesPage, QaPage, QuizzesPage, SchedulePage, StudyPlanPage, WatchHistoryPage,
};
use crate::pages::question::{
    CbtExercisePage, HomePage, LawsRecitePage, LoginPage, PersonalBankPage, QuestionBankPage,
    SearchQuestionPage, SelectedCasePage, SettingsPage,
};
use crate::state::AppContext;

#[component]
pub fn App() -> impl IntoView {
    let ctx = AppContext::new();
    provide_context(ctx);

    // Auto-hydrate auth session, local preferences, and offline sync queue summary concurrently on mount.
    Effect::new(move |_| {
        spawn_local(async move {
            let (prefs_res, auth_res, summary_res) = crate::utils::join3(
                ipc::prefs_get(),
                ipc::auth_status(),
                ipc::sync_get_summary(),
            )
            .await;

            if let Ok(prefs) = prefs_res {
                let _ = ctx.business_type.try_set(prefs.default_business_type);
                let _ = ctx.prefs.try_set(prefs);
            }
            if let Ok(auth_info) = auth_res {
                if auth_info.is_authenticated {
                    let _ = ctx.business_type.try_set(auth_info.business_type);
                }
                let _ = ctx.auth.try_set(Some(auth_info));
            }
            if let Ok(summary) = summary_res {
                let _ = ctx.sync_summary.try_set(summary);
            }
        });
    });

    view! {
        <Router>
            <AppShell>
                <Routes fallback=|| view! {
                    <section class="qingmei-card qingmei-empty">
                        <h2>"页面未找到"</h2>
                        <p>"请检查路径或返回纯净学习工作台。"</p>
                        <A href="/" attr:class="qingmei-btn qingmei-btn--primary">"返回工作台"</A>
                    </section>
                }>
                    // Question & Tools routes (Worker C)
                    <Route path=path!("/login") view=LoginPage />
                    <Route path=path!("/") view=HomePage />
                    <Route path=path!("/question-bank") view=QuestionBankPage />
                    <Route path=path!("/selected-case") view=SelectedCasePage />
                    <Route path=path!("/search-question") view=SearchQuestionPage />
                    <Route path=path!("/exercise/:paper_id") view=CbtExercisePage />
                    <Route path=path!("/personal-bank") view=PersonalBankPage />
                    <Route path=path!("/laws-recite") view=LawsRecitePage />
                    <Route path=path!("/settings") view=SettingsPage />

                    // Courses, Study Center, Quiz, Experience & News routes (Worker D)
                    <Route path=path!("/courses") view=MyCoursesPage />
                    <Route path=path!("/courses/:course_id") view=CourseDetailPage />
                    <Route path=path!("/courses/:course_id/lesson/:lesson_id") view=LessonPlayerPage />
                    <Route path=path!("/schedule") view=SchedulePage />
                    <Route path=path!("/watch-history") view=WatchHistoryPage />
                    <Route path=path!("/course-notes") view=CourseNotesPage />
                    <Route path=path!("/study-plan") view=StudyPlanPage />
                    <Route path=path!("/qa") view=QaPage />
                    <Route path=path!("/notices") view=NoticesPage />
                    <Route path=path!("/quizzes") view=QuizzesPage />
                    <Route path=path!("/experience") view=ExperiencePage />
                    <Route path=path!("/news") view=NewsPage />
                </Routes>
            </AppShell>
        </Router>
    }
}

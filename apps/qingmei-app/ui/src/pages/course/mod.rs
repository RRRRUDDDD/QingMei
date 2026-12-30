//! Courses, TCPlayer Lesson Player, Study Center, Quizzes, Experience Posts & News (owned by Worker D).
//!
//! Exports the exact 12 zero-prop Leptos components reading shared state from
//! `use_context::<AppContext>()` and route params via `use_params_map()`.

pub mod course_notes;
pub mod experience;
pub mod helpers;
pub mod lesson_player;
pub mod my_courses;
pub mod news;
pub mod notices;
pub mod qa;
pub mod quizzes;
pub mod schedule;
pub mod study_plan;
pub mod watch_history;

pub use course_notes::CourseNotesPage;
pub use experience::ExperiencePage;
pub use lesson_player::LessonPlayerPage;
pub use my_courses::{CourseDetailPage, MyCoursesPage};
pub use news::NewsPage;
pub use notices::NoticesPage;
pub use qa::QaPage;
pub use quizzes::QuizzesPage;
pub use schedule::SchedulePage;
pub use study_plan::StudyPlanPage;
pub use watch_history::WatchHistoryPage;

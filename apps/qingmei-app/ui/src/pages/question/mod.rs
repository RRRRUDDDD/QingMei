//! Question Bank, CBT Simulator, Laws & Recite, Personal Bank, Login, Home & Settings pages (owned by Worker C).

pub mod cbt_exercise;
pub mod home;
pub mod laws_recite;
pub mod login;
pub mod personal_bank;
pub mod question_bank;
pub mod search_question;
pub mod selected_case;
pub mod settings;

pub use cbt_exercise::CbtExercisePage;
pub use home::HomePage;
pub use laws_recite::LawsRecitePage;
pub use login::LoginPage;
pub use personal_bank::PersonalBankPage;
pub use question_bank::QuestionBankPage;
pub use search_question::SearchQuestionPage;
pub use selected_case::SelectedCasePage;
pub use settings::SettingsPage;

use qingmei_shared::{LessonPlayInfo, TeacherVideoSignInfo, TencentVodSign};

/// Converts signed teacher video explanation metadata into `LessonPlayInfo` for `TcPlayerView`.
pub fn teacher_sign_to_play_info(
    question_id: String,
    sign: TeacherVideoSignInfo,
) -> LessonPlayInfo {
    LessonPlayInfo {
        lesson_id: question_id,
        title: sign.title.unwrap_or_else(|| "名师视频解析".to_string()),
        app_id: Some(sign.app_id.clone()),
        file_id: Some(sign.file_id),
        video_sign: Some(TencentVodSign {
            app_id: sign.app_id,
            t: sign.t,
            us: sign.us,
            sign: sign.sign,
        }),
        psign: sign.psign,
        license_url: sign.license_url,
        play_url: sign.video_url,
        duration_secs: sign.duration_secs.unwrap_or(0),
        has_buy: true,
        ..LessonPlayInfo::default()
    }
}

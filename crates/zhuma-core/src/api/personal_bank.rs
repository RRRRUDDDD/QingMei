use zhuma_shared::{
    BusinessType, ExportQuestionsRequest, ExportQuestionsResult, PageResult, PersonalBankGroupMode,
    PersonalBankGroupNode, PersonalBankStats, PracticeHistoryItem, PracticeHistoryTab,
    QuestionItem, QuestionNote, SaveQuestionNoteRequest, TeacherVideoSignInfo,
    TeacherVideoSignRequest, WrongRemovalRule,
};

use crate::client::ZhumaClient;
use crate::error::{ZhumaError, ZhumaResult};

/// Personal question bank: wrong book, favorites, question notes (<=1000 chars), history, teacher video sign.
pub struct PersonalBankApi<'a> {
    client: &'a ZhumaClient,
}

impl<'a> PersonalBankApi<'a> {
    pub(crate) fn new(client: &'a ZhumaClient) -> Self {
        Self { client }
    }

    /// Fetches personal bank overview stats (`mineQuestionBank`).
    pub async fn stats(&self, business_type: BusinessType) -> ZhumaResult<PersonalBankStats> {
        let _ = (self.client, business_type);
        unimplemented_api("personal_bank::stats")
    }

    /// Lists wrong-question groups by knowledge point or paper (`listByKnowledgePoints`).
    pub async fn wrong_groups(
        &self,
        business_type: BusinessType,
        mode: PersonalBankGroupMode,
    ) -> ZhumaResult<Vec<PersonalBankGroupNode>> {
        let _ = (self.client, business_type, mode);
        unimplemented_api("personal_bank::wrong_groups")
    }

    /// Fetches detailed questions in a wrong/favorite/note group (`detailByKnowledgePoints`).
    pub async fn group_questions(
        &self,
        business_type: BusinessType,
        group_id: &str,
        page_num: u32,
        page_size: u32,
    ) -> ZhumaResult<PageResult<QuestionItem>> {
        let _ = (self.client, business_type, group_id, page_num, page_size);
        unimplemented_api("personal_bank::group_questions")
    }

    /// Updates the automatic wrong-question removal rule (Never / 1 / 2 / 3 consecutive correct).
    pub async fn set_wrong_removal_rule(
        &self,
        business_type: BusinessType,
        rule: WrongRemovalRule,
    ) -> ZhumaResult<()> {
        let _ = (self.client, business_type, rule);
        unimplemented_api("personal_bank::set_wrong_removal_rule")
    }

    /// Toggles favorite status for a question.
    pub async fn set_favorite(&self, question_id: &str, favorited: bool) -> ZhumaResult<()> {
        let _ = (self.client, question_id, favorited);
        unimplemented_api("personal_bank::set_favorite")
    }

    /// Saves a question bank note (validated to <= 1000 characters).
    pub async fn save_note(&self, request: &SaveQuestionNoteRequest) -> ZhumaResult<QuestionNote> {
        if !request.is_valid_len() {
            return Err(ZhumaError::InvalidInput(format!(
                "question note exceeds {} character limit",
                SaveQuestionNoteRequest::MAX_NOTE_CHARS
            )));
        }
        let _ = self.client;
        unimplemented_api("personal_bank::save_note")
    }

    /// Lists practice history entries (`allPracticeHistoryList` / `practiceHistoryList`).
    pub async fn practice_history(
        &self,
        business_type: BusinessType,
        tab: PracticeHistoryTab,
        page_num: u32,
        page_size: u32,
    ) -> ZhumaResult<PageResult<PracticeHistoryItem>> {
        let _ = (self.client, business_type, tab, page_num, page_size);
        unimplemented_api("personal_bank::practice_history")
    }

    /// Requests Tencent VOD signed playback parameters for teacher video analysis (`office/tencent/sign`).
    pub async fn sign_teacher_video(
        &self,
        request: &TeacherVideoSignRequest,
    ) -> ZhumaResult<TeacherVideoSignInfo> {
        let _ = (self.client, request);
        unimplemented_api("personal_bank::sign_teacher_video")
    }

    /// Exports selected questions into Markdown or printable HTML.
    pub async fn export_questions(
        &self,
        request: &ExportQuestionsRequest,
    ) -> ZhumaResult<ExportQuestionsResult> {
        let _ = (self.client, request);
        unimplemented_api("personal_bank::export_questions")
    }
}

fn unimplemented_api<T>(name: &str) -> ZhumaResult<T> {
    Err(ZhumaError::Api {
        status: 501,
        code: Some("NOT_IMPLEMENTED".into()),
        message: format!("{name} will be implemented in Stage 2"),
        trace_id: None,
    })
}

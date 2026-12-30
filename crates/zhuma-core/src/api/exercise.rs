use zhuma_shared::{
    AiSubjectiveScoreRequest, AiSubjectiveScoreResult, BusinessType, ExercisePaper, PracticeReport,
    PracticeSettings, SaveAnswerRequest, SubmitPracticeRequest,
};

use crate::client::ZhumaClient;
use crate::error::{ZhumaError, ZhumaResult};

/// Objective & subjective CBT exercise paper loading, saving, submitting, and AI grading.
pub struct ExerciseApi<'a> {
    client: &'a ZhumaClient,
}

impl<'a> ExerciseApi<'a> {
    pub(crate) fn new(client: &'a ZhumaClient) -> Self {
        Self { client }
    }

    /// Loads an objective or subjective exercise paper (`v2/getQuestionList`).
    pub async fn load_paper(
        &self,
        business_type: BusinessType,
        paper_or_catalog_id: &str,
        settings: &PracticeSettings,
    ) -> ZhumaResult<ExercisePaper> {
        let _ = (self.client, business_type, paper_or_catalog_id, settings);
        unimplemented_api("exercise::load_paper")
    }

    /// Persists a single in-progress answer to the server (`record/answerV2`).
    pub async fn save_answer(&self, request: &SaveAnswerRequest) -> ZhumaResult<()> {
        let _ = (self.client, request);
        unimplemented_api("exercise::save_answer")
    }

    /// Runs pre-submission verification (`preSelectVerify`).
    pub async fn pre_submit_verify(&self, paper_id: &str) -> ZhumaResult<bool> {
        let _ = (self.client, paper_id);
        unimplemented_api("exercise::pre_submit_verify")
    }

    /// Submits a completed practice paper (`answer/practice`) and returns the report.
    pub async fn submit_practice(
        &self,
        request: &SubmitPracticeRequest,
    ) -> ZhumaResult<PracticeReport> {
        let _ = (self.client, request);
        unimplemented_api("exercise::submit_practice")
    }

    /// Loads an existing practice report by record id.
    pub async fn practice_report(&self, record_id: &str) -> ZhumaResult<PracticeReport> {
        let _ = (self.client, record_id);
        unimplemented_api("exercise::practice_report")
    }

    /// Requests AI grading for a subjective written response.
    pub async fn ai_score_subjective(
        &self,
        request: &AiSubjectiveScoreRequest,
    ) -> ZhumaResult<AiSubjectiveScoreResult> {
        let _ = (self.client, request);
        unimplemented_api("exercise::ai_score_subjective")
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

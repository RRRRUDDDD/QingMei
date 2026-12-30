use zhuma_shared::{
    BusinessType, DiagnosticAnswerInput, DiagnosticQuestion, NoticeGroupSummary, NoticeItem,
    PageResult, QaAnswerRequest, QaAskRequest, QaItem, QaSubjectFilter, QaTab, QaUnreadStatus,
    ScheduleDayCard, ScheduleViewMode, StudyPlanSummary, TaskCalendarDay, TodayTaskItem,
    WatchHistoryItem,
};

use crate::client::ZhumaClient;
use crate::error::{ZhumaError, ZhumaResult};

/// Study center: today tasks, schedule, watch history, study diagnostics/plan, Q&A, notifications.
pub struct StudyCenterApi<'a> {
    client: &'a ZhumaClient,
}

impl<'a> StudyCenterApi<'a> {
    pub(crate) fn new(client: &'a ZhumaClient) -> Self {
        Self { client }
    }

    /// Fetches today's scheduled learning tasks (`taskDetail`).
    pub async fn today_tasks(&self, date: Option<&str>) -> ZhumaResult<Vec<TodayTaskItem>> {
        let _ = (self.client, date);
        unimplemented_api("study_center::today_tasks")
    }

    /// Fetches task calendar summary for a month (`taskCalendar`).
    pub async fn task_calendar(&self, year_month: &str) -> ZhumaResult<Vec<TaskCalendarDay>> {
        let _ = (self.client, year_month);
        unimplemented_api("study_center::task_calendar")
    }

    /// Fetches week or month course schedule cards (`course/table/list/course/table`, `.../week`, `.../card`).
    pub async fn schedule(
        &self,
        mode: ScheduleViewMode,
        anchor_date: &str,
    ) -> ZhumaResult<Vec<ScheduleDayCard>> {
        let _ = (self.client, mode, anchor_date);
        unimplemented_api("study_center::schedule")
    }

    /// Fetches recent video watch history (`course/history/page`).
    pub async fn watch_history(
        &self,
        page_num: u32,
        page_size: u32,
    ) -> ZhumaResult<PageResult<WatchHistoryItem>> {
        let _ = (self.client, page_num, page_size);
        unimplemented_api("study_center::watch_history")
    }

    /// Fetches the user's personalized study plan (`studyDiagnostics/getDiagnosticsByUserId`).
    pub async fn study_plan(&self, business_type: BusinessType) -> ZhumaResult<StudyPlanSummary> {
        let _ = (self.client, business_type);
        unimplemented_api("study_center::study_plan")
    }

    /// Fetches the study diagnostics questionnaire (`studyDiagnostics/questionList`).
    pub async fn diagnostic_questions(
        &self,
        business_type: BusinessType,
    ) -> ZhumaResult<Vec<DiagnosticQuestion>> {
        let _ = (self.client, business_type);
        unimplemented_api("study_center::diagnostic_questions")
    }

    /// Submits completed study diagnostic questionnaire answers to generate/update a study plan.
    pub async fn submit_diagnostics(
        &self,
        business_type: BusinessType,
        answers: &[DiagnosticAnswerInput],
    ) -> ZhumaResult<StudyPlanSummary> {
        let _ = (self.client, business_type, answers);
        unimplemented_api("study_center::submit_diagnostics")
    }

    /// Lists Q&A business/subject filter choices (`selectBusinessAndSubjectInfoV2`).
    pub async fn qa_subjects(&self) -> ZhumaResult<Vec<QaSubjectFilter>> {
        let _ = self.client;
        unimplemented_api("study_center::qa_subjects")
    }

    /// Checks unread Q&A replies (`getUnReadQaFlag`).
    pub async fn qa_unread_status(&self) -> ZhumaResult<QaUnreadStatus> {
        let _ = self.client;
        unimplemented_api("study_center::qa_unread_status")
    }

    /// Lists Q&A threads (`qaUserList` / `qaCollectList`).
    pub async fn qa_list(
        &self,
        tab: QaTab,
        subject_id: Option<&str>,
        page_num: u32,
        page_size: u32,
    ) -> ZhumaResult<PageResult<QaItem>> {
        let _ = (self.client, tab, subject_id, page_num, page_size);
        unimplemented_api("study_center::qa_list")
    }

    /// Submits a new Q&A question.
    pub async fn qa_ask(&self, request: &QaAskRequest) -> ZhumaResult<QaItem> {
        let _ = (self.client, request);
        unimplemented_api("study_center::qa_ask")
    }

    /// Submits an answer to a Q&A thread.
    pub async fn qa_answer(&self, request: &QaAnswerRequest) -> ZhumaResult<()> {
        let _ = (self.client, request);
        unimplemented_api("study_center::qa_answer")
    }

    /// Lists notification groups (`crmMessageGroup`).
    pub async fn notice_groups(&self) -> ZhumaResult<Vec<NoticeGroupSummary>> {
        let _ = self.client;
        unimplemented_api("study_center::notice_groups")
    }

    /// Lists notifications in a group (`crmUserPushMessage`).
    pub async fn notices(
        &self,
        group_id: Option<&str>,
        page_num: u32,
        page_size: u32,
    ) -> ZhumaResult<PageResult<NoticeItem>> {
        let _ = (self.client, group_id, page_num, page_size);
        unimplemented_api("study_center::notices")
    }

    /// Marks all notifications as read.
    pub async fn mark_all_notices_read(&self) -> ZhumaResult<()> {
        let _ = self.client;
        unimplemented_api("study_center::mark_all_notices_read")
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

use std::collections::BTreeMap;
use std::time::Duration;

use qingmei_shared::{
    AiSubjectivePoint, AiSubjectiveScoreRequest, AiSubjectiveScoreResult, BusinessType,
    ExercisePaper, PracticeReport, PracticeReportItem, PracticeSettings, QuestionItem,
    QuestionKind, QuestionOption, SaveAnswerRequest, SubQuestionItem, SubmitPracticeRequest,
};
use serde_json::{json, Value};

use crate::api::question_bank::{parse_question_kind, QuestionBankApi};
use crate::api::{
    current_user_id, json_id_value, post_main_opt, post_main_unit, run_bounded, val_bool, val_f32,
    val_str, val_u64,
};
use crate::client::QingMeiClient;
use crate::error::{QingMeiError, QingMeiResult};

/// Objective & subjective CBT exercise paper loading, saving, submitting, and AI grading.
pub struct ExerciseApi<'a> {
    client: &'a QingMeiClient,
}

impl<'a> ExerciseApi<'a> {
    pub(crate) fn new(client: &'a QingMeiClient) -> Self {
        Self { client }
    }

    /// Loads an objective or subjective exercise paper (`POST /api/question/v2/selectByCatalogId`)
    /// or a single question by ID (`POST /api/question/bank/selectQuestionByIds`) when
    /// `settings.single_question_mode` is set (e.g. from question search).
    pub async fn load_paper(
        &self,
        business_type: BusinessType,
        paper_or_catalog_id: &str,
        settings: &PracticeSettings,
    ) -> QingMeiResult<ExercisePaper> {
        if settings.single_question_mode {
            return self
                .load_single_question_paper(business_type, paper_or_catalog_id)
                .await;
        }

        let kind_id = settings.kind_id.unwrap_or(1);
        let code = settings.code.unwrap_or(kind_id);

        // Resolve questionTypeId if caller did not supply it, checking both objective and subjective
        // question types for Fakao when `kind_id == 1`.
        let mut question_type_id = settings
            .question_type_id
            .as_deref()
            .filter(|s| !s.trim().is_empty())
            .map(str::to_owned);
        if question_type_id.is_none() {
            let lqt = if business_type == BusinessType::Fakao {
                Some(if kind_id == 6 { 1 } else { 0 })
            } else {
                None
            };
            let qb = QuestionBankApi::new(self.client);
            let mut candidates = match qb.question_types(business_type, kind_id, lqt).await {
                Ok(list) => list,
                Err(err @ QingMeiError::SessionExpired(_)) => return Err(err),
                Err(_) => Vec::new(),
            };
            if business_type == BusinessType::Fakao && kind_id == 1 {
                match qb.question_types(business_type, kind_id, Some(1)).await {
                    Ok(subj_types) => {
                        for st in subj_types {
                            if !candidates.iter().any(|c| c.id == st.id) {
                                candidates.push(st);
                            }
                        }
                    }
                    Err(err @ QingMeiError::SessionExpired(_)) => return Err(err),
                    Err(_) => {}
                }
            }
            if !candidates.is_empty() {
                question_type_id = candidates
                    .iter()
                    .find(|t| {
                        t.id == paper_or_catalog_id
                            || t.subject_id.as_deref() == Some(paper_or_catalog_id)
                    })
                    .or_else(|| candidates.first())
                    .map(|t| t.id.clone());
            }
        }

        let uid = current_user_id(self.client).unwrap_or_default();
        let mut body = json!({
            "catalogId": json_id_value(paper_or_catalog_id),
            "businessTypeId": business_type.id(),
            "kindId": kind_id,
            "code": code,
            "againOrContinue": 0,
            "examinationFormat": "2",
            "knowledgePracticeVersion": true,
            "questionNum": settings.question_count.max(1),
            "isKnowledgePointsRepeat": !settings.deduplicate_knowledge,
        });
        if !uid.is_empty() {
            body["userId"] = json!(uid);
        }
        if let Some(ref qt_id) = question_type_id {
            body["questionTypeId"] = json_id_value(qt_id);
        }

        let raw: Value = self
            .client
            .post_main("/api/question/v2/selectByCatalogId", &body)
            .await?;

        let mut paper = parse_exercise_paper(&raw, business_type, paper_or_catalog_id);

        // Lazy-load remaining questions referenced in `questionsIds` via `POST /api/question/v2/getQuestionList`.
        if let Some(answer_id) = paper.record_id.clone().filter(|s| !s.is_empty()) {
            let mut missing_ids = std::mem::take(&mut paper.pending_question_ids);
            if !missing_ids.is_empty() {
                // Respect requested question_count cap when loading chapters, while ensuring at least
                // up to 100 questions can be hydrated seamlessly for full exams.
                let target_cap = if kind_id == 2 {
                    150usize
                } else {
                    (settings.question_count.max(15) as usize).min(100)
                };
                let needed = target_cap.saturating_sub(paper.questions.len());
                let to_fetch: Vec<String> =
                    missing_ids.drain(..needed.min(missing_ids.len())).collect();
                let chunks: Vec<Vec<String>> = to_fetch.chunks(10).map(|c| c.to_vec()).collect();
                let answer_id_ref = answer_id.as_str();
                let batch_futs: Vec<_> = chunks
                    .into_iter()
                    .map(|chunk| async move {
                        let res = self.get_question_list(answer_id_ref, &chunk).await;
                        (chunk, res)
                    })
                    .collect();
                let fetched_batches = run_bounded(batch_futs, 4).await;
                for (chunk, res) in fetched_batches {
                    match res {
                        Ok(mut batch) => {
                            for q in batch.drain(..) {
                                if !paper.questions.iter().any(|existing| existing.id == q.id) {
                                    paper.questions.push(q);
                                }
                            }
                        }
                        Err(err @ QingMeiError::SessionExpired(_)) => return Err(err),
                        Err(_) => {
                            // Keep un-fetched IDs in pending_question_ids for on-demand retry.
                            paper.pending_question_ids.extend(chunk.iter().cloned());
                        }
                    }
                }
                paper.pending_question_ids.extend(missing_ids);
                paper.is_subjective = paper.is_subjective
                    || paper.questions.iter().any(|q| {
                        matches!(
                            q.kind,
                            QuestionKind::Subjective | QuestionKind::CaseAnalysis
                        ) || !q.sub_questions.is_empty()
                    });
            }
        }

        Ok(paper)
    }

    /// Loads a single question by ID via `POST /api/question/bank/selectQuestionByIds`
    /// and wraps it as an [`ExercisePaper`] for direct practice/review from Search Question.
    pub async fn load_single_question_paper(
        &self,
        business_type: BusinessType,
        question_id: &str,
    ) -> QingMeiResult<ExercisePaper> {
        let raw: Value = self
            .client
            .post_main(
                "/api/question/bank/selectQuestionByIds",
                &json!({ "ids": [question_id] }),
            )
            .await?;

        let questions: Vec<QuestionItem> = raw
            .get("questions")
            .and_then(Value::as_array)
            .or_else(|| raw.as_array())
            .map(|arr| arr.iter().map(parse_question_item).collect())
            .unwrap_or_default();

        let is_subjective = questions.iter().any(|q| {
            matches!(
                q.kind,
                QuestionKind::Subjective | QuestionKind::CaseAnalysis
            ) || !q.sub_questions.is_empty()
        });
        let title = questions
            .first()
            .and_then(|q| q.question_no.clone().or_else(|| q.source_name.clone()))
            .unwrap_or_else(|| "单题练习".to_owned());

        Ok(ExercisePaper {
            paper_id: question_id.to_owned(),
            record_id: None,
            title,
            business_type,
            is_subjective,
            total_count: questions.len() as u32,
            duration_secs: 0,
            elapsed_secs: 0,
            questions,
            is_submitted: false,
            answer_type: None,
            unique_answer_terminal: None,
            pending_question_ids: Vec::new(),
        })
    }

    /// Lazy-loads a batch of questions for an active exercise session (`POST /api/question/v2/getQuestionList`).
    pub async fn get_question_list(
        &self,
        answer_id: &str,
        question_ids: &[String],
    ) -> QingMeiResult<Vec<QuestionItem>> {
        let body = json!({
            "answerId": answer_id,
            "questionIds": question_ids,
        });
        let raw: Value = self
            .client
            .post_main("/api/question/v2/getQuestionList", &body)
            .await?;
        let arr = raw
            .get("questions")
            .and_then(Value::as_array)
            .or_else(|| raw.as_array())
            .cloned()
            .unwrap_or_default();
        Ok(arr.iter().map(parse_question_item).collect())
    }

    /// Persists a single in-progress answer to the server (`POST /api/question/answer/record/answerV2`).
    pub async fn save_answer(&self, request: &SaveAnswerRequest) -> QingMeiResult<()> {
        self.save_answer_with_meta(request, None, None).await
    }

    /// Persists a single in-progress answer with upstream `answerType` and `uniqueAnswerTerminal`.
    pub async fn save_answer_with_meta(
        &self,
        request: &SaveAnswerRequest,
        answer_type: Option<&str>,
        unique_answer_terminal: Option<&str>,
    ) -> QingMeiResult<()> {
        let answer_id = request
            .record_id
            .as_deref()
            .filter(|s| !s.is_empty())
            .unwrap_or(&request.paper_id);

        let q_obj = build_answer_v2_question_item(&request.item);

        let mut body = json!({
            "id": answer_id,
            "catalogId": json_id_value(&request.paper_id),
            "answerStatus": "0",
            "answerType": answer_type.filter(|s| !s.is_empty()).unwrap_or("0"),
            "skip": 0,
            "aiSemanticScore": false,
            "isKnowledgePointsRepeat": true,
            "question": q_obj.clone(),
            "questions": [q_obj],
            "practiseEntry": "qingmei_client",
        });
        if let Some(term) = unique_answer_terminal.filter(|s| !s.is_empty()) {
            body["uniqueAnswerTerminal"] = json!(term);
        }

        post_main_unit(self.client, "/api/question/answer/record/answerV2", &body).await
    }

    /// Runs pre-submission concurrency verification (`GET /api/office/question/v2/canSubmit`).
    pub async fn can_submit(&self) -> QingMeiResult<bool> {
        let raw = crate::api::get_main_opt::<Value>(
            self.client,
            "/api/office/question/v2/canSubmit",
            &[],
        )
        .await?
        .unwrap_or(Value::Null);
        Ok(val_bool(&raw, &["canSubmit", "canSelect"]).unwrap_or(true))
    }

    /// Runs pre-selection verification for Suji/Recite (`POST /api/question/v2/preSelectVerify`).
    pub async fn pre_submit_verify(&self, paper_id: &str) -> QingMeiResult<bool> {
        let biz = crate::api::current_business_type(self.client);
        let body = json!({
            "businessTypeId": biz.id(),
            "catalogId": json_id_value(paper_id),
            "kindId": 4,
        });
        let raw = post_main_opt::<Value>(self.client, "/api/question/v2/preSelectVerify", &body)
            .await?
            .unwrap_or(Value::Null);

        if let Some(can_select) = val_bool(&raw, &["canSelect", "canSubmit"]) {
            return Ok(can_select);
        }
        if let Some(can_pop) = val_u64(&raw, &["canPop"]) {
            return Ok(can_pop == 0);
        }
        Ok(true)
    }

    /// Fetches practice summary before entering a catalog drill (`answer/practice`).
    pub async fn practice_summary(
        &self,
        business_type: BusinessType,
        catalog_id: &str,
        question_type_id: &str,
        kind_id: i32,
    ) -> QingMeiResult<Value> {
        self.practice_summary_with_subjective(
            business_type,
            catalog_id,
            question_type_id,
            kind_id,
            false,
        )
        .await
    }

    /// Fetches practice summary with explicit subjective flag for Fakao `kindId=1`.
    pub async fn practice_summary_with_subjective(
        &self,
        business_type: BusinessType,
        catalog_id: &str,
        question_type_id: &str,
        kind_id: i32,
        is_subjective: bool,
    ) -> QingMeiResult<Value> {
        let path = match (business_type, kind_id, is_subjective) {
            (BusinessType::Fakao, 1, false) => {
                "/api/office/question/catalog/getObjectiveQuestionPractice"
            }
            (BusinessType::Fakao, 1, true) | (_, 6, _) => {
                "/api/question/answer/getSubjectiveQuestionPractice"
            }
            (BusinessType::Fashuo, 1, _) => "/api/office/question/answer/practice",
            _ => "/api/question/answer/practice",
        };
        let body = json!({
            "catalogId": json_id_value(catalog_id),
            "questionTypeId": json_id_value(question_type_id),
            "typeId": business_type.id(),
            "businessTypeId": business_type.id(),
            "kindId": kind_id,
            "isKnowledgePointsRepeat": business_type == BusinessType::Fakao && !is_subjective,
        });
        Ok(post_main_opt(self.client, path, &body)
            .await?
            .unwrap_or(Value::Null))
    }

    /// Submits a completed practice paper (`POST /api/question/answer/record/answerV2` with `answerStatus: "1"`)
    /// and returns the resulting [`PracticeReport`].
    pub async fn submit_practice(
        &self,
        request: &SubmitPracticeRequest,
    ) -> QingMeiResult<PracticeReport> {
        self.submit_practice_with_meta(request, None, None).await
    }

    /// Submits a completed practice paper with upstream `answerType` and `uniqueAnswerTerminal`.
    pub async fn submit_practice_with_meta(
        &self,
        request: &SubmitPracticeRequest,
        answer_type: Option<&str>,
        unique_answer_terminal: Option<&str>,
    ) -> QingMeiResult<PracticeReport> {
        let answer_id = request
            .record_id
            .as_deref()
            .filter(|s| !s.is_empty())
            .unwrap_or(&request.paper_id);

        let questions = build_answer_v2_questions(&request.answers);

        let mut body = json!({
            "id": answer_id,
            "catalogId": json_id_value(&request.paper_id),
            "answerStatus": "1",
            "answerType": answer_type.filter(|s| !s.is_empty()).unwrap_or("0"),
            "skip": request.answers.len(),
            "elapsedTime": request.elapsed_secs,
            "executeAiScore": 1,
            "aiSemanticScore": true,
            "isKnowledgePointsRepeat": true,
            "questions": questions,
            "practiseEntry": "qingmei_client",
        });
        if let Some(term) = unique_answer_terminal.filter(|s| !s.is_empty()) {
            body["uniqueAnswerTerminal"] = json!(term);
        }
        if let Some(first_q) = body
            .get("questions")
            .and_then(Value::as_array)
            .and_then(|arr| arr.last())
            .cloned()
        {
            body["question"] = first_q;
        }

        let raw =
            post_main_opt::<Value>(self.client, "/api/question/answer/record/answerV2", &body)
                .await?
                .unwrap_or(Value::Null);

        let mut report = parse_practice_report(&raw, answer_id, &request.paper_id);
        if report.elapsed_secs == 0 {
            report.elapsed_secs = request.elapsed_secs;
        }
        if report.total_count == 0 && !request.answers.is_empty() {
            report.total_count = request.answers.len() as u32;
            report.answered_count = request
                .answers
                .iter()
                .filter(|a| !a.answer.trim().is_empty())
                .count() as u32;
        }
        if report.items.is_empty() && !request.answers.is_empty() {
            report.items = request
                .answers
                .iter()
                .enumerate()
                .map(|(idx, a)| PracticeReportItem {
                    question_id: a.question_id.clone(),
                    index: (idx + 1) as u32,
                    user_answer: Some(a.answer.clone()),
                    correct_answer: None,
                    is_correct: None,
                })
                .collect();
        }
        Ok(report)
    }

    /// Fetches question analysis skeleton list (`POST /api/office/question/v2/listQuestionAnalysis`).
    pub async fn list_question_analysis(&self, answer_id: &str) -> QingMeiResult<Vec<Value>> {
        let raw = post_main_opt::<Value>(
            self.client,
            "/api/office/question/v2/listQuestionAnalysis",
            &json!({ "answerId": answer_id }),
        )
        .await?
        .unwrap_or(Value::Null);

        Ok(raw
            .get("questions")
            .and_then(Value::as_array)
            .or_else(|| raw.as_array())
            .cloned()
            .unwrap_or_default())
    }

    /// Fetches full single-question analysis and AI semantic rubric points
    /// (`POST /api/office/question/v2/getQuestionAnalysisById`).
    #[allow(clippy::too_many_arguments)]
    pub async fn get_question_analysis_by_id(
        &self,
        answer_id: &str,
        question_id: &str,
        answer_record_id: Option<&str>,
        catalog_id: Option<&str>,
        business_type: BusinessType,
        kind_id: Option<i32>,
        is_drill: bool,
    ) -> QingMeiResult<Value> {
        let mut body = json!({
            "answerId": answer_id,
            "questionId": json_id_value(question_id),
            "businessTypeId": business_type.id(),
            "isDrill": is_drill,
        });
        if let Some(arid) = answer_record_id.filter(|s| !s.trim().is_empty()) {
            body["answerRecordId"] = json_id_value(arid);
        }
        if let Some(cid) = catalog_id.filter(|s| !s.trim().is_empty()) {
            body["catalogId"] = json_id_value(cid);
        }
        if let Some(kid) = kind_id {
            body["kindId"] = json!(kid);
        }
        Ok(post_main_opt(
            self.client,
            "/api/office/question/v2/getQuestionAnalysisById",
            &body,
        )
        .await?
        .unwrap_or(Value::Null))
    }

    /// Loads an existing practice report by record id (`POST /api/question/answer/answerResule`),
    /// hydrating question items from `POST /api/office/question/v2/listQuestionAnalysis` when
    /// `answerResule` only returns summary counters (standard upstream live behavior).
    pub async fn practice_report(&self, record_id: &str) -> QingMeiResult<PracticeReport> {
        let body = json!({
            "id": record_id,
            "isKnowledgePointsRepeat": true,
        });
        let raw: Value = self
            .client
            .post_main("/api/question/answer/answerResule", &body)
            .await?;

        let mut report = parse_practice_report(&raw, record_id, "");

        if report.items.is_empty() {
            if let Ok(analysis_qs) = self.list_question_analysis(record_id).await {
                if !analysis_qs.is_empty() {
                    let items: Vec<PracticeReportItem> = analysis_qs
                        .iter()
                        .enumerate()
                        .map(|(idx, q)| {
                            let parsed = parse_question_item(q);
                            PracticeReportItem {
                                question_id: parsed.id,
                                index: (idx + 1) as u32,
                                user_answer: parsed.user_answer,
                                correct_answer: parsed.correct_answer,
                                is_correct: parsed.is_correct,
                            }
                        })
                        .collect();

                    if report.total_count == 0 {
                        report.total_count = items.len() as u32;
                    }
                    if report.answered_count == 0 {
                        report.answered_count = items
                            .iter()
                            .filter(|i| {
                                i.is_correct.is_some()
                                    || i.user_answer.as_deref().is_some_and(|a| !a.is_empty())
                            })
                            .count() as u32;
                    }
                    if report.correct_count == 0 {
                        report.correct_count =
                            items.iter().filter(|i| i.is_correct == Some(true)).count() as u32;
                    }
                    if report.wrong_count == 0 {
                        report.wrong_count =
                            items.iter().filter(|i| i.is_correct == Some(false)).count() as u32;
                    }
                    if report.accuracy == 0.0 && report.total_count > 0 && report.correct_count > 0
                    {
                        report.accuracy =
                            (report.correct_count as f32 / report.total_count as f32) * 100.0;
                    }
                    report.items = items;
                }
            }
        }

        Ok(report)
    }

    /// Fetches the entirety report for a catalog
    /// (`/api/office/objective/question/report/entiretyReport` for Fakao objective V2,
    /// `/api/office/question/answer/entiretyReport` otherwise).
    pub async fn entirety_report(
        &self,
        business_type: BusinessType,
        catalog_id: &str,
        question_type_id: &str,
        kind_id: i32,
    ) -> QingMeiResult<Value> {
        let path = if business_type == BusinessType::Fakao && kind_id == 1 {
            "/api/office/objective/question/report/entiretyReport"
        } else {
            "/api/office/question/answer/entiretyReport"
        };
        let body = json!({
            "questionTypeId": json_id_value(question_type_id),
            "catalogId": json_id_value(catalog_id),
            "kindId": kind_id,
            "businessTypeId": business_type.id(),
            "knowledgePracticeVersion": true,
            "isKnowledgePointsRepeat": true,
        });
        self.client.post_main(path, &body).await
    }

    /// Requests AI grading status / rubric analysis for a subjective written response.
    ///
    /// Upstream flow (`chunk.AnswerAnalysis`):
    /// 1. Poll `POST /api/office/question/answer/aiSemanticScoreStatus` (`1`=SCORING, `2`=COMPLETED, `3`=FAILED).
    /// 2. Fetch question skeleton from `POST /api/office/question/v2/listQuestionAnalysis` to obtain `answerRecordId`.
    /// 3. Fetch full AI semantic rubric points (`subKeyWordList` / `userAnswerKeyWords`) via
    ///    `POST /api/office/question/v2/getQuestionAnalysisById` (falling back to `answerResule` if needed).
    pub async fn ai_score_subjective(
        &self,
        request: &AiSubjectiveScoreRequest,
    ) -> QingMeiResult<AiSubjectiveScoreResult> {
        let uid = current_user_id(self.client).unwrap_or_default();
        let biz = crate::api::current_business_type(self.client);
        let answer_id = request
            .record_id
            .as_deref()
            .filter(|s| !s.trim().is_empty())
            .or_else(|| request.paper_id.as_deref().filter(|s| !s.trim().is_empty()))
            .unwrap_or(&request.question_id)
            .to_owned();

        // Step 1: Save draft only (never force-submit `answerStatus: "1"` prematurely for a single question).
        let has_session_context = request
            .record_id
            .as_deref()
            .is_some_and(|s| !s.trim().is_empty())
            || request
                .paper_id
                .as_deref()
                .is_some_and(|s| !s.trim().is_empty());

        if has_session_context && !request.user_answer.trim().is_empty() {
            let catalog_id = request
                .paper_id
                .as_deref()
                .filter(|s| !s.trim().is_empty())
                .unwrap_or(&answer_id);
            let draft_req = SaveAnswerRequest {
                paper_id: catalog_id.to_owned(),
                record_id: Some(answer_id.clone()),
                item: qingmei_shared::AnswerItemPayload {
                    question_id: request.question_id.clone(),
                    sub_question_id: request.sub_question_id.clone(),
                    answer: request.user_answer.clone(),
                    elapsed_ms: 0,
                    is_marked: false,
                },
            };
            let _ = self.save_answer(&draft_req).await;
        }

        // Step 2: Poll `aiSemanticScoreStatus` (1 = SCORING, 2 = COMPLETED, 3 = FAILED).
        let status_body = json!({
            "answerId": answer_id,
            "userId": uid,
        });

        let mut last_status_raw = Value::Null;
        let mut retried_once = false;
        let mut final_status_code: Option<u64> = None;

        for attempt in 0..10 {
            let raw: Value = self
                .client
                .post_main(
                    "/api/office/question/answer/aiSemanticScoreStatus",
                    &status_body,
                )
                .await?;

            // Direct grading payload (e.g. unit test / immediate response with score/points).
            if has_direct_ai_score_payload(&raw) {
                return Ok(parse_direct_ai_score_result(&request.question_id, &raw));
            }

            let status_code = val_u64(&raw, &["status"]);
            let poll_interval_ms = val_u64(&raw, &["pollInterval", "pollIntervalMs"])
                .unwrap_or(1200)
                .clamp(200, 10_000);
            last_status_raw = raw;
            final_status_code = status_code;

            match status_code {
                Some(2) => break, // COMPLETED
                Some(1) => {
                    if attempt < 9 {
                        tokio::time::sleep(Duration::from_millis(poll_interval_ms)).await;
                    }
                }
                Some(3) if !retried_once => {
                    retried_once = true;
                    if let Err(err @ QingMeiError::SessionExpired(_)) =
                        self.ai_score_retry(&answer_id).await
                    {
                        return Err(err);
                    }
                    tokio::time::sleep(Duration::from_millis(poll_interval_ms)).await;
                }
                _ => break,
            }
        }

        // Step 3: Fetch `listQuestionAnalysis` -> `getQuestionAnalysisById` to extract real AI rubric points.
        let mut answer_record_id: Option<String> = None;
        if let Ok(skeletons) = self.list_question_analysis(&answer_id).await {
            if let Some(matched) = skeletons.iter().find(|q| {
                val_str(q, &["questionId", "id"]).as_deref() == Some(request.question_id.as_str())
            }) {
                answer_record_id = val_str(matched, &["answerRecordId"]);
            }
        }

        if let Ok(analysis_raw) = self
            .get_question_analysis_by_id(
                &answer_id,
                &request.question_id,
                answer_record_id.as_deref(),
                request.paper_id.as_deref(),
                biz,
                Some(1),
                false,
            )
            .await
        {
            if let Some(parsed) = parse_ai_score_from_question_analysis(
                &analysis_raw,
                &request.question_id,
                request.sub_question_id.as_deref(),
            ) {
                return Ok(parsed);
            }
        }

        // Step 4: Fallback to `answerResule` (for older mocks or responses that inline questions).
        if let Ok(Some(result_raw)) = post_main_opt::<Value>(
            self.client,
            "/api/question/answer/answerResule",
            &json!({
                "id": answer_id,
                "isKnowledgePointsRepeat": true,
            }),
        )
        .await
        {
            if let Some(parsed) = parse_ai_score_from_answer_result(
                &result_raw,
                &request.question_id,
                request.sub_question_id.as_deref(),
            ) {
                return Ok(parsed);
            }
        }

        // Fallback if backend returned status without detailed rubric points
        let mut fallback = parse_direct_ai_score_result(&request.question_id, &last_status_raw);
        if fallback.overall_comment.is_empty() {
            fallback.overall_comment = match final_status_code {
                Some(1) => "AI 正在后台进行语义批改，请稍后再次点击刷新批改结果。".to_owned(),
                Some(2) => {
                    if fallback.points.is_empty() && fallback.max_score <= 0.0 {
                        "AI 批改已完成，但当前试卷暂未返回采分点评分明细（可先点击右下角交卷生成完整报告）。"
                            .to_owned()
                    } else {
                        "AI 语义批改已完成。".to_owned()
                    }
                }
                Some(3) => "AI 语义批改服务暂时不可用，请稍后重试。".to_owned(),
                _ => "暂未获取到 AI 批改明细，请先确认作答后重试。".to_owned(),
            };
        }
        Ok(fallback)
    }

    /// Triggers retry of AI subjective grading (`POST /api/office/question/answer/aiSemanticScoreRetry`).
    pub async fn ai_score_retry(&self, answer_id: &str) -> QingMeiResult<String> {
        let uid = current_user_id(self.client).unwrap_or_default();
        let raw = post_main_opt::<Value>(
            self.client,
            "/api/office/question/answer/aiSemanticScoreRetry",
            &json!({ "answerId": answer_id, "userId": uid }),
        )
        .await?
        .unwrap_or(Value::Null);
        Ok(val_str(&raw, &["status"]).unwrap_or_else(|| "SCORING".to_owned()))
    }
}

pub(crate) fn parse_exercise_paper(
    raw: &Value,
    default_biz: BusinessType,
    fallback_paper_id: &str,
) -> ExercisePaper {
    let record_id = val_str(raw, &["id", "answerId", "errorAnswerId"]);
    let paper_id = val_str(raw, &["catalogId", "paperId"])
        .or_else(|| record_id.clone())
        .unwrap_or_else(|| fallback_paper_id.to_owned());
    let title = val_str(raw, &["catalogName", "title", "paperName"]).unwrap_or_default();
    let business_type = val_u64(raw, &["businessTypeId"])
        .and_then(|id| BusinessType::from_id(id as i32))
        .unwrap_or(default_biz);
    let questions: Vec<QuestionItem> = raw
        .get("questions")
        .and_then(Value::as_array)
        .map(|arr| arr.iter().map(parse_question_item).collect())
        .unwrap_or_default();

    let loaded_ids: std::collections::HashSet<&str> =
        questions.iter().map(|q| q.id.as_str()).collect();
    let all_question_ids: Vec<String> = raw
        .get("questionsIds")
        .and_then(Value::as_array)
        .map(|arr| {
            arr.iter()
                .filter_map(|v| match v {
                    Value::String(s) if !s.trim().is_empty() => Some(s.trim().to_owned()),
                    Value::Number(n) => Some(n.to_string()),
                    Value::Object(_) => val_str(v, &["id", "questionId"])
                        .map(|s| s.trim().to_owned())
                        .filter(|s| !s.is_empty()),
                    _ => None,
                })
                .collect()
        })
        .unwrap_or_default();
    let pending_question_ids: Vec<String> = all_question_ids
        .iter()
        .filter(|id| !loaded_ids.contains(id.as_str()))
        .cloned()
        .collect();

    let is_subjective = questions.iter().any(|q| {
        matches!(
            q.kind,
            QuestionKind::Subjective | QuestionKind::CaseAnalysis
        ) || !q.sub_questions.is_empty()
    });
    let total_count = if !all_question_ids.is_empty() {
        all_question_ids.len() as u32
    } else {
        questions.len() as u32
    };
    let duration_secs = val_u64(raw, &["countdown", "durationSecs"]).unwrap_or(0);
    let elapsed_secs = val_u64(raw, &["elapsedTime", "elapsedSecs"]).unwrap_or(0);
    let is_submitted = val_u64(raw, &["answerStatus"]).unwrap_or(0) == 1;
    let answer_type = val_str(raw, &["answerType"]);
    let unique_answer_terminal = val_str(raw, &["uniqueAnswerTerminal"]);

    ExercisePaper {
        paper_id,
        record_id,
        title,
        business_type,
        is_subjective,
        total_count,
        duration_secs,
        elapsed_secs,
        questions,
        is_submitted,
        answer_type,
        unique_answer_terminal,
        pending_question_ids,
    }
}

pub(crate) fn parse_question_item(q: &Value) -> QuestionItem {
    let id = val_str(q, &["id", "questionId"]).unwrap_or_default();
    let kind = parse_question_kind(val_str(q, &["kind", "questionType"]).as_deref());
    let stem_html = val_str(
        q,
        &[
            "questionWithHtml",
            "question",
            "stem",
            "content",
            "searchValue",
        ],
    )
    .unwrap_or_default();
    let material_html = val_str(q, &["material", "materialHtml", "caseContent"]);

    let options: Vec<QuestionOption> = q
        .get("options")
        .and_then(Value::as_array)
        .map(|arr| {
            arr.iter()
                .enumerate()
                .map(|(idx, o)| {
                    let fallback_key = ((b'A' + (idx as u8).min(25)) as char).to_string();
                    let key = val_str(o, &["id", "option", "key", "label", "optionKey", "code"])
                        .map(|s| s.trim().to_owned())
                        .filter(|s| !s.is_empty())
                        .unwrap_or(fallback_key);
                    QuestionOption {
                        key,
                        content_html: val_str(
                            o,
                            &["text", "content", "contentHtml", "optionContent"],
                        )
                        .unwrap_or_default(),
                    }
                })
                .collect()
        })
        .unwrap_or_default();

    let sub_questions: Vec<SubQuestionItem> = q
        .get("subList")
        .or_else(|| q.get("subListDtoList"))
        .or_else(|| q.get("subQuestions"))
        .and_then(Value::as_array)
        .map(|arr| {
            arr.iter()
                .enumerate()
                .map(|(idx, s)| {
                    let reference_answer_html =
                        val_str(s, &["answer", "referenceAnswerHtml", "referenceAnswer"])
                            .or_else(|| join_keyword_texts(s.get("answerKeyWords")));
                    SubQuestionItem {
                        id: val_str(s, &["subId", "id", "subQuestionId"])
                            .unwrap_or_else(|| format!("sub-{}", idx + 1)),
                        index: (idx + 1) as u32,
                        prompt_html: val_str(
                            s,
                            &[
                                "subQuestion",
                                "questionWithHtml",
                                "question",
                                "promptHtml",
                                "content",
                                "title",
                            ],
                        )
                        .unwrap_or_default(),
                        reference_answer_html,
                        analysis_html: val_str(s, &["subAnalysis", "analysis", "analysisHtml"]),
                        max_score: val_f32(s, &["subScore", "maxScore", "score"])
                            .filter(|&v| v > 0.0),
                        user_answer: val_str(s, &["userAnswer", "subAnswer", "userOptions"]),
                    }
                })
                .collect()
        })
        .unwrap_or_default();

    let knowledge_points: Vec<String> = q
        .get("knowledgePoints")
        .or_else(|| q.get("knowledgePointList"))
        .and_then(Value::as_array)
        .map(|arr| {
            arr.iter()
                .filter_map(|kp| match kp {
                    Value::String(s) => Some(s.clone()),
                    Value::Object(_) => val_str(kp, &["name", "title", "content"]),
                    _ => None,
                })
                .collect()
        })
        .unwrap_or_default();

    let video_id = val_str(q, &["qcloudFileId", "videoId"]).or_else(|| {
        q.get("subList")
            .and_then(Value::as_array)
            .and_then(|arr| arr.iter().find_map(|s| val_str(s, &["qcloudFileId"])))
    });

    let user_answer = val_option_letters(q, &["userOptions", "userAnswer"]);
    let correct_answer = val_option_letters(q, &["answer", "answerArr", "correctAnswer"]);

    // In Zhuma API, `resultType` uses: 0 / "00" = unanswered, 1 / "01" = correct, 2 / "02" = wrong.
    let is_correct = match val_str(q, &["resultType"]).as_deref() {
        Some("1" | "01" | "true" | "right") => Some(true),
        Some("2" | "02" | "wrong") => Some(false),
        Some("0" | "00") => None,
        _ => match val_str(q, &["isRight"]).as_deref() {
            Some("1" | "true" | "right") => Some(true),
            Some("0" | "false" | "wrong") if user_answer.is_some() => Some(false),
            _ => val_bool(q, &["isCorrect"]),
        },
    };

    let global_accuracy = val_f32(q, &["accuracy", "globalAccuracy"])
        .or_else(|| {
            q.get("globalAnswerData")
                .and_then(|g| val_f32(g, &["accuracy"]))
        })
        .map(|v| if v > 0.0 && v <= 1.0 { v * 100.0 } else { v });
    let most_wrong_option = val_str(q, &["fallibility", "mostWrongOption"]).or_else(|| {
        q.get("globalAnswerData")
            .and_then(|g| val_str(g, &["fallibility"]))
    });

    QuestionItem {
        id,
        question_no: val_str(q, &["questionNo", "snText", "serialNumber", "code"]),
        kind,
        stem_html,
        material_html,
        options,
        sub_questions,
        correct_answer,
        analysis_html: val_str(q, &["analysis", "analysisHtml"]),
        knowledge_points,
        year: val_str(q, &["year", "examYear"]),
        source_name: val_str(q, &["source", "sourceName", "paperName"]),
        global_accuracy,
        most_wrong_option,
        is_favorited: val_bool(q, &["collectStatus", "isFavorited"]).unwrap_or(false),
        note_content: val_str(q, &["noteValue", "noteContent", "notesValue"]),
        has_video_analysis: video_id.is_some(),
        video_id,
        user_answer,
        is_correct,
        is_marked: val_bool(q, &["isMarked", "markStatus", "tab"]).unwrap_or(false),
    }
}

fn val_option_letters(obj: &Value, keys: &[&str]) -> Option<String> {
    for &k in keys {
        match obj.get(k) {
            Some(Value::String(s)) => {
                let trimmed = s.trim();
                if !trimmed.is_empty() {
                    return Some(trimmed.to_owned());
                }
            }
            Some(Value::Array(arr)) => {
                let joined: String = arr
                    .iter()
                    .filter_map(|v| match v {
                        Value::String(s) => {
                            let t = s.trim();
                            if t.is_empty() {
                                None
                            } else {
                                Some(t.to_owned())
                            }
                        }
                        Value::Number(n) => Some(n.to_string()),
                        _ => None,
                    })
                    .collect();
                if !joined.is_empty() {
                    return Some(joined);
                }
            }
            _ => {}
        }
    }
    None
}

fn join_keyword_texts(val: Option<&Value>) -> Option<String> {
    let arr = val.and_then(Value::as_array)?;
    let joined: String = arr
        .iter()
        .filter_map(|item| val_str(item, &["text", "content", "keyword"]))
        .collect();
    if joined.trim().is_empty() {
        None
    } else {
        Some(joined)
    }
}

fn option_letters_json(answer: &str) -> Value {
    let trimmed = answer.trim();
    if trimmed.is_empty() {
        return json!([]);
    }
    let letters: Vec<String> = trimmed
        .chars()
        .filter(|c| c.is_ascii_alphabetic())
        .map(|c| c.to_ascii_uppercase().to_string())
        .collect();
    if !letters.is_empty() && letters.len() == trimmed.replace([',', ' '], "").len() {
        json!(letters)
    } else {
        json!([trimmed])
    }
}

fn is_pure_option_letters(answer: &str) -> bool {
    let compact: String = answer
        .trim()
        .chars()
        .filter(|c| !matches!(c, ',' | ' ' | ';'))
        .collect();
    !compact.is_empty()
        && compact.len() <= 8
        && compact
            .bytes()
            .all(|b| matches!(b.to_ascii_uppercase(), b'A'..=b'H'))
}

pub(crate) fn build_answer_v2_question_item(a: &qingmei_shared::AnswerItemPayload) -> Value {
    let elapsed_secs = a.elapsed_ms.max(0).saturating_add(999) / 1000;
    if let Some(ref sub_id) = a.sub_question_id {
        json!({
            "id": a.question_id,
            "questionId": a.question_id,
            "kind": "05",
            "elapsedTime": elapsed_secs,
            "isMarked": a.is_marked,
            "tab": i32::from(a.is_marked),
            "subList": [{
                "id": sub_id,
                "subId": sub_id,
                "userAnswer": a.answer,
                "elapsedTime": elapsed_secs,
            }],
        })
    } else if !a.answer.trim().is_empty() && !is_pure_option_letters(&a.answer) {
        // Subjective question without explicit sub_question_id: submit as `userAnswer` + `kind: "04"`.
        json!({
            "id": a.question_id,
            "questionId": a.question_id,
            "kind": "04",
            "userAnswer": a.answer,
            "elapsedTime": elapsed_secs,
            "isMarked": a.is_marked,
            "tab": i32::from(a.is_marked),
        })
    } else {
        let letters_val = option_letters_json(&a.answer);
        let kind = match letters_val.as_array().map(Vec::len).unwrap_or(0) {
            0 | 1 => "01",
            _ => "02",
        };
        json!({
            "id": a.question_id,
            "questionId": a.question_id,
            "kind": kind,
            "userOptions": letters_val,
            "elapsedTime": elapsed_secs,
            "isMarked": a.is_marked,
            "tab": i32::from(a.is_marked),
        })
    }
}

fn build_answer_v2_questions(answers: &[qingmei_shared::AnswerItemPayload]) -> Vec<Value> {
    let mut order: Vec<String> = Vec::new();
    let mut grouped: BTreeMap<String, Vec<&qingmei_shared::AnswerItemPayload>> = BTreeMap::new();
    for a in answers {
        if !grouped.contains_key(&a.question_id) {
            order.push(a.question_id.clone());
        }
        grouped.entry(a.question_id.clone()).or_default().push(a);
    }

    order
        .into_iter()
        .filter_map(|qid| {
            let group = grouped.remove(&qid)?;
            let last = *group.last()?;
            if group.iter().any(|a| a.sub_question_id.is_some()) {
                let elapsed_secs = last.elapsed_ms.max(0).saturating_add(999) / 1000;
                let sub_list: Vec<Value> = group
                    .iter()
                    .map(|a| {
                        let sid = a.sub_question_id.as_deref().unwrap_or(&a.question_id);
                        json!({
                            "id": sid,
                            "subId": sid,
                            "userAnswer": a.answer,
                            "elapsedTime": a.elapsed_ms.max(0).saturating_add(999) / 1000,
                        })
                    })
                    .collect();
                Some(json!({
                    "id": qid,
                    "questionId": qid,
                    "kind": "05",
                    "elapsedTime": elapsed_secs,
                    "isMarked": last.is_marked,
                    "tab": i32::from(last.is_marked),
                    "subList": sub_list,
                }))
            } else {
                Some(build_answer_v2_question_item(last))
            }
        })
        .collect()
}

fn has_direct_ai_score_payload(raw: &Value) -> bool {
    raw.get("earnedScore").is_some()
        || raw.get("userScore").is_some()
        || raw.get("maxScore").is_some()
        || raw.get("points").and_then(Value::as_array).is_some()
        || raw.get("keywords").and_then(Value::as_array).is_some()
        || raw.get("rubricPoints").and_then(Value::as_array).is_some()
        || val_str(raw, &["overallComment", "suggestionAnalysis", "comment"]).is_some()
}

fn parse_direct_ai_score_result(question_id: &str, raw: &Value) -> AiSubjectiveScoreResult {
    let earned_score = val_f32(raw, &["earnedScore", "score", "userScore"]).unwrap_or(0.0);
    let max_score = val_f32(raw, &["maxScore", "totalScore", "fullScore"]).unwrap_or(0.0);
    let overall_comment = val_str(
        raw,
        &["overallComment", "suggestionAnalysis", "comment", "msg"],
    )
    .unwrap_or_default();

    let points = raw
        .get("points")
        .or_else(|| raw.get("keywords"))
        .or_else(|| raw.get("rubricPoints"))
        .and_then(Value::as_array)
        .map(|arr| {
            arr.iter()
                .map(|p| AiSubjectivePoint {
                    point: val_str(p, &["point", "keyword", "text", "name", "title"])
                        .unwrap_or_default(),
                    hit: val_bool(p, &["hit", "isHit", "matched"]).unwrap_or(false),
                    earned_score: val_f32(p, &["earnedScore", "userScore", "score"]).unwrap_or(0.0),
                    max_score: val_f32(p, &["maxScore", "fullScore", "score"]).unwrap_or(0.0),
                    feedback: val_str(p, &["feedback", "suggestionAnalysis", "analysis"]),
                })
                .collect()
        })
        .unwrap_or_default();

    AiSubjectiveScoreResult {
        question_id: question_id.to_owned(),
        earned_score,
        max_score,
        overall_comment,
        points,
    }
}

fn parse_ai_score_from_question_analysis(
    raw: &Value,
    question_id: &str,
    sub_question_id: Option<&str>,
) -> Option<AiSubjectiveScoreResult> {
    if raw.is_null() {
        return None;
    }
    let target_q = raw.get("question").unwrap_or(raw);
    let subs = target_q
        .get("subList")
        .or_else(|| target_q.get("subListDtoList"))
        .and_then(Value::as_array);
    if subs.is_none()
        && target_q.get("subKeyWordList").is_none()
        && target_q.get("userAnswerKeyWords").is_none()
    {
        return parse_ai_score_from_answer_result(raw, question_id, sub_question_id);
    }
    parse_ai_score_from_target_question(target_q, question_id, sub_question_id)
}

fn parse_ai_score_from_target_question(
    target_q: &Value,
    question_id: &str,
    sub_question_id: Option<&str>,
) -> Option<AiSubjectiveScoreResult> {
    let subs = target_q
        .get("subList")
        .or_else(|| target_q.get("subListDtoList"))
        .and_then(Value::as_array);

    let target_sub = subs
        .and_then(|arr| {
            if let Some(sid) = sub_question_id.filter(|s| !s.trim().is_empty()) {
                arr.iter()
                    .find(|s| val_str(s, &["subId", "id", "subQuestionId"]).as_deref() == Some(sid))
                    .or_else(|| arr.first())
            } else {
                arr.first()
            }
        })
        .unwrap_or(target_q);

    let user_kws = target_sub
        .get("userAnswerKeyWords")
        .and_then(Value::as_array)
        .cloned()
        .unwrap_or_default();

    let mut points = Vec::new();
    if let Some(sub_kws) = target_sub.get("subKeyWordList").and_then(Value::as_array) {
        for kw in sub_kws {
            if val_str(kw, &["isSubKeyWord"]).as_deref() == Some("0") {
                continue;
            }
            let kw_id = val_str(kw, &["id"]);
            let text =
                val_str(kw, &["text", "keyword", "keyWord", "point", "name"]).unwrap_or_default();
            if text.is_empty() {
                continue;
            }
            let kw_max = val_f32(kw, &["fullScore", "maxScore", "score"]).unwrap_or(0.0);

            let matched = user_kws.iter().find(|uk| {
                val_str(uk, &["isSubKeyWord"]).as_deref() != Some("0")
                    && ((kw_id.is_some() && val_str(uk, &["id"]) == kw_id)
                        || val_str(uk, &["text"]).as_deref() == Some(text.as_str()))
            });

            let kw_earned = matched
                .and_then(|uk| val_f32(uk, &["userScore", "earnedScore"]))
                .or_else(|| val_f32(kw, &["userScore", "earnedScore"]))
                .or_else(|| {
                    if val_bool(kw, &["hit", "isHit"]).unwrap_or(false) {
                        val_f32(kw, &["score"])
                    } else {
                        None
                    }
                })
                .unwrap_or(0.0);
            let hit = kw_earned > 0.0 || val_bool(kw, &["hit", "isHit"]).unwrap_or(false);
            let feedback = matched
                .and_then(|uk| val_str(uk, &["suggestionAnalysis", "feedback", "suggestion"]))
                .or_else(|| val_str(kw, &["suggestionAnalysis", "feedback", "suggestion"]))
                .or_else(|| {
                    if kw_max > 0.0 && kw_earned >= kw_max {
                        Some("完整命中采分点".to_owned())
                    } else if kw_earned > 0.0 {
                        Some("部分命中采分点".to_owned())
                    } else {
                        Some("未命中该采分点".to_owned())
                    }
                });

            points.push(AiSubjectivePoint {
                point: text,
                hit,
                earned_score: kw_earned,
                max_score: kw_max,
                feedback,
            });
        }
    }

    let sum_earned: f32 = points.iter().map(|p| p.earned_score).sum();
    let sum_max: f32 = points.iter().map(|p| p.max_score).sum();
    let earned_score = val_f32(target_sub, &["userSubScore", "userScore", "earnedScore"])
        .or_else(|| {
            if target_sub.get("fullMark").is_some() {
                val_f32(target_sub, &["score"])
            } else {
                None
            }
        })
        .unwrap_or(sum_earned);
    let max_score = val_f32(target_sub, &["subScore", "fullMark", "maxScore", "score"])
        .filter(|&v| v > 0.0)
        .unwrap_or(sum_max);

    if points.is_empty() && max_score <= 0.0 && earned_score <= 0.0 {
        return None;
    }

    let hit_count = points.iter().filter(|p| p.hit).count();
    let overall_comment = val_str(
        target_sub,
        &[
            "suggestionAnalysis",
            "overallComment",
            "aiComment",
            "comment",
        ],
    )
    .unwrap_or_else(|| {
        if !points.is_empty() {
            format!(
                "AI 语义批改完成：共命中 {} / {} 个核心采分点，综合得分 {:.1} / {:.1} 分。",
                hit_count,
                points.len(),
                earned_score,
                max_score
            )
        } else {
            format!(
                "AI 语义批改完成：得分 {:.1} / {:.1} 分。",
                earned_score, max_score
            )
        }
    });

    Some(AiSubjectiveScoreResult {
        question_id: question_id.to_owned(),
        earned_score,
        max_score,
        overall_comment,
        points,
    })
}

fn parse_ai_score_from_answer_result(
    raw: &Value,
    question_id: &str,
    sub_question_id: Option<&str>,
) -> Option<AiSubjectiveScoreResult> {
    let candidate_lists: [Option<&Vec<Value>>; 5] = [
        raw.get("questions").and_then(Value::as_array),
        raw.get("answerResult")
            .and_then(|ar| ar.get("questions"))
            .and_then(Value::as_array),
        raw.get("subjectivity")
            .and_then(|s| s.get("questions"))
            .and_then(Value::as_array),
        raw.get("testPaper")
            .and_then(|tp| tp.get("questions"))
            .and_then(Value::as_array),
        raw.as_array(),
    ];

    let target_q = candidate_lists
        .into_iter()
        .flatten()
        .flatten()
        .find(|q| val_str(q, &["id", "questionId"]).as_deref() == Some(question_id))
        .or_else(|| {
            candidate_lists.into_iter().flatten().flatten().find(|q| {
                q.get("subList").and_then(Value::as_array).is_some()
                    || q.get("subListDtoList").and_then(Value::as_array).is_some()
            })
        })?;

    parse_ai_score_from_target_question(target_q, question_id, sub_question_id)
}

fn parse_practice_report(
    raw: &Value,
    fallback_record_id: &str,
    fallback_paper_id: &str,
) -> PracticeReport {
    // Upstream `/api/question/answer/answerResule` nests summary counters inside `data.answerResult`.
    let summary = raw
        .get("answerResult")
        .filter(|v| v.is_object())
        .unwrap_or(raw);
    let impersonality = raw.get("impersonality").filter(|v| v.is_object());
    let test_paper = raw.get("testPaper").filter(|v| v.is_object());

    let record_id = val_str(summary, &["answerId", "id", "recordId"])
        .or_else(|| val_str(raw, &["answerId", "id", "recordId"]))
        .unwrap_or_else(|| fallback_record_id.to_owned());
    let paper_id = val_str(summary, &["catalogId", "paperId"])
        .or_else(|| test_paper.and_then(|tp| val_str(tp, &["catalogId", "id", "paperId"])))
        .or_else(|| val_str(raw, &["catalogId", "paperId"]))
        .unwrap_or_else(|| fallback_paper_id.to_owned());
    let title = val_str(summary, &["catalogName", "title", "paperName"])
        .or_else(|| {
            test_paper.and_then(|tp| val_str(tp, &["catalogName", "title", "paperName", "name"]))
        })
        .or_else(|| val_str(raw, &["catalogName", "title", "paperName"]))
        .unwrap_or_default();

    let items: Vec<PracticeReportItem> = raw
        .get("questions")
        .or_else(|| raw.get("items"))
        .or_else(|| summary.get("questions"))
        .and_then(Value::as_array)
        .map(|arr| {
            arr.iter()
                .enumerate()
                .map(|(idx, q)| {
                    let parsed = parse_question_item(q);
                    PracticeReportItem {
                        question_id: parsed.id,
                        index: (idx + 1) as u32,
                        user_answer: parsed.user_answer,
                        correct_answer: parsed.correct_answer,
                        is_correct: parsed.is_correct,
                    }
                })
                .collect()
        })
        .unwrap_or_default();

    let total_count = val_u64(
        summary,
        &["questionNum", "totalCount", "count", "questionCount"],
    )
    .or_else(|| {
        val_u64(
            raw,
            &["questionNum", "totalCount", "count", "questionCount"],
        )
    })
    .map(|n| n as u32)
    .unwrap_or(items.len() as u32);
    let wrong_count = val_u64(summary, &["faultNum", "wrongCount", "errorNum"])
        .or_else(|| {
            impersonality.and_then(|imp| val_u64(imp, &["faultNum", "wrongCount", "errorNum"]))
        })
        .or_else(|| val_u64(raw, &["faultNum", "wrongCount", "errorNum"]))
        .map(|n| n as u32)
        .unwrap_or_else(|| items.iter().filter(|i| i.is_correct == Some(false)).count() as u32);
    let answered_count = val_u64(summary, &["answeredCount", "doneCount", "schedule"])
        .or_else(|| val_u64(raw, &["answeredCount", "doneCount", "schedule"]))
        .map(|n| n as u32)
        .unwrap_or_else(|| {
            if !items.is_empty() {
                items
                    .iter()
                    .filter(|i| i.user_answer.as_deref().is_some_and(|a| !a.is_empty()))
                    .count() as u32
            } else {
                total_count
            }
        });
    let correct_count = val_u64(summary, &["correctCount", "rightNum", "correctNum"])
        .or_else(|| {
            impersonality.and_then(|imp| val_u64(imp, &["correctCount", "rightNum", "correctNum"]))
        })
        .or_else(|| val_u64(raw, &["correctCount", "rightNum", "correctNum"]))
        .map(|n| n as u32)
        .unwrap_or_else(|| {
            if !items.is_empty() {
                items.iter().filter(|i| i.is_correct == Some(true)).count() as u32
            } else {
                answered_count.saturating_sub(wrong_count)
            }
        });

    let score = val_f32(
        summary,
        &[
            "totalPoints",
            "score",
            "userScore",
            "impersonalityTotalPoints",
        ],
    )
    .or_else(|| val_f32(raw, &["totalPoints", "score", "userScore"]));
    let max_score = val_f32(
        summary,
        &[
            "fullMark",
            "maxScore",
            "totalScore",
            "impersonalityFullMark",
        ],
    )
    .or_else(|| val_f32(raw, &["fullMark", "maxScore", "totalScore"]));

    let accuracy = val_f32(summary, &["accuracy", "correctRate"])
        .or_else(|| val_f32(raw, &["accuracy", "correctRate"]))
        .map(|v| if v > 0.0 && v <= 1.0 { v * 100.0 } else { v })
        .unwrap_or_else(|| {
            if total_count > 0 {
                (correct_count as f32 / total_count as f32) * 100.0
            } else if let (Some(s), Some(m)) = (score, max_score) {
                if m > 0.0 {
                    (s / m) * 100.0
                } else {
                    0.0
                }
            } else {
                0.0
            }
        });

    let elapsed_secs = val_u64(summary, &["elapsedTime", "elapsedSecs", "useTime"])
        .or_else(|| val_u64(raw, &["elapsedTime", "elapsedSecs", "useTime"]))
        .unwrap_or(0);

    PracticeReport {
        record_id,
        paper_id,
        title,
        total_count,
        answered_count,
        correct_count,
        wrong_count,
        accuracy,
        elapsed_secs,
        score,
        max_score,
        items,
    }
}

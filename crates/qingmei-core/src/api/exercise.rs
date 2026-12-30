use serde_json::{json, Value};
use qingmei_shared::{
    AiSubjectivePoint, AiSubjectiveScoreRequest, AiSubjectiveScoreResult, BusinessType,
    ExercisePaper, PracticeReport, PracticeReportItem, PracticeSettings, QuestionItem,
    QuestionKind, QuestionOption, SaveAnswerRequest, SubQuestionItem, SubmitPracticeRequest,
};

use crate::api::question_bank::{parse_question_kind, QuestionBankApi};
use crate::api::{
    current_user_id, json_id_value, post_main_opt, post_main_unit, val_bool, val_f32, val_str,
    val_u64,
};
use crate::client::QingMeiClient;
use crate::error::QingMeiResult;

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

        // Resolve questionTypeId if caller did not supply it, since the backend requires
        // `code` (出题来源) and often `questionTypeId` on `/api/question/v2/selectByCatalogId`.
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
            if let Ok(types) = QuestionBankApi::new(self.client)
                .question_types(business_type, kind_id, lqt)
                .await
            {
                question_type_id = types
                    .iter()
                    .find(|t| {
                        t.id == paper_or_catalog_id
                            || t.subject_id.as_deref() == Some(paper_or_catalog_id)
                    })
                    .or_else(|| types.first())
                    .map(|t| t.id.clone());
            }
        }

        let mut body = json!({
            "catalogId": json_id_value(paper_or_catalog_id),
            "businessTypeId": business_type.id(),
            "kindId": kind_id,
            "code": code,
            "againOrContinue": 0,
            "knowledgePracticeVersion": true,
            "count": settings.question_count.max(1),
            "startYear": settings.start_year,
            "endYear": settings.end_year,
            "difficulty": settings.difficulty,
            "excludeDone": settings.exclude_done,
            "onlyWrong": settings.only_wrong,
            "isKnowledgePointsRepeat": !settings.deduplicate_knowledge,
        });
        if let Some(ref qt_id) = question_type_id {
            body["questionTypeId"] = json_id_value(qt_id);
        }

        let raw: Value = self
            .client
            .post_main("/api/question/v2/selectByCatalogId", &body)
            .await?;

        Ok(parse_exercise_paper(
            &raw,
            business_type,
            paper_or_catalog_id,
        ))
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
        let answer_id = request
            .record_id
            .as_deref()
            .filter(|s| !s.is_empty())
            .unwrap_or(&request.paper_id);

        let mut q_obj = json!({
            "id": request.item.question_id,
            "userOptions": request.item.answer,
            "elapsedTime": request.item.elapsed_ms,
            "isMarked": request.item.is_marked,
        });
        if let Some(ref sub_id) = request.item.sub_question_id {
            q_obj["subList"] = json!([{
                "id": sub_id,
                "userAnswer": request.item.answer,
            }]);
        }

        let body = json!({
            "id": answer_id,
            "catalogId": json_id_value(&request.paper_id),
            "answerStatus": "0",
            "answerType": "0",
            "skip": 0,
            "aiSemanticScore": false,
            "questions": [q_obj],
            "practiseEntry": "qingmei_client",
        });

        post_main_unit(self.client, "/api/question/answer/record/answerV2", &body).await
    }

    /// Runs pre-submission verification (`POST /api/question/v2/preSelectVerify`).
    pub async fn pre_submit_verify(&self, paper_id: &str) -> QingMeiResult<bool> {
        let body = json!({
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
        let path = match (business_type, kind_id) {
            (BusinessType::Fakao, 1) => "/api/office/question/catalog/getObjectiveQuestionPractice",
            (BusinessType::Fashuo, 1) => "/api/office/question/answer/practice",
            (_, 6) => "/api/question/answer/getSubjectiveQuestionPractice",
            _ => "/api/question/answer/practice",
        };
        let body = json!({
            "catalogId": json_id_value(catalog_id),
            "questionTypeId": json_id_value(question_type_id),
            "businessTypeId": business_type.id(),
            "kindId": kind_id,
            "isKnowledgePointsRepeat": business_type == BusinessType::Fakao,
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
        let answer_id = request
            .record_id
            .as_deref()
            .filter(|s| !s.is_empty())
            .unwrap_or(&request.paper_id);

        let questions: Vec<Value> = request
            .answers
            .iter()
            .map(|a| {
                let mut obj = json!({
                    "id": a.question_id,
                    "userOptions": a.answer,
                    "elapsedTime": a.elapsed_ms,
                    "isMarked": a.is_marked,
                });
                if let Some(ref sub_id) = a.sub_question_id {
                    obj["subList"] = json!([{
                        "id": sub_id,
                        "userAnswer": a.answer,
                    }]);
                }
                obj
            })
            .collect();

        let body = json!({
            "id": answer_id,
            "catalogId": json_id_value(&request.paper_id),
            "answerStatus": "1",
            "answerType": "0",
            "skip": request.answers.len(),
            "elapsedTime": request.elapsed_secs,
            "aiSemanticScore": true,
            "questions": questions,
            "practiseEntry": "qingmei_client",
        });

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

    /// Loads an existing practice report by record id (`POST /api/question/answer/answerResule`).
    pub async fn practice_report(&self, record_id: &str) -> QingMeiResult<PracticeReport> {
        let body = json!({
            "id": record_id,
            "isKnowledgePointsRepeat": true,
        });
        let raw: Value = self
            .client
            .post_main("/api/question/answer/answerResule", &body)
            .await?;

        Ok(parse_practice_report(&raw, record_id, ""))
    }

    /// Fetches the entirety report for a catalog (`POST /api/office/question/answer/entiretyReport`).
    pub async fn entirety_report(
        &self,
        business_type: BusinessType,
        catalog_id: &str,
        question_type_id: &str,
        kind_id: i32,
    ) -> QingMeiResult<Value> {
        let body = json!({
            "questionTypeId": json_id_value(question_type_id),
            "catalogId": json_id_value(catalog_id),
            "kindId": kind_id,
            "businessTypeId": business_type.id(),
            "knowledgePracticeVersion": true,
            "isKnowledgePointsRepeat": true,
        });
        self.client
            .post_main("/api/office/question/answer/entiretyReport", &body)
            .await
    }

    /// Requests AI grading status / rubric analysis for a subjective written response
    /// (`POST /api/office/question/answer/aiSemanticScoreStatus` & keyword analyze).
    pub async fn ai_score_subjective(
        &self,
        request: &AiSubjectiveScoreRequest,
    ) -> QingMeiResult<AiSubjectiveScoreResult> {
        let uid = current_user_id(self.client).unwrap_or_default();
        let body = json!({
            "answerId": request.question_id,
            "questionId": request.question_id,
            "subQuestionId": request.sub_question_id,
            "userId": uid,
            "userAnswer": request.user_answer,
        });

        let raw: Value = self
            .client
            .post_main("/api/office/question/answer/aiSemanticScoreStatus", &body)
            .await?;

        let earned_score = val_f32(&raw, &["earnedScore", "score", "userScore"]).unwrap_or(0.0);
        let max_score = val_f32(&raw, &["maxScore", "totalScore", "fullScore"]).unwrap_or(0.0);
        let overall_comment = val_str(
            &raw,
            &[
                "overallComment",
                "suggestionAnalysis",
                "comment",
                "status",
                "msg",
            ],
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
                        point: val_str(p, &["point", "keyword", "name", "title"])
                            .unwrap_or_default(),
                        hit: val_bool(p, &["hit", "isHit", "matched"]).unwrap_or(false),
                        earned_score: val_f32(p, &["earnedScore", "score"]).unwrap_or(0.0),
                        max_score: val_f32(p, &["maxScore", "fullScore"]).unwrap_or(0.0),
                        feedback: val_str(p, &["feedback", "suggestionAnalysis", "analysis"]),
                    })
                    .collect()
            })
            .unwrap_or_default();

        Ok(AiSubjectiveScoreResult {
            question_id: request.question_id.clone(),
            earned_score,
            max_score,
            overall_comment,
            points,
        })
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
    let record_id = val_str(raw, &["id", "answerId"]);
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

    let is_subjective = questions.iter().any(|q| {
        matches!(
            q.kind,
            QuestionKind::Subjective | QuestionKind::CaseAnalysis
        ) || !q.sub_questions.is_empty()
    });
    let total_count = raw
        .get("questionsIds")
        .and_then(Value::as_array)
        .map(|a| a.len() as u32)
        .filter(|&n| n > 0)
        .unwrap_or(questions.len() as u32);
    let duration_secs = val_u64(raw, &["countdown", "durationSecs"]).unwrap_or(0);
    let elapsed_secs = val_u64(raw, &["elapsedTime", "elapsedSecs"]).unwrap_or(0);
    let is_submitted = val_u64(raw, &["answerStatus"]).unwrap_or(0) == 1;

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
    }
}

pub(crate) fn parse_question_item(q: &Value) -> QuestionItem {
    let id = val_str(q, &["id", "questionId"]).unwrap_or_default();
    let kind = parse_question_kind(val_str(q, &["kind", "questionType"]).as_deref());
    let stem_html = val_str(q, &["question", "stem", "content", "searchValue"]).unwrap_or_default();
    let material_html = val_str(q, &["material", "materialHtml", "caseContent"]);

    let options: Vec<QuestionOption> = q
        .get("options")
        .and_then(Value::as_array)
        .map(|arr| {
            arr.iter()
                .map(|o| QuestionOption {
                    key: val_str(o, &["option", "key", "label"]).unwrap_or_default(),
                    content_html: val_str(o, &["content", "contentHtml", "text"])
                        .unwrap_or_default(),
                })
                .collect()
        })
        .unwrap_or_default();

    let sub_questions: Vec<SubQuestionItem> = q
        .get("subList")
        .or_else(|| q.get("subQuestions"))
        .and_then(Value::as_array)
        .map(|arr| {
            arr.iter()
                .enumerate()
                .map(|(idx, s)| SubQuestionItem {
                    id: val_str(s, &["id", "subQuestionId"]).unwrap_or_default(),
                    index: (idx + 1) as u32,
                    prompt_html: val_str(s, &["question", "promptHtml", "content"])
                        .unwrap_or_default(),
                    reference_answer_html: val_str(s, &["answer", "referenceAnswerHtml"]),
                    analysis_html: val_str(s, &["analysis", "analysisHtml"]),
                    max_score: val_f32(s, &["maxScore", "score"]),
                    user_answer: val_str(s, &["userAnswer", "userOptions"]),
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

    let result_type = val_str(q, &["resultType", "isRight"]);
    let is_correct = match result_type.as_deref() {
        Some("1" | "true" | "right") => Some(true),
        Some("0" | "2" | "false" | "wrong") => Some(false),
        _ => val_bool(q, &["isCorrect"]),
    };

    QuestionItem {
        id,
        question_no: val_str(q, &["questionNo", "snText", "serialNumber", "code"]),
        kind,
        stem_html,
        material_html,
        options,
        sub_questions,
        correct_answer: val_str(q, &["answer", "correctAnswer"]),
        analysis_html: val_str(q, &["analysis", "analysisHtml"]),
        knowledge_points,
        year: val_str(q, &["year", "examYear"]),
        source_name: val_str(q, &["source", "sourceName", "paperName"]),
        global_accuracy: val_f32(q, &["accuracy", "globalAccuracy"]),
        most_wrong_option: val_str(q, &["fallibility", "mostWrongOption"]),
        is_favorited: val_bool(q, &["collectStatus", "isFavorited"]).unwrap_or(false),
        note_content: val_str(q, &["noteValue", "noteContent", "notesValue"]),
        has_video_analysis: video_id.is_some(),
        video_id,
        user_answer: val_str(q, &["userOptions", "userAnswer"]),
        is_correct,
        is_marked: val_bool(q, &["isMarked", "markStatus"]).unwrap_or(false),
    }
}

fn parse_practice_report(
    raw: &Value,
    fallback_record_id: &str,
    fallback_paper_id: &str,
) -> PracticeReport {
    let record_id = val_str(raw, &["answerId", "id", "recordId"])
        .unwrap_or_else(|| fallback_record_id.to_owned());
    let paper_id =
        val_str(raw, &["catalogId", "paperId"]).unwrap_or_else(|| fallback_paper_id.to_owned());
    let title = val_str(raw, &["catalogName", "title", "paperName"]).unwrap_or_default();

    let items: Vec<PracticeReportItem> = raw
        .get("questions")
        .or_else(|| raw.get("items"))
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

    let total_count = val_u64(raw, &["totalCount", "count", "questionCount"])
        .map(|n| n as u32)
        .unwrap_or(items.len() as u32);
    let answered_count = val_u64(raw, &["answeredCount", "doneCount"])
        .map(|n| n as u32)
        .unwrap_or_else(|| {
            items
                .iter()
                .filter(|i| i.user_answer.as_deref().is_some_and(|a| !a.is_empty()))
                .count() as u32
        });
    let correct_count = val_u64(raw, &["correctCount", "rightNum", "correctNum"])
        .map(|n| n as u32)
        .unwrap_or_else(|| items.iter().filter(|i| i.is_correct == Some(true)).count() as u32);
    let wrong_count = val_u64(raw, &["wrongCount", "errorNum"])
        .map(|n| n as u32)
        .unwrap_or_else(|| items.iter().filter(|i| i.is_correct == Some(false)).count() as u32);
    let accuracy = val_f32(raw, &["accuracy", "correctRate"]).unwrap_or_else(|| {
        if total_count > 0 {
            (correct_count as f32 / total_count as f32) * 100.0
        } else {
            0.0
        }
    });

    PracticeReport {
        record_id,
        paper_id,
        title,
        total_count,
        answered_count,
        correct_count,
        wrong_count,
        accuracy,
        elapsed_secs: val_u64(raw, &["elapsedTime", "elapsedSecs", "useTime"]).unwrap_or(0),
        score: val_f32(raw, &["score", "userScore"]),
        max_score: val_f32(raw, &["maxScore", "totalScore"]),
        items,
    }
}

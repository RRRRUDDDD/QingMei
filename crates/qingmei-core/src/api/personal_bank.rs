use serde_json::{json, Value};
use qingmei_shared::{
    BusinessType, ExportFormat, ExportQuestionsRequest, ExportQuestionsResult, PageResult,
    PersonalBankGroupMode, PersonalBankGroupNode, PersonalBankSection, PersonalBankStats,
    PracticeHistoryItem, PracticeHistoryTab, QuestionItem, QuestionKind, QuestionNote,
    SaveQuestionNoteRequest, TeacherVideoSignInfo, TeacherVideoSignRequest, WrongRemovalRule,
};

use crate::api::exercise::parse_question_item;
use crate::api::question_bank::QuestionBankApi;
use crate::api::{
    current_business_type, current_user_id, json_id_value, post_main_opt, post_main_unit,
    strip_html_to_text, val_bool, val_f32, val_str, val_u64,
};
use crate::client::QingMeiClient;
use crate::error::{QingMeiError, QingMeiResult};
use crate::video_cipher::DEFAULT_LICENSE_URL;

/// Personal question bank: wrong book, favorites, question notes (<=1000 chars), history, teacher video sign.
pub struct PersonalBankApi<'a> {
    client: &'a QingMeiClient,
}

impl<'a> PersonalBankApi<'a> {
    pub(crate) fn new(client: &'a QingMeiClient) -> Self {
        Self { client }
    }

    /// Fetches personal bank overview stats (`mineQuestionBankV2` / `mineQuestionBank`).
    pub async fn stats(&self, business_type: BusinessType) -> QingMeiResult<PersonalBankStats> {
        let (path, body) = match business_type {
            BusinessType::Fakao => (
                "/api/common/question/bank/mineQuestionBankV2",
                json!({
                    "channel": "zhumaWeb",
                    "isNew": 1,
                    "businessTypeId": 104,
                    "includeSingleJudgeQuestions": true,
                    "legalQuestionType": 0,
                    "isHomeworkVersion": true
                }),
            ),
            BusinessType::Fashuo => (
                "/api/p3/question/answer/mineQuestionBank",
                json!({
                    "channel": "zhumaWeb",
                    "isNew": 1,
                    "businessTypeId": 90,
                    "includeSingleJudgeQuestions": true,
                    "isHomeworkVersion": true
                }),
            ),
        };

        let raw: Value = self.client.post_main(path, &body).await?;

        let wrong_removal_rule = self
            .query_wrong_removal_rule(business_type)
            .await
            .unwrap_or(WrongRemovalRule::Never);

        Ok(PersonalBankStats {
            business_type,
            wrong_count: val_u64(&raw, &["errorCount", "wrongCount"]).unwrap_or(0) as u32,
            favorite_count: val_u64(&raw, &["collectCount", "favoriteCount"]).unwrap_or(0) as u32,
            note_count: val_u64(&raw, &["noteCount"]).unwrap_or(0) as u32,
            history_count: val_u64(&raw, &["historyCount"]).unwrap_or(0) as u32,
            total_done_count: val_u64(&raw, &["totalDoneCount", "doQuestionCount"]).unwrap_or(0)
                as u32,
            accuracy_rate: val_f32(&raw, &["accuracyRate", "accuracy"]).unwrap_or(0.0),
            wrong_removal_rule,
        })
    }

    /// Lists wrong-question groups by knowledge point or paper.
    pub async fn wrong_groups(
        &self,
        business_type: BusinessType,
        mode: PersonalBankGroupMode,
    ) -> QingMeiResult<Vec<PersonalBankGroupNode>> {
        self.section_groups(business_type, PersonalBankSection::Wrong, mode)
            .await
    }

    /// Lists groups for Wrong (`"01"`), Favorite (`"02"`), or Note (`"03"`).
    ///
    /// Matches Zhuma's web client (`chunk.My`):
    /// - Fakao Objective chapter (`kindId=1`) uses V2 endpoints with `catId`, `questionTypeId`,
    ///   `kindId=1`, `depthType=0`, `recursionFlag=false`, `isKnowledgePointsRepeat=true`,
    ///   `isHomeworkVersion=true`.
    /// - By-paper (`kindId=2`) or Fashuo uses `/api/office/question/list/selectCatalogByUserId`.
    pub async fn section_groups(
        &self,
        business_type: BusinessType,
        section: PersonalBankSection,
        mode: PersonalBankGroupMode,
    ) -> QingMeiResult<Vec<PersonalBankGroupNode>> {
        let mine_type = match section {
            PersonalBankSection::Wrong => "01",
            PersonalBankSection::Favorite => "02",
            PersonalBankSection::Note => "03",
        };
        let kind_id = match mode {
            PersonalBankGroupMode::ByKnowledgePoint => 1,
            PersonalBankGroupMode::ByPaper => 2,
        };
        let use_v2 = business_type == BusinessType::Fakao && kind_id == 1;

        let path = if use_v2 {
            match section {
                PersonalBankSection::Wrong => "/api/error/question/list/selectCatalogByUserIdV2",
                PersonalBankSection::Favorite => "/api/collection/question/listByKnowledgePoints",
                PersonalBankSection::Note => "/api/note/question/list/selectCatalogByUserIdV2",
            }
        } else {
            "/api/office/question/list/selectCatalogByUserId"
        };

        // Fetch valid (questionTypeId, catId) roots via questionTypeV2 so `kindId`/`catId`/`questionTypeId`
        // match backend validation (otherwise backend rejects with "只能查询章节练习的错题记录").
        let lqt = if business_type == BusinessType::Fakao {
            Some(0)
        } else {
            None
        };
        let qt_pairs: Vec<(Option<String>, Option<String>)> = match QuestionBankApi::new(self.client)
            .question_types(business_type, kind_id, lqt)
            .await
        {
            Ok(types) if !types.is_empty() => types
                .into_iter()
                .map(|t| (Some(t.id), t.subject_id))
                .collect(),
            _ => vec![(None, None)],
        };

        let mut nodes: Vec<PersonalBankGroupNode> = Vec::new();
        let mut seen_ids = std::collections::HashSet::<String>::new();
        let mut last_err: Option<QingMeiError> = None;

        for (qt_id, cat_id) in qt_pairs {
            let mut body = json!({
                "businessTypeId": business_type.id(),
                "kindId": kind_id,
                "mineType": mine_type,
                "pageNum": 1,
                "pageSize": 50,
                "depthType": 0,
                "recursionFlag": false,
                "includeSingleJudgeQuestions": true,
                "isKnowledgePointsRepeat": use_v2,
            });
            if business_type == BusinessType::Fakao {
                body["legalQuestionType"] = json!(0);
                body["isHomeworkVersion"] = json!(true);
            }
            if !use_v2 {
                body["pageFlag"] = json!(true);
            }
            if let Some(ref cid) = cat_id.as_deref().filter(|s| !s.is_empty()) {
                body["catId"] = json_id_value(cid);
            }
            if let Some(ref qtid) = qt_id.as_deref().filter(|s| !s.is_empty()) {
                body["questionTypeId"] = json_id_value(qtid);
            }

            match post_main_opt::<Value>(self.client, path, &body).await {
                Ok(raw_opt) => {
                    let raw = raw_opt.unwrap_or(Value::Array(Vec::new()));
                    let arr = raw
                        .as_array()
                        .or_else(|| raw.get("list").and_then(Value::as_array))
                        .or_else(|| raw.get("records").and_then(Value::as_array))
                        .cloned()
                        .unwrap_or_default();

                    for n in &arr {
                        let parsed = parse_personal_group_node(n, None);
                        if parsed.id.is_empty() || seen_ids.insert(parsed.id.clone()) {
                            nodes.push(parsed);
                        }
                    }
                }
                Err(e) => {
                    last_err = Some(e);
                }
            }
        }

        if nodes.is_empty() {
            if let Some(err) = last_err {
                return Err(err);
            }
        }

        Ok(nodes)
    }

    /// Fetches detailed questions in a wrong/favorite/note group (`detailByKnowledgePoints`).
    pub async fn group_questions(
        &self,
        business_type: BusinessType,
        group_id: &str,
        page_num: u32,
        page_size: u32,
    ) -> QingMeiResult<PageResult<QuestionItem>> {
        self.section_group_questions(
            business_type,
            PersonalBankSection::Favorite,
            group_id,
            page_num,
            page_size,
        )
        .await
    }

    /// Fetches detailed questions for a specific personal bank section & group node.
    pub async fn section_group_questions(
        &self,
        business_type: BusinessType,
        section: PersonalBankSection,
        group_id: &str,
        page_num: u32,
        page_size: u32,
    ) -> QingMeiResult<PageResult<QuestionItem>> {
        let page_num = page_num.max(1);
        let page_size = if page_size == 0 { 20 } else { page_size };
        let use_v2 = business_type == BusinessType::Fakao;

        let (path, mine_type) = if use_v2 {
            match section {
                PersonalBankSection::Wrong => (
                    "/api/error/question/getQuestionSetFromKnowledgeListV2",
                    "01",
                ),
                PersonalBankSection::Favorite => {
                    ("/api/collection/question/detailByKnowledgePoints", "02")
                }
                PersonalBankSection::Note => ("/api/note/question/mineQuestionListV2", "03"),
            }
        } else {
            let mt = match section {
                PersonalBankSection::Wrong => "01",
                PersonalBankSection::Favorite => "02",
                PersonalBankSection::Note => "03",
            };
            ("/api/question/bank/mineQuestionList", mt)
        };

        let mut body = json!({
            "businessTypeId": business_type.id(),
            "kindId": 1,
            "catalogId": json_id_value(group_id),
            "knowledgePointId": json_id_value(group_id),
            "mineType": mine_type,
            "includeSingleJudgeQuestions": true,
            "isKnowledgePointsRepeat": use_v2,
            "pageNum": page_num,
            "pageSize": page_size,
        });
        if business_type == BusinessType::Fakao {
            body["isHomeworkVersion"] = json!(true);
        }

        let raw: Value = self.client.post_main(path, &body).await?;
        let arr = raw
            .get("questions")
            .and_then(Value::as_array)
            .or_else(|| raw.get("records").and_then(Value::as_array))
            .or_else(|| raw.get("list").and_then(Value::as_array))
            .or_else(|| raw.as_array())
            .cloned()
            .unwrap_or_default();

        let records: Vec<QuestionItem> = arr.iter().map(parse_question_item).collect();
        let total = val_u64(&raw, &["total", "totality"]).unwrap_or(records.len() as u64);
        let has_more = (u64::from(page_num) * u64::from(page_size)) < total;

        Ok(PageResult {
            records,
            total,
            page_num,
            page_size,
            has_more,
        })
    }

    /// Queries the user's 4-tier wrong-question auto-removal rule (`queryUserRemoveConfig`).
    pub async fn query_wrong_removal_rule(
        &self,
        business_type: BusinessType,
    ) -> QingMeiResult<WrongRemovalRule> {
        let uid = current_user_id(self.client).unwrap_or_default();
        let raw = post_main_opt::<Value>(
            self.client,
            "/api/remove/config/queryUserRemoveConfig",
            &json!({
                "businessTypeId": business_type.id(),
                "userId": uid
            }),
        )
        .await?
        .unwrap_or(Value::Null);
        let code = val_u64(&raw, &["times"]).unwrap_or(0) as i32;
        Ok(WrongRemovalRule::from_code(code))
    }

    /// Updates the automatic wrong-question removal rule (Never / 1 / 2 / 3 consecutive correct).
    pub async fn set_wrong_removal_rule(
        &self,
        business_type: BusinessType,
        rule: WrongRemovalRule,
    ) -> QingMeiResult<()> {
        let uid = current_user_id(self.client).unwrap_or_default();
        let existing = post_main_opt::<Value>(
            self.client,
            "/api/remove/config/queryUserRemoveConfig",
            &json!({
                "businessTypeId": business_type.id(),
                "userId": uid
            }),
        )
        .await
        .ok()
        .flatten();

        let mut body = json!({
            "businessTypeId": business_type.id(),
            "times": rule.code(),
        });
        if let Some(id_val) = existing.as_ref().and_then(|v| v.get("id")) {
            body["id"] = id_val.clone();
        }
        post_main_unit(
            self.client,
            "/api/remove/config/updateUserRemoveConfig",
            &body,
        )
        .await
    }

    /// Removes a question from the wrong book (`POST /api/question/answer/record/deleteAnswerRcord`).
    pub async fn delete_wrong_question(&self, question_id: &str) -> QingMeiResult<()> {
        post_main_unit(
            self.client,
            "/api/question/answer/record/deleteAnswerRcord",
            &json!({
                "questionId": question_id,
                "questionType": ""
            }),
        )
        .await
    }

    /// Toggles favorite status for a question (`student/collect/insert` or `student/collect/delete`).
    pub async fn set_favorite(&self, question_id: &str, favorited: bool) -> QingMeiResult<()> {
        if favorited {
            post_main_unit(
                self.client,
                "/api/student/collect/insert",
                &json!({
                    "questionId": question_id,
                    "businessTypeId": current_business_type(self.client).id(),
                    "questionType": ""
                }),
            )
            .await
        } else {
            post_main_unit(
                self.client,
                "/api/student/collect/delete",
                &json!({
                    "questionId": question_id,
                    "questionType": ""
                }),
            )
            .await
        }
    }

    /// Saves a question bank note (validated to <= 1000 characters via `student/note/insertNotes`).
    pub async fn save_note(&self, request: &SaveQuestionNoteRequest) -> QingMeiResult<QuestionNote> {
        if !request.is_valid_len() {
            return Err(QingMeiError::InvalidInput(format!(
                "question note exceeds {} character limit",
                SaveQuestionNoteRequest::MAX_NOTE_CHARS
            )));
        }

        let biz = current_business_type(self.client);
        let body = json!({
            "businessTypeId": biz.id(),
            "questionId": request.question_id,
            "notesValue": request.content,
            "subList": []
        });

        let raw = post_main_opt::<Value>(self.client, "/api/student/note/insertNotes", &body)
            .await?
            .unwrap_or(Value::Null);

        Ok(QuestionNote {
            note_id: val_str(&raw, &["id", "noteId"]),
            question_id: request.question_id.clone(),
            content: request.content.clone(),
            updated_at: val_str(&raw, &["updatedAt", "updateTime"])
                .or_else(|| Some(chrono::Utc::now().to_rfc3339())),
        })
    }

    /// Lists practice history entries (`allPracticeHistoryList` / `practiceHistoryList` / `afterClassPracticeHistoryListByPage`).
    pub async fn practice_history(
        &self,
        business_type: BusinessType,
        tab: PracticeHistoryTab,
        page_num: u32,
        page_size: u32,
    ) -> QingMeiResult<PageResult<PracticeHistoryItem>> {
        let page_num = page_num.max(1);
        let page_size = if page_size == 0 { 10 } else { page_size };

        let (path, kind_id, lqt) = match tab {
            PracticeHistoryTab::AfterClass => (
                "/api/question/history/afterClassPracticeHistoryListByPage",
                3,
                None,
            ),
            PracticeHistoryTab::SelectedCase => (
                "/api/office/question/history/practiceHistoryList",
                6,
                Some(1),
            ),
            PracticeHistoryTab::Subjective => (
                "/api/office/question/history/practiceHistoryList",
                1,
                Some(1),
            ),
            PracticeHistoryTab::Paper | PracticeHistoryTab::SubjectPastExam => (
                "/api/office/question/history/practiceHistoryList",
                2,
                Some(0),
            ),
            PracticeHistoryTab::All
            | PracticeHistoryTab::Chapter
            | PracticeHistoryTab::Objective => {
                ("/api/question/history/allPracticeHistoryList", 1, Some(0))
            }
        };

        let mut body = json!({
            "businessTypeId": business_type.id(),
            "kindId": kind_id,
            "pageFlag": true,
            "pageNum": page_num,
            "pageSize": page_size,
            "includeSingleJudgeQuestions": true,
        });
        if business_type == BusinessType::Fakao {
            if let Some(l) = lqt {
                body["legalQuestionType"] = json!(l);
            }
        }

        let raw: Value = post_main_opt(self.client, path, &body)
            .await?
            .unwrap_or(Value::Null);

        let arr = raw
            .get("records")
            .and_then(Value::as_array)
            .or_else(|| raw.get("list").and_then(Value::as_array))
            .or_else(|| raw.as_array())
            .cloned()
            .unwrap_or_default();

        let records: Vec<PracticeHistoryItem> = arr
            .iter()
            .map(|item| {
                let total_count =
                    val_u64(item, &["totalCount", "count", "questionCount"]).unwrap_or(0) as u32;
                let done_count =
                    val_u64(item, &["doneCount", "schedule", "answerCount"]).unwrap_or(0) as u32;
                let correct_count =
                    val_u64(item, &["correctCount", "rightNum", "correctNum"]).unwrap_or(0) as u32;
                PracticeHistoryItem {
                    record_id: val_str(item, &["answerId", "id", "recordId"]).unwrap_or_default(),
                    paper_id: val_str(item, &["catalogId", "paperId", "id"]).unwrap_or_default(),
                    title: val_str(item, &["catalogName", "title", "paperName", "name"])
                        .unwrap_or_default(),
                    tab,
                    total_count,
                    done_count,
                    correct_count,
                    accuracy: val_f32(item, &["accuracy", "correctRate"]),
                    is_finished: val_bool(item, &["answerStatus", "isFinished"]).unwrap_or(false),
                    updated_at: val_str(item, &["updatedAt", "updateTime", "createdAt"])
                        .unwrap_or_default(),
                }
            })
            .collect();

        let total = val_u64(&raw, &["total"]).unwrap_or(records.len() as u64);
        let has_more = (u64::from(page_num) * u64::from(page_size)) < total;

        Ok(PageResult {
            records,
            total,
            page_num,
            page_size,
            has_more,
        })
    }

    /// Requests Tencent VOD signed playback parameters for teacher video analysis
    /// (`POST /api/office/tencent/sign`).
    pub async fn sign_teacher_video(
        &self,
        request: &TeacherVideoSignRequest,
    ) -> QingMeiResult<TeacherVideoSignInfo> {
        let mut info: TeacherVideoSignInfo = self
            .client
            .post_main(
                "/api/office/tencent/sign",
                &json!({ "vid": request.video_id }),
            )
            .await?;

        if info.file_id.is_empty() {
            info.file_id = request.video_id.clone();
        }
        if info.license_url.is_none() {
            info.license_url = Some(DEFAULT_LICENSE_URL.to_owned());
        }
        Ok(info)
    }

    /// Fetches selected questions (`selectQuestionByIds`) and exports them as Markdown or printable HTML.
    pub async fn export_questions(
        &self,
        request: &ExportQuestionsRequest,
    ) -> QingMeiResult<ExportQuestionsResult> {
        let questions = if request.question_ids.is_empty() {
            Vec::new()
        } else {
            let raw: Value = self
                .client
                .post_main(
                    "/api/question/bank/selectQuestionByIds",
                    &json!({ "ids": request.question_ids }),
                )
                .await?;
            raw.get("questions")
                .and_then(Value::as_array)
                .or_else(|| raw.as_array())
                .map(|arr| arr.iter().map(parse_question_item).collect())
                .unwrap_or_default()
        };

        Ok(render_questions_export(request, &questions))
    }
}

fn parse_personal_group_node(v: &Value, parent_id: Option<String>) -> PersonalBankGroupNode {
    let id = val_str(v, &["id", "catalogId", "knowledgePointId"]).unwrap_or_default();
    let name = val_str(v, &["content", "name", "title", "catalogName"]).unwrap_or_default();
    let count =
        val_u64(v, &["count", "questionCount", "errorCount", "totalCount"]).unwrap_or(0) as u32;
    let children = v
        .get("children")
        .and_then(Value::as_array)
        .map(|arr| {
            arr.iter()
                .map(|c| parse_personal_group_node(c, Some(id.clone())))
                .collect()
        })
        .unwrap_or_default();

    PersonalBankGroupNode {
        id,
        parent_id,
        name,
        count,
        children,
    }
}

/// Pure-Rust Markdown & print-friendly HTML exporter for wrong questions, favorites, and notes.
pub fn render_questions_export(
    request: &ExportQuestionsRequest,
    questions: &[QuestionItem],
) -> ExportQuestionsResult {
    let title = if request.title.trim().is_empty() {
        "竹马错题与笔记导出"
    } else {
        request.title.trim()
    };

    let safe_stem: String = title
        .chars()
        .map(|c| {
            if c.is_alphanumeric() || c == '-' || c == '_' || ('\u{4e00}'..='\u{9fff}').contains(&c)
            {
                c
            } else {
                '_'
            }
        })
        .collect();

    let (ext, content) = match request.format {
        ExportFormat::Markdown => ("md", render_markdown(title, request, questions)),
        ExportFormat::Html => ("html", render_printable_html(title, request, questions)),
    };

    ExportQuestionsResult {
        suggested_filename: format!("{safe_stem}.{ext}"),
        content,
        exported_count: questions.len() as u32,
    }
}

fn kind_label(kind: QuestionKind) -> &'static str {
    match kind {
        QuestionKind::SingleChoice => "单选题",
        QuestionKind::MultiChoice => "多选题",
        QuestionKind::IndefiniteChoice => "不定项",
        QuestionKind::Subjective => "主观题",
        QuestionKind::CaseAnalysis => "案例分析",
        QuestionKind::Unknown => "综合题",
    }
}

fn render_markdown(
    title: &str,
    request: &ExportQuestionsRequest,
    questions: &[QuestionItem],
) -> String {
    let mut md = String::new();
    md.push_str(&format!("# {title}\n\n"));
    md.push_str(&format!("> 共导出 {} 道题目\n\n", questions.len()));

    for (idx, q) in questions.iter().enumerate() {
        let num = idx + 1;
        md.push_str(&format!("## {num}. [{}]", kind_label(q.kind)));
        if let Some(ref year) = q.year {
            md.push_str(&format!(" ({year})"));
        }
        if let Some(ref qno) = q.question_no {
            md.push_str(&format!(" 题号 {qno}"));
        }
        md.push_str("\n\n");

        if let Some(ref mat) = q.material_html {
            md.push_str(&strip_html_to_text(mat));
            md.push_str("\n\n");
        }
        md.push_str(&strip_html_to_text(&q.stem_html));
        md.push_str("\n\n");

        for opt in &q.options {
            md.push_str(&format!(
                "- **{}.** {}\n",
                opt.key,
                strip_html_to_text(&opt.content_html)
            ));
        }
        if !q.options.is_empty() {
            md.push('\n');
        }

        for sub in &q.sub_questions {
            md.push_str(&format!(
                "**小问 {}**：{}\n\n",
                sub.index,
                strip_html_to_text(&sub.prompt_html)
            ));
            if request.include_analysis {
                if let Some(ref ans) = sub.reference_answer_html {
                    md.push_str(&format!("**参考答案**：{}\n\n", strip_html_to_text(ans)));
                }
                if let Some(ref ana) = sub.analysis_html {
                    md.push_str(&format!("**解析**：{}\n\n", strip_html_to_text(ana)));
                }
            }
        }

        if let Some(ref ans) = q.correct_answer {
            md.push_str(&format!("**参考答案**：`{ans}`\n\n"));
        }
        if let Some(acc) = q.global_accuracy {
            md.push_str(&format!("- 全站正确率：{acc:.1}%"));
            if let Some(ref wrong_opt) = q.most_wrong_option {
                md.push_str(&format!(" | 易错项：{wrong_opt}"));
            }
            md.push_str("\n\n");
        }
        if request.include_analysis {
            if let Some(ref analysis) = q.analysis_html {
                md.push_str("### 解析\n\n");
                md.push_str(&strip_html_to_text(analysis));
                md.push_str("\n\n");
            }
        }
        if request.include_notes {
            if let Some(note) = q.note_content.as_deref().filter(|s| !s.trim().is_empty()) {
                md.push_str("### 我的笔记\n\n");
                md.push_str(&format!("> {}\n\n", note.trim().replace('\n', "\n> ")));
            }
        }
        md.push_str("---\n\n");
    }
    md
}

fn escape_html_text(s: &str) -> String {
    s.replace('&', "&amp;")
        .replace('<', "&lt;")
        .replace('>', "&gt;")
        .replace('"', "&quot;")
        .replace('\'', "&#39;")
}

fn render_printable_html(
    title: &str,
    request: &ExportQuestionsRequest,
    questions: &[QuestionItem],
) -> String {
    let escaped_title = escape_html_text(title);
    let mut html = format!(
        r#"<!DOCTYPE html>
<html lang="zh-CN">
<head>
<meta charset="utf-8" />
<meta name="viewport" content="width=device-width, initial-scale=1.0" />
<title>{escaped_title}</title>
<style>
body {{ font-family: "PingFang SC", "Microsoft YaHei", system-ui, sans-serif; color: #1e293b; max-width: 860px; margin: 24px auto; padding: 0 20px; line-height: 1.7; }}
h1 {{ font-size: 22px; border-bottom: 2px solid #2563eb; padding-bottom: 8px; }}
.meta {{ color: #64748b; font-size: 13px; margin-bottom: 20px; }}
.question-card {{ border: 1px solid #e2e8f0; border-radius: 8px; padding: 16px 20px; margin-bottom: 18px; page-break-inside: avoid; }}
.q-header {{ display: flex; gap: 8px; align-items: center; font-weight: 600; margin-bottom: 10px; }}
.badge {{ background: #eff6ff; color: #1d4ed8; padding: 2px 8px; border-radius: 4px; font-size: 12px; }}
.options {{ list-style: none; padding-left: 0; margin: 10px 0; }}
.options li {{ margin: 6px 0; }}
.answer-box {{ background: #f0fdf4; border-left: 4px solid #16a34a; padding: 8px 12px; margin-top: 10px; font-size: 14px; }}
.analysis-box {{ background: #f8fafc; border-left: 4px solid #64748b; padding: 10px 12px; margin-top: 10px; font-size: 14px; }}
.note-box {{ background: #fffbeb; border-left: 4px solid #d97706; padding: 10px 12px; margin-top: 10px; font-size: 14px; white-space: pre-wrap; }}
@media print {{ body {{ margin: 0; max-width: none; }} .question-card {{ border-color: #cbd5e1; }} }}
</style>
</head>
<body>
<h1>{escaped_title}</h1>
<p class="meta">共导出 {} 道题目</p>
"#,
        questions.len()
    );

    for (idx, q) in questions.iter().enumerate() {
        html.push_str("<article class=\"question-card\">\n");
        html.push_str(&format!(
            "<div class=\"q-header\"><span>第 {} 题</span><span class=\"badge\">{}</span>",
            idx + 1,
            kind_label(q.kind)
        ));
        if let Some(ref year) = q.year {
            html.push_str(&format!(
                "<span class=\"badge\">{}</span>",
                escape_html_text(year)
            ));
        }
        html.push_str("</div>\n");

        if let Some(ref mat) = q.material_html {
            html.push_str(&format!("<div class=\"material\">{mat}</div>\n"));
        }
        html.push_str(&format!("<div class=\"stem\">{}</div>\n", q.stem_html));

        if !q.options.is_empty() {
            html.push_str("<ul class=\"options\">\n");
            for opt in &q.options {
                html.push_str(&format!(
                    "<li><strong>{}.</strong> {}</li>\n",
                    escape_html_text(&opt.key),
                    opt.content_html
                ));
            }
            html.push_str("</ul>\n");
        }

        for sub in &q.sub_questions {
            html.push_str(&format!(
                "<div class=\"sub-question\"><strong>小问 {}：</strong>{}</div>\n",
                sub.index, sub.prompt_html
            ));
            if request.include_analysis {
                if let Some(ref ans) = sub.reference_answer_html {
                    html.push_str(&format!(
                        "<div class=\"answer-box\"><strong>参考答案：</strong>{ans}</div>\n"
                    ));
                }
                if let Some(ref ana) = sub.analysis_html {
                    html.push_str(&format!(
                        "<div class=\"analysis-box\"><strong>解析：</strong>{ana}</div>\n"
                    ));
                }
            }
        }

        if let Some(ref ans) = q.correct_answer {
            html.push_str(&format!(
                "<div class=\"answer-box\"><strong>参考答案：</strong>{}",
                escape_html_text(ans)
            ));
            if let Some(acc) = q.global_accuracy {
                html.push_str(&format!(" &nbsp;|&nbsp; 全站正确率：{acc:.1}%"));
            }
            if let Some(ref wrong_opt) = q.most_wrong_option {
                html.push_str(&format!(
                    " &nbsp;|&nbsp; 易错项：{}",
                    escape_html_text(wrong_opt)
                ));
            }
            html.push_str("</div>\n");
        }

        if request.include_analysis {
            if let Some(ref analysis) = q.analysis_html {
                html.push_str(&format!(
                    "<div class=\"analysis-box\"><strong>解析：</strong>{analysis}</div>\n"
                ));
            }
        }

        if request.include_notes {
            if let Some(note) = q.note_content.as_deref().filter(|s| !s.trim().is_empty()) {
                html.push_str(&format!(
                    "<div class=\"note-box\"><strong>我的笔记：</strong>{}</div>\n",
                    escape_html_text(note.trim())
                ));
            }
        }

        html.push_str("</article>\n");
    }

    html.push_str("</body>\n</html>\n");
    html
}

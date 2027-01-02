use qingmei_shared::{
    BusinessType, ExperienceCategoryTab, ExperiencePostDetail, ExperiencePostSummary, HotTagItem,
    NewsCategory, NewsDetail, NewsSummary, PageResult, QuizBookGroupMode, QuizBookPageResult,
    QuizBookRecordItem, QuizBookSection, QuizCategory, QuizFilterParams, QuizItem, QuizSkuOption,
    QuizSubjectOption, QuizTaskStartResult, QuizTaskStatusOption, QuizTypeOption,
};
use serde::Deserialize;
use serde_json::{json, Value};

use crate::api::{
    current_business_type, current_user_id, json_id_value, post_main_opt, post_main_unit, val_bool,
    val_f32, val_str, val_u64,
};
use crate::client::QingMeiClient;
use crate::error::QingMeiResult;

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct RawExperienceCategory {
    #[serde(deserialize_with = "qingmei_shared::flex::de_flex_string")]
    id: String,
    #[serde(default, deserialize_with = "qingmei_shared::flex::de_flex_string")]
    category_name: String,
    #[serde(default, deserialize_with = "qingmei_shared::flex::de_flex_i32")]
    front_end_sort: i32,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct RawNewsCategory {
    #[serde(deserialize_with = "qingmei_shared::flex::de_flex_string")]
    category_id: String,
    #[serde(default, deserialize_with = "qingmei_shared::flex::de_flex_string")]
    title: String,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct RawNewsListPage {
    #[serde(default, deserialize_with = "qingmei_shared::flex::de_flex_u64")]
    total: u64,
    #[serde(default)]
    list: Vec<RawNewsSummaryItem>,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct RawNewsSummaryItem {
    #[serde(deserialize_with = "qingmei_shared::flex::de_flex_string")]
    id: String,
    #[serde(default, deserialize_with = "qingmei_shared::flex::de_flex_string")]
    title: String,
    #[serde(default, deserialize_with = "qingmei_shared::flex::de_flex_opt_string")]
    summary: Option<String>,
    #[serde(default, deserialize_with = "qingmei_shared::flex::de_flex_opt_string")]
    poster: Option<String>,
    #[serde(default, deserialize_with = "qingmei_shared::flex::de_flex_u64")]
    view_count: u64,
    #[serde(default, deserialize_with = "qingmei_shared::flex::de_flex_opt_string")]
    created_at: Option<String>,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct RawHotTag {
    #[serde(default, deserialize_with = "qingmei_shared::flex::de_flex_opt_string")]
    id: Option<String>,
    #[serde(default, deserialize_with = "qingmei_shared::flex::de_flex_string")]
    title: String,
    #[serde(default, deserialize_with = "qingmei_shared::flex::de_flex_opt_u64")]
    news_count: Option<u64>,
}

/// Learning effect quizzes (classroom/subject/mock/checkin), experience posts, and exam news.
pub struct QuizNewsApi<'a> {
    client: &'a QingMeiClient,
}

impl<'a> QuizNewsApi<'a> {
    pub(crate) fn new(client: &'a QingMeiClient) -> Self {
        Self { client }
    }

    /// Lists dynamic learning-effect quiz types (`POST /api/simulation/classroom/getTypeV2`).
    pub async fn quiz_types(
        &self,
        business_type: BusinessType,
    ) -> QingMeiResult<Vec<QuizTypeOption>> {
        let raw: Value = post_main_opt(
            self.client,
            "/api/simulation/classroom/getTypeV2",
            &json!({ "businessTypeId": business_type.id() }),
        )
        .await?
        .unwrap_or(Value::Array(Vec::new()));

        let arr = raw
            .as_array()
            .or_else(|| raw.get("list").and_then(Value::as_array))
            .cloned()
            .unwrap_or_default();

        Ok(arr
            .iter()
            .filter_map(|v| {
                let id = val_str(v, &["id", "type", "code"])?;
                let name = val_str(v, &["name", "title"]).unwrap_or_else(|| id.clone());
                Some(QuizTypeOption { id, name })
            })
            .collect())
    }

    /// Lists user classroom SKUs for quiz filtering (`POST /api/classroom/listUserSkuFromClassroom`).
    pub async fn quiz_skus(
        &self,
        business_type: BusinessType,
    ) -> QingMeiResult<Vec<QuizSkuOption>> {
        self.quiz_skus_for_type(business_type, "").await
    }

    /// Lists user classroom SKUs scoped to a specific `testType` from `getTypeV2`.
    pub async fn quiz_skus_for_type(
        &self,
        business_type: BusinessType,
        test_type: &str,
    ) -> QingMeiResult<Vec<QuizSkuOption>> {
        let raw: Value = post_main_opt(
            self.client,
            "/api/classroom/listUserSkuFromClassroom",
            &json!({
                "businessTypeId": business_type.id(),
                "testType": test_type,
                "skuId": ""
            }),
        )
        .await?
        .unwrap_or(Value::Array(Vec::new()));

        let arr = raw
            .as_array()
            .or_else(|| raw.get("list").and_then(Value::as_array))
            .cloned()
            .unwrap_or_default();

        Ok(arr
            .iter()
            .map(|s| QuizSkuOption {
                sku_id: val_str(s, &["skuId", "id"]).unwrap_or_default(),
                product_id: val_str(s, &["productId", "courseId"]),
                name: val_str(s, &["title", "skuName", "name"]).unwrap_or_default(),
            })
            .collect())
    }

    /// Lists subject filter options for learning effect quizzes
    /// (`POST /api/simulation/classroom/getSubject`).
    pub async fn quiz_subjects(
        &self,
        business_type: BusinessType,
    ) -> QingMeiResult<Vec<QuizSubjectOption>> {
        let raw: Value = post_main_opt(
            self.client,
            "/api/simulation/classroom/getSubject",
            &json!({ "businessTypeId": business_type.id() }),
        )
        .await?
        .unwrap_or(Value::Array(Vec::new()));

        let arr = raw
            .as_array()
            .or_else(|| raw.get("list").and_then(Value::as_array))
            .cloned()
            .unwrap_or_default();

        Ok(arr
            .iter()
            .filter_map(|v| {
                let id = val_str(v, &["id", "subjectId", "code"])?;
                let name =
                    val_str(v, &["name", "subjectName", "title"]).unwrap_or_else(|| id.clone());
                Some(QuizSubjectOption { id, name })
            })
            .collect())
    }

    /// Lists daily check-in status filter labels (`POST /api/simulation/classroom/getTaskStatus`).
    pub async fn quiz_task_statuses(
        &self,
        business_type: BusinessType,
    ) -> QingMeiResult<Vec<QuizTaskStatusOption>> {
        let raw: Value = post_main_opt(
            self.client,
            "/api/simulation/classroom/getTaskStatus",
            &json!({ "businessTypeId": business_type.id() }),
        )
        .await?
        .unwrap_or(Value::Array(Vec::new()));

        let arr = raw
            .as_array()
            .or_else(|| raw.get("list").and_then(Value::as_array))
            .cloned()
            .unwrap_or_default();

        Ok(arr
            .iter()
            .filter_map(|v| {
                let status = val_str(v, &["status", "id", "code"])?;
                let label =
                    val_str(v, &["statusLabel", "name", "label"]).unwrap_or_else(|| status.clone());
                Some(QuizTaskStatusOption { status, label })
            })
            .collect())
    }

    /// Starts or makes up a daily check-in task (`POST /api/today/task/taskStart`).
    pub async fn quiz_task_start(
        &self,
        task_date_ms: i64,
        practice_id: &str,
        practice_name: &str,
        sku_id: Option<&str>,
        task_type: i32,
    ) -> QingMeiResult<QuizTaskStartResult> {
        let raw: Value = post_main_opt(
            self.client,
            "/api/today/task/taskStart",
            &json!({
                "taskType": if task_type <= 0 { 1 } else { task_type },
                "taskDate": task_date_ms,
                "practiceId": json_id_value(practice_id),
                "practiceName": practice_name,
                "skuId": sku_id.unwrap_or(""),
            }),
        )
        .await?
        .unwrap_or(Value::Null);

        Ok(QuizTaskStartResult {
            code: val_u64(&raw, &["code"]).map(|v| v as i32).unwrap_or(1),
            message: val_str(&raw, &["msg", "message", "tips"]),
            answer_status: val_u64(&raw, &["answerStatus"])
                .map(|v| v as i32)
                .unwrap_or(0),
            practice_answer_id: val_str(&raw, &["practiceAnswerId"]),
            result_practice_answer_id: val_str(&raw, &["resultPracticeAnswerId"]),
            question_set_id: val_str(&raw, &["questionSetId"]),
            practice_id: val_str(&raw, &["practiceId"]).or_else(|| Some(practice_id.to_owned())),
            sku_id: val_str(&raw, &["skuId"]).or_else(|| sku_id.map(str::to_owned)),
            business_type_id: val_u64(&raw, &["businessTypeId"]).map(|v| v as u32),
            is_continue: val_bool(&raw, &["isContinue"]).unwrap_or(false),
        })
    }

    /// Queries the exclusive classroom quiz Wrong / Collected / Notes / Answer-History books
    /// (`POST /api/classRoomPracticeExtend/*`).
    #[allow(clippy::too_many_arguments)]
    pub async fn quiz_book_records(
        &self,
        business_type: BusinessType,
        section: QuizBookSection,
        group_mode: QuizBookGroupMode,
        legal_question_type: i32,
        subject_id: Option<&str>,
        sku_id: Option<&str>,
        quiz_type: Option<&str>,
        wrong_question_history: bool,
        page_num: u32,
        page_size: u32,
    ) -> QingMeiResult<QuizBookPageResult> {
        let page_num = page_num.max(1);
        let page_size = if page_size == 0 { 20 } else { page_size };
        let uid = current_user_id(self.client).unwrap_or_default();

        if section == QuizBookSection::History {
            let raw: Value = post_main_opt(
                self.client,
                "/api/classRoomPracticeExtend/pageClassroomAnswerHistory",
                &json!({
                    "pageSize": page_size,
                    "pageNum": page_num,
                    "businessTypeId": business_type.id(),
                    "type": quiz_type.unwrap_or(""),
                    "wrongQuestionHistory": wrong_question_history,
                    "userId": uid,
                    "skuId": sku_id.unwrap_or(""),
                }),
            )
            .await?
            .unwrap_or(Value::Null);

            let arr = raw
                .get("records")
                .and_then(Value::as_array)
                .or_else(|| raw.get("list").and_then(Value::as_array))
                .or_else(|| raw.as_array())
                .cloned()
                .unwrap_or_default();
            let records: Vec<QuizBookRecordItem> = arr.iter().map(parse_quiz_book_record).collect();
            let total = val_u64(&raw, &["total"]).unwrap_or(records.len() as u64);
            let has_more = (u64::from(page_num) * u64::from(page_size)) < total;
            return Ok(QuizBookPageResult {
                records,
                total,
                wrong_dedup_total: None,
                page_num,
                page_size,
                has_more,
            });
        }

        let mine_type = match section {
            QuizBookSection::Wrong => "01",
            QuizBookSection::Collected => "02",
            QuizBookSection::Notes => "03",
            QuizBookSection::History => "04",
        };
        let path = match group_mode {
            QuizBookGroupMode::ByTestPaper => "/api/classRoomPracticeExtend/pageRecordByTestPaper",
            QuizBookGroupMode::ByDate => "/api/classRoomPracticeExtend/pageRecordByDate",
            QuizBookGroupMode::BySingleQuestion => {
                "/api/classRoomPracticeExtend/pageRecordBySingleQuestion"
            }
        };

        let raw: Value = post_main_opt(
            self.client,
            path,
            &json!({
                "pageSize": page_size,
                "pageNum": page_num,
                "legalQuestionType": if legal_question_type == 1 { 1 } else { 0 },
                "businessTypeId": business_type.id(),
                "mineType": mine_type,
                "userId": uid,
                "subject": subject_id.unwrap_or(""),
                "skuId": sku_id.unwrap_or(""),
            }),
        )
        .await?
        .unwrap_or(Value::Null);

        let wrong_dedup_total = if section == QuizBookSection::Wrong {
            post_main_opt::<Value>(
                self.client,
                "/api/classRoomPracticeExtend/countWrongQuestionTotal",
                &json!({
                    "businessTypeId": business_type.id(),
                    "skuId": sku_id.unwrap_or(""),
                    "userId": uid,
                }),
            )
            .await
            .ok()
            .flatten()
            .and_then(|v| val_u64(&v, &["totalCount", "total", "count"]))
        } else {
            None
        };

        let arr = raw
            .get("records")
            .and_then(Value::as_array)
            .or_else(|| raw.get("list").and_then(Value::as_array))
            .or_else(|| raw.as_array())
            .cloned()
            .unwrap_or_default();
        let records: Vec<QuizBookRecordItem> = arr.iter().map(parse_quiz_book_record).collect();
        let total = val_u64(&raw, &["total"]).unwrap_or(records.len() as u64);
        let has_more = (u64::from(page_num) * u64::from(page_size)) < total;

        Ok(QuizBookPageResult {
            records,
            total,
            wrong_dedup_total,
            page_num,
            page_size,
            has_more,
        })
    }

    /// Lists learning effect quizzes (`simulation/classroom/pcClassroomList` or `getTaskList`),
    /// resolving dynamic `type` codes via `POST /api/simulation/classroom/getTypeV2` and
    /// encoding `exerciseStatus` / `completedStatus` / `taskStatus` as integers.
    pub async fn quizzes(&self, params: &QuizFilterParams) -> QingMeiResult<PageResult<QuizItem>> {
        self.quizzes_full(params, None, None).await
    }

    /// Lists learning effect quizzes with optional explicit `quiz_type_id` (from `getTypeV2`) and `keyword`.
    pub async fn quizzes_full(
        &self,
        params: &QuizFilterParams,
        explicit_type_id: Option<&str>,
        keyword: Option<&str>,
    ) -> QingMeiResult<PageResult<QuizItem>> {
        let page_num = params.page_num.max(1);
        let page_size = if params.page_size == 0 {
            10
        } else {
            params.page_size
        };

        let resolved_type: String =
            if let Some(et) = explicit_type_id.map(str::trim).filter(|s| !s.is_empty()) {
                et.to_owned()
            } else {
                let dynamic_types = self
                    .quiz_types(params.business_type)
                    .await
                    .unwrap_or_default();
                resolve_quiz_type_code(params.category, &dynamic_types)
            };

        let is_daily = resolved_type == "daily" || params.category == QuizCategory::DailyCheckin;
        let path = if is_daily {
            "/api/simulation/classroom/getTaskList"
        } else {
            "/api/simulation/classroom/pcClassroomList"
        };

        let exercise_status = parse_opt_int_filter(params.status.as_deref());
        let completed_status = parse_opt_int_filter(params.completion.as_deref());

        let body = json!({
            "businessTypeId": params.business_type.id(),
            "subject": params.subject_id.as_deref().filter(|s| !s.trim().is_empty()),
            "exerciseStatus": exercise_status,
            "completedStatus": completed_status,
            "taskStatus": exercise_status,
            "type": resolved_type,
            "pageSize": page_size,
            "pageNum": page_num,
            "skuId": params.sku_id.as_deref().unwrap_or(""),
            "keyword": keyword.unwrap_or(""),
        });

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

        let records: Vec<QuizItem> = arr
            .iter()
            .map(|item| QuizItem {
                id: val_str(item, &["id", "classroomPracticeId", "practiceId", "taskId"])
                    .unwrap_or_default(),
                product_id: val_str(item, &["productId", "courseId"]),
                sku_id: val_str(item, &["skuId"]),
                paper_id: val_str(
                    item,
                    &["paperId", "catalogId", "classroomPracticeId", "practiceId"],
                ),
                question_set_id: val_str(item, &["questionSetId"]),
                practice_answer_id: val_str(item, &["practiceAnswerId", "answerId"]),
                quiz_type: Some(resolved_type.clone()),
                category: params.category,
                title: val_str(
                    item,
                    &["classroomPracticeName", "practiceName", "title", "name"],
                )
                .unwrap_or_default(),
                sku_name: val_str(item, &["skuName", "productName"]),
                subject_name: val_str(item, &["subjectName"]),
                status: val_str(
                    item,
                    &[
                        "examinationStatus",
                        "status",
                        "exerciseStatus",
                        "taskStatus",
                        "answerButtonStatus",
                    ],
                )
                .unwrap_or_else(|| "open".to_owned()),
                task_date_ms: item.get("taskDate").and_then(|v| {
                    v.as_i64()
                        .or_else(|| v.as_str().and_then(|s| s.parse::<i64>().ok()))
                }),
                task_status: val_u64(item, &["taskStatus"]).map(|v| v as i32),
                answer_button_status: val_u64(item, &["answerButtonStatus"]).map(|v| v as i32),
                view_rank_flag: val_bool(item, &["viewRankFlag"]).unwrap_or(false),
                question_count: val_u64(
                    item,
                    &["questionNum", "questionCount", "totalCount", "count"],
                )
                .unwrap_or(0) as u32,
                done_count: val_u64(item, &["treatedCount", "doneCount", "finishCount"])
                    .unwrap_or(0) as u32,
                score: val_f32(item, &["userScore", "score"]),
                max_score: val_f32(item, &["maxScore", "totalScore"]),
                start_time: val_str(item, &["examStartTime", "startTime", "taskDate"]),
                end_time: val_str(item, &["endTime"]),
                can_export_checkin: is_daily || val_bool(item, &["canExport"]).unwrap_or(false),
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

    /// Lists experience post category tabs (`GET /api/experience/category/getCategoryTab`) for the current exam.
    pub async fn experience_categories(&self) -> QingMeiResult<Vec<ExperienceCategoryTab>> {
        self.experience_categories_for(current_business_type(self.client))
            .await
    }

    /// Lists experience post category tabs for an explicit business type (Fakao 104 / Fashuo 90).
    pub async fn experience_categories_for(
        &self,
        business_type: BusinessType,
    ) -> QingMeiResult<Vec<ExperienceCategoryTab>> {
        let raw: Vec<RawExperienceCategory> = self
            .client
            .get_main(
                "/api/experience/category/getCategoryTab",
                &[("businessTypeId", business_type.id().to_string())],
            )
            .await?;
        Ok(raw
            .into_iter()
            .map(|c| ExperienceCategoryTab {
                id: c.id,
                name: c.category_name,
                code: None,
                sort_order: c.front_end_sort,
            })
            .collect())
    }

    /// Lists recommended experience posts (`POST /api/experience/group/pcDetail`).
    pub async fn experience_recommended(
        &self,
        experience_id: Option<&str>,
    ) -> QingMeiResult<Vec<ExperiencePostSummary>> {
        self.experience_recommended_for(current_business_type(self.client), experience_id)
            .await
    }

    /// Lists recommended experience posts for an explicit business type (Fakao 104 / Fashuo 90).
    pub async fn experience_recommended_for(
        &self,
        business_type: BusinessType,
        experience_id: Option<&str>,
    ) -> QingMeiResult<Vec<ExperiencePostSummary>> {
        let uid = current_user_id(self.client).unwrap_or_default();
        let exp_id = experience_id
            .and_then(|s| s.parse::<i64>().ok())
            .unwrap_or(0);
        let raw: Value = post_main_opt(
            self.client,
            "/api/experience/group/pcDetail",
            &json!({
                "userId": uid,
                "deviceId": self.client.device_id(),
                "businessTypeId": business_type.id(),
                "experienceId": exp_id
            }),
        )
        .await?
        .unwrap_or(Value::Array(Vec::new()));

        let arr = raw
            .as_array()
            .or_else(|| raw.get("records").and_then(Value::as_array))
            .cloned()
            .unwrap_or_default();

        Ok(arr.iter().map(parse_experience_summary).collect())
    }

    /// Lists experience posts (`POST /api/experience/sharing/queryPageList`).
    pub async fn experience_posts(
        &self,
        category_id: Option<&str>,
        page_num: u32,
        page_size: u32,
    ) -> QingMeiResult<PageResult<ExperiencePostSummary>> {
        self.experience_posts_for(
            current_business_type(self.client),
            category_id,
            page_num,
            page_size,
        )
        .await
    }

    /// Lists experience posts for an explicit business type (Fakao 104 / Fashuo 90).
    pub async fn experience_posts_for(
        &self,
        business_type: BusinessType,
        category_id: Option<&str>,
        page_num: u32,
        page_size: u32,
    ) -> QingMeiResult<PageResult<ExperiencePostSummary>> {
        let page_num = page_num.max(1);
        let page_size = if page_size == 0 { 12 } else { page_size };
        let cat_id: i64 = category_id.and_then(|s| s.parse::<i64>().ok()).unwrap_or(0);

        let raw: Value = self
            .client
            .post_main(
                "/api/experience/sharing/queryPageList",
                &json!({
                    "pageSize": page_size,
                    "pageNum": page_num,
                    "businessType": business_type.id(),
                    "categoryId": cat_id
                }),
            )
            .await?;

        let arr = raw
            .get("records")
            .and_then(Value::as_array)
            .or_else(|| raw.get("list").and_then(Value::as_array))
            .cloned()
            .unwrap_or_default();

        let records: Vec<ExperiencePostSummary> =
            arr.iter().map(parse_experience_summary).collect();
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

    /// Fetches an experience post detail (`POST /api/experience/sharing/getExperienceSharingDetails`).
    pub async fn experience_post_detail(
        &self,
        post_id: &str,
    ) -> QingMeiResult<ExperiencePostDetail> {
        let uid = current_user_id(self.client).unwrap_or_default();
        let raw: Value = self
            .client
            .post_main(
                "/api/experience/sharing/getExperienceSharingDetails",
                &json!({
                    "id": json_id_value(post_id),
                    "isActualViews": 2,
                    "userId": uid
                }),
            )
            .await?;

        let summary = parse_experience_summary(&raw);
        let tags = summary.category_names.clone();
        let content_html =
            val_str(&raw, &["articleContent", "contentHtml", "content"]).unwrap_or_default();

        Ok(ExperiencePostDetail {
            summary,
            content_html,
            tags,
        })
    }

    /// Likes or unlikes an experience post (`POST /api/experience/sharing/update`, `updateType: 1 | 3`).
    pub async fn experience_set_like(&self, post_id: &str, liked: bool) -> QingMeiResult<()> {
        let uid = current_user_id(self.client).unwrap_or_default();
        post_main_unit(
            self.client,
            "/api/experience/sharing/update",
            &json!({
                "id": json_id_value(post_id),
                "updateType": if liked { 1 } else { 3 },
                "userId": uid
            }),
        )
        .await
    }

    /// Lists exam news categories (`POST /api/pcNews/getPcCategoryList`).
    pub async fn news_categories(
        &self,
        business_type: BusinessType,
    ) -> QingMeiResult<Vec<NewsCategory>> {
        let raw: Vec<RawNewsCategory> = self
            .client
            .post_main(
                "/api/pcNews/getPcCategoryList",
                &json!({ "businessTypeId": business_type.id() }),
            )
            .await?;
        Ok(raw
            .into_iter()
            .enumerate()
            .map(|(idx, c)| NewsCategory {
                id: c.category_id,
                name: c.title,
                sort_order: idx as i32,
            })
            .collect())
    }

    /// Lists exam news articles (`POST /api/pcNews/list`, or `POST /api/pcNews/getTagsNewsList`
    /// with numeric `tagId` when filtering by tag).
    pub async fn news_list(
        &self,
        business_type: BusinessType,
        category_id: Option<&str>,
        tag: Option<&str>,
        page_num: u32,
        page_size: u32,
    ) -> QingMeiResult<PageResult<NewsSummary>> {
        let page_num = page_num.max(1);
        let page_size = page_size.max(1);

        let raw: RawNewsListPage = if let Some(t) = tag.map(str::trim).filter(|s| !s.is_empty()) {
            self.client
                .post_main(
                    "/api/pcNews/getTagsNewsList",
                    &json!({
                        "businessTypeId": business_type.id(),
                        "tagId": json_id_value(t),
                        "pageNum": page_num,
                        "pageSize": page_size,
                    }),
                )
                .await?
        } else {
            let cat_id: i64 = category_id.and_then(|s| s.parse::<i64>().ok()).unwrap_or(0);
            self.client
                .post_main(
                    "/api/pcNews/list",
                    &json!({
                        "businessTypeId": business_type.id(),
                        "categoryId": cat_id,
                        "pageNum": page_num,
                        "pageSize": page_size,
                    }),
                )
                .await?
        };

        let records: Vec<NewsSummary> = raw
            .list
            .into_iter()
            .map(|n| NewsSummary {
                id: n.id,
                category_id: category_id.map(str::to_owned),
                category_name: None,
                title: n.title,
                summary: n.summary,
                cover_url: n.poster,
                read_count: n.view_count,
                published_at: n.created_at,
                tags: Vec::new(),
            })
            .collect();

        let has_more = (u64::from(page_num) * u64::from(page_size)) < raw.total;

        Ok(PageResult {
            records,
            total: raw.total,
            page_num,
            page_size,
            has_more,
        })
    }

    /// Fetches full exam news detail (`POST /api/pcNews/getNewsDetail`).
    pub async fn news_detail(&self, news_id: &str) -> QingMeiResult<NewsDetail> {
        let raw: Value = self
            .client
            .post_main(
                "/api/pcNews/getNewsDetail",
                &json!({ "id": json_id_value(news_id) }),
            )
            .await?;

        let tags: Vec<String> = raw
            .get("tags")
            .and_then(Value::as_array)
            .map(|arr| {
                arr.iter()
                    .filter_map(|t| t.as_str().map(str::to_owned))
                    .collect()
            })
            .unwrap_or_default();

        let summary = NewsSummary {
            id: val_str(&raw, &["id"]).unwrap_or_else(|| news_id.to_owned()),
            category_id: val_str(&raw, &["categoryId"]),
            category_name: val_str(&raw, &["categoryTitle", "categoryName"]),
            title: val_str(&raw, &["title"]).unwrap_or_default(),
            summary: val_str(&raw, &["summary"]),
            cover_url: val_str(&raw, &["poster", "coverUrl"]),
            read_count: val_u64(&raw, &["viewCount", "readCount"]).unwrap_or(0),
            published_at: val_str(&raw, &["createdAt", "publishedAt"]),
            tags,
        };

        Ok(NewsDetail {
            summary,
            content_html: val_str(&raw, &["content", "contentHtml"]).unwrap_or_default(),
            source: val_str(&raw, &["source"]),
            author: val_str(&raw, &["author"]),
        })
    }

    /// Fetches hot news list (`POST /api/pcNews/getHotNews`).
    pub async fn hot_news(&self, business_type: BusinessType) -> QingMeiResult<Vec<NewsSummary>> {
        let raw: Vec<RawNewsSummaryItem> = self
            .client
            .post_main(
                "/api/pcNews/getHotNews",
                &json!({ "businessTypeId": business_type.id() }),
            )
            .await?;
        Ok(raw
            .into_iter()
            .map(|n| NewsSummary {
                id: n.id,
                category_id: None,
                category_name: None,
                title: n.title,
                summary: n.summary,
                cover_url: n.poster,
                read_count: n.view_count,
                published_at: n.created_at,
                tags: Vec::new(),
            })
            .collect())
    }

    /// Fetches hot news tags (`POST /api/pcNews/getHotTags`).
    pub async fn hot_tags(&self, business_type: BusinessType) -> QingMeiResult<Vec<HotTagItem>> {
        let raw: Vec<RawHotTag> = self
            .client
            .post_main(
                "/api/pcNews/getHotTags",
                &json!({ "businessTypeId": business_type.id() }),
            )
            .await?;
        Ok(raw
            .into_iter()
            .map(|t| HotTagItem {
                id: t.id,
                name: t.title,
                count: t.news_count,
            })
            .collect())
    }
}

fn parse_opt_int_filter(raw: Option<&str>) -> Option<i32> {
    let s = raw?.trim();
    if s.is_empty() {
        return None;
    }
    if let Ok(n) = s.parse::<i32>() {
        return Some(n);
    }
    match s.to_ascii_lowercase().as_str() {
        "not_started" | "upcoming" | "unstarted" => Some(1),
        "ongoing" | "in_progress" | "open" => Some(2),
        "ended" | "finished" | "closed" => Some(3),
        "completed" | "done" | "true" => Some(1),
        "incomplete" | "undone" | "false" => Some(0),
        _ => None,
    }
}

fn resolve_quiz_type_code(category: QuizCategory, dynamic_types: &[QuizTypeOption]) -> String {
    match category {
        QuizCategory::DailyCheckin => dynamic_types
            .iter()
            .find(|t| t.id == "daily" || t.name.contains("打卡") || t.name.contains("每日"))
            .map(|t| t.id.clone())
            .unwrap_or_else(|| "daily".to_owned()),
        QuizCategory::MockExam => dynamic_types
            .iter()
            .find(|t| t.id == "mokao" || t.name.contains("模考"))
            .map(|t| t.id.clone())
            .unwrap_or_else(|| "mokao".to_owned()),
        QuizCategory::Subject => dynamic_types
            .iter()
            .find(|t| t.name.contains("分科") || t.name.contains("学科") || t.id == "subject")
            .or_else(|| dynamic_types.iter().find(|t| t.id == "topic"))
            .map(|t| t.id.clone())
            .unwrap_or_else(|| "topic".to_owned()),
        QuizCategory::Classroom => dynamic_types
            .iter()
            .find(|t| t.id == "topic" || t.name.contains("随堂") || t.name.contains("专题"))
            .or_else(|| dynamic_types.first())
            .map(|t| t.id.clone())
            .unwrap_or_else(|| "topic".to_owned()),
    }
}

fn parse_experience_summary(v: &Value) -> ExperiencePostSummary {
    let category_names: Vec<String> = v
        .get("categoryNameList")
        .and_then(Value::as_array)
        .map(|arr| {
            arr.iter()
                .filter_map(|c| c.as_str().map(str::to_owned))
                .collect()
        })
        .unwrap_or_default();

    let objective_score = val_str(v, &["objectiveScore"]);
    let subjective_score = val_str(v, &["subjectiveScore"]);
    let score_badge = match (objective_score.as_deref(), subjective_score.as_deref()) {
        (Some(o), Some(s)) => Some(format!("{o} / {s}")),
        (Some(o), None) => Some(o.to_owned()),
        (None, Some(s)) => Some(s.to_owned()),
        (None, None) => None,
    };

    let views_display = val_str(v, &["actualViews"]);
    let likes_display = val_str(v, &["actualLikes"]);

    ExperiencePostSummary {
        id: val_str(v, &["id"]).unwrap_or_default(),
        title: val_str(v, &["postTitle", "title"]).unwrap_or_default(),
        summary: val_str(v, &["articleContentNoHtml", "summary"]),
        category_id: val_str(v, &["categoryId"]),
        category_name: category_names.first().cloned(),
        category_names,
        author_name: val_str(v, &["userNickname", "authorName"]),
        author_avatar: val_str(v, &["userAvatarUrl", "authorAvatar"]),
        objective_score,
        subjective_score,
        score_badge,
        exam_year: val_str(v, &["examYear"]),
        read_count: val_u64(v, &["actualViews", "readCount"]).unwrap_or(0),
        like_count: val_u64(v, &["actualLikes", "likeCount"]).unwrap_or(0),
        views_display,
        likes_display,
        is_liked: val_bool(v, &["clickLike", "isLiked"]).unwrap_or(false),
        cover_url: val_str(v, &["thumbnail", "firstImageUrl", "coverUrl"]),
        published_at: val_str(v, &["createdAt", "publishedAt"]),
    }
}

fn parse_quiz_book_record(v: &Value) -> QuizBookRecordItem {
    let id = val_str(
        v,
        &[
            "id",
            "practiceAnswerId",
            "questionId",
            "classroomPracticeId",
            "practiceId",
            "recordId",
            "date",
            "answerDate",
        ],
    )
    .unwrap_or_default();
    let title = val_str(
        v,
        &[
            "classroomPracticeName",
            "practiceName",
            "paperName",
            "title",
            "questionStem",
            "stem",
            "answerDate",
            "date",
        ],
    )
    .unwrap_or_else(|| id.clone());
    QuizBookRecordItem {
        id,
        title,
        subtitle: val_str(
            v,
            &["typeName", "practiceTypeName", "catalogName", "source"],
        ),
        date_label: val_str(v, &["answerDate", "date", "createTime", "submitTime"]),
        question_id: val_str(v, &["questionId", "mainQuestionId"]),
        paper_id: val_str(
            v,
            &[
                "classroomPracticeId",
                "practiceId",
                "paperId",
                "questionSetId",
            ],
        ),
        practice_answer_id: val_str(v, &["practiceAnswerId", "answerId", "recordId"]),
        subject_name: val_str(v, &["subjectName", "subject"]),
        sku_name: val_str(v, &["skuName", "productName"]),
        question_count: val_u64(
            v,
            &["questionNum", "questionCount", "totalCount", "count", "num"],
        )
        .unwrap_or(0) as u32,
        wrong_count: val_u64(v, &["wrongCount", "errorCount", "faultNum"]).unwrap_or(0) as u32,
        done_count: val_u64(v, &["treatedCount", "doneCount", "finishCount"]).unwrap_or(0) as u32,
        score: val_f32(v, &["userScore", "score"]),
        content_html: val_str(v, &["questionStem", "stem", "content", "questionContent"]),
        note_text: val_str(v, &["noteValue", "noteContent", "note"]),
        created_at: val_str(v, &["createTime", "updateTime", "submitTime", "answerDate"]),
    }
}

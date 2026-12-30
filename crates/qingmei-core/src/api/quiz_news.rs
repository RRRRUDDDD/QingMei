use serde::Deserialize;
use serde_json::{json, Value};
use qingmei_shared::{
    BusinessType, ExperienceCategoryTab, ExperiencePostDetail, ExperiencePostSummary, HotTagItem,
    NewsCategory, NewsDetail, NewsSummary, PageResult, QuizCategory, QuizFilterParams, QuizItem,
    QuizSkuOption,
};

use crate::api::{
    current_user_id, json_id_value, post_main_opt, post_main_unit, val_bool, val_f32, val_str,
    val_u64,
};
use crate::client::QingMeiClient;
use crate::error::QingMeiResult;

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct RawExperienceCategory {
    #[serde(deserialize_with = "qingmei_shared::flex::de_flex_string")]
    id: String,
    #[serde(default)]
    category_name: String,
    #[serde(default)]
    front_end_sort: i32,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct RawNewsCategory {
    #[serde(deserialize_with = "qingmei_shared::flex::de_flex_string")]
    category_id: String,
    #[serde(default)]
    title: String,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct RawNewsListPage {
    #[serde(default)]
    total: u64,
    #[serde(default)]
    list: Vec<RawNewsSummaryItem>,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct RawNewsSummaryItem {
    #[serde(deserialize_with = "qingmei_shared::flex::de_flex_string")]
    id: String,
    #[serde(default)]
    title: String,
    summary: Option<String>,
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
    #[serde(default)]
    title: String,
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

    /// Lists user classroom SKUs for quiz filtering (`POST /api/classroom/listUserSkuFromClassroom`).
    pub async fn quiz_skus(&self, business_type: BusinessType) -> QingMeiResult<Vec<QuizSkuOption>> {
        let raw: Value = post_main_opt(
            self.client,
            "/api/classroom/listUserSkuFromClassroom",
            &json!({
                "businessTypeId": business_type.id(),
                "testType": "",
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
                name: val_str(s, &["title", "skuName", "name"]).unwrap_or_default(),
            })
            .collect())
    }

    /// Lists learning effect quizzes (`simulation/classroom/pcClassroomList` or `getTaskList`).
    pub async fn quizzes(&self, params: &QuizFilterParams) -> QingMeiResult<PageResult<QuizItem>> {
        let page_num = params.page_num.max(1);
        let page_size = if params.page_size == 0 {
            10
        } else {
            params.page_size
        };

        let (path, quiz_type) = match params.category {
            QuizCategory::DailyCheckin => ("/api/simulation/classroom/getTaskList", "daily"),
            QuizCategory::Classroom => ("/api/simulation/classroom/pcClassroomList", "classroom"),
            QuizCategory::Subject => ("/api/simulation/classroom/pcClassroomList", "subject"),
            QuizCategory::MockExam => ("/api/simulation/classroom/pcClassroomList", "mock"),
        };

        let body = json!({
            "businessTypeId": params.business_type.id(),
            "subject": params.subject_id,
            "exerciseStatus": params.status,
            "completedStatus": params.completion,
            "taskStatus": params.status,
            "type": quiz_type,
            "pageSize": page_size,
            "pageNum": page_num,
            "skuId": params.sku_id.as_deref().unwrap_or(""),
            "keyword": "",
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
                paper_id: val_str(
                    item,
                    &["paperId", "catalogId", "classroomPracticeId", "practiceId"],
                ),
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
                    &["status", "exerciseStatus", "taskStatus", "answerButtonStatus"],
                )
                .unwrap_or_else(|| "open".to_owned()),
                question_count: val_u64(
                    item,
                    &["questionNum", "questionCount", "totalCount", "count"],
                )
                .unwrap_or(0) as u32,
                done_count: val_u64(item, &["treatedCount", "doneCount", "finishCount"])
                    .unwrap_or(0) as u32,
                score: val_f32(item, &["userScore", "score"]),
                max_score: val_f32(item, &["maxScore", "totalScore"]),
                start_time: val_str(item, &["startTime", "taskDate"]),
                end_time: val_str(item, &["endTime"]),
                can_export_checkin: params.category == QuizCategory::DailyCheckin
                    || val_bool(item, &["canExport"]).unwrap_or(false),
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

    /// Lists the Fakao experience post category tabs (`GET /api/experience/category/getCategoryTab`).
    pub async fn experience_categories(&self) -> QingMeiResult<Vec<ExperienceCategoryTab>> {
        let raw: Vec<RawExperienceCategory> = self
            .client
            .get_main(
                "/api/experience/category/getCategoryTab",
                &[("businessTypeId", BusinessType::Fakao.id().to_string())],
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
                "businessTypeId": BusinessType::Fakao.id(),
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
                    "businessType": BusinessType::Fakao.id(),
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
    pub async fn experience_post_detail(&self, post_id: &str) -> QingMeiResult<ExperiencePostDetail> {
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

    /// Lists exam news articles (`POST /api/pcNews/list`).
    pub async fn news_list(
        &self,
        business_type: BusinessType,
        category_id: Option<&str>,
        tag: Option<&str>,
        page_num: u32,
        page_size: u32,
    ) -> QingMeiResult<PageResult<NewsSummary>> {
        let cat_id: i64 = category_id.and_then(|s| s.parse::<i64>().ok()).unwrap_or(0);
        let mut body = json!({
            "businessTypeId": business_type.id(),
            "categoryId": cat_id,
            "pageNum": page_num.max(1),
            "pageSize": page_size.max(1)
        });
        if let Some(t) = tag.filter(|s| !s.is_empty()) {
            body["tag"] = json!(t);
        }

        let raw: RawNewsListPage = self.client.post_main("/api/pcNews/list", &body).await?;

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

        let page_num = page_num.max(1);
        let page_size = page_size.max(1);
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

use serde::Deserialize;
use serde_json::json;
use zhuma_shared::{
    BusinessType, ExperienceCategoryTab, ExperiencePostDetail, ExperiencePostSummary, HotTagItem,
    NewsCategory, NewsDetail, NewsSummary, PageResult, QuizFilterParams, QuizItem, QuizSkuOption,
};

use crate::client::ZhumaClient;
use crate::error::{ZhumaError, ZhumaResult};

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct RawExperienceCategory {
    #[serde(deserialize_with = "zhuma_shared::flex::de_flex_string")]
    id: String,
    #[serde(default)]
    category_name: String,
    #[serde(default)]
    front_end_sort: i32,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct RawNewsCategory {
    #[serde(deserialize_with = "zhuma_shared::flex::de_flex_string")]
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
    #[serde(deserialize_with = "zhuma_shared::flex::de_flex_string")]
    id: String,
    #[serde(default)]
    title: String,
    summary: Option<String>,
    poster: Option<String>,
    #[serde(default, deserialize_with = "zhuma_shared::flex::de_flex_u64")]
    view_count: u64,
    #[serde(default, deserialize_with = "zhuma_shared::flex::de_flex_opt_string")]
    created_at: Option<String>,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct RawHotTag {
    #[serde(default, deserialize_with = "zhuma_shared::flex::de_flex_opt_string")]
    id: Option<String>,
    #[serde(default)]
    title: String,
    news_count: Option<u64>,
}

/// Learning effect quizzes (classroom/subject/mock/checkin), experience posts, and exam news.
pub struct QuizNewsApi<'a> {
    client: &'a ZhumaClient,
}

impl<'a> QuizNewsApi<'a> {
    pub(crate) fn new(client: &'a ZhumaClient) -> Self {
        Self { client }
    }

    /// Lists user classroom SKUs for quiz filtering (`listUserSkuFromClassroom`).
    pub async fn quiz_skus(&self, business_type: BusinessType) -> ZhumaResult<Vec<QuizSkuOption>> {
        let _ = (self.client, business_type);
        unimplemented_api("quiz_news::quiz_skus")
    }

    /// Lists learning effect quizzes (`simulation/classroom/*`).
    pub async fn quizzes(&self, params: &QuizFilterParams) -> ZhumaResult<PageResult<QuizItem>> {
        let _ = (self.client, params);
        unimplemented_api("quiz_news::quizzes")
    }

    /// Lists the Fakao experience post category tabs (`GET /api/experience/category/getCategoryTab`).
    pub async fn experience_categories(&self) -> ZhumaResult<Vec<ExperienceCategoryTab>> {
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

    /// Lists experience posts (`queryPageList`).
    pub async fn experience_posts(
        &self,
        category_id: Option<&str>,
        page_num: u32,
        page_size: u32,
    ) -> ZhumaResult<PageResult<ExperiencePostSummary>> {
        let _ = (self.client, category_id, page_num, page_size);
        unimplemented_api("quiz_news::experience_posts")
    }

    /// Fetches an experience post detail (`getExperienceSharingDetails`).
    pub async fn experience_post_detail(&self, post_id: &str) -> ZhumaResult<ExperiencePostDetail> {
        let _ = (self.client, post_id);
        unimplemented_api("quiz_news::experience_post_detail")
    }

    /// Lists exam news categories (`POST /api/pcNews/getPcCategoryList`).
    pub async fn news_categories(
        &self,
        business_type: BusinessType,
    ) -> ZhumaResult<Vec<NewsCategory>> {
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
        _tag: Option<&str>,
        page_num: u32,
        page_size: u32,
    ) -> ZhumaResult<PageResult<NewsSummary>> {
        let cat_id: i64 = category_id.and_then(|s| s.parse::<i64>().ok()).unwrap_or(0);
        let raw: RawNewsListPage = self
            .client
            .post_main(
                "/api/pcNews/list",
                &json!({
                    "businessTypeId": business_type.id(),
                    "categoryId": cat_id,
                    "pageNum": page_num.max(1),
                    "pageSize": page_size.max(1)
                }),
            )
            .await?;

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

    /// Fetches full exam news detail (`pcNews/getNewsDetail`).
    pub async fn news_detail(&self, news_id: &str) -> ZhumaResult<NewsDetail> {
        let _ = (self.client, news_id);
        unimplemented_api("quiz_news::news_detail")
    }

    /// Fetches hot news list (`POST /api/pcNews/getHotNews`).
    pub async fn hot_news(&self, business_type: BusinessType) -> ZhumaResult<Vec<NewsSummary>> {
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
    pub async fn hot_tags(&self, business_type: BusinessType) -> ZhumaResult<Vec<HotTagItem>> {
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

fn unimplemented_api<T>(name: &str) -> ZhumaResult<T> {
    Err(ZhumaError::Api {
        status: 501,
        code: Some("NOT_IMPLEMENTED".into()),
        message: format!("{name} will be implemented in Stage 2"),
        trace_id: None,
    })
}

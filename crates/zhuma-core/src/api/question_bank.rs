use serde::Deserialize;
use zhuma_shared::{
    BusinessType, CatalogMode, CatalogNode, ClearRecordRequest, PageResult, PastExamYearGroup,
    QuestionBankLobby, QuestionBankTab, QuestionSearchItem, QuestionSearchRequest,
    QuestionTypeItem, SelectedCaseCatalogItem, SelectedCaseMode, SmartVolumeCatalogItem,
    SmartVolumeFilterOptions, SmartVolumeRequest,
};

use crate::client::ZhumaClient;
use crate::error::{ZhumaError, ZhumaResult};

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct RawQuestionTypeItem {
    #[serde(deserialize_with = "zhuma_shared::flex::de_flex_string")]
    id: String,
    #[serde(default)]
    name: String,
    #[serde(default, deserialize_with = "zhuma_shared::flex::de_flex_opt_string")]
    catalog_id: Option<String>,
    #[serde(default, deserialize_with = "zhuma_shared::flex::de_flex_opt_i32")]
    kind_id: Option<i32>,
}

/// Question bank lobby, catalog tree, past exams, selected cases, smart volumes, and search.
pub struct QuestionBankApi<'a> {
    client: &'a ZhumaClient,
}

impl<'a> QuestionBankApi<'a> {
    pub(crate) fn new(client: &'a ZhumaClient) -> Self {
        Self { client }
    }

    /// Fetches the question bank lobby subjects and tabs (`GET /api/p3/question/list/questionTypeV2`).
    pub async fn lobby(&self, business_type: BusinessType) -> ZhumaResult<QuestionBankLobby> {
        let mut query = vec![
            ("parentTypeId", "0".to_owned()),
            ("businessType", business_type.id().to_string()),
            ("kindId", "1".to_owned()),
        ];
        if business_type == BusinessType::Fakao {
            query.push(("legalQuestionType", "0".to_owned()));
        }

        let raw: Vec<RawQuestionTypeItem> = self
            .client
            .get_main("/api/p3/question/list/questionTypeV2", &query)
            .await?;

        let tabs = match business_type {
            BusinessType::Fakao => vec![
                QuestionBankTab::FakaoObjective1,
                QuestionBankTab::FakaoObjective2,
                QuestionBankTab::FakaoSubjective,
            ],
            BusinessType::Fashuo => vec![
                QuestionBankTab::FashuoObjective,
                QuestionBankTab::FashuoSubjective,
            ],
        };

        let subjects = raw
            .into_iter()
            .map(|item| QuestionTypeItem {
                id: item.id,
                name: item.name,
                kind_id: item.kind_id,
                subject_id: item.catalog_id,
                total_count: 0,
                done_count: 0,
                correct_count: 0,
                mastery_rate: 0.0,
                is_subjective: false,
            })
            .collect();

        Ok(QuestionBankLobby {
            business_type,
            tabs,
            subjects,
            continue_paper_id: None,
            continue_paper_title: None,
        })
    }

    /// Fetches the knowledge-network or chapter catalog tree (`listCatalogByParentIdUserV2`).
    pub async fn catalog_tree(
        &self,
        business_type: BusinessType,
        subject_id: &str,
        parent_id: Option<&str>,
        mode: CatalogMode,
    ) -> ZhumaResult<Vec<CatalogNode>> {
        let _ = (self.client, business_type, subject_id, parent_id, mode);
        unimplemented_api("question_bank::catalog_tree")
    }

    /// Fetches past exam papers grouped by year (`appCatalog`).
    pub async fn past_exams(
        &self,
        business_type: BusinessType,
        is_subjective: bool,
    ) -> ZhumaResult<Vec<PastExamYearGroup>> {
        let _ = (self.client, business_type, is_subjective);
        unimplemented_api("question_bank::past_exams")
    }

    /// Fetches Fakao subjective Selected Cases (`kindId = 6`) in comprehensive or breakdown mode.
    pub async fn selected_cases(
        &self,
        mode: SelectedCaseMode,
        parent_id: Option<&str>,
    ) -> ZhumaResult<Vec<SelectedCaseCatalogItem>> {
        let _ = (self.client, mode, parent_id);
        unimplemented_api("question_bank::selected_cases")
    }

    /// Fetches Smart Group Volume filter options (`getFilterCondition`).
    pub async fn smart_volume_filters(
        &self,
        business_type: BusinessType,
    ) -> ZhumaResult<SmartVolumeFilterOptions> {
        let _ = (self.client, business_type);
        unimplemented_api("question_bank::smart_volume_filters")
    }

    /// Lists generated smart group volumes (`listSmartGroupVolumesCatalog`).
    pub async fn smart_volumes(
        &self,
        business_type: BusinessType,
    ) -> ZhumaResult<Vec<SmartVolumeCatalogItem>> {
        let _ = (self.client, business_type);
        unimplemented_api("question_bank::smart_volumes")
    }

    /// Creates a new smart group volume paper.
    pub async fn generate_smart_volume(
        &self,
        request: &SmartVolumeRequest,
    ) -> ZhumaResult<SmartVolumeCatalogItem> {
        let _ = (self.client, request);
        unimplemented_api("question_bank::generate_smart_volume")
    }

    /// Searches questions by keyword or official question number (`selectQuestionByLike` / `selectQuestionByIds`).
    pub async fn search_questions(
        &self,
        request: &QuestionSearchRequest,
    ) -> ZhumaResult<PageResult<QuestionSearchItem>> {
        let _ = (self.client, request);
        unimplemented_api("question_bank::search_questions")
    }

    /// Clears practice progress records for the requested catalog scope.
    pub async fn clear_records(&self, request: &ClearRecordRequest) -> ZhumaResult<()> {
        let _ = (self.client, request);
        unimplemented_api("question_bank::clear_records")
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

use std::collections::BTreeMap;

use chrono::Utc;
use serde::Deserialize;
use serde_json::{json, Value};
use qingmei_shared::{
    BusinessType, CatalogMode, CatalogNode, ClearRecordRequest, ClearRecordScope, PageResult,
    PastExamPaperItem, PastExamYearGroup, QuestionBankLobby, QuestionBankTab, QuestionKind,
    QuestionSearchItem, QuestionSearchRequest, QuestionTypeItem, SelectedCaseCatalogItem,
    SelectedCaseMode, SmartVolumeCatalogItem, SmartVolumeFilterOption, SmartVolumeFilterOptions,
    SmartVolumeRequest,
};

use crate::api::{
    current_user_id, get_main_opt, is_authenticated, json_id_value, post_main_opt, post_main_unit,
    val_f32, val_str, val_u64,
};
use crate::client::QingMeiClient;
use crate::error::QingMeiResult;

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct RawQuestionTypeItem {
    #[serde(deserialize_with = "qingmei_shared::flex::de_flex_string")]
    id: String,
    #[serde(default)]
    name: String,
    #[serde(default, deserialize_with = "qingmei_shared::flex::de_flex_opt_string")]
    catalog_id: Option<String>,
    #[serde(default, deserialize_with = "qingmei_shared::flex::de_flex_opt_i32")]
    kind_id: Option<i32>,
}

/// Question bank lobby, catalog tree, past exams, selected cases, smart volumes, and search.
pub struct QuestionBankApi<'a> {
    client: &'a QingMeiClient,
}

impl<'a> QuestionBankApi<'a> {
    pub(crate) fn new(client: &'a QingMeiClient) -> Self {
        Self { client }
    }

    /// Queries raw question types (`GET /api/p3/question/list/questionTypeV2`).
    pub async fn question_types(
        &self,
        business_type: BusinessType,
        kind_id: i32,
        legal_question_type: Option<i32>,
    ) -> QingMeiResult<Vec<QuestionTypeItem>> {
        let mut query = vec![
            ("parentTypeId", "0".to_owned()),
            ("businessType", business_type.id().to_string()),
            ("kindId", kind_id.to_string()),
        ];
        if let Some(lqt) = legal_question_type {
            query.push(("legalQuestionType", lqt.to_string()));
        }

        let raw: Vec<RawQuestionTypeItem> = self
            .client
            .get_main("/api/p3/question/list/questionTypeV2", &query)
            .await?;

        Ok(raw
            .into_iter()
            .map(|item| {
                let is_subj = legal_question_type == Some(1) || item.name.contains("主观");
                QuestionTypeItem {
                    id: item.id,
                    name: item.name,
                    kind_id: item.kind_id,
                    subject_id: item.catalog_id,
                    total_count: 0,
                    done_count: 0,
                    correct_count: 0,
                    mastery_rate: 0.0,
                    is_subjective: is_subj,
                }
            })
            .collect())
    }

    /// Fetches the question bank lobby subjects and tabs (`GET /api/p3/question/list/questionTypeV2`).
    pub async fn lobby(&self, business_type: BusinessType) -> QingMeiResult<QuestionBankLobby> {
        let lqt = match business_type {
            BusinessType::Fakao => Some(0),
            BusinessType::Fashuo => None,
        };
        let mut subjects = self.question_types(business_type, 1, lqt).await?;

        // For Fakao, also include subjective question types if the endpoint returns them.
        if business_type == BusinessType::Fakao {
            if let Ok(mut subj_items) = self.question_types(business_type, 1, Some(1)).await {
                for item in &mut subj_items {
                    item.is_subjective = true;
                }
                for item in subj_items {
                    if !subjects.iter().any(|existing| existing.id == item.id) {
                        subjects.push(item);
                    }
                }
            }
        }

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

        Ok(QuestionBankLobby {
            business_type,
            tabs,
            subjects,
            continue_paper_id: None,
            continue_paper_title: None,
        })
    }

    /// Fetches the knowledge-network or chapter catalog tree
    /// (`listCatalogByParentIdWithUserInfo` / `selectCatalogByParentIdUserV2` / `selectCatalogByParentIdV2`).
    pub async fn catalog_tree(
        &self,
        business_type: BusinessType,
        subject_id: &str,
        parent_id: Option<&str>,
        mode: CatalogMode,
    ) -> QingMeiResult<Vec<CatalogNode>> {
        let target_parent = parent_id
            .filter(|s| !s.is_empty())
            .unwrap_or(subject_id)
            .to_owned();
        let tmp = Utc::now().timestamp_millis().to_string();

        let raw_list: Vec<Value> = if is_authenticated(self.client) {
            let uid = current_user_id(self.client).unwrap_or_default();
            if business_type == BusinessType::Fakao && mode == CatalogMode::KnowledgeNetwork {
                self.client
                    .get_main(
                        "/api/office/question/catalog/listCatalogByParentIdWithUserInfo",
                        &[
                            ("userId", uid),
                            ("parentId", target_parent.clone()),
                            ("questionTypeId", subject_id.to_owned()),
                            ("kindId", "1".to_owned()),
                            ("typeId", business_type.id().to_string()),
                            ("tmp", tmp),
                            ("isDrill", "true".to_owned()),
                            ("isKnowledgePointsRepeat", "true".to_owned()),
                            ("knowledgeGradeList", "A,B,C,D,E".to_owned()),
                        ],
                    )
                    .await?
            } else {
                self.client
                    .get_main(
                        "/api/office/question/list/selectCatalogByParentIdUserV2",
                        &[
                            ("userId", uid),
                            ("parentId", target_parent.clone()),
                            ("questionTypeId", subject_id.to_owned()),
                            ("kindId", "1".to_owned()),
                            ("typeId", business_type.id().to_string()),
                            ("tmp", tmp),
                        ],
                    )
                    .await?
            }
        } else if business_type == BusinessType::Fakao && mode == CatalogMode::KnowledgeNetwork {
            self.client
                .get_cdn(
                    "/api/office/question/catalog/listCatalogCommonInfoByParentId",
                    &[
                        ("parentId", target_parent.clone()),
                        ("tmp", tmp),
                        ("knowledgeGradeList", "A,B,C,D,E".to_owned()),
                    ],
                )
                .await?
        } else {
            self.client
                .get_cdn(
                    "/api/office/question/list/selectCatalogByParentIdV2",
                    &[("parentId", target_parent.clone()), ("tmp", tmp)],
                )
                .await?
        };

        let parent_opt = Some(target_parent);
        let qt_opt = if subject_id.is_empty() {
            None
        } else {
            Some(subject_id.to_owned())
        };
        Ok(raw_list
            .iter()
            .map(|v| parse_catalog_node(v, parent_opt.clone(), qt_opt.clone(), 0))
            .collect())
    }

    /// Fetches past exam papers grouped by year (`POST /api/p3/question/list/appCatalog`).
    pub async fn past_exams(
        &self,
        business_type: BusinessType,
        is_subjective: bool,
    ) -> QingMeiResult<Vec<PastExamYearGroup>> {
        let lqt = if business_type == BusinessType::Fakao {
            Some(if is_subjective { 1 } else { 0 })
        } else {
            None
        };

        let (qt_id, parent_catalog_id) = match self.question_types(business_type, 2, lqt).await {
            Ok(types) if !types.is_empty() => {
                let chosen = types
                    .iter()
                    .find(|t| t.is_subjective == is_subjective)
                    .unwrap_or(&types[0]);
                (
                    chosen.id.clone(),
                    chosen
                        .subject_id
                        .clone()
                        .unwrap_or_else(|| chosen.id.clone()),
                )
            }
            _ => ("0".to_owned(), "0".to_owned()),
        };

        let mut body = json!({
            "typeId": business_type.id(),
            "parentId": json_id_value(&parent_catalog_id),
            "questionTypeId": json_id_value(&qt_id),
            "kindId": "2",
        });
        if let Some(lqt_val) = lqt {
            body["legalQuestionType"] = json!(lqt_val);
        }

        let raw_items: Vec<Value> =
            post_main_opt(self.client, "/api/p3/question/list/appCatalog", &body)
                .await?
                .unwrap_or_default();

        let mut grouped: BTreeMap<String, Vec<PastExamPaperItem>> = BTreeMap::new();
        for item in &raw_items {
            let paper_id = val_str(item, &["id", "paperId", "catalogId"]).unwrap_or_default();
            let title =
                val_str(item, &["content", "title", "name", "paperName"]).unwrap_or_default();
            let year = val_str(item, &["year", "examYear"])
                .or_else(|| extract_year_from_title(&title))
                .unwrap_or_else(|| "历年真题".to_owned());
            let total_count =
                val_u64(item, &["count", "totalCount", "questionCount"]).unwrap_or(0) as u32;
            let done_count =
                val_u64(item, &["schedule", "doneCount", "finishCount"]).unwrap_or(0) as u32;
            let score = val_f32(item, &["score", "accuracy"]);
            let subject_name = val_str(item, &["subjectName", "catalogName"]);

            let item_qt_id = val_str(item, &["questionTypeId"]).or_else(|| Some(qt_id.clone()));

            grouped
                .entry(year.clone())
                .or_default()
                .push(PastExamPaperItem {
                    paper_id,
                    question_type_id: item_qt_id,
                    title,
                    year: Some(year),
                    subject_name,
                    is_subjective,
                    total_count,
                    done_count,
                    score,
                });
        }

        // Sort years descending (newest first).
        let mut groups: Vec<PastExamYearGroup> = grouped
            .into_iter()
            .rev()
            .map(|(year, papers)| PastExamYearGroup { year, papers })
            .collect();
        groups.sort_by(|a, b| b.year.cmp(&a.year));
        Ok(groups)
    }

    /// Fetches Fakao subjective Selected Cases (`kindId = 6`) in comprehensive or breakdown mode.
    pub async fn selected_cases(
        &self,
        mode: SelectedCaseMode,
        parent_id: Option<&str>,
    ) -> QingMeiResult<Vec<SelectedCaseCatalogItem>> {
        let mode_keyword = match mode {
            SelectedCaseMode::Comprehensive => "综合",
            SelectedCaseMode::Breakdown => "拆解",
        };
        let fallback_catalog = match mode {
            SelectedCaseMode::Comprehensive => ("708", "273"),
            SelectedCaseMode::Breakdown => ("709", "274"),
        };

        let (qt_id, resolved_parent) = if let Some(pid) = parent_id.filter(|s| !s.is_empty()) {
            (fallback_catalog.0.to_owned(), pid.to_owned())
        } else {
            let types = self
                .question_types(BusinessType::Fakao, 6, Some(1))
                .await
                .unwrap_or_default();
            if let Some(found) = types.iter().find(|t| t.name.contains(mode_keyword)) {
                (
                    found.id.clone(),
                    found
                        .subject_id
                        .clone()
                        .unwrap_or_else(|| fallback_catalog.1.to_owned()),
                )
            } else {
                (fallback_catalog.0.to_owned(), fallback_catalog.1.to_owned())
            }
        };

        let tmp = Utc::now().timestamp_millis().to_string();
        let raw_items: Vec<Value> = if is_authenticated(self.client) {
            let uid = current_user_id(self.client).unwrap_or_default();
            self.client
                .get_main(
                    "/api/office/question/list/selectCatalogByParentIdUserV2",
                    &[
                        ("userId", uid),
                        ("parentId", resolved_parent.clone()),
                        ("questionTypeId", qt_id.clone()),
                        ("kindId", "6".to_owned()),
                        ("typeId", BusinessType::Fakao.id().to_string()),
                        ("tmp", tmp),
                    ],
                )
                .await?
        } else {
            self.client
                .get_cdn(
                    "/api/office/question/list/selectCatalogByParentIdV2",
                    &[("parentId", resolved_parent.clone()), ("tmp", tmp)],
                )
                .await?
        };

        Ok(raw_items
            .iter()
            .map(|item| {
                parse_selected_case_node(
                    item,
                    Some(resolved_parent.clone()),
                    Some(qt_id.clone()),
                    mode,
                )
            })
            .collect())
    }

    /// Fetches Smart Group Volume filter options (`GET /api/intelligentTestPaper/getFilterCondition/{businessTypeId}`).
    pub async fn smart_volume_filters(
        &self,
        business_type: BusinessType,
    ) -> QingMeiResult<SmartVolumeFilterOptions> {
        let path = format!(
            "/api/intelligentTestPaper/getFilterCondition/{}",
            business_type.id()
        );
        let raw: Value = get_main_opt(self.client, &path, &[])
            .await?
            .unwrap_or(Value::Null);

        let mut subjects = Vec::new();
        let mut years = Vec::new();
        let mut question_types = Vec::new();
        let mut difficulties = Vec::new();

        if let Some(arr) = raw.get("typeDto").and_then(Value::as_array) {
            for entry in arr {
                if let Some(id) = val_str(entry, &["testPaperType", "id", "code"]) {
                    let label = val_str(entry, &["name", "testPaperTypeName", "title"])
                        .unwrap_or_else(|| id.clone());
                    question_types.push(SmartVolumeFilterOption { id, label });
                }
                if let Some(vols) = entry.get("volumeTypeDtoList").and_then(Value::as_array) {
                    for vol in vols {
                        if let Some(id) = val_str(vol, &["volumeType", "id", "code"]) {
                            let label = val_str(vol, &["volumeTypeName", "name", "label"])
                                .unwrap_or_else(|| id.clone());
                            if !difficulties
                                .iter()
                                .any(|d: &SmartVolumeFilterOption| d.id == id)
                            {
                                difficulties.push(SmartVolumeFilterOption { id, label });
                            }
                        }
                    }
                }
            }
        }

        if let Some(arr) = raw.get("subjects").and_then(Value::as_array) {
            for s in arr {
                if let Some(id) = val_str(s, &["id", "catalogId", "subjectCode"]) {
                    let label =
                        val_str(s, &["name", "label", "title"]).unwrap_or_else(|| id.clone());
                    subjects.push(SmartVolumeFilterOption { id, label });
                }
            }
        }
        if let Some(arr) = raw.get("years").and_then(Value::as_array) {
            for y in arr {
                let id = match y {
                    Value::String(s) => s.clone(),
                    Value::Number(n) => n.to_string(),
                    Value::Object(_) => val_str(y, &["id", "year", "value"]).unwrap_or_default(),
                    _ => String::new(),
                };
                if !id.is_empty() {
                    let label = val_str(y, &["label", "name"]).unwrap_or_else(|| id.clone());
                    years.push(SmartVolumeFilterOption { id, label });
                }
            }
        }

        if subjects.is_empty() {
            if let Ok(vols) = self.smart_volumes(business_type).await {
                for v in vols {
                    if !v.id.is_empty() && !v.title.is_empty() {
                        subjects.push(SmartVolumeFilterOption {
                            id: v.id,
                            label: v.title,
                        });
                    }
                }
            }
        }

        Ok(SmartVolumeFilterOptions {
            subjects,
            years,
            question_types,
            difficulties,
        })
    }

    /// Lists generated smart group volumes (`GET /api/question/catalog/listSmartGroupVolumesCatalog`).
    pub async fn smart_volumes(
        &self,
        business_type: BusinessType,
    ) -> QingMeiResult<Vec<SmartVolumeCatalogItem>> {
        let raw: Value = get_main_opt(
            self.client,
            "/api/question/catalog/listSmartGroupVolumesCatalog",
            &[("businessTypeId", business_type.id().to_string())],
        )
        .await?
        .unwrap_or(Value::Array(Vec::new()));

        let items = raw
            .as_array()
            .or_else(|| raw.get("records").and_then(Value::as_array))
            .or_else(|| raw.get("list").and_then(Value::as_array))
            .cloned()
            .unwrap_or_default();

        Ok(items
            .iter()
            .map(|v| SmartVolumeCatalogItem {
                id: val_str(v, &["catalogId", "id", "subjectCode"]).unwrap_or_default(),
                title: val_str(v, &["name", "title", "catalogName"]).unwrap_or_default(),
                total_count: val_u64(v, &["count", "totalCount", "questionCount"]).unwrap_or(0)
                    as u32,
                done_count: val_u64(v, &["doneCount", "schedule"]).unwrap_or(0) as u32,
                accuracy: val_f32(v, &["accuracy"]),
                created_at: val_str(v, &["createdAt", "createTime"]),
            })
            .collect())
    }

    /// Creates a new smart group volume paper (`POST /api/intelligentTestPaper/getAiQuestionList`).
    pub async fn generate_smart_volume(
        &self,
        request: &SmartVolumeRequest,
    ) -> QingMeiResult<SmartVolumeCatalogItem> {
        let body = json!({
            "businessTypeId": request.business_type.id(),
            "code": 9,
            "catalogIds": request.subject_ids,
            "subjectCodeList": request.subject_ids,
            "catalogList": request.subject_ids,
            "years": request.years,
            "questionTypeIds": request.question_type_ids,
            "testPaperType": request.question_type_ids.first().cloned(),
            "volumeType": request.difficulty,
            "difficulty": request.difficulty,
            "count": request.question_count.max(1),
            "questionNum": request.question_count.max(1),
            "excludeDone": request.exclude_done,
            "isKnowledgePointsRepeat": true,
        });

        let raw: Value = self
            .client
            .post_main("/api/intelligentTestPaper/getAiQuestionList", &body)
            .await?;

        let q_len = raw
            .get("questions")
            .and_then(Value::as_array)
            .map(|a| a.len() as u32)
            .unwrap_or(request.question_count);

        Ok(SmartVolumeCatalogItem {
            id: val_str(&raw, &["id", "catalogId", "paperId"]).unwrap_or_default(),
            title: val_str(&raw, &["catalogName", "title", "name"])
                .unwrap_or_else(|| "智能组卷".to_owned()),
            total_count: val_u64(&raw, &["totalCount", "count"])
                .map(|n| n as u32)
                .unwrap_or(q_len),
            done_count: val_u64(&raw, &["doneCount", "skip"]).unwrap_or(0) as u32,
            accuracy: val_f32(&raw, &["accuracy"]),
            created_at: val_str(&raw, &["createdAt", "createTime"]),
        })
    }

    /// Fetches question search syntax hint copywriting (`POST /api/question/copywriting/select`).
    pub async fn search_copywriting(&self, business_type: BusinessType) -> QingMeiResult<String> {
        let raw: Value = post_main_opt(
            self.client,
            "/api/question/copywriting/select",
            &json!({
                "businessTypeId": business_type.id(),
                "platform": "zhuma"
            }),
        )
        .await?
        .unwrap_or(Value::Null);
        Ok(val_str(&raw, &["content", "copywriting", "text"]).unwrap_or_default())
    }

    /// Searches questions by keyword or official question number
    /// (`selectQuestionByLike` / `selectQuestionByIds`).
    pub async fn search_questions(
        &self,
        request: &QuestionSearchRequest,
    ) -> QingMeiResult<PageResult<QuestionSearchItem>> {
        let page_num = request.page_num.max(1);
        let page_size = if request.page_size == 0 {
            10
        } else {
            request.page_size
        };

        let raw: Value = if !request.question_ids.is_empty() {
            self.client
                .post_main(
                    "/api/question/bank/selectQuestionByIds",
                    &json!({ "ids": request.question_ids }),
                )
                .await?
        } else {
            self.client
                .post_main(
                    "/api/question/bank/selectQuestionByLike",
                    &json!({
                        "businessTypeId": request.business_type.id(),
                        "pageFlag": true,
                        "pageSize": page_size,
                        "pageNum": page_num,
                        "word": request.keyword
                    }),
                )
                .await?
        };

        let list = raw
            .get("questions")
            .and_then(Value::as_array)
            .or_else(|| raw.get("records").and_then(Value::as_array))
            .or_else(|| raw.as_array())
            .cloned()
            .unwrap_or_default();

        let records: Vec<QuestionSearchItem> = list
            .iter()
            .map(|q| {
                let kind = parse_question_kind(val_str(q, &["kind", "questionType"]).as_deref());
                let video_id = val_str(q, &["qcloudFileId", "videoId"]);
                QuestionSearchItem {
                    question_id: val_str(q, &["id", "questionId"]).unwrap_or_default(),
                    question_no: val_str(q, &["questionNo", "snText", "code", "serialNumber"]),
                    kind,
                    stem_snippet_html: val_str(q, &["searchValue", "question", "stem", "content"])
                        .unwrap_or_default(),
                    subject_name: val_str(q, &["subjectName", "tagName", "catalogName"]),
                    year: val_str(q, &["year", "examYear"]),
                    source_name: val_str(q, &["source", "sourceName", "paperName", "snText"]),
                    has_video_analysis: video_id.is_some(),
                }
            })
            .collect();

        let total = val_u64(&raw, &["totality", "total"]).unwrap_or(records.len() as u64);
        let has_more = (u64::from(page_num) * u64::from(page_size)) < total;

        Ok(PageResult {
            records,
            total,
            page_num,
            page_size,
            has_more,
        })
    }

    /// Clears practice progress records for the requested catalog scope
    /// (`POST /api/question/answer/record/delete`).
    pub async fn clear_records(&self, request: &ClearRecordRequest) -> QingMeiResult<()> {
        let clean_up_type = match request.scope {
            ClearRecordScope::Objective1 | ClearRecordScope::Objective2 => "0",
            ClearRecordScope::Subjective => "1",
            ClearRecordScope::Suji => "2",
        };
        let parent_ids: Vec<Value> = request
            .catalog_ids
            .iter()
            .map(|id| json_id_value(id))
            .collect();

        let body = json!({
            "cleanUpType": clean_up_type,
            "parentIds": parent_ids,
            "businessTypeId": request.business_type.id(),
            "clearAll": request.clear_all,
        });
        post_main_unit(self.client, "/api/question/answer/record/delete", &body).await
    }
}

pub(crate) fn parse_question_kind(raw: Option<&str>) -> QuestionKind {
    match raw.unwrap_or("").trim() {
        "01" | "1" | "single" | "singleChoice" => QuestionKind::SingleChoice,
        "02" | "2" | "multi" | "multiChoice" => QuestionKind::MultiChoice,
        "03" | "3" | "indefinite" | "indefiniteChoice" => QuestionKind::IndefiniteChoice,
        "04" | "4" | "subjective" => QuestionKind::Subjective,
        "05" | "5" | "case" | "caseAnalysis" => QuestionKind::CaseAnalysis,
        _ => QuestionKind::Unknown,
    }
}

fn parse_catalog_node(
    v: &Value,
    parent_id: Option<String>,
    default_qt_id: Option<String>,
    level: u32,
) -> CatalogNode {
    let id = val_str(v, &["id", "catalogId"]).unwrap_or_default();
    let question_type_id = val_str(v, &["questionTypeId"]).or(default_qt_id);
    let name = val_str(v, &["content", "name", "title", "catalogName"]).unwrap_or_default();
    let total_count = val_u64(v, &["count", "totalCount"]).unwrap_or(0) as u32;
    let done_count = val_u64(v, &["schedule", "doneCount", "graspNum"]).unwrap_or(0) as u32;
    let correct_count = val_u64(v, &["correctNum", "correctCount"]).unwrap_or(0) as u32;
    let mastery_rate = val_f32(v, &["proficiency", "accuracy"]).unwrap_or_else(|| {
        if done_count > 0 {
            (correct_count as f32 / done_count as f32) * 100.0
        } else {
            0.0
        }
    });

    let children: Vec<CatalogNode> = v
        .get("children")
        .and_then(Value::as_array)
        .map(|arr| {
            arr.iter()
                .map(|child| {
                    parse_catalog_node(
                        child,
                        Some(id.clone()),
                        question_type_id.clone(),
                        level + 1,
                    )
                })
                .collect()
        })
        .unwrap_or_default();
    let has_children = !children.is_empty()
        || v.get("hasChildren")
            .and_then(Value::as_bool)
            .unwrap_or(false)
        || v.get("subStatus").and_then(Value::as_str) == Some("1")
        || (level == 0 && total_count > 0 && v.get("answerType").is_some());

    CatalogNode {
        id,
        parent_id,
        question_type_id,
        name,
        level,
        total_count,
        done_count,
        correct_count,
        mastery_rate,
        has_children,
        children,
    }
}

fn parse_selected_case_node(
    v: &Value,
    parent_id: Option<String>,
    default_qt_id: Option<String>,
    mode: SelectedCaseMode,
) -> SelectedCaseCatalogItem {
    let id = val_str(v, &["id", "catalogId"]).unwrap_or_default();
    let question_type_id = val_str(v, &["questionTypeId"]).or(default_qt_id);
    let title = val_str(v, &["content", "title", "name", "catalogName"]).unwrap_or_default();
    let total_count = val_u64(v, &["count", "totalCount"]).unwrap_or(0) as u32;
    let done_count = val_u64(v, &["schedule", "doneCount"]).unwrap_or(0) as u32;
    let children = v
        .get("children")
        .and_then(Value::as_array)
        .map(|arr| {
            arr.iter()
                .map(|c| {
                    parse_selected_case_node(
                        c,
                        Some(id.clone()),
                        question_type_id.clone(),
                        mode,
                    )
                })
                .collect()
        })
        .unwrap_or_default();

    SelectedCaseCatalogItem {
        id,
        parent_id,
        question_type_id,
        title,
        mode,
        total_count,
        done_count,
        children,
    }
}

fn extract_year_from_title(title: &str) -> Option<String> {
    let bytes = title.as_bytes();
    for w in bytes.windows(4) {
        if w.iter().all(u8::is_ascii_digit) {
            if let Ok(s) = std::str::from_utf8(w) {
                if s.starts_with("19") || s.starts_with("20") {
                    return Some(s.to_owned());
                }
            }
        }
    }
    None
}

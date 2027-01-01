use std::collections::BTreeMap;

use chrono::Utc;
use serde::Deserialize;
use serde_json::{json, Value};
use qingmei_shared::{
    BusinessType, CatalogMode, CatalogNode, ClearRecordRequest, ClearRecordScope,
    DataReportChapterDetail, DataReportChapterItem, DataReportChapterTab, DataReportMasteryItem,
    DataReportOverview, DataReportPeriod, DataReportPeriodStats, DataReportProficiencyItem,
    DataReportTopCatalogItem, DataReportUserSummary, PageResult, PastExamPaperItem,
    PastExamYearGroup, QuestionBankLobby, QuestionBankTab, QuestionKind, QuestionSearchItem,
    QuestionSearchRequest, QuestionTypeItem, SelectedCaseCatalogItem, SelectedCaseMode,
    SmartVolumeCatalogItem, SmartVolumeFilterOption, SmartVolumeFilterOptions, SmartVolumeRequest,
};

use crate::api::{
    current_user_id, get_main_opt, is_authenticated, json_id_value, post_main_opt, post_main_unit,
    val_f32, val_str, val_u64,
};
use crate::client::QingMeiClient;
use crate::error::{QingMeiError, QingMeiResult};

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
        self.catalog_tree_full(business_type, subject_id, parent_id, mode, false)
            .await
    }

    /// Fetches the catalog tree with explicit `question_type_id`, optional `parent_id`, and
    /// `is_subjective` routing (`104 && !is_subjective && KnowledgeNetwork` -> objective V2;
    /// Fakao subjective & Fashuo -> `selectCatalogByParentIdUserV2` / `selectCatalogByParentIdV2`).
    pub async fn catalog_tree_full(
        &self,
        business_type: BusinessType,
        question_type_id: &str,
        parent_id: Option<&str>,
        mode: CatalogMode,
        is_subjective: bool,
    ) -> QingMeiResult<Vec<CatalogNode>> {
        let mut resolved_subjective = is_subjective;
        let target_parent = if let Some(pid) = parent_id.filter(|s| !s.trim().is_empty()) {
            pid.trim().to_owned()
        } else {
            // `questionTypeV2` returns distinct `id` (`questionTypeId`) and `catalogId` (root `parentId`).
            let lqt = if business_type == BusinessType::Fakao {
                Some(if resolved_subjective { 1 } else { 0 })
            } else {
                None
            };
            let mut root_catalog: Option<String> = None;
            if let Ok(types) = self.question_types(business_type, 1, lqt).await {
                if let Some(found) = types.iter().find(|t| t.id == question_type_id) {
                    resolved_subjective = resolved_subjective || found.is_subjective;
                    root_catalog = found.subject_id.clone();
                }
            }
            // If Fakao caller didn't set `is_subjective` explicitly, check subjective types as well.
            if root_catalog.is_none() && business_type == BusinessType::Fakao && !resolved_subjective
            {
                if let Ok(subj_types) = self.question_types(business_type, 1, Some(1)).await {
                    if let Some(found) = subj_types.iter().find(|t| t.id == question_type_id) {
                        resolved_subjective = true;
                        root_catalog = found.subject_id.clone();
                    }
                }
            }
            root_catalog.unwrap_or_else(|| question_type_id.to_owned())
        };

        let use_fakao_objective_v2 = business_type == BusinessType::Fakao
            && !resolved_subjective
            && mode == CatalogMode::KnowledgeNetwork;
        let tmp = Utc::now().timestamp_millis().to_string();

        let raw_list: Vec<Value> = if is_authenticated(self.client) {
            let uid = current_user_id(self.client).unwrap_or_default();
            if use_fakao_objective_v2 {
                self.client
                    .get_main(
                        "/api/office/question/catalog/listCatalogByParentIdWithUserInfo",
                        &[
                            ("userId", uid),
                            ("parentId", target_parent.clone()),
                            ("questionTypeId", question_type_id.to_owned()),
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
                            ("questionTypeId", question_type_id.to_owned()),
                            ("kindId", "1".to_owned()),
                            ("typeId", business_type.id().to_string()),
                            ("tmp", tmp),
                        ],
                    )
                    .await?
            }
        } else if use_fakao_objective_v2 {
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
        let qt_opt = if question_type_id.is_empty() {
            None
        } else {
            Some(question_type_id.to_owned())
        };
        Ok(raw_list
            .iter()
            .map(|v| parse_catalog_node(v, parent_opt.clone(), qt_opt.clone(), 0))
            .collect())
    }

    /// Fetches past exam papers grouped by year (`POST /api/p3/question/list/appCatalog`).
    ///
    /// Upstream `appCatalog` returns two-level year containers (`{ id, content, subList: [...] }`)
    /// where playable volume papers reside inside `subList`.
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

        // Prefer upstream `/api/office/question/list/questionType` (kindId=2), falling back to `questionTypeV2`.
        let mut tab_types: Vec<QuestionTypeItem> = Vec::new();
        if let Ok(Some(raw_tabs)) = post_main_opt::<Value>(
            self.client,
            "/api/office/question/list/questionType",
            &json!({
                "businessType": business_type.id(),
                "parentTypeId": Value::Null,
                "kindId": 2,
            }),
        )
        .await
        {
            if let Some(arr) = raw_tabs.as_array() {
                for v in arr {
                    let id = val_str(v, &["id"]).unwrap_or_default();
                    let name = val_str(v, &["name", "title"]).unwrap_or_default();
                    if !id.is_empty() {
                        let subj = name.contains("主观")
                            || val_u64(v, &["legalQuestionType"]) == Some(1);
                        tab_types.push(QuestionTypeItem {
                            id,
                            name,
                            kind_id: Some(2),
                            subject_id: val_str(v, &["catalogId"]),
                            is_subjective: subj,
                            ..QuestionTypeItem::default()
                        });
                    }
                }
            }
        }
        if tab_types.is_empty() {
            tab_types = self
                .question_types(business_type, 2, lqt)
                .await
                .unwrap_or_default();
        }

        let (qt_id, parent_catalog_id) = if !tab_types.is_empty() {
            let chosen = tab_types
                .iter()
                .find(|t| t.is_subjective == is_subjective)
                .unwrap_or(&tab_types[0]);
            (
                chosen.id.clone(),
                chosen
                    .subject_id
                    .clone()
                    .unwrap_or_else(|| chosen.id.clone()),
            )
        } else {
            ("0".to_owned(), "0".to_owned())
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
            let parent_title =
                val_str(item, &["content", "title", "name", "paperName"]).unwrap_or_default();
            let parent_year = val_str(item, &["year", "examYear"])
                .or_else(|| extract_year_from_title(&parent_title))
                .or_else(|| {
                    if !parent_title.is_empty() {
                        Some(parent_title.clone())
                    } else {
                        None
                    }
                })
                .unwrap_or_else(|| "历年真题".to_owned());

            let sub_list = item
                .get("subList")
                .and_then(Value::as_array)
                .filter(|arr| !arr.is_empty());

            if let Some(subs) = sub_list {
                for sub in subs {
                    let paper_id =
                        val_str(sub, &["id", "paperId", "catalogId"]).unwrap_or_default();
                    if paper_id.is_empty() {
                        continue;
                    }
                    let sub_title = val_str(sub, &["content", "title", "name", "paperName"])
                        .unwrap_or_default();
                    let title = if sub_title.is_empty() {
                        parent_title.clone()
                    } else if parent_year.chars().all(|c| c.is_ascii_digit())
                        && !sub_title.contains(&parent_year)
                    {
                        format!("{parent_year}年 {sub_title}")
                    } else {
                        sub_title
                    };
                    let total_count =
                        val_u64(sub, &["count", "totalCount", "questionCount"]).unwrap_or(0) as u32;
                    let done_count =
                        val_u64(sub, &["schedule", "doneCount", "finishCount"]).unwrap_or(0) as u32;
                    let score = val_f32(sub, &["score", "accuracy"]);
                    let subject_name = val_str(sub, &["subjectName", "catalogName"])
                        .or_else(|| Some(parent_title.clone()).filter(|s| !s.is_empty()));
                    let item_qt_id = val_str(sub, &["questionTypeId"])
                        .or_else(|| val_str(item, &["questionTypeId"]))
                        .or_else(|| Some(qt_id.clone()));
                    let item_subj = is_subjective || title.contains("主观");

                    grouped
                        .entry(parent_year.clone())
                        .or_default()
                        .push(PastExamPaperItem {
                            paper_id,
                            question_type_id: item_qt_id,
                            title,
                            year: Some(parent_year.clone()),
                            subject_name,
                            is_subjective: item_subj,
                            total_count,
                            done_count,
                            score,
                        });
                }
            } else {
                let paper_id =
                    val_str(item, &["id", "paperId", "catalogId"]).unwrap_or_default();
                let total_count =
                    val_u64(item, &["count", "totalCount", "questionCount"]).unwrap_or(0) as u32;
                let done_count =
                    val_u64(item, &["schedule", "doneCount", "finishCount"]).unwrap_or(0) as u32;
                let score = val_f32(item, &["score", "accuracy"]);
                let subject_name = val_str(item, &["subjectName", "catalogName"]);
                let item_qt_id =
                    val_str(item, &["questionTypeId"]).or_else(|| Some(qt_id.clone()));

                grouped
                    .entry(parent_year.clone())
                    .or_default()
                    .push(PastExamPaperItem {
                        paper_id,
                        question_type_id: item_qt_id,
                        title: parent_title,
                        year: Some(parent_year),
                        subject_name,
                        is_subjective,
                        total_count,
                        done_count,
                        score,
                    });
            }
        }

        // BTreeMap keys are ascending; `.rev()` already yields years descending (newest first).
        let groups: Vec<PastExamYearGroup> = grouped
            .into_iter()
            .rev()
            .map(|(year, papers)| PastExamYearGroup { year, papers })
            .collect();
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
                    let label =
                        val_str(entry, &["typeName", "name", "testPaperTypeName", "title"])
                            .unwrap_or_else(|| id.clone());
                    question_types.push(SmartVolumeFilterOption { id, label });
                }
                if let Some(vols) = entry.get("volumeTypeDtoList").and_then(Value::as_array) {
                    for vol in vols {
                        if let Some(id) = val_str(vol, &["volumeType", "id", "code"]) {
                            let label =
                                val_str(vol, &["volumeName", "volumeTypeName", "name", "label"])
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

    /// Lists selectable subject-chapter catalog tree for smart group volume generation
    /// (`GET /api/question/catalog/listSmartGroupVolumesCatalog`).
    pub async fn smart_volumes(
        &self,
        _business_type: BusinessType,
    ) -> QingMeiResult<Vec<SmartVolumeCatalogItem>> {
        let raw: Value = get_main_opt(
            self.client,
            "/api/question/catalog/listSmartGroupVolumesCatalog",
            &[],
        )
        .await?
        .unwrap_or(Value::Array(Vec::new()));

        let items = raw
            .as_array()
            .or_else(|| raw.get("records").and_then(Value::as_array))
            .or_else(|| raw.get("list").and_then(Value::as_array))
            .cloned()
            .unwrap_or_default();

        Ok(items.iter().map(parse_smart_volume_catalog_item).collect())
    }

    /// Generates a smart group volume paper and returns the full playable [`qingmei_shared::ExercisePaper`].
    ///
    /// Upstream splits smart volume generation into two endpoints:
    /// - Free drill (when `subject_ids` / catalogs are chosen without an explicit whole-paper `testPaperType`/`volumeType`):
    ///   `POST /api/question/v2/selectByCatalogId` (`code: 9` basic or `10` boost, `subjectCodeList`, `catalogList`, `questionNum`).
    /// - Full-volume AI mock paper (when `testPaperType`/`volumeType` is selected, or Fashuo):
    ///   `POST /api/intelligentTestPaper/getAiQuestionList` (`{ businessTypeId, testPaperType, volumeType }`).
    pub async fn generate_smart_volume_paper(
        &self,
        request: &SmartVolumeRequest,
    ) -> QingMeiResult<qingmei_shared::ExercisePaper> {
        let test_paper_type = request
            .question_type_ids
            .first()
            .map(|s| s.trim())
            .filter(|s| !s.is_empty());
        let volume_type = request
            .difficulty
            .as_deref()
            .map(str::trim)
            .filter(|s| !s.is_empty());

        let use_free_drill = request.business_type == BusinessType::Fakao
            && !request.subject_ids.is_empty()
            && test_paper_type.is_none()
            && volume_type.is_none();

        let (raw, fallback_id) = if use_free_drill {
            let mut subject_codes = Vec::new();
            let mut catalog_ids = Vec::new();
            for s in &request.subject_ids {
                let trimmed = s.trim();
                if !trimmed.is_empty() {
                    subject_codes.push(json_id_value(trimmed));
                    catalog_ids.push(json_id_value(trimmed));
                }
            }
            let body = json!({
                "code": 9,
                "businessTypeId": request.business_type.id(),
                "subjectCodeList": subject_codes,
                "catalogList": catalog_ids,
                "questionNum": request.question_count.max(1),
                "isKnowledgePointsRepeat": !request.exclude_done,
                "examinationFormat": "2",
            });
            let resp: Value = self
                .client
                .post_main("/api/question/v2/selectByCatalogId", &body)
                .await?;
            (
                resp,
                request
                    .subject_ids
                    .first()
                    .cloned()
                    .unwrap_or_else(|| "smart-volume".to_owned()),
            )
        } else {
            let mut body = json!({
                "businessTypeId": request.business_type.id(),
            });
            if let Some(tpt) = test_paper_type {
                body["testPaperType"] = json_id_value(tpt);
            }
            if let Some(vt) = volume_type {
                body["volumeType"] = json_id_value(vt);
            }
            let resp: Value = self
                .client
                .post_main("/api/intelligentTestPaper/getAiQuestionList", &body)
                .await?;
            (resp, "smart-volume".to_owned())
        };

        let mut paper = crate::api::exercise::parse_exercise_paper(
            &raw,
            request.business_type,
            &fallback_id,
        );
        if paper.title.is_empty() {
            paper.title = "智能组卷".to_owned();
        }
        Ok(paper)
    }

    /// Creates a new smart group volume paper and returns its metadata summary.
    pub async fn generate_smart_volume(
        &self,
        request: &SmartVolumeRequest,
    ) -> QingMeiResult<SmartVolumeCatalogItem> {
        let paper = self.generate_smart_volume_paper(request).await?;
        let id = paper
            .record_id
            .clone()
            .filter(|s| !s.is_empty())
            .unwrap_or_else(|| paper.paper_id.clone());
        Ok(SmartVolumeCatalogItem {
            id,
            title: paper.title,
            total_count: paper.total_count.max(paper.questions.len() as u32),
            done_count: 0,
            accuracy: None,
            created_at: None,
            subject_code: None,
            children: Vec::new(),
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
    ///
    /// Upstream `cleanUpType` semantics: `"0"` = knowledge-point catalog, `"1"` = paper, `"2"` = after-class.
    pub async fn clear_records(&self, request: &ClearRecordRequest) -> QingMeiResult<()> {
        let (kind_id, lqt) = match (request.business_type, request.scope) {
            (BusinessType::Fakao, ClearRecordScope::Objective1)
            | (BusinessType::Fakao, ClearRecordScope::Objective2) => (1, Some(0)),
            (BusinessType::Fakao, ClearRecordScope::Subjective) => (1, Some(1)),
            (BusinessType::Fakao, ClearRecordScope::Suji) => (3, None),
            (BusinessType::Fashuo, ClearRecordScope::Suji) => (4, None),
            (BusinessType::Fashuo, _) => (1, None),
        };

        let mut resolved_qt_id: Option<String> = None;
        let mut resolved_parent_ids: Vec<String> = request.catalog_ids.clone();

        if let Ok(types) = self
            .question_types(request.business_type, kind_id, lqt)
            .await
        {
            let chosen = match request.scope {
                ClearRecordScope::Objective2 => types
                    .iter()
                    .find(|t| t.name.contains("卷二") || t.name.contains("客观二"))
                    .or_else(|| types.get(1))
                    .or_else(|| types.first()),
                ClearRecordScope::Subjective => types
                    .iter()
                    .find(|t| t.is_subjective || t.name.contains("主观"))
                    .or_else(|| types.first()),
                _ => types.first(),
            };
            if let Some(t) = chosen {
                resolved_qt_id = Some(t.id.clone());
                if request.clear_all && resolved_parent_ids.is_empty() {
                    if let Ok(nodes) = self
                        .catalog_tree_full(
                            request.business_type,
                            &t.id,
                            t.subject_id.as_deref(),
                            CatalogMode::KnowledgeNetwork,
                            t.is_subjective,
                        )
                        .await
                    {
                        resolved_parent_ids = nodes
                            .into_iter()
                            .map(|n| n.id)
                            .filter(|id| !id.is_empty())
                            .collect();
                    }
                    if resolved_parent_ids.is_empty() {
                        if let Some(cat_id) = t.subject_id.clone() {
                            resolved_parent_ids.push(cat_id);
                        }
                    }
                }
            }
        }

        self.clear_records_full(
            request.business_type,
            "0",
            &resolved_parent_ids,
            resolved_qt_id.as_deref(),
            &[],
        )
        .await
    }

    /// Clears practice records using exact upstream `cleanUpType` (`"0"` knowledge, `"1"` paper, `"2"` after-class).
    pub async fn clear_records_full(
        &self,
        business_type: BusinessType,
        clean_up_type: &str,
        parent_ids: &[String],
        question_type_id: Option<&str>,
        after_class_exercises_ids: &[String],
    ) -> QingMeiResult<()> {
        let uid = current_user_id(self.client).unwrap_or_default();
        let ids_json: Vec<Value> = parent_ids.iter().map(|id| json_id_value(id)).collect();
        let is_homework = clean_up_type == "2";

        let mut body = json!({
            "cleanUpType": clean_up_type,
            "parentIds": ids_json,
            "userId": uid,
            "businessTypeId": business_type.id().to_string(),
            "includeSingleJudgeQuestions": true,
            "isHomeworkVersion": is_homework,
        });
        if let Some(qt) = question_type_id.filter(|s| !s.trim().is_empty()) {
            body["questionTypeId"] = json_id_value(qt);
        }
        if is_homework && !after_class_exercises_ids.is_empty() {
            let ac_ids: Vec<Value> = after_class_exercises_ids
                .iter()
                .map(|id| json_id_value(id))
                .collect();
            body["afterClassExercisesIds"] = Value::Array(ac_ids);
        }
        post_main_unit(self.client, "/api/question/answer/record/delete", &body).await
    }

    /// Fetches the complete Practice Data Report overview (`chunk.DataReport`):
    /// - `POST /api/office/question/answer/record/graspingOrder`
    /// - `POST /api/objective/question/statistics/report/indexImpAnswerStatistics` (104) / `/api/office/question/answer/indexImpAnswerStatistics` (90)
    /// - `POST /api/objective/question/statistics/report/selectCatalogStatistics` (104) / `/api/office/question/selectCatalogStatisticsByParentId` (90)
    /// - `POST /api/objective/question/statistics/report/graspingState` (104) / `/api/office/question/answer/record/graspingState` (90)
    /// - `POST /api/objective/question/statistics/report/selectTopThreeCatalog` (104) / `/api/question/selectTopThreeCatalogByParentId` (90)
    /// - `POST /api/office/question/list/questionType` (`kindId=1, answerType=0`)
    pub async fn data_report_overview(
        &self,
        business_type: BusinessType,
        period: DataReportPeriod,
    ) -> QingMeiResult<DataReportOverview> {
        let is_fakao = business_type == BusinessType::Fakao;
        let base_body = json!({
            "businessTypeId": business_type.id(),
            "kindId": 1,
        });

        let answer_data_path = if is_fakao {
            "/api/objective/question/statistics/report/indexImpAnswerStatistics"
        } else {
            "/api/office/question/answer/indexImpAnswerStatistics"
        };
        let dwm_path = if is_fakao {
            "/api/objective/question/statistics/report/selectCatalogStatistics"
        } else {
            "/api/office/question/selectCatalogStatisticsByParentId"
        };
        let ranking_path = if is_fakao {
            "/api/objective/question/statistics/report/graspingState"
        } else {
            "/api/office/question/answer/record/graspingState"
        };
        let top3_path = if is_fakao {
            "/api/objective/question/statistics/report/selectTopThreeCatalog"
        } else {
            "/api/question/selectTopThreeCatalogByParentId"
        };

        let dwm_body = json!({
            "dateFlag": period.date_flag(),
            "businessTypeId": business_type.id(),
            "kindId": 1,
        });
        let top3_body = json!({
            "businessTypeId": business_type.id(),
            "kindId": 1,
            "questionTypeId": Value::Null,
            "parentId": Value::Null,
        });
        let tabs_body = json!({
            "businessType": business_type.id(),
            "parentTypeId": Value::Null,
            "kindId": 1,
            "answerType": 0,
        });

        let (user_res, answer_res, dwm_res, ranking_res, top3_res, tabs_res) = tokio::join!(
            post_main_opt::<Value>(
                self.client,
                "/api/office/question/answer/record/graspingOrder",
                &base_body
            ),
            post_main_opt::<Value>(self.client, answer_data_path, &base_body),
            post_main_opt::<Value>(self.client, dwm_path, &dwm_body),
            post_main_opt::<Value>(self.client, ranking_path, &base_body),
            post_main_opt::<Value>(self.client, top3_path, &top3_body),
            post_main_opt::<Value>(self.client, "/api/office/question/list/questionType", &tabs_body),
        );

        let user_raw = user_res?.unwrap_or(Value::Null);
        if let Err(QingMeiError::SessionExpired(msg)) = answer_res {
            return Err(QingMeiError::SessionExpired(msg));
        }
        if let Err(QingMeiError::SessionExpired(msg)) = dwm_res {
            return Err(QingMeiError::SessionExpired(msg));
        }
        if let Err(QingMeiError::SessionExpired(msg)) = ranking_res {
            return Err(QingMeiError::SessionExpired(msg));
        }
        if let Err(QingMeiError::SessionExpired(msg)) = top3_res {
            return Err(QingMeiError::SessionExpired(msg));
        }
        if let Err(QingMeiError::SessionExpired(msg)) = tabs_res {
            return Err(QingMeiError::SessionExpired(msg));
        }
        let answer_raw = answer_res.ok().flatten().unwrap_or(Value::Null);
        let dwm_raw = dwm_res.ok().flatten().unwrap_or(Value::Null);
        let ranking_raw = ranking_res.ok().flatten().unwrap_or(Value::Null);
        let top3_raw = top3_res.ok().flatten().unwrap_or(Value::Null);
        let tabs_raw = tabs_res.ok().flatten().unwrap_or(Value::Null);

        let user = DataReportUserSummary {
            user_name: val_str(&user_raw, &["userName", "nickname"]).unwrap_or_default(),
            avatar_url: val_str(&user_raw, &["headimgurl", "avatarUrl"]),
            joined_days: val_u64(&user_raw, &["intervalDayNum"]).unwrap_or(0) as u32,
            master_order: val_u64(&user_raw, &["masterOrder"]).unwrap_or(0),
            total_users: val_u64(&user_raw, &["allOrder"]).unwrap_or(0),
            study_days: val_u64(&user_raw, &["dayCount"]).unwrap_or(0) as u32,
            practice_count: val_u64(&user_raw, &["exCount"]).unwrap_or(0) as u32,
            total_duration_secs: val_u64(&user_raw, &["times"]).unwrap_or(0),
            total_answered: val_u64(&answer_raw, &["sumAnswerNum"]).unwrap_or(0),
            mastery_percent: normalize_report_percent(
                val_f32(&answer_raw, &["masteryDegreePercent", "masteryDegree"]).unwrap_or(0.0),
            ),
            accuracy_percent: normalize_report_percent(
                val_f32(&answer_raw, &["accuracy"]).unwrap_or(0.0),
            ),
            surpass_percent: normalize_report_percent(
                val_f32(&answer_raw, &["surpassPercent"])
                    .or_else(|| {
                        answer_raw
                            .get("titleHonour")
                            .and_then(|t| val_f32(t, &["surpassPercent"]))
                    })
                    .unwrap_or(0.0),
            ),
            title_name: answer_raw
                .get("titleHonour")
                .and_then(|t| val_str(t, &["name"])),
        };

        let period_stats = parse_data_report_period_stats(&dwm_raw, period);

        let mastery_top10 = ranking_raw
            .get("radarData")
            .and_then(Value::as_array)
            .or_else(|| ranking_raw.as_array())
            .map(|arr| {
                arr.iter()
                    .take(10)
                    .map(|item| DataReportMasteryItem {
                        catalog_name: val_str(item, &["catalogName", "content", "name"])
                            .unwrap_or_default(),
                        mastery_percent: normalize_report_percent(
                            val_f32(item, &["masteryDegree", "masteryDegreePercent"]).unwrap_or(0.0),
                        ),
                    })
                    .collect()
            })
            .unwrap_or_default();

        let distribution_top3 = parse_data_report_top_catalogs(&top3_raw);

        let chapter_tabs = tabs_raw
            .as_array()
            .or_else(|| tabs_raw.get("list").and_then(Value::as_array))
            .map(|arr| {
                arr.iter()
                    .filter_map(|item| {
                        let question_type_id = val_str(item, &["id"])?;
                        let catalog_id = val_str(item, &["catalogId"]).unwrap_or_else(|| question_type_id.clone());
                        let name = val_str(item, &["name", "catalogName"]).unwrap_or_default();
                        Some(DataReportChapterTab {
                            question_type_id,
                            catalog_id,
                            name,
                        })
                    })
                    .collect()
            })
            .unwrap_or_default();

        Ok(DataReportOverview {
            business_type,
            user,
            period_stats,
            mastery_top10,
            distribution_top3,
            chapter_tabs,
        })
    }

    /// Fetches chapter-level progress & mastery rows for a selected report tab
    /// (`selectStatisticsCatalogByParentId`).
    pub async fn data_report_chapters(
        &self,
        business_type: BusinessType,
        question_type_id: &str,
        parent_id: &str,
    ) -> QingMeiResult<Vec<DataReportChapterItem>> {
        let path = if business_type == BusinessType::Fakao {
            "/api/objective/question/statistics/report/selectStatisticsCatalogByParentId"
        } else {
            "/api/question/selectStatisticsCatalogByParentId"
        };
        let body = json!({
            "questionTypeId": json_id_value(question_type_id),
            "businessTypeId": business_type.id(),
            "parentId": json_id_value(parent_id),
            "kindId": 1,
        });
        let raw = post_main_opt::<Value>(self.client, path, &body)
            .await?
            .unwrap_or(Value::Array(Vec::new()));

        let arr = raw
            .as_array()
            .or_else(|| raw.get("list").and_then(Value::as_array))
            .cloned()
            .unwrap_or_default();

        Ok(arr
            .iter()
            .map(|item| {
                let honour = item.get("crmTitleHonour");
                DataReportChapterItem {
                    catalog_id: val_str(item, &["id", "catalogId"]).unwrap_or_default(),
                    question_type_id: val_str(item, &["questionTypeId"])
                        .unwrap_or_else(|| question_type_id.to_owned()),
                    title: val_str(item, &["content", "catalogName", "name"]).unwrap_or_default(),
                    total_answered: val_u64(item, &["sumAnswerNum"]).unwrap_or(0),
                    mastery_percent: normalize_report_percent(
                        val_f32(item, &["masteryDegree", "masteryDegreePercent"]).unwrap_or(0.0),
                    ),
                    accuracy_percent: normalize_report_percent(
                        val_f32(item, &["accuracy"]).unwrap_or(0.0),
                    ),
                    surpass_percent: normalize_report_percent(
                        honour
                            .and_then(|h| val_f32(h, &["surpassPercent"]))
                            .or_else(|| val_f32(item, &["surpassPercent"]))
                            .unwrap_or(0.0),
                    ),
                    title_name: honour.and_then(|h| val_str(h, &["name"])),
                }
            })
            .collect())
    }

    /// Fetches chapter drill-down report detail (`chunk.DataReportDetail`):
    /// `catalogImpAnswerStatistics` + `selectTopThreeCatalog` + `selectCatalogStatistics`.
    pub async fn data_report_chapter_detail(
        &self,
        business_type: BusinessType,
        catalog_id: &str,
        question_type_id: Option<&str>,
        period: DataReportPeriod,
    ) -> QingMeiResult<DataReportChapterDetail> {
        let is_fakao = business_type == BusinessType::Fakao;
        let detail_path = if is_fakao {
            "/api/objective/question/statistics/report/catalogImpAnswerStatistics"
        } else {
            "/api/office/question/answer/catalogImpAnswerStatistics"
        };
        let top3_path = if is_fakao {
            "/api/objective/question/statistics/report/selectTopThreeCatalog"
        } else {
            "/api/question/selectTopThreeCatalogByParentId"
        };
        let dwm_path = if is_fakao {
            "/api/objective/question/statistics/report/selectCatalogStatistics"
        } else {
            "/api/office/question/selectCatalogStatisticsByParentId"
        };

        let qt_val = question_type_id
            .filter(|s| !s.trim().is_empty())
            .map(json_id_value)
            .unwrap_or(Value::Null);

        let detail_body = json!({
            "businessTypeId": business_type.id(),
            "kindId": 1,
            "catalogId": json_id_value(catalog_id),
            "questionTypeId": qt_val,
        });
        let top3_body = json!({
            "businessTypeId": business_type.id(),
            "kindId": 1,
            "questionTypeId": qt_val,
            "parentId": json_id_value(catalog_id),
        });
        let dwm_body = json!({
            "dateFlag": period.date_flag(),
            "businessTypeId": business_type.id(),
            "parentId": json_id_value(catalog_id),
            "questionTypeId": qt_val,
            "kindId": 1,
        });

        let (detail_res, top3_res, dwm_res) = tokio::join!(
            post_main_opt::<Value>(self.client, detail_path, &detail_body),
            post_main_opt::<Value>(self.client, top3_path, &top3_body),
            post_main_opt::<Value>(self.client, dwm_path, &dwm_body),
        );

        let detail_raw = detail_res?.unwrap_or(Value::Null);
        let top3_raw = top3_res.ok().flatten().unwrap_or(Value::Null);
        let dwm_raw = dwm_res.ok().flatten().unwrap_or(Value::Null);
        let honour = detail_raw.get("crmTitleHonour");

        Ok(DataReportChapterDetail {
            business_type,
            catalog_id: catalog_id.to_owned(),
            question_type_id: question_type_id.unwrap_or_default().to_owned(),
            catalog_name: val_str(&detail_raw, &["catalogName", "content", "name"])
                .unwrap_or_default(),
            total_answered: val_u64(&detail_raw, &["sumAnswerNum"]).unwrap_or(0),
            mastery_percent: normalize_report_percent(
                val_f32(&detail_raw, &["masteryDegreePercent", "masteryDegree"]).unwrap_or(0.0),
            ),
            accuracy_percent: normalize_report_percent(
                val_f32(&detail_raw, &["accuracy"]).unwrap_or(0.0),
            ),
            surpass_percent: normalize_report_percent(
                honour
                    .and_then(|h| val_f32(h, &["surpassPercent"]))
                    .or_else(|| val_f32(&detail_raw, &["surpassPercent"]))
                    .unwrap_or(0.0),
            ),
            title_name: honour.and_then(|h| val_str(h, &["name"])),
            distribution_top3: parse_data_report_top_catalogs(&top3_raw),
            period_stats: parse_data_report_period_stats(&dwm_raw, period),
        })
    }
}

fn normalize_report_percent(raw: f32) -> f32 {
    if !raw.is_finite() || raw <= 0.0 {
        0.0
    } else if raw <= 1.0 {
        (raw * 100.0).clamp(0.0, 100.0)
    } else {
        raw.clamp(0.0, 100.0)
    }
}

fn parse_data_report_period_stats(raw: &Value, period: DataReportPeriod) -> DataReportPeriodStats {
    let proficiency_top3 = raw
        .get("crmQuestionCatalogs")
        .and_then(Value::as_array)
        .map(|arr| {
            arr.iter()
                .take(3)
                .map(|c| DataReportProficiencyItem {
                    catalog_id: val_str(c, &["id", "catalogId"]),
                    title: val_str(c, &["content", "catalogName", "name"]).unwrap_or_default(),
                    proficiency: val_u64(c, &["proficiency"]).unwrap_or(0).min(5) as u8,
                    done_count: val_u64(c, &["schedule", "doneCount"]).unwrap_or(0) as u32,
                    total_count: val_u64(c, &["count", "totalCount"]).unwrap_or(0) as u32,
                })
                .collect()
        })
        .unwrap_or_default();

    DataReportPeriodStats {
        period,
        total_answered: val_u64(raw, &["sumAnswerNum"]).unwrap_or(0),
        correct_count: val_u64(raw, &["correctNum"]).unwrap_or(0),
        wrong_count: val_u64(raw, &["falseNum", "faultNum"]).unwrap_or(0),
        accuracy_percent: normalize_report_percent(val_f32(raw, &["accuracy"]).unwrap_or(0.0)),
        proficiency_top3,
    }
}

fn parse_data_report_top_catalogs(raw: &Value) -> Vec<DataReportTopCatalogItem> {
    raw.as_array()
        .or_else(|| raw.get("list").and_then(Value::as_array))
        .map(|arr| {
            arr.iter()
                .take(5)
                .map(|item| DataReportTopCatalogItem {
                    catalog_id: val_str(item, &["id", "catalogId"]),
                    title: val_str(item, &["content", "catalogName", "name"]).unwrap_or_default(),
                    done_count: val_u64(item, &["schedule", "doneCount"]).unwrap_or(0) as u32,
                    total_count: val_u64(item, &["count", "totalCount"]).unwrap_or(0) as u32,
                })
                .collect()
        })
        .unwrap_or_default()
}

pub(crate) fn parse_question_kind(raw: Option<&str>) -> QuestionKind {
    match raw.unwrap_or("").trim() {
        "00" | "01" | "1" | "single" | "singleChoice" => QuestionKind::SingleChoice,
        "02" | "2" | "multi" | "multiChoice" => QuestionKind::MultiChoice,
        "03" | "3" | "indefinite" | "indefiniteChoice" => QuestionKind::IndefiniteChoice,
        "04" | "4" | "subjective" => QuestionKind::Subjective,
        "05" | "5" | "case" | "caseAnalysis" => QuestionKind::CaseAnalysis,
        _ => QuestionKind::Unknown,
    }
}

fn parse_smart_volume_catalog_item(v: &Value) -> SmartVolumeCatalogItem {
    let children = v
        .get("children")
        .and_then(Value::as_array)
        .map(|arr| arr.iter().map(parse_smart_volume_catalog_item).collect())
        .unwrap_or_default();
    let subject_code = val_str(v, &["subjectCode"]);
    let id = val_str(v, &["catalogId", "id"])
        .or_else(|| subject_code.clone())
        .unwrap_or_default();
    SmartVolumeCatalogItem {
        id,
        title: val_str(v, &["name", "title", "catalogName"]).unwrap_or_default(),
        total_count: val_u64(v, &["count", "totalCount", "questionCount"]).unwrap_or(0) as u32,
        done_count: val_u64(v, &["doneCount", "schedule"]).unwrap_or(0) as u32,
        accuracy: val_f32(v, &["accuracy"]),
        created_at: val_str(v, &["createdAt", "createTime"]),
        subject_code,
        children,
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
        || val_str(v, &["subStatus"]).as_deref() == Some("1")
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

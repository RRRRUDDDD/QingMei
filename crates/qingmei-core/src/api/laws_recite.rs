use chrono::Utc;
use qingmei_shared::{
    BusinessType, LawArticle, LawTreeNode, LawVersionInfo, ReciteCardItem, ReciteGraspStats,
    ReciteGraspStatus, ReciteSubjectGroup, SujiCardItem, SujiCatalogItem, SujiCompletionStats,
    SujiKeywordSegment, SujiLastPractice, SujiOverview, SujiQuestionSet, SujiSubmitRequest,
    SujiTestingCentre, UpdateReciteCardStatusRequest,
};
use serde::Deserialize;
use serde_json::{json, Value};

use crate::api::question_bank::QuestionBankApi;
use crate::api::{
    current_business_type, current_user_id, is_authenticated, json_id_value, post_main_opt,
    post_main_unit, run_bounded, val_bool, val_f32, val_str, val_u64,
};
use crate::client::QingMeiClient;
use crate::error::{QingMeiError, QingMeiResult};

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct RawLawTreeNode {
    #[serde(deserialize_with = "qingmei_shared::flex::de_flex_string")]
    id: String,
    #[serde(
        rename = "type",
        default,
        deserialize_with = "qingmei_shared::flex::de_flex_i32"
    )]
    node_type: i32,
    #[serde(default)]
    title: String,
    #[serde(default, deserialize_with = "qingmei_shared::flex::de_flex_opt_string")]
    parent_id: Option<String>,
    #[serde(default)]
    children: Vec<RawLawTreeNode>,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct RawLawDetailItem {
    #[serde(deserialize_with = "qingmei_shared::flex::de_flex_string")]
    id: String,
    #[serde(default, deserialize_with = "qingmei_shared::flex::de_flex_opt_string")]
    parent_id: Option<String>,
    #[serde(default, deserialize_with = "qingmei_shared::flex::de_flex_i32")]
    position: i32,
    #[serde(default)]
    title: String,
    #[serde(default)]
    content: String,
}

/// Electronic statutes (`lawVersion` / `laws/listV2` / `laws/infoV2`), 985 recite cards, and Suji recite.
pub struct LawsReciteApi<'a> {
    client: &'a QingMeiClient,
}

impl<'a> LawsReciteApi<'a> {
    pub(crate) fn new(client: &'a QingMeiClient) -> Self {
        Self { client }
    }

    /// Checks the remote electronic statutes version (`GET /api/office/laws/lawVersion`).
    pub async fn law_version(&self) -> QingMeiResult<LawVersionInfo> {
        let version: String = self
            .client
            .get_main("/api/office/laws/lawVersion", &[])
            .await?;
        Ok(LawVersionInfo {
            version,
            updated_at: None,
            total_laws: 0,
            total_articles: 0,
        })
    }

    /// Fetches the hierarchical electronic statute catalog tree from CDN (`GET /api/laws/listV2`).
    pub async fn fetch_law_tree(&self) -> QingMeiResult<Vec<LawTreeNode>> {
        let raw: Vec<RawLawTreeNode> = self.client.get_cdn("/api/laws/listV2", &[]).await?;
        Ok(raw.iter().map(|n| convert_law_tree_node(n, None)).collect())
    }

    /// Fetches full article text for a single law (`id=<lawId>`) or leaf (`curId=<leafId>`)
    /// from CDN (`GET /api/laws/infoV2`).
    pub async fn fetch_law_detail(
        &self,
        node_id: &str,
        is_leaf: bool,
        law_title: &str,
    ) -> QingMeiResult<Vec<LawArticle>> {
        let param_key = if is_leaf { "curId" } else { "id" };
        let items: Vec<RawLawDetailItem> = self
            .client
            .get_cdn("/api/laws/infoV2", &[(param_key, node_id.to_owned())])
            .await?;

        let mut articles = Vec::new();
        let mut sort_counter = 0i32;
        for chapter in items {
            let resolved_law_id = chapter
                .parent_id
                .as_deref()
                .filter(|p| !p.is_empty() && *p != "0")
                .unwrap_or(node_id)
                .to_owned();
            let base_sort = chapter
                .position
                .saturating_mul(10_000)
                .saturating_add(sort_counter);
            let chapter_articles = split_chapter_into_articles(
                &chapter.id,
                &resolved_law_id,
                law_title,
                &chapter.title,
                &chapter.content,
                base_sort,
            );
            sort_counter = sort_counter.saturating_add(chapter_articles.len() as i32);
            articles.extend(chapter_articles);
        }
        Ok(articles)
    }

    /// Fetches the electronic statutes catalog tree (`laws/listV2`) and full articles (`laws/infoV2`)
    /// using bounded concurrency (up to 6 parallel law downloads) while preserving deterministic order.
    pub async fn fetch_laws_bundle(&self) -> QingMeiResult<(Vec<LawTreeNode>, Vec<LawArticle>)> {
        let raw_tree: Vec<RawLawTreeNode> = self.client.get_cdn("/api/laws/listV2", &[]).await?;
        let tree: Vec<LawTreeNode> = raw_tree
            .iter()
            .map(|n| convert_law_tree_node(n, None))
            .collect();

        // Collect all law nodes (`type == 1`) and direct leaf statutes (`type == 4` without a `type == 1` parent).
        let mut targets: Vec<(String, bool, String)> = Vec::new();
        collect_law_fetch_targets(&raw_tree, false, &mut targets);

        let futs: Vec<_> = targets
            .into_iter()
            .map(|(node_id, is_leaf, law_title)| async move {
                self.fetch_law_detail(&node_id, is_leaf, &law_title).await
            })
            .collect();
        let batches = run_bounded(futs, 6).await;

        let mut all_articles = Vec::new();
        for batch in batches {
            all_articles.extend(batch?);
        }

        Ok((tree, all_articles))
    }

    /// Fetches 985 recite card grasp statistics (`selectIndexGraspStatistics` + `emphasisGraspStatistics`).
    pub async fn recite_stats(&self) -> QingMeiResult<ReciteGraspStats> {
        let stats_biz = BusinessType::Fashuo;
        let main_body = json!({ "businessTypeId": stats_biz.id() });
        let emphasis_body = json!({ "businessTypeId": stats_biz.id(), "kindId": 4 });
        let (main_res, emphasis_res, week_res) = tokio::join!(
            post_main_opt::<Value>(
                self.client,
                "/api/student/grasp/selectIndexGraspStatistics",
                &main_body,
            ),
            post_main_opt::<Value>(
                self.client,
                "/api/office/student/grasp/emphasisGraspStatistics",
                &emphasis_body,
            ),
            post_main_opt::<Value>(
                self.client,
                "/api/office/student/grasp/weekGraspStatistics",
                &main_body,
            ),
        );

        let main_raw = main_res?.unwrap_or(Value::Null);
        if let Err(QingMeiError::SessionExpired(msg)) = emphasis_res {
            return Err(QingMeiError::SessionExpired(msg));
        }
        if let Err(QingMeiError::SessionExpired(msg)) = week_res {
            return Err(QingMeiError::SessionExpired(msg));
        }
        let emphasis_raw = emphasis_res.ok().flatten().unwrap_or(Value::Null);
        let week_raw = week_res.ok().flatten().unwrap_or(Value::Null);

        let week_trend: Vec<u32> = week_raw
            .as_array()
            .or_else(|| week_raw.get("list").and_then(Value::as_array))
            .map(|arr| {
                arr.iter()
                    .map(|item| val_u64(item, &["graspNum", "count", "num"]).unwrap_or(0) as u32)
                    .collect()
            })
            .unwrap_or_default();

        // `emphasisGraspStatistics` returns cumulative totals (`graspNum`, `notGraspNum`, `emphasisNum`);
        // `selectIndexGraspStatistics` returns `reciteNum`, `notGraspNum`, and weekly `graspNum`.
        let grasped_count = val_u64(&emphasis_raw, &["graspNum", "graspedCount", "graspCount"])
            .or_else(|| val_u64(&main_raw, &["graspNum", "graspedCount", "graspCount"]))
            .unwrap_or(0) as u32;
        let not_grasped_count = val_u64(&emphasis_raw, &["notGraspNum", "notGraspedCount"])
            .or_else(|| val_u64(&main_raw, &["notGraspNum", "notGraspedCount"]))
            .unwrap_or(0) as u32;
        let total_cards = val_u64(
            &main_raw,
            &["totalCount", "reciteNum", "totalNum", "allCount"],
        )
        .unwrap_or(u64::from(grasped_count + not_grasped_count)) as u32;
        let unlearned_count = val_u64(&main_raw, &["unlearnedCount", "notStudyNum"])
            .map(|n| n as u32)
            .unwrap_or_else(|| total_cards.saturating_sub(grasped_count + not_grasped_count));
        let important_count = val_u64(
            &emphasis_raw,
            &["emphasisNum", "importantCount", "totalCount", "count"],
        )
        .or_else(|| val_u64(&main_raw, &["importantCount", "emphasisNum"]))
        .unwrap_or(0) as u32;
        let today_reviewed = val_u64(
            &main_raw,
            &["todayReviewed", "todayNum", "todayGraspNum", "graspNum"],
        )
        .unwrap_or(0) as u32;

        Ok(ReciteGraspStats {
            total_cards,
            grasped_count,
            not_grasped_count,
            unlearned_count,
            important_count,
            today_reviewed,
            week_trend,
        })
    }

    /// Lists recite card subject groups (expands level-1 subjects & chapters for Fashuo `kindId=4`
    /// or Fakao `kindId=3` so the UI always presents selectable subjects).
    pub async fn recite_subjects(&self) -> QingMeiResult<Vec<ReciteSubjectGroup>> {
        let biz = current_business_type(self.client);
        self.recite_subjects_for(biz).await
    }

    /// Lists recite card subject groups for a specific business type.
    pub async fn recite_subjects_for(
        &self,
        business_type: BusinessType,
    ) -> QingMeiResult<Vec<ReciteSubjectGroup>> {
        let kind_id = if business_type == BusinessType::Fashuo {
            4
        } else {
            3
        };
        let raw: Vec<Value> = match self
            .client
            .get_main(
                "/api/p3/question/list/questionTypeV2",
                &[
                    ("parentTypeId", "0".to_owned()),
                    ("businessType", business_type.id().to_string()),
                    ("kindId", kind_id.to_string()),
                ],
            )
            .await
        {
            Ok(v) => v,
            Err(err @ QingMeiError::SessionExpired(_)) => return Err(err),
            Err(_) => Vec::new(),
        };

        // If Fakao has no kindId=3 entries or Fashuo fallback is needed, try Fashuo kindId=4.
        let (effective_biz, effective_kind, roots) = if raw.is_empty() && kind_id == 3 {
            let fallback: Vec<Value> = match self
                .client
                .get_main(
                    "/api/p3/question/list/questionTypeV2",
                    &[
                        ("parentTypeId", "0".to_owned()),
                        ("businessType", BusinessType::Fashuo.id().to_string()),
                        ("kindId", "4".to_owned()),
                    ],
                )
                .await
            {
                Ok(v) => v,
                Err(err @ QingMeiError::SessionExpired(_)) => return Err(err),
                Err(_) => Vec::new(),
            };
            (BusinessType::Fashuo, 4, fallback)
        } else {
            (business_type, kind_id, raw)
        };

        // When `questionTypeV2` returns a single wrapper root (e.g. "985背诵卡片" or "法考速记"),
        // expand its level-1 catalog children as selectable subjects.
        if roots.len() == 1 {
            let root = &roots[0];
            let qt_id = val_str(root, &["id"]).unwrap_or_default();
            let root_cat_id = val_str(root, &["catalogId", "id"]).unwrap_or_default();
            if !root_cat_id.is_empty() {
                let level1 = self
                    .fetch_catalog_children(&root_cat_id, &qt_id, effective_biz, effective_kind)
                    .await;
                if !level1.is_empty() {
                    return Ok(level1
                        .iter()
                        .map(|v| ReciteSubjectGroup {
                            subject_id: val_str(v, &["id", "catalogId"]).unwrap_or_default(),
                            subject_name: val_str(v, &["content", "name", "catalogName", "title"])
                                .unwrap_or_default(),
                            question_type_id: val_str(v, &["questionTypeId"])
                                .or_else(|| Some(qt_id.clone())),
                            total_cards: val_u64(v, &["count", "totalCards", "totalCount"])
                                .unwrap_or(0) as u32,
                            grasped_count: val_u64(v, &["graspNum", "graspedCount", "schedule"])
                                .unwrap_or(0) as u32,
                            important_count: val_u64(v, &["emphasisNum", "importantCount"])
                                .unwrap_or(0) as u32,
                            children: Vec::new(),
                        })
                        .collect());
                }
            }
        }

        Ok(roots
            .iter()
            .map(|v| ReciteSubjectGroup {
                subject_id: val_str(v, &["catalogId", "id"]).unwrap_or_default(),
                subject_name: val_str(v, &["name", "catalogName", "title"]).unwrap_or_default(),
                question_type_id: val_str(v, &["id"]),
                total_cards: val_u64(v, &["count", "totalCards", "totalCount"]).unwrap_or(0) as u32,
                grasped_count: val_u64(v, &["graspNum", "graspedCount"]).unwrap_or(0) as u32,
                important_count: val_u64(v, &["emphasisNum", "importantCount"]).unwrap_or(0) as u32,
                children: Vec::new(),
            })
            .collect())
    }

    /// Lists 985 recite cards (Fashuo `kindId=4`) or Fakao quick-memory cards (`kindId=3`).
    ///
    /// Zhuma's recite tree requires expanding child catalogs (`selectCatalogByParentIdUserV2` /
    /// `selectCatalogByParentIdV2`) under the root `questionType.catalogId` rather than passing
    /// the root catalog directly to `selectByCatalogId` (which fails with `"目录树不存在"`).
    /// When the active exam is Fakao (or Fashuo's `kindId=4` tree has no published chapters),
    /// this transparently loads Fakao's `shorthandQuestionList` (`kindId=3`) deck.
    pub async fn recite_cards(&self, subject_id: &str) -> QingMeiResult<Vec<ReciteCardItem>> {
        let active_biz = current_business_type(self.client);
        let requested_id = subject_id.trim();

        // 1. If Fashuo (or caller passed an explicit subject_id), try Fashuo 985 recite (`kindId=4`) first.
        if active_biz == BusinessType::Fashuo || !requested_id.is_empty() {
            match self.load_fashuo_recite_cards(requested_id).await {
                Ok(cards) if !cards.is_empty() => return Ok(cards),
                Ok(_) => {}
                Err(err @ QingMeiError::SessionExpired(_)) => return Err(err),
                Err(QingMeiError::Api { message, .. })
                    if message.contains("目录树不存在") || message.contains("暂无") => {}
                Err(err) => {
                    if !requested_id.is_empty() && active_biz == BusinessType::Fashuo {
                        return Err(err);
                    }
                }
            }
        }

        // 2. Load Fakao quick-memory / recite flashcards (`kindId=3` -> `shorthandQuestionList`).
        match self.load_fakao_shorthand_recite_cards(requested_id).await {
            Ok(cards) => Ok(cards),
            Err(QingMeiError::Api { message, .. })
                if message.contains("目录树不存在") || message.contains("暂无") =>
            {
                Ok(Vec::new())
            }
            Err(err) => Err(err),
        }
    }

    async fn fetch_catalog_children(
        &self,
        parent_id: &str,
        question_type_id: &str,
        business_type: BusinessType,
        kind_id: i32,
    ) -> Vec<Value> {
        let tmp = Utc::now().timestamp_millis().to_string();
        if is_authenticated(self.client) {
            let uid = current_user_id(self.client).unwrap_or_default();
            if let Ok(list) = self
                .client
                .get_main::<Vec<Value>>(
                    "/api/office/question/list/selectCatalogByParentIdUserV2",
                    &[
                        ("userId", uid),
                        ("parentId", parent_id.to_owned()),
                        ("questionTypeId", question_type_id.to_owned()),
                        ("kindId", kind_id.to_string()),
                        ("typeId", business_type.id().to_string()),
                        ("tmp", tmp.clone()),
                    ],
                )
                .await
            {
                if !list.is_empty() {
                    return list;
                }
            }
        }
        self.client
            .get_cdn::<Vec<Value>>(
                "/api/office/question/list/selectCatalogByParentIdV2",
                &[("parentId", parent_id.to_owned()), ("tmp", tmp)],
            )
            .await
            .unwrap_or_default()
    }

    async fn load_fashuo_recite_cards(
        &self,
        requested_id: &str,
    ) -> QingMeiResult<Vec<ReciteCardItem>> {
        let types = QuestionBankApi::new(self.client)
            .question_types(BusinessType::Fashuo, 4, None)
            .await
            .unwrap_or_default();

        let matched = if requested_id.is_empty() {
            types.first()
        } else {
            types
                .iter()
                .find(|t| t.subject_id.as_deref() == Some(requested_id) || t.id == requested_id)
                .or_else(|| types.first())
        };

        let Some(root_type) = matched else {
            return Ok(Vec::new());
        };
        let qt_id = root_type.id.clone();
        let root_catalog_id = root_type
            .subject_id
            .clone()
            .unwrap_or_else(|| root_type.id.clone());

        // Resolve a concrete child/chapter catalog ID under the root recite tree.
        let mut target_catalog_id = if !requested_id.is_empty() && requested_id != root_catalog_id {
            requested_id.to_owned()
        } else {
            String::new()
        };
        let mut resolved_subject_name = root_type.name.clone();

        if target_catalog_id.is_empty() {
            let level1 = self
                .fetch_catalog_children(&root_catalog_id, &qt_id, BusinessType::Fashuo, 4)
                .await;
            if let Some(first_l1) = level1.first() {
                if let Some(l1_id) = val_str(first_l1, &["id", "catalogId"]) {
                    if let Some(name) = val_str(first_l1, &["content", "name", "title"]) {
                        resolved_subject_name = name;
                    }
                    let level2 = self
                        .fetch_catalog_children(&l1_id, &qt_id, BusinessType::Fashuo, 4)
                        .await;
                    target_catalog_id = level2
                        .first()
                        .and_then(|c| val_str(c, &["id", "catalogId"]))
                        .unwrap_or(l1_id);
                }
            }
        }

        // If the caller explicitly passed a subject/catalog ID (e.g. unit tests) or we found a
        // concrete leaf catalog, query `selectByCatalogId`; otherwise avoid querying an empty root.
        if target_catalog_id.is_empty() {
            if requested_id.is_empty() {
                return Ok(Vec::new());
            }
            target_catalog_id = requested_id.to_owned();
        }

        let body = json!({
            "catalogId": json_id_value(&target_catalog_id),
            "questionTypeId": json_id_value(&qt_id),
            "businessTypeId": BusinessType::Fashuo.id(),
            "kindId": 4,
            "code": 4,
            "isKnowledgePointsRepeat": true,
        });

        let raw: Value = self
            .client
            .post_main("/api/question/v2/selectByCatalogId", &body)
            .await?;

        Ok(parse_recite_cards_response(
            &raw,
            &target_catalog_id,
            &resolved_subject_name,
            BusinessType::Fashuo,
        ))
    }

    async fn load_fakao_shorthand_recite_cards(
        &self,
        requested_id: &str,
    ) -> QingMeiResult<Vec<ReciteCardItem>> {
        let types = QuestionBankApi::new(self.client)
            .question_types(BusinessType::Fakao, 3, None)
            .await
            .unwrap_or_default();
        let Some(root_type) = types.first() else {
            return Ok(Vec::new());
        };
        let qt_id = root_type.id.clone();
        let root_catalog_id = root_type
            .subject_id
            .clone()
            .unwrap_or_else(|| root_type.id.clone());

        let level1 = self
            .fetch_catalog_children(&root_catalog_id, &qt_id, BusinessType::Fakao, 3)
            .await;
        let chosen_subject = if !requested_id.is_empty() {
            level1
                .iter()
                .find(|n| val_str(n, &["id", "catalogId"]).as_deref() == Some(requested_id))
                .or_else(|| level1.first())
        } else {
            level1.first()
        };

        let mut target_catalog_ids: Vec<String> = Vec::new();
        let mut subject_name = root_type.name.clone();
        if let Some(subj) = chosen_subject {
            if let Some(sid) = val_str(subj, &["id", "catalogId"]) {
                if let Some(name) = val_str(subj, &["content", "name", "title"]) {
                    subject_name = name;
                }
                let level2 = self
                    .fetch_catalog_children(&sid, &qt_id, BusinessType::Fakao, 3)
                    .await;
                if level2.is_empty() {
                    target_catalog_ids.push(sid);
                } else {
                    for ch in level2.iter().take(3) {
                        if let Some(cid) = val_str(ch, &["id", "catalogId"]) {
                            target_catalog_ids.push(cid);
                        }
                    }
                }
            }
        } else if !requested_id.is_empty() {
            target_catalog_ids.push(requested_id.to_owned());
        }
        if target_catalog_ids.is_empty() {
            return Ok(Vec::new());
        }

        let mut all_cards = Vec::new();
        for cat_id in target_catalog_ids {
            let body = json!({
                "catalogId": json_id_value(&cat_id),
                "questionTypeId": json_id_value(&qt_id),
                "businessTypeId": BusinessType::Fakao.id(),
                "kindId": 3,
            });
            match self
                .client
                .post_main::<Value>("/api/question/bank/shorthandQuestionList", &body)
                .await
            {
                Ok(raw) => {
                    let mut batch = parse_recite_cards_response(
                        &raw,
                        &cat_id,
                        &subject_name,
                        BusinessType::Fakao,
                    );
                    let base_idx = all_cards.len() as u32;
                    for (i, c) in batch.iter_mut().enumerate() {
                        c.order_index = base_idx + (i as u32) + 1;
                    }
                    all_cards.extend(batch);
                }
                Err(err @ QingMeiError::SessionExpired(_)) => return Err(err),
                Err(_) => {}
            }
        }
        Ok(all_cards)
    }

    /// Updates mastery status (`POST /api/student/grasp/save`) and/or importance flag
    /// (`POST /api/question/answer/emphasis`) on a recite card without overwriting mastery
    /// when only toggling importance.
    pub async fn update_recite_card(
        &self,
        request: &UpdateReciteCardStatusRequest,
    ) -> QingMeiResult<()> {
        let biz = current_business_type(self.client);
        self.update_recite_card_full(request, None, Some(biz)).await
    }

    /// Updates recite card mastery and/or importance with explicit `answerId` and `businessType`.
    pub async fn update_recite_card_full(
        &self,
        request: &UpdateReciteCardStatusRequest,
        answer_id: Option<&str>,
        business_type: Option<BusinessType>,
    ) -> QingMeiResult<()> {
        let biz = business_type.unwrap_or_else(|| current_business_type(self.client));

        if let Some(status) = request.grasp_status {
            let grasp_type = match status {
                ReciteGraspStatus::Grasped => 1,
                ReciteGraspStatus::NotGrasped | ReciteGraspStatus::Unlearned => 0,
            };
            let mut body = json!({
                "questionId": request.card_id,
                "graspType": grasp_type,
                "businessTypeId": biz.id(),
            });
            if let Some(aid) = answer_id.filter(|s| !s.trim().is_empty()) {
                body["answerId"] = json!(aid);
            }
            post_main_unit(self.client, "/api/student/grasp/save", &body).await?;
        }

        if request.is_important.is_some() {
            let body = json!({
                "questionId": request.card_id,
                "businessTypeId": biz.id(),
                "kindId": 4,
            });
            post_main_unit(self.client, "/api/question/answer/emphasis", &body).await?;
        }

        Ok(())
    }

    /// Lists Suji quick-memory catalog nodes (`questionTypeV2` with `kindId=3`).
    pub async fn suji_catalog(&self) -> QingMeiResult<Vec<SujiCatalogItem>> {
        let biz = current_business_type(self.client);
        let raw: Vec<Value> = self
            .client
            .get_main(
                "/api/p3/question/list/questionTypeV2",
                &[
                    ("parentTypeId", "0".to_owned()),
                    ("businessType", biz.id().to_string()),
                    ("kindId", "3".to_owned()),
                ],
            )
            .await?;

        Ok(raw
            .iter()
            .map(|v| SujiCatalogItem {
                id: val_str(v, &["catalogId", "id"]).unwrap_or_default(),
                parent_id: val_str(v, &["parentId"]),
                question_type_id: val_str(v, &["questionTypeId", "id"]),
                title: val_str(v, &["name", "catalogName", "title"]).unwrap_or_default(),
                total_count: val_u64(v, &["count", "totalCount"]).unwrap_or(0) as u32,
                done_count: val_u64(v, &["schedule", "doneCount"]).unwrap_or(0) as u32,
                accuracy_percent: val_f32(v, &["accuracy", "correctRate"]).unwrap_or(0.0),
                has_children: val_bool(v, &["subStatus", "hasChildren"]).unwrap_or(true),
                children: Vec::new(),
            })
            .collect())
    }

    /// Fetches the Suji shorthand practice overview dashboard (`kindId=3`):
    /// stats (`indexShorthandDataStatistics`), personal bank counts (`mineQuestionBank`),
    /// level-1 chapters, and last practiced chapter (`getAnswerByTypeId`).
    pub async fn suji_overview(&self, business_type: BusinessType) -> QingMeiResult<SujiOverview> {
        let stats_raw: Value = post_main_opt(
            self.client,
            "/api/question/answer/indexShorthandDataStatistics",
            &json!({
                "businessTypeId": business_type.id(),
                "kindId": 3,
            }),
        )
        .await
        .ok()
        .flatten()
        .unwrap_or(Value::Null);

        let mine_raw: Value = post_main_opt(
            self.client,
            "/api/question/answer/mineQuestionBank",
            &json!({
                "businessTypeId": business_type.id(),
                "kindId": 3,
            }),
        )
        .await
        .ok()
        .flatten()
        .unwrap_or(Value::Null);

        // Fetch question types for kindId=3 (`office/question/list/questionType` with V2 fallback).
        let qt_raw: Value = post_main_opt(
            self.client,
            "/api/office/question/list/questionType",
            &json!({
                "parentTypeId": 0,
                "businessType": business_type.id(),
                "kindId": 3,
            }),
        )
        .await
        .ok()
        .flatten()
        .unwrap_or(Value::Null);

        let mut qt_list = qt_raw
            .as_array()
            .or_else(|| qt_raw.get("list").and_then(Value::as_array))
            .cloned()
            .unwrap_or_default();

        if qt_list.is_empty() {
            if let Ok(v2) = self
                .client
                .get_main::<Vec<Value>>(
                    "/api/p3/question/list/questionTypeV2",
                    &[
                        ("parentTypeId", "0".to_owned()),
                        ("businessType", business_type.id().to_string()),
                        ("kindId", "3".to_owned()),
                    ],
                )
                .await
            {
                qt_list = v2;
            }
        }

        let root_qt = qt_list.first();
        let question_type_id = root_qt.and_then(|v| val_str(v, &["id", "questionTypeId"]));
        let root_catalog_id = root_qt.and_then(|v| val_str(v, &["catalogId", "id"]));

        let mut catalogs = Vec::new();
        if let (Some(rcid), Some(qtid)) = (root_catalog_id.as_deref(), question_type_id.as_deref())
        {
            let level1 = self
                .fetch_catalog_children(rcid, qtid, business_type, 3)
                .await;
            if !level1.is_empty() {
                for node in &level1 {
                    catalogs.push(parse_suji_catalog_item(node, Some(qtid)));
                }
            }
        }
        if catalogs.is_empty() {
            for node in &qt_list {
                catalogs.push(parse_suji_catalog_item(node, question_type_id.as_deref()));
            }
        }

        let last_practice = if let Some(qtid) = question_type_id.as_deref() {
            post_main_opt::<Value>(
                self.client,
                "/api/office/question/answer/getAnswerByTypeId",
                &json!({
                    "questionTypeId": json_id_value(qtid),
                    "businessTypeId": business_type.id(),
                    "kindId": 3,
                }),
            )
            .await
            .ok()
            .flatten()
            .and_then(|v| {
                let cid = val_str(&v, &["catalogId", "id"])?;
                let cname = val_str(&v, &["catalogName", "name", "title"]).unwrap_or_default();
                if cid.is_empty() && cname.is_empty() {
                    return None;
                }
                Some(SujiLastPractice {
                    catalog_id: cid,
                    catalog_name: cname,
                    question_type_id: val_str(&v, &["questionTypeId"])
                        .or_else(|| Some(qtid.to_owned())),
                    done_count: val_u64(&v, &["schedule", "doneCount", "treatedCount"]).unwrap_or(0)
                        as u32,
                    total_count: val_u64(&v, &["count", "totalCount", "questionCount"]).unwrap_or(0)
                        as u32,
                })
            })
        } else {
            None
        };

        Ok(SujiOverview {
            sum_answer_num: val_u64(&stats_raw, &["sumAnswerNum", "totalNum", "total"])
                .unwrap_or(0),
            today_answer_num: val_u64(&stats_raw, &["todayAnswerNum", "todayNum"]).unwrap_or(0),
            accuracy_percent: val_f32(&stats_raw, &["accuracy", "correctRate"]).unwrap_or(0.0),
            fault_num: val_u64(&mine_raw, &["faultNum", "wrongNum", "errorNum"]).unwrap_or(0),
            collect_num: val_u64(&mine_raw, &["collectNum", "favoriteNum"]).unwrap_or(0),
            note_num: val_u64(&mine_raw, &["noteNum"]).unwrap_or(0),
            question_type_id,
            last_practice,
            catalogs,
        })
    }

    /// Lists level-2 child chapters for a Suji subject catalog (`kindId=3`).
    pub async fn suji_children(
        &self,
        business_type: BusinessType,
        parent_catalog_id: &str,
        question_type_id: &str,
    ) -> QingMeiResult<Vec<SujiCatalogItem>> {
        let nodes = self
            .fetch_catalog_children(parent_catalog_id, question_type_id, business_type, 3)
            .await;
        Ok(nodes
            .iter()
            .map(|n| parse_suji_catalog_item(n, Some(question_type_id)))
            .collect())
    }

    /// Fetches a full Suji shorthand question set for a chapter or personal bank slice
    /// (`shorthandQuestionList` or `mineQuestionList`, plus `lastAnswerPop` check).
    pub async fn suji_question_list(
        &self,
        business_type: BusinessType,
        catalog_id: &str,
        question_type_id: Option<&str>,
        mine_type: Option<&str>,
    ) -> QingMeiResult<SujiQuestionSet> {
        let resolved_qt = match question_type_id.filter(|s| !s.trim().is_empty()) {
            Some(qt) => Some(qt.to_owned()),
            None => QuestionBankApi::new(self.client)
                .question_types(business_type, 3, None)
                .await
                .ok()
                .and_then(|types| types.first().map(|t| t.id.clone())),
        };

        let is_mine = mine_type
            .map(str::trim)
            .is_some_and(|m| matches!(m, "01" | "02" | "03"));

        let mut can_restart_pop = false;
        let mut restart_pop_msg = None;
        if !is_mine {
            let mut pop_body = json!({
                "businessTypeId": business_type.id(),
                "catalogId": json_id_value(catalog_id),
                "kindId": 3,
            });
            if let Some(ref qt) = resolved_qt {
                pop_body["questionTypeId"] = json_id_value(qt);
            }
            if let Ok(Some(pop)) =
                post_main_opt::<Value>(self.client, "/api/question/v2/lastAnswerPop", &pop_body)
                    .await
            {
                can_restart_pop = val_bool(&pop, &["canPop"]).unwrap_or(false);
                restart_pop_msg = val_str(&pop, &["popMsg", "msg"]);
            }
        }

        let path = if is_mine {
            "/api/question/bank/mineQuestionList"
        } else {
            "/api/question/bank/shorthandQuestionList"
        };

        let mut body = json!({
            "catalogId": json_id_value(catalog_id),
            "businessTypeId": business_type.id(),
            "kindId": 3,
        });
        if let Some(ref qt) = resolved_qt {
            body["questionTypeId"] = json_id_value(qt);
        }
        if let Some(mt) = mine_type.filter(|s| !s.trim().is_empty()) {
            body["mineType"] = json!(mt);
        }

        let raw: Value = self.client.post_main(path, &body).await?;
        let session_id = val_str(&raw, &["id", "answerId"]).unwrap_or_default();
        let answer_type = val_str(&raw, &["answerType"]).unwrap_or_else(|| "1".to_owned());
        let catalog_name = val_str(&raw, &["catalogName", "name"]).unwrap_or_default();
        let full_mark = val_f32(&raw, &["fullMark"]).unwrap_or(100.0);

        let arr = raw
            .get("questions")
            .and_then(Value::as_array)
            .or_else(|| raw.as_array())
            .cloned()
            .unwrap_or_default();

        let cards: Vec<SujiCardItem> = arr
            .iter()
            .map(|item| {
                parse_suji_card_item(
                    item,
                    catalog_id,
                    &catalog_name,
                    &session_id,
                    &answer_type,
                    resolved_qt.as_deref(),
                    full_mark,
                )
            })
            .collect();

        Ok(SujiQuestionSet {
            session_id,
            answer_type,
            catalog_id: catalog_id.to_owned(),
            catalog_name,
            full_mark,
            can_restart_pop,
            restart_pop_msg,
            cards,
        })
    }

    /// Submits Suji shorthand practice answers (`POST /api/question/answer/record/answer`)
    /// and fetches chapter completion stats (`POST /api/question/answer/catalogImpAnswerStatistics`).
    pub async fn suji_submit_answer(
        &self,
        req: &SujiSubmitRequest,
    ) -> QingMeiResult<SujiCompletionStats> {
        let questions_json: Vec<Value> = req
            .answers
            .iter()
            .map(|a| {
                json!({
                    "id": json_id_value(&a.question_id),
                    "kind": if a.kind == 0 { 3 } else { a.kind },
                    "userAnswer": a.user_answer,
                    "elapsedTime": a.elapsed_time,
                })
            })
            .collect();

        let submit_body = json!({
            "id": json_id_value(&req.session_id),
            "catalogId": json_id_value(&req.catalog_id),
            "answerStatus": 1,
            "answerType": req.answer_type,
            "fullMark": req.full_mark,
            "questions": questions_json,
        });
        post_main_unit(
            self.client,
            "/api/question/answer/record/answer",
            &submit_body,
        )
        .await?;

        let mut stats_body = json!({
            "businessTypeId": req.business_type.id(),
            "catalogId": json_id_value(&req.catalog_id),
            "kindId": 3,
        });
        if let Some(qt) = req.question_type_id.as_deref().filter(|s| !s.is_empty()) {
            stats_body["questionTypeId"] = json_id_value(qt);
        }

        let stats_raw: Value = post_main_opt(
            self.client,
            "/api/question/answer/catalogImpAnswerStatistics",
            &stats_body,
        )
        .await
        .ok()
        .flatten()
        .unwrap_or(Value::Null);

        Ok(SujiCompletionStats {
            is_complete: val_bool(&stats_raw, &["isComplete", "complete"]).unwrap_or(true),
            parent_name: val_str(&stats_raw, &["parentName"]),
            catalog_name: val_str(&stats_raw, &["catalogName"]),
            sum_answer_num: val_u64(&stats_raw, &["sumAnswerNum", "totalCount"])
                .unwrap_or(req.answers.len() as u64) as u32,
            accuracy_percent: val_f32(&stats_raw, &["accuracy", "correctRate"]).unwrap_or(0.0),
            elapsed_time: val_u64(&stats_raw, &["elapsedTime"]).unwrap_or(0) as u32,
        })
    }

    /// Clears a Suji chapter's last answer session to restart from scratch
    /// (`POST /api/question/v2/lastAnswerPopClear`, `kindId=3`).
    pub async fn suji_restart_catalog(
        &self,
        business_type: BusinessType,
        catalog_id: &str,
        question_type_id: &str,
    ) -> QingMeiResult<()> {
        let uid = crate::api::current_user_id(self.client).unwrap_or_default();
        post_main_unit(
            self.client,
            "/api/question/v2/lastAnswerPopClear",
            &json!({
                "businessTypeId": business_type.id(),
                "catalogId": json_id_value(catalog_id),
                "questionTypeId": json_id_value(question_type_id),
                "kindId": 3,
                "userId": uid,
            }),
        )
        .await
    }

    /// Lists Suji personal-bank (wrong `"01"` / collect `"02"` / note `"03"`) catalog nodes
    /// (`POST /api/question/list/selectCatalogByUserId`, `kindId=3`).
    pub async fn suji_mine_catalog(
        &self,
        business_type: BusinessType,
        mine_type: &str,
        question_type_id: Option<&str>,
        parent_catalog_id: Option<&str>,
    ) -> QingMeiResult<Vec<SujiCatalogItem>> {
        let resolved_qt = match question_type_id.filter(|s| !s.trim().is_empty()) {
            Some(qt) => Some(qt.to_owned()),
            None => QuestionBankApi::new(self.client)
                .question_types(business_type, 3, None)
                .await
                .ok()
                .and_then(|types| types.first().map(|t| t.id.clone())),
        };
        let mut body = json!({
            "mineType": mine_type,
            "businessTypeId": business_type.id(),
            "catId": parent_catalog_id.unwrap_or("0"),
            "kindId": 3,
        });
        if let Some(ref qt) = resolved_qt {
            body["questionTypeId"] = json_id_value(qt);
        }
        let raw: Value = post_main_opt(
            self.client,
            "/api/question/list/selectCatalogByUserId",
            &body,
        )
        .await?
        .unwrap_or(Value::Array(Vec::new()));

        let arr = raw
            .as_array()
            .or_else(|| raw.get("list").and_then(Value::as_array))
            .or_else(|| raw.get("records").and_then(Value::as_array))
            .cloned()
            .unwrap_or_default();

        Ok(arr
            .iter()
            .map(|n| parse_suji_catalog_item(n, resolved_qt.as_deref()))
            .collect())
    }

    /// Fetches Suji quick-memory items for a catalog node
    /// (`POST /api/question/bank/shorthandQuestionList`, `kindId=3`).
    pub async fn suji_cards(&self, catalog_id: &str) -> QingMeiResult<Vec<SujiCardItem>> {
        let biz = current_business_type(self.client);
        let set = self.suji_question_list(biz, catalog_id, None, None).await?;
        Ok(set.cards)
    }
}

fn parse_recite_cards_response(
    raw: &Value,
    catalog_id: &str,
    default_subject_name: &str,
    business_type: BusinessType,
) -> Vec<ReciteCardItem> {
    let answer_id = val_str(raw, &["id", "answerId"]);
    let subject_name = val_str(raw, &["catalogName", "subjectName"])
        .unwrap_or_else(|| default_subject_name.to_owned());
    let arr = raw
        .get("questions")
        .and_then(Value::as_array)
        .or_else(|| raw.get("cards").and_then(Value::as_array))
        .or_else(|| raw.as_array())
        .cloned()
        .unwrap_or_default();

    arr.iter()
        .enumerate()
        .map(|(idx, c)| {
            let grasp_status = match val_u64(c, &["graspType", "graspStatus"]) {
                Some(1) => ReciteGraspStatus::Grasped,
                Some(0) => ReciteGraspStatus::NotGrasped,
                _ => match val_u64(c, &["resultType"]) {
                    Some(1) => ReciteGraspStatus::Grasped,
                    Some(2) => ReciteGraspStatus::NotGrasped,
                    _ => ReciteGraspStatus::Unlearned,
                },
            };
            let key_points = c
                .get("keyPoints")
                .or_else(|| c.get("keywords"))
                .or_else(|| c.get("keyWords"))
                .or_else(|| c.get("subKeyWordList"))
                .and_then(Value::as_array)
                .map(|kps| {
                    kps.iter()
                        .filter_map(|k| match k {
                            Value::String(s) => Some(s.clone()),
                            Value::Object(_) => val_str(k, &["text", "keyword", "name", "title"]),
                            _ => None,
                        })
                        .collect()
                })
                .unwrap_or_default();

            let front_html = val_str(
                c,
                &["questionWithHtml", "question", "frontHtml", "stem", "title"],
            )
            .unwrap_or_default();
            let back_html = val_str(
                c,
                &["answer", "analysis", "backHtml", "reciteAnswer", "content"],
            )
            .or_else(|| {
                c.get("subList")
                    .and_then(Value::as_array)
                    .and_then(|subs| subs.first())
                    .and_then(|s| val_str(s, &["answer", "analysis"]))
            })
            .unwrap_or_default();

            ReciteCardItem {
                id: val_str(c, &["id", "questionId", "cardId"]).unwrap_or_default(),
                answer_id: val_str(c, &["answerId"]).or_else(|| answer_id.clone()),
                business_type: Some(business_type),
                subject_id: catalog_id.to_owned(),
                subject_name: val_str(c, &["subjectName", "parentName"])
                    .unwrap_or_else(|| subject_name.clone()),
                chapter_name: val_str(c, &["chapterName", "catalogName"]),
                title: val_str(c, &["title", "name", "questionNo", "snText"])
                    .unwrap_or_else(|| format!("卡片 {}", idx + 1)),
                front_html,
                back_html,
                key_points,
                grasp_status,
                is_important: val_bool(c, &["isImportant", "isEmphasis", "emphasis"])
                    .unwrap_or(false),
                order_index: (idx + 1) as u32,
            }
        })
        .collect()
}

fn convert_law_tree_node(raw: &RawLawTreeNode, category: Option<String>) -> LawTreeNode {
    let next_cat = if raw.node_type == 0 {
        Some(raw.title.clone())
    } else {
        category.clone()
    };
    let children: Vec<LawTreeNode> = raw
        .children
        .iter()
        .map(|c| convert_law_tree_node(c, next_cat.clone()))
        .collect();
    LawTreeNode {
        id: raw.id.clone(),
        parent_id: raw.parent_id.clone().filter(|p| p != "0"),
        title: raw.title.trim().to_owned(),
        category,
        node_type: raw.node_type,
        article_count: children.len() as u32,
        children,
    }
}

fn collect_law_fetch_targets(
    nodes: &[RawLawTreeNode],
    under_law: bool,
    out: &mut Vec<(String, bool, String)>,
) {
    for node in nodes {
        if node.node_type == 1 {
            out.push((node.id.clone(), false, node.title.trim().to_owned()));
            // `infoV2?id=<lawId>` returns all chapters under this law, no need to fetch children individually.
        } else if node.node_type == 4 && !under_law {
            out.push((node.id.clone(), true, node.title.trim().to_owned()));
        } else {
            collect_law_fetch_targets(&node.children, under_law || node.node_type == 1, out);
        }
    }
}

/// Splits a chapter's plain text (containing multiple `第一条 ... 第二条 ...` paragraphs) into
/// individual [`LawArticle`] entries for granular SQLite FTS5 indexing.
pub fn split_chapter_into_articles(
    chapter_id: &str,
    law_id: &str,
    law_title: &str,
    chapter_title: &str,
    content: &str,
    base_sort_order: i32,
) -> Vec<LawArticle> {
    let trimmed_chapter = chapter_title.trim();
    let mut articles = Vec::new();
    let mut current_article_no: Option<String> = None;
    let mut current_lines: Vec<&str> = Vec::new();

    for line in content.lines() {
        let trimmed = line.trim();
        if let Some(art_no) = detect_article_header(trimmed) {
            if let Some(prev_no) = current_article_no.take() {
                let text = current_lines.join("\n").trim().to_owned();
                if !text.is_empty() {
                    let idx = articles.len();
                    articles.push(LawArticle {
                        id: format!("{chapter_id}-{idx}"),
                        law_id: law_id.to_owned(),
                        law_title: law_title.to_owned(),
                        chapter_title: if trimmed_chapter.is_empty() {
                            None
                        } else {
                            Some(trimmed_chapter.to_owned())
                        },
                        article_no: prev_no,
                        title: None,
                        content: text,
                        content_html: None,
                        sort_order: base_sort_order + idx as i32,
                    });
                }
            }
            current_article_no = Some(art_no);
            current_lines.clear();
            current_lines.push(trimmed);
        } else if current_article_no.is_some() && !trimmed.is_empty() {
            current_lines.push(trimmed);
        }
    }

    if let Some(prev_no) = current_article_no.take() {
        let text = current_lines.join("\n").trim().to_owned();
        if !text.is_empty() {
            let idx = articles.len();
            articles.push(LawArticle {
                id: format!("{chapter_id}-{idx}"),
                law_id: law_id.to_owned(),
                law_title: law_title.to_owned(),
                chapter_title: if trimmed_chapter.is_empty() {
                    None
                } else {
                    Some(trimmed_chapter.to_owned())
                },
                article_no: prev_no,
                title: None,
                content: text,
                content_html: None,
                sort_order: base_sort_order + idx as i32,
            });
        }
    }

    // Fallback (e.g. Preamble / "序言" without `第X条` headers): keep as a single article.
    if articles.is_empty() && !content.trim().is_empty() {
        articles.push(LawArticle {
            id: chapter_id.to_owned(),
            law_id: law_id.to_owned(),
            law_title: law_title.to_owned(),
            chapter_title: if trimmed_chapter.is_empty() {
                None
            } else {
                Some(trimmed_chapter.to_owned())
            },
            article_no: if trimmed_chapter.is_empty() {
                "全文".to_owned()
            } else {
                trimmed_chapter.to_owned()
            },
            title: Some(trimmed_chapter.to_owned()),
            content: content.trim().to_owned(),
            content_html: None,
            sort_order: base_sort_order,
        });
    }

    articles
}

/// Detects a leading Chinese statute article marker such as `第一条`, `第五百零二条`, `第10条`.
fn detect_article_header(line: &str) -> Option<String> {
    if !line.starts_with('第') {
        return None;
    }
    let after_di = &line['第'.len_utf8()..];
    let mut byte_len = 0usize;
    let mut found_tiao = false;
    for (idx, ch) in after_di.char_indices() {
        if ch == '条' {
            byte_len = idx + ch.len_utf8();
            found_tiao = true;
            break;
        }
        let valid_num = ch.is_ascii_digit()
            || matches!(
                ch,
                '零' | '〇'
                    | '一'
                    | '二'
                    | '三'
                    | '四'
                    | '五'
                    | '六'
                    | '七'
                    | '八'
                    | '九'
                    | '十'
                    | '百'
                    | '千'
                    | '之'
            );
        if !valid_num || idx > 30 {
            return None;
        }
    }
    if !found_tiao || byte_len <= '条'.len_utf8() {
        return None;
    }
    Some(format!("第{}", &after_di[..byte_len]))
}

fn parse_suji_catalog_item(v: &Value, default_qt: Option<&str>) -> SujiCatalogItem {
    let qt = val_str(v, &["questionTypeId"]).or_else(|| default_qt.map(str::to_owned));
    let children = v
        .get("subList")
        .or_else(|| v.get("children"))
        .and_then(Value::as_array)
        .map(|arr| {
            arr.iter()
                .map(|c| parse_suji_catalog_item(c, qt.as_deref()))
                .collect::<Vec<_>>()
        })
        .unwrap_or_default();
    let has_children = val_bool(v, &["subStatus", "hasChildren"]).unwrap_or(!children.is_empty());
    SujiCatalogItem {
        id: val_str(v, &["catalogId", "id"]).unwrap_or_default(),
        parent_id: val_str(v, &["parentId"]),
        question_type_id: qt,
        title: val_str(v, &["content", "catalogName", "name", "title"]).unwrap_or_default(),
        total_count: val_u64(v, &["count", "totalCount", "questionCount", "num"]).unwrap_or(0)
            as u32,
        done_count: val_u64(v, &["schedule", "doneCount", "treatedCount", "finishCount"])
            .unwrap_or(0) as u32,
        accuracy_percent: val_f32(v, &["accuracy", "correctRate"]).unwrap_or(0.0),
        has_children,
        children,
    }
}

fn parse_suji_segments(arr: Option<&Value>) -> Vec<SujiKeywordSegment> {
    arr.and_then(Value::as_array)
        .map(|list| {
            list.iter()
                .filter_map(|seg| {
                    let text = val_str(seg, &["text", "content"])?;
                    let is_keyword = val_bool(seg, &["isKeyWord", "isKeyword"]).unwrap_or(false);
                    Some(SujiKeywordSegment { text, is_keyword })
                })
                .collect()
        })
        .unwrap_or_default()
}

fn parse_suji_card_item(
    item: &Value,
    catalog_id: &str,
    catalog_name: &str,
    session_id: &str,
    answer_type: &str,
    question_type_id: Option<&str>,
    full_mark: f32,
) -> SujiCardItem {
    let sh = item.get("shortHand");
    let question_segments = parse_suji_segments(sh.and_then(|s| s.get("question")));
    let right_answer_segments = parse_suji_segments(sh.and_then(|s| s.get("rightAnswer")));

    let mut keywords: Vec<String> = item
        .get("keywords")
        .and_then(Value::as_array)
        .map(|k| {
            k.iter()
                .filter_map(|x| x.as_str().map(str::to_owned))
                .collect()
        })
        .unwrap_or_default();
    if keywords.is_empty() {
        for seg in question_segments.iter().chain(right_answer_segments.iter()) {
            if seg.is_keyword && !seg.text.trim().is_empty() {
                keywords.push(seg.text.clone());
            }
        }
    }

    let prompt_html = val_str(item, &["question", "promptHtml", "stem"]).unwrap_or_else(|| {
        question_segments
            .iter()
            .map(|s| s.text.as_str())
            .collect::<String>()
    });
    let answer_html =
        val_str(item, &["analysis", "answerHtml", "rightAnswerText"]).unwrap_or_else(|| {
            right_answer_segments
                .iter()
                .map(|s| s.text.as_str())
                .collect::<String>()
        });
    let correct_code = val_str(item, &["answer", "correctCode"]).unwrap_or_else(|| "02".to_owned());

    let testing_centres = item
        .get("testingCentres")
        .and_then(Value::as_array)
        .map(|arr| {
            arr.iter()
                .filter_map(|tc| {
                    let name = val_str(tc, &["testingCentre", "name", "title"])?;
                    Some(SujiTestingCentre {
                        name,
                        path: val_str(tc, &["path"]),
                        frequency: val_u64(tc, &["frequency", "count"]).map(|v| v as u32),
                    })
                })
                .collect()
        })
        .unwrap_or_default();

    let user_answer_count = item
        .get("userAnswerData")
        .and_then(|u| val_u64(u, &["sumAnswerNum", "count"]))
        .unwrap_or(0) as u32;
    let global_accuracy_percent = item
        .get("globalAnswerData")
        .and_then(|g| val_f32(g, &["accuracy", "correctRate"]))
        .unwrap_or(0.0);
    let global_answer_count = item
        .get("globalAnswerData")
        .and_then(|g| val_u64(g, &["sumAnswerNum", "count"]))
        .unwrap_or(0);

    SujiCardItem {
        id: val_str(item, &["id", "questionId"]).unwrap_or_default(),
        catalog_id: catalog_id.to_owned(),
        catalog_name: if catalog_name.is_empty() {
            val_str(item, &["catalogName"])
        } else {
            Some(catalog_name.to_owned())
        },
        answer_session_id: if session_id.is_empty() {
            None
        } else {
            Some(session_id.to_owned())
        },
        answer_type: Some(answer_type.to_owned()),
        kind: val_u64(item, &["kind"]).map(|v| v as i32),
        question_type_id: question_type_id.map(str::to_owned),
        full_mark: Some(full_mark),
        testing_centre_one: val_str(item, &["testingCentreOne"]),
        testing_centre_two: val_str(item, &["testingCentreTwo"]),
        prompt_html,
        answer_html,
        question_segments,
        right_answer_segments,
        correct_code,
        keywords,
        user_answer_count,
        global_accuracy_percent,
        global_answer_count,
        testing_centres,
        is_collected: val_bool(item, &["collectStatus", "isCollected"]).unwrap_or(false),
        note_value: val_str(item, &["noteValue", "noteContent"]),
        is_grasped: val_bool(item, &["isGrasped", "graspType"]).unwrap_or(false),
    }
}

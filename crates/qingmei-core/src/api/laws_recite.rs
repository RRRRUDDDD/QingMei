use chrono::Utc;
use serde::Deserialize;
use serde_json::{json, Value};
use qingmei_shared::{
    BusinessType, LawArticle, LawTreeNode, LawVersionInfo, ReciteCardItem, ReciteGraspStats,
    ReciteGraspStatus, ReciteSubjectGroup, SujiCardItem, SujiCatalogItem,
    UpdateReciteCardStatusRequest,
};

use crate::api::question_bank::QuestionBankApi;
use crate::api::{
    current_business_type, current_user_id, is_authenticated, json_id_value, post_main_opt,
    post_main_unit, val_bool, val_str, val_u64,
};
use crate::client::QingMeiClient;
use crate::error::{QingMeiError, QingMeiResult};

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct RawLawTreeNode {
    #[serde(deserialize_with = "qingmei_shared::flex::de_flex_string")]
    id: String,
    #[serde(rename = "type", default)]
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
    #[serde(default)]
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
            let chapter_articles = split_chapter_into_articles(
                &chapter.id,
                &resolved_law_id,
                law_title,
                &chapter.title,
                &chapter.content,
                chapter.position * 1000 + sort_counter,
            );
            sort_counter += chapter_articles.len() as i32;
            articles.extend(chapter_articles);
        }
        Ok(articles)
    }

    /// Fetches the electronic statutes catalog tree (`laws/listV2`) and full articles (`laws/infoV2`).
    pub async fn fetch_laws_bundle(&self) -> QingMeiResult<(Vec<LawTreeNode>, Vec<LawArticle>)> {
        let raw_tree: Vec<RawLawTreeNode> = self.client.get_cdn("/api/laws/listV2", &[]).await?;
        let tree: Vec<LawTreeNode> = raw_tree
            .iter()
            .map(|n| convert_law_tree_node(n, None))
            .collect();

        // Collect all law nodes (`type == 1`) and direct leaf statutes (`type == 4` without a `type == 1` parent).
        let mut targets: Vec<(String, bool, String)> = Vec::new();
        collect_law_fetch_targets(&raw_tree, false, &mut targets);

        let mut all_articles = Vec::new();
        for (node_id, is_leaf, law_title) in targets {
            let arts = self.fetch_law_detail(&node_id, is_leaf, &law_title).await?;
            all_articles.extend(arts);
        }

        Ok((tree, all_articles))
    }

    /// Fetches 985 recite card grasp statistics (`selectIndexGraspStatistics` + `emphasisGraspStatistics`).
    pub async fn recite_stats(&self) -> QingMeiResult<ReciteGraspStats> {
        let main_raw: Value = post_main_opt(
            self.client,
            "/api/student/grasp/selectIndexGraspStatistics",
            &json!({ "businessTypeId": BusinessType::Fashuo.id() }),
        )
        .await?
        .unwrap_or(Value::Null);

        let emphasis_raw = post_main_opt::<Value>(
            self.client,
            "/api/office/student/grasp/emphasisGraspStatistics",
            &json!({ "businessTypeId": BusinessType::Fashuo.id(), "kindId": 4 }),
        )
        .await
        .ok()
        .flatten()
        .unwrap_or(Value::Null);

        let grasped_count =
            val_u64(&main_raw, &["graspNum", "graspedCount", "graspCount"]).unwrap_or(0) as u32;
        let not_grasped_count =
            val_u64(&main_raw, &["notGraspNum", "notGraspedCount"]).unwrap_or(0) as u32;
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
        let today_reviewed =
            val_u64(&main_raw, &["todayReviewed", "todayNum", "todayGraspNum"]).unwrap_or(0) as u32;

        Ok(ReciteGraspStats {
            total_cards,
            grasped_count,
            not_grasped_count,
            unlearned_count,
            important_count,
            today_reviewed,
        })
    }

    /// Lists recite card subject groups (`questionTypeV2` with `businessType=90&kindId=4`).
    pub async fn recite_subjects(&self) -> QingMeiResult<Vec<ReciteSubjectGroup>> {
        let raw: Vec<Value> = self
            .client
            .get_main(
                "/api/p3/question/list/questionTypeV2",
                &[
                    ("parentTypeId", "0".to_owned()),
                    ("businessType", BusinessType::Fashuo.id().to_string()),
                    ("kindId", "4".to_owned()),
                ],
            )
            .await?;

        Ok(raw
            .iter()
            .map(|v| ReciteSubjectGroup {
                subject_id: val_str(v, &["catalogId", "id"]).unwrap_or_default(),
                subject_name: val_str(v, &["name", "catalogName", "title"]).unwrap_or_default(),
                total_cards: val_u64(v, &["count", "totalCards", "totalCount"]).unwrap_or(0) as u32,
                grasped_count: val_u64(v, &["graspNum", "graspedCount"]).unwrap_or(0) as u32,
                important_count: val_u64(v, &["emphasisNum", "importantCount"]).unwrap_or(0) as u32,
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
                .find(|t| {
                    t.subject_id.as_deref() == Some(requested_id) || t.id == requested_id
                })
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

        let mut target_catalog_id = requested_id.to_owned();
        let mut subject_name = root_type.name.clone();
        if let Some(subj) = chosen_subject {
            if let Some(sid) = val_str(subj, &["id", "catalogId"]) {
                if let Some(name) = val_str(subj, &["content", "name", "title"]) {
                    subject_name = name;
                }
                let level2 = self
                    .fetch_catalog_children(&sid, &qt_id, BusinessType::Fakao, 3)
                    .await;
                target_catalog_id = level2
                    .first()
                    .and_then(|c| val_str(c, &["id", "catalogId"]))
                    .unwrap_or(sid);
            }
        }
        if target_catalog_id.is_empty() {
            return Ok(Vec::new());
        }

        let body = json!({
            "catalogId": json_id_value(&target_catalog_id),
            "questionTypeId": json_id_value(&qt_id),
            "businessTypeId": BusinessType::Fakao.id(),
            "kindId": 3,
        });
        let raw: Value = self
            .client
            .post_main("/api/question/bank/shorthandQuestionList", &body)
            .await?;

        Ok(parse_recite_cards_response(
            &raw,
            &target_catalog_id,
            &subject_name,
        ))
    }

    /// Updates mastery status or importance flag on a recite card (`POST /api/student/grasp/save`).
    pub async fn update_recite_card(
        &self,
        request: &UpdateReciteCardStatusRequest,
    ) -> QingMeiResult<()> {
        let grasp_type = match request.grasp_status {
            Some(ReciteGraspStatus::Grasped) => 1,
            _ => 0,
        };
        let mut body = json!({
            "questionId": request.card_id,
            "graspType": grasp_type,
            "businessTypeId": BusinessType::Fashuo.id(),
        });
        if let Some(imp) = request.is_important {
            body["isEmphasis"] = json!(i32::from(imp));
        }
        post_main_unit(self.client, "/api/student/grasp/save", &body).await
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
                title: val_str(v, &["name", "catalogName", "title"]).unwrap_or_default(),
                total_count: val_u64(v, &["count", "totalCount"]).unwrap_or(0) as u32,
                done_count: val_u64(v, &["schedule", "doneCount"]).unwrap_or(0) as u32,
                children: Vec::new(),
            })
            .collect())
    }

    /// Fetches Suji quick-memory items for a catalog node (`POST /api/question/v2/selectByCatalogId`, `kindId=3`).
    pub async fn suji_cards(&self, catalog_id: &str) -> QingMeiResult<Vec<SujiCardItem>> {
        let biz = current_business_type(self.client);
        let body = json!({
            "catalogId": json_id_value(catalog_id),
            "businessTypeId": biz.id(),
            "kindId": 3,
            "code": 3,
            "isKnowledgePointsRepeat": true,
        });
        let raw: Value = self
            .client
            .post_main("/api/question/v2/selectByCatalogId", &body)
            .await?;

        let arr = raw
            .get("questions")
            .and_then(Value::as_array)
            .or_else(|| raw.as_array())
            .cloned()
            .unwrap_or_default();

        Ok(arr
            .iter()
            .map(|item| {
                let keywords = item
                    .get("keywords")
                    .and_then(Value::as_array)
                    .map(|k| {
                        k.iter()
                            .filter_map(|x| x.as_str().map(str::to_owned))
                            .collect()
                    })
                    .unwrap_or_default();
                SujiCardItem {
                    id: val_str(item, &["id", "questionId"]).unwrap_or_default(),
                    catalog_id: catalog_id.to_owned(),
                    prompt_html: val_str(item, &["question", "promptHtml", "stem"])
                        .unwrap_or_default(),
                    answer_html: val_str(item, &["answer", "analysis", "answerHtml"])
                        .unwrap_or_default(),
                    keywords,
                    is_grasped: val_bool(item, &["isGrasped", "graspType"]).unwrap_or(false),
                }
            })
            .collect())
    }
}

fn parse_recite_cards_response(
    raw: &Value,
    catalog_id: &str,
    default_subject_name: &str,
) -> Vec<ReciteCardItem> {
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

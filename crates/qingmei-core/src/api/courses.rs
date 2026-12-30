use std::path::Path;

use serde_json::{json, Value};
use qingmei_shared::{
    AfterClassExerciseItem, AiKnowledgeNode, AiVideoSummary, BusinessType, CourseChapterNode,
    CourseDurationRankBoard, CourseDurationRankEntry, CourseFilterTab, CourseLessonNode,
    CourseNoteItem, CoursePackageDetail, CourseProductType, CourseSummary, CourseTeacherInfo,
    LessonPlayInfo, LessonWareItem, OpenCourseFilterChoice, OpenCourseFilterOptions,
    OpenCourseQuery, PageResult, RankPeriod, SaveCourseNoteRequest,
};

use crate::api::{
    current_user_id, get_main_opt, json_id_value, post_main_opt, post_main_unit, val_bool, val_f32,
    val_str, val_u64,
};
use crate::client::QingMeiClient;
use crate::error::{QingMeiError, QingMeiResult};
use crate::storage::QingMeiDatabase;
use crate::video_cipher::{unpack_lesson_value, DEFAULT_LICENSE_URL};

/// My courses, open courses, lesson playback (`getLessonsInfoV3`), wares, AI summary, notes, rank.
pub struct CoursesApi<'a> {
    client: &'a QingMeiClient,
}

impl<'a> CoursesApi<'a> {
    pub(crate) fn new(client: &'a QingMeiClient) -> Self {
        Self { client }
    }

    /// Lists product type tabs in My Courses (`POST /api/course/page/myCourseProductTypeList`).
    pub async fn my_course_types(
        &self,
        business_type: BusinessType,
    ) -> QingMeiResult<Vec<CourseProductType>> {
        let uid = current_user_id(self.client).unwrap_or_default();
        let raw: Value = post_main_opt(
            self.client,
            "/api/course/page/myCourseProductTypeList",
            &json!({
                "userId": uid,
                "businessTypeId": business_type.id()
            }),
        )
        .await?
        .unwrap_or(Value::Array(Vec::new()));

        let arr = raw.as_array().cloned().unwrap_or_default();
        Ok(arr
            .iter()
            .map(|t| CourseProductType {
                id: val_str(t, &["typeId", "id", "productTypeId"]).unwrap_or_default(),
                name: val_str(t, &["typeName", "name", "title"]).unwrap_or_default(),
                count: val_u64(t, &["count", "courseCount"]).unwrap_or(0) as u32,
            })
            .collect())
    }

    /// Lists the user's enrolled courses (`POST /api/course/page/mycourse`).
    pub async fn my_courses(
        &self,
        business_type: BusinessType,
        tab: CourseFilterTab,
        product_type_id: Option<&str>,
        page_num: u32,
        page_size: u32,
    ) -> QingMeiResult<PageResult<CourseSummary>> {
        if tab == CourseFilterTab::Open {
            return self
                .open_courses(&OpenCourseQuery {
                    business_type,
                    category_id: None,
                    teacher_id: None,
                    page_num,
                    page_size,
                })
                .await;
        }

        let page_num = page_num.max(1);
        let page_size = if page_size == 0 { 10 } else { page_size };

        let mut body = json!({
            "pageNum": page_num,
            "pageSize": page_size,
            "businessTypeId": business_type.id(),
        });
        if let Some(pt) = product_type_id.filter(|s| !s.is_empty()) {
            body["productType"] = json_id_value(pt);
        }
        match tab {
            CourseFilterTab::Active => body["isExpired"] = json!(0),
            CourseFilterTab::Expired => body["isExpired"] = json!(1),
            _ => {}
        }

        let raw: Value = self
            .client
            .post_main("/api/course/page/mycourse", &body)
            .await?;

        let arr = raw
            .get("records")
            .and_then(Value::as_array)
            .or_else(|| raw.get("list").and_then(Value::as_array))
            .or_else(|| raw.as_array())
            .cloned()
            .unwrap_or_default();

        let records: Vec<CourseSummary> = arr
            .iter()
            .map(|c| parse_course_summary(c, business_type, false))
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

    /// Lists filter options for open courses (`getOpenClass` -> `listByTypeId`).
    pub async fn open_course_filters(
        &self,
        business_type: BusinessType,
    ) -> QingMeiResult<OpenCourseFilterOptions> {
        let open_meta: Value = post_main_opt(
            self.client,
            "/api/office/zhuma/emall/getOpenClass",
            &json!({ "businessTypeId": business_type.id() }),
        )
        .await?
        .unwrap_or(Value::Null);

        let product_type_id =
            val_str(&open_meta, &["id", "productTypeId"]).unwrap_or_else(|| "108".to_owned());

        let props: Value = post_main_opt(
            self.client,
            "/api/office/zhuma/emall/listByTypeId",
            &json!({ "productTypeId": json_id_value(&product_type_id) }),
        )
        .await?
        .unwrap_or(Value::Array(Vec::new()));

        let mut categories = Vec::new();
        let mut teachers = Vec::new();

        if let Some(arr) = props.as_array() {
            for (idx, group) in arr.iter().enumerate() {
                let group_name =
                    val_str(group, &["propertyName", "name", "title"]).unwrap_or_default();
                let is_teacher_group =
                    group_name.contains("名师") || group_name.contains("老师") || idx == 1;
                if let Some(vals) = group.get("propertyValueInfoList").and_then(Value::as_array) {
                    for v in vals {
                        let choice = OpenCourseFilterChoice {
                            id: val_str(v, &["id", "propertyValueId"]).unwrap_or_default(),
                            name: val_str(v, &["propertyValue", "name", "title"])
                                .unwrap_or_default(),
                        };
                        if is_teacher_group {
                            teachers.push(choice);
                        } else {
                            categories.push(choice);
                        }
                    }
                }
            }
        }

        Ok(OpenCourseFilterOptions {
            categories,
            teachers,
        })
    }

    /// Lists open courses matching the given filters
    /// (`listProductOpenClass` for public unfiltered list, `getOpenClassList` when filtered).
    pub async fn open_courses(
        &self,
        query: &OpenCourseQuery,
    ) -> QingMeiResult<PageResult<CourseSummary>> {
        let page_num = query.page_num.max(1);
        let page_size = if query.page_size == 0 {
            12
        } else {
            query.page_size
        };

        let raw: Value = if query.category_id.is_some() || query.teacher_id.is_some() {
            self.client
                .post_main(
                    "/api/office/zhuma/emall/getOpenClassList",
                    &json!({
                        "propertyId": query.category_id.as_deref().map(json_id_value).unwrap_or(Value::Null),
                        "secondPropertyId": query.teacher_id.as_deref().map(json_id_value).unwrap_or(Value::Null),
                        "businessTypeId": query.business_type.id(),
                        "pageFlag": true,
                        "pageNum": page_num,
                        "pageSize": page_size,
                    }),
                )
                .await?
        } else {
            self.client
                .post_main(
                    "/api/office/school/emall/listProductOpenClass",
                    &json!({
                        "businessTypeId": query.business_type.id(),
                        "pageNum": page_num,
                        "pageSize": page_size,
                    }),
                )
                .await?
        };

        let arr = raw
            .get("productList")
            .and_then(Value::as_array)
            .or_else(|| raw.get("list").and_then(Value::as_array))
            .or_else(|| raw.get("records").and_then(Value::as_array))
            .or_else(|| raw.as_array())
            .cloned()
            .unwrap_or_default();

        let records: Vec<CourseSummary> = arr
            .iter()
            .map(|c| parse_course_summary(c, query.business_type, true))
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

    /// Fetches course package overview and chapter catalog (`POST /api/app/emall/product/coursePackage`).
    pub async fn package_detail(&self, package_id: &str) -> QingMeiResult<CoursePackageDetail> {
        let uid = current_user_id(self.client).unwrap_or_default();
        let raw: Value = self
            .client
            .post_main(
                "/api/app/emall/product/coursePackage",
                &json!({
                    "productId": package_id,
                    "skuId": "",
                    "userId": uid,
                    "level": 0,
                    "sortFlag": 0
                }),
            )
            .await?;

        let prod = raw.get("product").unwrap_or(&raw);
        let teachers: Vec<CourseTeacherInfo> = prod
            .get("teachers")
            .and_then(Value::as_array)
            .map(|arr| {
                arr.iter()
                    .map(|t| CourseTeacherInfo {
                        id: val_str(t, &["id"]).unwrap_or_default(),
                        name: val_str(t, &["name"]).unwrap_or_default(),
                        avatar_url: val_str(t, &["icon", "avatarUrl", "iconDetail"]),
                        title: val_str(t, &["zhProfessionalTitle", "professionalTitle", "title"]),
                        bio: val_str(t, &["bio", "description"]),
                    })
                    .collect()
            })
            .unwrap_or_default();

        let chapters: Vec<CourseChapterNode> = raw
            .get("packageProgressDTOList")
            .or_else(|| raw.get("chapters"))
            .and_then(Value::as_array)
            .map(|arr| arr.iter().map(|c| parse_chapter_node(c, None)).collect())
            .unwrap_or_default();

        let total_lessons = val_u64(prod, &["totalLessons", "lessonCount"])
            .or_else(|| val_u64(&raw, &["totalLessons"]))
            .map(|n| n as u32)
            .unwrap_or_else(|| chapters.iter().map(|c| c.lesson_count).sum());
        let learned_lessons = val_u64(prod, &["learnedLessons", "studyCount"])
            .or_else(|| val_u64(&raw, &["learnedLessons"]))
            .map(|n| n as u32)
            .unwrap_or_else(|| chapters.iter().map(|c| c.learned_count).sum());

        Ok(CoursePackageDetail {
            package_id: val_str(prod, &["productId", "id"])
                .unwrap_or_else(|| package_id.to_owned()),
            course_id: val_str(prod, &["id", "productId"]).unwrap_or_else(|| package_id.to_owned()),
            title: val_str(prod, &["title", "productName", "name"]).unwrap_or_default(),
            subtitle: val_str(prod, &["sellPoint", "subtitle"]),
            cover_url: val_str(prod, &["thumbnail", "coverUrl"]),
            intro_html: val_str(prod, &["description", "details", "introHtml"]),
            learned_rule_desc: val_str(&raw, &["learnedRuleDesc", "studyRuleDesc"]),
            teachers,
            total_lessons,
            learned_lessons,
            chapters,
        })
    }

    /// Fetches main video tree nodes (`POST /api/app/emall/product/queryMainVideo`).
    pub async fn video_tree(
        &self,
        package_id: &str,
        parent_id: Option<&str>,
    ) -> QingMeiResult<Vec<CourseChapterNode>> {
        let uid = current_user_id(self.client).unwrap_or_default();
        let body = json!({
            "productId": package_id,
            "packageId": json_id_value(package_id),
            "cataId": parent_id.map(json_id_value).unwrap_or(Value::Null),
            "skuId": "",
            "userId": uid,
            "sortFlag": 0,
        });

        let raw: Value = post_main_opt(self.client, "/api/app/emall/product/queryMainVideo", &body)
            .await?
            .unwrap_or(Value::Array(Vec::new()));

        let arr = raw
            .as_array()
            .or_else(|| raw.get("list").and_then(Value::as_array))
            .cloned()
            .unwrap_or_default();

        // Distinguish chapter list vs direct lesson list.
        if arr
            .first()
            .is_some_and(|v| v.get("lessonId").is_some() && v.get("children").is_none())
        {
            let lessons: Vec<CourseLessonNode> = arr
                .iter()
                .enumerate()
                .map(|(i, l)| parse_lesson_node(l, i as i32))
                .collect();
            let learned_count = lessons.iter().filter(|l| l.is_learned).count() as u32;
            return Ok(vec![CourseChapterNode {
                id: parent_id.unwrap_or(package_id).to_owned(),
                parent_id: None,
                title: "课程视频".to_owned(),
                lesson_count: lessons.len() as u32,
                learned_count,
                children: Vec::new(),
                lessons,
            }]);
        }

        Ok(arr
            .iter()
            .map(|c| parse_chapter_node(c, parent_id.map(str::to_owned)))
            .collect())
    }

    /// Fetches sub-videos attached to a main lesson (`POST /api/app/emall/product/querySubVideo`).
    pub async fn sub_videos(
        &self,
        package_id: &str,
        lesson_id: &str,
    ) -> QingMeiResult<Vec<CourseLessonNode>> {
        let uid = current_user_id(self.client).unwrap_or_default();
        let body = json!({
            "lessonsId": lesson_id,
            "productId": package_id,
            "packageId": json_id_value(package_id),
            "skuId": "",
            "userId": uid,
        });

        let raw: Value = post_main_opt(self.client, "/api/app/emall/product/querySubVideo", &body)
            .await?
            .unwrap_or(Value::Array(Vec::new()));

        let arr = raw
            .as_array()
            .or_else(|| raw.get("list").and_then(Value::as_array))
            .cloned()
            .unwrap_or_default();

        Ok(arr
            .iter()
            .enumerate()
            .map(|(i, l)| parse_lesson_node(l, i as i32))
            .collect())
    }

    /// Fetches official TCPlayer playback parameters (`POST /api/office/emall/product/getLessonsInfoV3`),
    /// transparently unpacking `vidCipher`/`vsCipher`/`pgCipher` via [`crate::video_cipher`].
    pub async fn lesson_play_info(&self, lesson_id: &str) -> QingMeiResult<LessonPlayInfo> {
        self.lesson_play_info_full(lesson_id, None, None, false)
            .await
    }

    /// Full variant supporting `productId`, `skuId`, and sub-video endpoint (`getSubLessonsInfoV2`).
    pub async fn lesson_play_info_full(
        &self,
        lesson_id: &str,
        product_id: Option<&str>,
        sku_id: Option<&str>,
        is_sub_video: bool,
    ) -> QingMeiResult<LessonPlayInfo> {
        let path = if is_sub_video {
            "/api/app/emall/product/getSubLessonsInfoV2"
        } else {
            "/api/office/emall/product/getLessonsInfoV3"
        };

        let body = json!({
            "productId": product_id.unwrap_or(""),
            "lessonId": lesson_id,
            "skuId": sku_id.unwrap_or(""),
        });

        let mut raw: Value = self.client.post_main(path, &body).await?;
        unpack_lesson_value(&mut raw)?;

        // Normalize nested `psign: { psign, yinpin }` into flat `psign` + `audioPsign` for LessonPlayInfo.
        if let Some(obj) = raw.as_object_mut() {
            if let Some(psign_val) = obj.get("psign").cloned() {
                if psign_val.is_object() {
                    let video_psign = psign_val
                        .get("psign")
                        .and_then(Value::as_str)
                        .map(str::to_owned);
                    let audio_psign = psign_val
                        .get("yinpin")
                        .and_then(Value::as_str)
                        .map(str::to_owned);
                    obj.remove("psign");
                    if let Some(v) = video_psign {
                        obj.insert("psign".into(), Value::String(v));
                    }
                    if let Some(a) = audio_psign {
                        obj.insert("audioPsign".into(), Value::String(a));
                    }
                }
            }
        }

        let mut info: LessonPlayInfo = serde_json::from_value(raw)?;
        if info.app_id.is_none() {
            info.app_id = info.video_sign.as_ref().map(|vs| vs.app_id.clone());
        }
        if info.license_url.is_none() {
            info.license_url = Some(DEFAULT_LICENSE_URL.to_owned());
        }
        info.supports_audio_only = info.audio_psign.as_deref().is_some_and(|s| !s.is_empty())
            || info.audio_url.as_deref().is_some_and(|s| !s.is_empty());

        Ok(info)
    }

    /// Lists downloadable handouts / PDF wares (`POST /api/office/emall/product/getLessonWareListV2`).
    pub async fn lesson_wares(&self, lesson_id: &str) -> QingMeiResult<Vec<LessonWareItem>> {
        let raw: Value = post_main_opt(
            self.client,
            "/api/office/emall/product/getLessonWareListV2",
            &json!({ "lessonId": lesson_id }),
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
            .map(|w| LessonWareItem {
                id: val_str(w, &["id", "wareId"]).unwrap_or_default(),
                lesson_id: lesson_id.to_owned(),
                title: val_str(w, &["wareName", "title", "name"]).unwrap_or_default(),
                file_url: val_str(w, &["wareUrl", "fileUrl", "url"]).unwrap_or_default(),
                file_type: val_str(w, &["fileType", "type"]),
                file_size_bytes: val_u64(w, &["fileSize", "size"]),
                local_cached_path: None,
            })
            .collect())
    }

    /// Downloads a PDF ware into `cache_dir` (if not already cached) and records it in SQLite `cached_wares`.
    pub async fn cache_ware_pdf(
        &self,
        db: &QingMeiDatabase,
        cache_dir: &Path,
        ware: &LessonWareItem,
    ) -> QingMeiResult<LessonWareItem> {
        if let Some(existing_path) = db.get_cached_ware_path(&ware.id)? {
            let mut updated = ware.clone();
            updated.local_cached_path = Some(existing_path);
            return Ok(updated);
        }

        if ware.file_url.trim().is_empty() {
            return Err(QingMeiError::InvalidInput("ware file_url is empty".into()));
        }

        std::fs::create_dir_all(cache_dir)?;
        let ext = ware
            .file_type
            .as_deref()
            .filter(|s| !s.is_empty())
            .unwrap_or("pdf");
        let safe_id: String = ware
            .id
            .chars()
            .map(|c| {
                if c.is_ascii_alphanumeric() || c == '-' || c == '_' {
                    c
                } else {
                    '_'
                }
            })
            .collect();
        let dest_path = cache_dir.join(format!("ware_{safe_id}.{ext}"));

        let downloader = reqwest::Client::builder().gzip(true).build()?;
        let resp = downloader.get(&ware.file_url).send().await?;
        let bytes = resp.error_for_status()?.bytes().await?;
        std::fs::write(&dest_path, &bytes)?;

        let path_str = dest_path.to_string_lossy().into_owned();
        db.upsert_cached_ware(
            &ware.id,
            &ware.lesson_id,
            &ware.title,
            &ware.file_url,
            &path_str,
        )?;

        let mut updated = ware.clone();
        updated.file_size_bytes = Some(bytes.len() as u64);
        updated.local_cached_path = Some(path_str);
        Ok(updated)
    }

    /// Fetches AI video summary and knowledge nodes
    /// (`GET /api/video/summery/node/{fileId}` + `POST /api/crmKnowledgeVideo/queryVideoKnowledgeList`).
    pub async fn ai_video_summary(&self, file_id: &str) -> QingMeiResult<AiVideoSummary> {
        let path = format!("/api/video/summery/node/{file_id}");
        let summery_raw = get_main_opt::<Value>(self.client, &path, &[])
            .await?
            .unwrap_or(Value::Null);

        let knowledge_raw = post_main_opt::<Value>(
            self.client,
            "/api/crmKnowledgeVideo/queryVideoKnowledgeList",
            &json!({ "videoId": file_id }),
        )
        .await
        .ok()
        .flatten()
        .unwrap_or(Value::Null);

        let summary_text = val_str(
            &summery_raw,
            &["summary", "summaryText", "content", "title"],
        );
        let outline_html = val_str(&summery_raw, &["outlineHtml", "html"]);

        let mut knowledge_nodes = Vec::new();
        if let Some(arr) = knowledge_raw
            .get("knowledge")
            .and_then(Value::as_array)
            .or_else(|| knowledge_raw.as_array())
        {
            for node in arr {
                knowledge_nodes.push(AiKnowledgeNode {
                    id: val_str(node, &["id"]).unwrap_or_default(),
                    title: val_str(node, &["title", "name", "content"]).unwrap_or_default(),
                    start_secs: val_u64(node, &["videoTime", "startSecs", "startTime"])
                        .unwrap_or(0),
                    end_secs: val_u64(node, &["endSecs", "endTime"]),
                    summary: val_str(node, &["summary", "desc", "description"]),
                });
            }
        }
        if knowledge_nodes.is_empty() {
            if let Some(arr) = summery_raw
                .get("children")
                .and_then(Value::as_array)
                .or_else(|| summery_raw.as_array())
            {
                for node in arr {
                    knowledge_nodes.push(AiKnowledgeNode {
                        id: val_str(node, &["id"]).unwrap_or_default(),
                        title: val_str(node, &["title", "name", "topic"]).unwrap_or_default(),
                        start_secs: val_u64(node, &["startTime", "videoTime", "startSecs"])
                            .unwrap_or(0),
                        end_secs: val_u64(node, &["endTime", "endSecs"]),
                        summary: val_str(node, &["content", "summary"]),
                    });
                }
            }
        }

        Ok(AiVideoSummary {
            file_id: file_id.to_owned(),
            summary_text,
            outline_html,
            knowledge_nodes,
        })
    }

    /// Lists after-class exercises for a lesson (`POST /api/question/catalog/getAfterClassExercises`).
    pub async fn after_class_exercises(
        &self,
        lesson_id: &str,
    ) -> QingMeiResult<Vec<AfterClassExerciseItem>> {
        let raw: Value = post_main_opt(
            self.client,
            "/api/question/catalog/getAfterClassExercises",
            &json!({
                "productId": "",
                "lessonId": lesson_id,
                "videoId": "",
                "childFlag": false
            }),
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
            .map(|e| AfterClassExerciseItem {
                exercise_id: val_str(e, &["id", "exerciseId", "catalogId"]).unwrap_or_default(),
                lesson_id: lesson_id.to_owned(),
                paper_id: val_str(e, &["catalogId", "paperId", "id"]).unwrap_or_default(),
                title: val_str(e, &["title", "name", "catalogName"]).unwrap_or_default(),
                question_count: val_u64(e, &["questionCount", "count", "totalCount"]).unwrap_or(0)
                    as u32,
                done_count: val_u64(e, &["doneCount", "schedule"]).unwrap_or(0) as u32,
                accuracy: val_f32(e, &["accuracy"]),
            })
            .collect())
    }

    /// Lists course notes (`mynote/one`, `mynote/my/note/list/page`, or `mynote/my/note/list/productspec`).
    pub async fn course_notes(
        &self,
        course_id: Option<&str>,
        lesson_id: Option<&str>,
        page_num: u32,
        page_size: u32,
    ) -> QingMeiResult<PageResult<CourseNoteItem>> {
        let page_num = page_num.max(1);
        let page_size = if page_size == 0 { 10 } else { page_size };

        if let (Some(cid), Some(lid)) = (
            course_id.filter(|s| !s.is_empty()),
            lesson_id.filter(|s| !s.is_empty()),
        ) {
            let raw = post_main_opt::<Value>(
                self.client,
                "/api/mynote/one",
                &json!({
                    "productId": cid,
                    "lessonId": lid,
                    "productSpecId": ""
                }),
            )
            .await?;

            let records = match raw {
                Some(ref v) if v.is_object() && val_str(v, &["id", "noteContent"]).is_some() => {
                    vec![parse_course_note(v, Some(cid), Some(lid))]
                }
                _ => Vec::new(),
            };
            let total = records.len() as u64;
            return Ok(PageResult {
                records,
                total,
                page_num: 1,
                page_size,
                has_more: false,
            });
        }

        let (path, body) = if let Some(cid) = course_id.filter(|s| !s.is_empty()) {
            (
                "/api/mynote/my/note/list/page",
                json!({
                    "productId": cid,
                    "productSpecId": "",
                    "pageSize": page_size,
                    "pageNum": page_num,
                }),
            )
        } else {
            (
                "/api/mynote/my/note/list/productspec",
                json!({
                    "pageSize": page_size,
                    "pageNum": page_num,
                }),
            )
        };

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

        let records: Vec<CourseNoteItem> = arr
            .iter()
            .map(|n| parse_course_note(n, course_id, lesson_id))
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

    /// Saves a course note (`POST /api/mynote/add` or `POST /api/mynote/update`).
    pub async fn save_course_note(
        &self,
        request: &SaveCourseNoteRequest,
    ) -> QingMeiResult<CourseNoteItem> {
        let (path, body) =
            if let Some(ref note_id) = request.note_id.as_deref().filter(|s| !s.is_empty()) {
                (
                    "/api/mynote/update",
                    json!({
                        "id": note_id,
                        "noteContent": request.content,
                        "noteStatus": 0,
                        "videoPosition": request.video_position_secs,
                    }),
                )
            } else {
                (
                    "/api/mynote/add",
                    json!({
                        "noteContent": request.content,
                        "productId": request.course_id,
                        "productSpecId": request.spec_id.as_deref().unwrap_or(""),
                        "lessonId": request.lesson_id,
                        "noteStatus": 0,
                        "videoPosition": request.video_position_secs,
                    }),
                )
            };

        let raw = post_main_opt::<Value>(self.client, path, &body)
            .await?
            .unwrap_or(Value::Null);

        Ok(CourseNoteItem {
            id: val_str(&raw, &["id"])
                .or_else(|| request.note_id.clone())
                .unwrap_or_default(),
            course_id: request.course_id.clone(),
            course_title: val_str(&raw, &["productName", "courseTitle"]),
            spec_id: request.spec_id.clone(),
            lesson_id: request.lesson_id.clone(),
            lesson_title: val_str(&raw, &["lessonName", "lessonTitle"]),
            video_position_secs: request.video_position_secs,
            content: request.content.clone(),
            updated_at: val_str(&raw, &["updatedAt", "updateTime"])
                .unwrap_or_else(|| chrono::Utc::now().to_rfc3339()),
        })
    }

    /// Deletes a course note by ID (`POST /api/mynote/delete/byId`).
    pub async fn delete_course_note(&self, note_id: &str) -> QingMeiResult<()> {
        post_main_unit(
            self.client,
            "/api/mynote/delete/byId",
            &json!({ "id": note_id }),
        )
        .await
    }

    /// Fetches the course play duration rank leaderboard (`POST /api/course/duration/rank`).
    pub async fn duration_rank(&self, period: RankPeriod) -> QingMeiResult<CourseDurationRankBoard> {
        self.duration_rank_for_course("", None, period).await
    }

    /// Fetches the course play duration rank leaderboard for a specific course and spec.
    pub async fn duration_rank_for_course(
        &self,
        course_id: &str,
        spec_id: Option<&str>,
        period: RankPeriod,
    ) -> QingMeiResult<CourseDurationRankBoard> {
        let unit = match period {
            RankPeriod::Daily => "day",
            RankPeriod::Weekly => "week",
            RankPeriod::Monthly => "month",
            RankPeriod::Total => "total",
        };
        let raw: Value = post_main_opt(
            self.client,
            "/api/course/duration/rank",
            &json!({
                "productId": course_id,
                "productSpecId": spec_id.unwrap_or(""),
                "statisticsUnit": unit,
            }),
        )
        .await?
        .unwrap_or(Value::Null);

        let entries: Vec<CourseDurationRankEntry> = raw
            .get("durationRankVos")
            .or_else(|| raw.get("entries"))
            .or_else(|| raw.get("list"))
            .and_then(Value::as_array)
            .map(|arr| {
                arr.iter()
                    .enumerate()
                    .map(|(idx, e)| parse_rank_entry(e, (idx + 1) as u32, false))
                    .collect()
            })
            .unwrap_or_default();

        let my_rank = raw
            .get("myRank")
            .filter(|v| v.is_object())
            .map(|v| parse_rank_entry(v, 0, true));

        Ok(CourseDurationRankBoard {
            period,
            my_rank,
            entries,
        })
    }
}

fn parse_course_summary(c: &Value, default_biz: BusinessType, is_open: bool) -> CourseSummary {
    let teacher_names: Vec<String> = c
        .get("teachers")
        .and_then(Value::as_array)
        .map(|arr| arr.iter().filter_map(|t| val_str(t, &["name"])).collect())
        .unwrap_or_default();

    let total_lessons =
        val_u64(c, &["totalLessons", "lessonCount", "videoCount"]).unwrap_or(0) as u32;
    let learned_lessons =
        val_u64(c, &["learnedLessons", "studyLessonCount", "finishCount"]).unwrap_or(0) as u32;
    let progress_percent = val_f32(c, &["progressPercent", "studyRate", "progress"])
        .unwrap_or_else(|| {
            if total_lessons > 0 {
                (learned_lessons as f32 / total_lessons as f32) * 100.0
            } else {
                0.0
            }
        });

    let business_type = val_u64(c, &["businessTypeId"])
        .and_then(|id| BusinessType::from_id(id as i32))
        .unwrap_or(default_biz);

    CourseSummary {
        course_id: val_str(c, &["productId", "courseId", "id"]).unwrap_or_default(),
        package_id: val_str(c, &["packageId", "productId", "id"]).unwrap_or_default(),
        spec_id: val_str(c, &["skuId", "productSpecId", "specId"]),
        title: val_str(c, &["title", "productName", "courseName", "name"]).unwrap_or_default(),
        cover_url: val_str(c, &["thumbnail", "coverUrl", "imgUrl"]),
        teacher_names,
        business_type,
        category_name: val_str(c, &["productTypeTitle", "categoryName", "sellPoint"]),
        total_lessons,
        learned_lessons,
        progress_percent,
        is_expired: val_bool(c, &["isExpired", "expired"]).unwrap_or(false),
        is_open_course: is_open || val_u64(c, &["saleModel"]) == Some(0),
        expire_date: val_str(c, &["expireDate", "validityTime"]),
        last_lesson_id: val_str(c, &["lastLessonId"]),
        last_lesson_title: val_str(c, &["lastLessonTitle", "lastLessonName"]),
    }
}

fn parse_chapter_node(c: &Value, parent_id: Option<String>) -> CourseChapterNode {
    let id = val_str(c, &["cataId", "packageId", "id"]).unwrap_or_default();
    let title = val_str(c, &["cataName", "packageName", "title", "name"]).unwrap_or_default();
    let children: Vec<CourseChapterNode> = c
        .get("children")
        .or_else(|| c.get("catalogList"))
        .and_then(Value::as_array)
        .map(|arr| {
            arr.iter()
                .map(|child| parse_chapter_node(child, Some(id.clone())))
                .collect()
        })
        .unwrap_or_default();
    let lessons: Vec<CourseLessonNode> = c
        .get("lessons")
        .or_else(|| c.get("lessonList"))
        .and_then(Value::as_array)
        .map(|arr| {
            arr.iter()
                .enumerate()
                .map(|(i, l)| parse_lesson_node(l, i as i32))
                .collect()
        })
        .unwrap_or_default();
    let lesson_count = val_u64(c, &["lessonCount", "totalLessons", "videoCount"])
        .map(|n| n as u32)
        .unwrap_or(lessons.len() as u32);
    let learned_count = val_u64(c, &["learnedCount", "studyCount", "finishCount"])
        .map(|n| n as u32)
        .unwrap_or_else(|| lessons.iter().filter(|l| l.is_learned).count() as u32);

    CourseChapterNode {
        id,
        parent_id,
        title,
        lesson_count,
        learned_count,
        children,
        lessons,
    }
}

fn parse_lesson_node(l: &Value, default_sort: i32) -> CourseLessonNode {
    CourseLessonNode {
        lesson_id: val_str(l, &["lessonId", "lessonsId", "id"]).unwrap_or_default(),
        video_id: val_str(l, &["videoId"]),
        file_id: val_str(l, &["fileId", "videoId"]),
        title: val_str(l, &["lessonName", "title", "name"]).unwrap_or_default(),
        duration_secs: val_u64(l, &["duration", "durationSecs", "videoDuration"]).unwrap_or(0),
        learned_secs: val_u64(l, &["learnedSecs", "lastPlayPosition", "playTime"]).unwrap_or(0),
        is_learned: val_bool(l, &["isLearned", "studyStatus"]).unwrap_or(false),
        is_live: val_bool(l, &["isLive"]).unwrap_or(false),
        has_ware: val_bool(l, &["hasWare", "wareFlag"]).unwrap_or(false),
        has_exercise: val_bool(l, &["hasExercise", "exerciseFlag"]).unwrap_or(false),
        ai_knowledge_count: val_u64(l, &["aiKnowledgeCount", "knowledgeCount"]).unwrap_or(0) as u32,
        sort_order: val_u64(l, &["sortOrder", "sort"])
            .map(|n| n as i32)
            .unwrap_or(default_sort),
    }
}

fn parse_course_note(
    n: &Value,
    fallback_course: Option<&str>,
    fallback_lesson: Option<&str>,
) -> CourseNoteItem {
    CourseNoteItem {
        id: val_str(n, &["id", "noteId"]).unwrap_or_default(),
        course_id: val_str(n, &["productId", "courseId"])
            .or_else(|| fallback_course.map(str::to_owned))
            .unwrap_or_default(),
        course_title: val_str(n, &["productName", "courseTitle", "title"]),
        spec_id: val_str(n, &["productSpecId", "skuId", "specId"]),
        lesson_id: val_str(n, &["lessonId"])
            .or_else(|| fallback_lesson.map(str::to_owned))
            .unwrap_or_default(),
        lesson_title: val_str(n, &["lessonName", "lessonTitle"]),
        video_position_secs: val_u64(n, &["videoPosition", "videoPositionSecs"]),
        content: val_str(n, &["noteContent", "content"]).unwrap_or_default(),
        updated_at: val_str(n, &["updatedAt", "updateTime", "createdAt"]).unwrap_or_default(),
    }
}

fn parse_rank_entry(e: &Value, fallback_rank: u32, default_is_me: bool) -> CourseDurationRankEntry {
    CourseDurationRankEntry {
        rank: val_u64(e, &["rank", "rankNo", "sort"])
            .map(|n| n as u32)
            .unwrap_or(fallback_rank),
        user_id: val_str(e, &["userId", "id"]).unwrap_or_default(),
        nickname: val_str(e, &["nickname", "userName", "name"]).unwrap_or_default(),
        avatar_url: val_str(e, &["headimgurl", "avatarUrl", "avatar"]),
        duration_secs: val_u64(e, &["duration", "durationSecs", "studyDuration"]).unwrap_or(0),
        is_me: val_bool(e, &["isMe", "selfFlag"]).unwrap_or(default_is_me),
    }
}

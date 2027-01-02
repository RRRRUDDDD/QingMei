use std::io::{BufWriter, Write};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::Duration;

use chrono::Utc;
use qingmei_shared::{
    AfterClassExerciseItem, AiKnowledgeNode, AiVideoSummary, BusinessType, CourseChapterNode,
    CourseDurationRankBoard, CourseDurationRankEntry, CourseFilterTab, CourseLessonNode,
    CourseNoteItem, CoursePackageDetail, CourseProductType, CourseSummary, CourseTeacherInfo,
    DailyQuestionCourseHeader, DailyQuestionDetail, DailyQuestionItem, DailyQuestionPage,
    DailyQuestionPeerAnswer, DailyQuestionSubmitRequest, LessonHeartbeatRequest, LessonPlayInfo,
    LessonWareItem, LiveEntryInfo, OpenCourseFilterChoice, OpenCourseFilterOptions,
    OpenCourseQuery, PageResult, RankPeriod, SaveCourseNoteRequest,
};
use serde_json::{json, Value};

use crate::api::{
    current_user_id, get_cdn_opt, get_main_opt, json_id_value, post_main_opt, post_main_unit,
    run_bounded, val_bool, val_f32, val_str, val_u64,
};
use crate::client::QingMeiClient;
use crate::error::{QingMeiError, QingMeiResult};
use crate::storage::QingMeiDatabase;
use crate::video_cipher::{unpack_lesson_value, DEFAULT_LICENSE_URL};

/// Maximum permitted size for a single downloaded handout/PDF ware (100 MiB).
pub const MAX_WARE_DOWNLOAD_BYTES: u64 = 100 * 1024 * 1024;

/// Default trusted CDN / OSS / COS domain suffixes allowed for ware downloads and redirects.
pub const TRUSTED_WARE_HOST_SUFFIXES: &[&str] = &[
    "zhumavip.com",
    "zhuma.com",
    "zhonghe.com",
    "qingmei.com",
    "aliyuncs.com",
    "alicdn.com",
    "myqcloud.com",
    "qcloud.com",
    "qcloudcdn.com",
    "cdn-go.cn",
    "qiniucdn.com",
    "qnssl.com",
    "clouddn.com",
];

/// Security and resource policy governing handout/PDF ware downloads.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct WareDownloadPolicy {
    pub max_bytes: u64,
    /// Explicit host suffixes; when empty, [`TRUSTED_WARE_HOST_SUFFIXES`] is enforced.
    pub allowed_host_suffixes: Vec<String>,
    /// Allows `http://` targeting loopback hosts (`127.0.0.1` / `localhost` / `[::1]`) for local tests.
    pub allow_loopback_http: bool,
}

impl Default for WareDownloadPolicy {
    fn default() -> Self {
        Self {
            max_bytes: MAX_WARE_DOWNLOAD_BYTES,
            allowed_host_suffixes: Vec::new(),
            allow_loopback_http: false,
        }
    }
}

/// Validates and normalizes `ware.file_type` to `[a-z0-9]{1,8}`, falling back to `"pdf"`.
///
/// Prevents any path traversal (`../`, `/`, `\`) or null-byte injection via remote metadata.
pub fn sanitize_ware_extension(file_type: Option<&str>) -> String {
    if let Some(raw) = file_type {
        let lower = raw.trim().trim_start_matches('.').to_ascii_lowercase();
        if !lower.is_empty()
            && lower.len() <= 8
            && lower
                .bytes()
                .all(|b| b.is_ascii_lowercase() || b.is_ascii_digit())
        {
            return lower;
        }
    }
    "pdf".to_owned()
}

/// Sanitizes `ware.id` into a safe filename token containing only `[a-zA-Z0-9_-]`.
pub fn sanitize_ware_id(ware_id: &str) -> String {
    let cleaned: String = ware_id
        .chars()
        .map(|c| {
            if c.is_ascii_alphanumeric() || c == '-' || c == '_' {
                c
            } else {
                '_'
            }
        })
        .collect();
    let trimmed = cleaned.trim_matches('_');
    if trimmed.is_empty() {
        "ware".to_owned()
    } else {
        trimmed.chars().take(96).collect()
    }
}

/// Computes the deterministic, traversal-safe local cache path for a lesson ware inside `cache_dir`.
pub fn ware_cache_file_path(cache_dir: &Path, ware: &LessonWareItem) -> PathBuf {
    let safe_id = sanitize_ware_id(&ware.id);
    let ext = sanitize_ware_extension(ware.file_type.as_deref());
    cache_dir.join(format!("ware_{safe_id}.{ext}"))
}

/// Validates a ware download (or redirect target) URL against scheme, SSRF, and host allowlist rules.
pub fn validate_ware_download_url(
    raw_url: &str,
    policy: &WareDownloadPolicy,
) -> QingMeiResult<reqwest::Url> {
    let trimmed = raw_url.trim();
    if trimmed.is_empty() {
        return Err(QingMeiError::InvalidInput("讲义链接无效".into()));
    }
    let url = reqwest::Url::parse(trimmed)
        .map_err(|_| QingMeiError::InvalidInput("讲义链接格式无效".into()))?;

    if !url.username().is_empty() || url.password().is_some() {
        return Err(QingMeiError::InvalidInput(
            "讲义链接不允许包含认证信息".into(),
        ));
    }

    let scheme = url.scheme();
    let Some(raw_host) = url.host_str() else {
        return Err(QingMeiError::InvalidInput("讲义链接缺少有效主机名".into()));
    };

    let host_unbracketed = raw_host
        .strip_prefix('[')
        .and_then(|s| s.strip_suffix(']'))
        .unwrap_or(raw_host);

    if let Ok(ip) = host_unbracketed.parse::<std::net::IpAddr>() {
        if policy.allow_loopback_http && ip.is_loopback() && matches!(scheme, "http" | "https") {
            return Ok(url);
        }
        return Err(QingMeiError::InvalidInput(
            "讲义链接禁止访问 IP 地址或内网地址".into(),
        ));
    }

    let domain = raw_host.trim_end_matches('.').to_ascii_lowercase();
    if domain.is_empty() {
        return Err(QingMeiError::InvalidInput("讲义链接域名无效".into()));
    }
    if domain == "localhost" || domain.ends_with(".localhost") {
        if policy.allow_loopback_http && matches!(scheme, "http" | "https") {
            return Ok(url);
        }
        return Err(QingMeiError::InvalidInput(
            "讲义链接禁止访问本地回环地址".into(),
        ));
    }
    if scheme != "https" {
        return Err(QingMeiError::InvalidInput(
            "讲义下载仅允许 HTTPS 安全协议".into(),
        ));
    }
    let allowed = if policy.allowed_host_suffixes.is_empty() {
        TRUSTED_WARE_HOST_SUFFIXES
            .iter()
            .any(|suffix| domain == *suffix || domain.ends_with(&format!(".{suffix}")))
    } else {
        policy.allowed_host_suffixes.iter().any(|raw_suffix| {
            let suffix = raw_suffix
                .trim()
                .trim_start_matches('.')
                .to_ascii_lowercase();
            !suffix.is_empty() && (domain == suffix || domain.ends_with(&format!(".{suffix}")))
        })
    };
    if !allowed {
        return Err(QingMeiError::InvalidInput(format!(
            "讲义域名不在可信白名单中: {domain}"
        )));
    }
    Ok(url)
}

/// Builds a hardened `reqwest::Client` for ware downloads with connect/total timeouts and a
/// custom redirect policy that rejects HTTP downgrades, private IPs, and untrusted hosts.
pub fn build_ware_download_client(policy: &WareDownloadPolicy) -> QingMeiResult<reqwest::Client> {
    let redirect_policy = policy.clone();
    let redirect = reqwest::redirect::Policy::custom(move |attempt| {
        if attempt.previous().len() >= 5 {
            return attempt.error("讲义下载重定向次数过多");
        }
        match validate_ware_download_url(attempt.url().as_str(), &redirect_policy) {
            Ok(_) => attempt.follow(),
            Err(err) => attempt.error(err.user_message()),
        }
    });

    let client = reqwest::Client::builder()
        .gzip(true)
        .connect_timeout(Duration::from_secs(10))
        .timeout(Duration::from_secs(120))
        .redirect(redirect)
        .user_agent("Mozilla/5.0 (Windows NT 10.0; Win64; x64) QingMeiClient/0.1")
        .build()?;
    Ok(client)
}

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
                name: val_str(t, &["typeTitle", "typeName", "name", "title"]).unwrap_or_default(),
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

        let resolved_product_type =
            if let Some(pt) = product_type_id.map(str::trim).filter(|s| !s.is_empty()) {
                Some(pt.to_owned())
            } else {
                self.my_course_types(business_type)
                    .await
                    .ok()
                    .and_then(|types| types.into_iter().find(|t| !t.id.is_empty()).map(|t| t.id))
            };

        let mut body = json!({
            "pageNum": page_num,
            "pageSize": page_size,
            "businessTypeId": business_type.id(),
        });
        if let Some(ref pt) = resolved_product_type {
            body["productType"] = json_id_value(pt);
        }

        let raw: Value = self
            .client
            .post_main("/api/course/page/mycourse", &body)
            .await?;

        let page_obj = raw
            .get("detailPage")
            .filter(|v| v.is_object())
            .unwrap_or(&raw);

        let arr = page_obj
            .get("records")
            .and_then(Value::as_array)
            .or_else(|| page_obj.get("list").and_then(Value::as_array))
            .or_else(|| raw.get("records").and_then(Value::as_array))
            .or_else(|| raw.get("list").and_then(Value::as_array))
            .or_else(|| raw.as_array())
            .cloned()
            .unwrap_or_default();

        let mut records: Vec<CourseSummary> = arr
            .iter()
            .map(|c| parse_course_summary(c, business_type, false))
            .collect();
        match tab {
            CourseFilterTab::Active => records.retain(|c| !c.is_expired),
            CourseFilterTab::Expired => records.retain(|c| c.is_expired),
            _ => {}
        }
        let total = val_u64(page_obj, &["total"])
            .or_else(|| val_u64(&raw, &["total"]))
            .unwrap_or(records.len() as u64);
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

    /// Lists open courses matching the given filters (`getOpenClass` -> `getOpenClassList` with `productTypeId`).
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

        let open_meta: Value = post_main_opt(
            self.client,
            "/api/office/zhuma/emall/getOpenClass",
            &json!({ "businessTypeId": query.business_type.id() }),
        )
        .await
        .ok()
        .flatten()
        .unwrap_or(Value::Null);
        let product_type_id =
            val_str(&open_meta, &["id", "productTypeId"]).unwrap_or_else(|| "108".to_owned());

        let req_body = json!({
            "propertyId": query.category_id.as_deref().filter(|s| !s.is_empty()).map(json_id_value).unwrap_or(Value::Null),
            "secondPropertyId": query.teacher_id.as_deref().filter(|s| !s.is_empty()).map(json_id_value).unwrap_or(Value::Null),
            "productTypeId": json_id_value(&product_type_id),
            "businessTypeId": query.business_type.id(),
            "pageFlag": true,
            "pageNum": page_num,
            "pageSize": page_size,
        });

        let raw: Value = match self
            .client
            .post_main::<Value>("/api/office/zhuma/emall/getOpenClassList", &req_body)
            .await
        {
            Ok(v) => v,
            Err(_) if query.category_id.is_none() && query.teacher_id.is_none() => {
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
            }
            Err(err) => return Err(err),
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

    /// Resolves `skuId` for a course product when not provided by the caller (e.g. Open Courses)
    /// by querying `CDN GET /api/emall/product/detail/static?productId=...&appname=zhuma&channel=zhumaWeb`.
    async fn resolve_static_product_and_sku(
        &self,
        product_id: &str,
        sku_id: Option<&str>,
    ) -> (Option<String>, Option<Value>) {
        if let Some(s) = sku_id.map(str::trim).filter(|s| !s.is_empty()) {
            return (Some(s.to_owned()), None);
        }
        if product_id.trim().is_empty() {
            return (None, None);
        }
        let static_val = get_cdn_opt::<Value>(
            self.client,
            "/api/emall/product/detail/static",
            &[
                ("productId", product_id.to_owned()),
                ("appname", "zhuma".to_owned()),
                ("channel", "zhumaWeb".to_owned()),
            ],
        )
        .await
        .ok()
        .flatten();

        let resolved_sku = static_val.as_ref().and_then(|v| {
            v.get("product")
                .and_then(|p| val_str(p, &["skuId", "productSpecId"]))
                .or_else(|| {
                    v.get("productSku")
                        .and_then(|s| val_str(s, &["skuId", "productSpecId", "id"]))
                })
                .or_else(|| {
                    v.get("skuList")
                        .or_else(|| v.get("productSpecList"))
                        .or_else(|| v.get("productSpecVoList"))
                        .or_else(|| v.get("skuVoList"))
                        .and_then(Value::as_array)
                        .and_then(|arr| arr.first())
                        .and_then(|s| val_str(s, &["skuId", "productSpecId", "id"]))
                })
                .or_else(|| val_str(v, &["skuId", "productSpecId"]))
        });

        (resolved_sku, static_val)
    }

    /// Fetches course package overview and chapter catalog (`POST /api/app/emall/product/coursePackage`).
    pub async fn package_detail(&self, package_id: &str) -> QingMeiResult<CoursePackageDetail> {
        self.package_detail_with_sku(package_id, None).await
    }

    /// Fetches course package overview and chapter catalog with an optional `skuId`
    /// (automatically resolved via `/api/emall/product/detail/static` when omitted).
    pub async fn package_detail_with_sku(
        &self,
        package_id: &str,
        sku_id: Option<&str>,
    ) -> QingMeiResult<CoursePackageDetail> {
        let uid = current_user_id(self.client).unwrap_or_default();
        let (resolved_sku, static_detail) = self
            .resolve_static_product_and_sku(package_id, sku_id)
            .await;
        let sku_str = resolved_sku.as_deref().unwrap_or("");

        let raw: Value = self
            .client
            .post_main(
                "/api/app/emall/product/coursePackage",
                &json!({
                    "productId": package_id,
                    "skuId": sku_str,
                    "userId": uid,
                    "level": 0,
                    "sortFlag": 0
                }),
            )
            .await?;

        let static_prod = static_detail
            .as_ref()
            .and_then(|d| d.get("product").or(Some(d)));
        let prod = raw
            .get("product")
            .filter(|v| v.is_object())
            .or(static_prod)
            .unwrap_or(&raw);

        let teachers_src = prod.get("teachers").and_then(Value::as_array).or_else(|| {
            static_prod
                .and_then(|sp| sp.get("teachers"))
                .and_then(Value::as_array)
        });
        let teachers: Vec<CourseTeacherInfo> = teachers_src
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

        let raw_chapters_arr = raw
            .get("packageProgressDTOList")
            .or_else(|| raw.get("chapters"))
            .and_then(Value::as_array)
            .cloned()
            .unwrap_or_default();

        let uid_ref = uid.as_str();
        let chapter_futs: Vec<_> = raw_chapters_arr
            .into_iter()
            .map(|c| {
                let node = parse_chapter_node(&c, None);
                async move {
                    if node.lessons.is_empty() && node.children.is_empty() && !sku_str.is_empty() {
                        self.expand_course_node_owned(package_id, sku_str, uid_ref, c, node, 0)
                            .await
                    } else {
                        node
                    }
                }
            })
            .collect();
        let chapters: Vec<CourseChapterNode> = run_bounded(chapter_futs, 6).await;

        let total_lessons = val_u64(prod, &["totalLessons", "lessonCount"])
            .or_else(|| val_u64(&raw, &["totalLessons"]))
            .map(|n| n as u32)
            .filter(|&n| n > 0)
            .unwrap_or_else(|| chapters.iter().map(count_chapter_lessons).sum());
        let learned_lessons = val_u64(prod, &["learnedLessons", "studyCount"])
            .or_else(|| val_u64(&raw, &["learnedLessons"]))
            .map(|n| n as u32)
            .filter(|&n| n > 0)
            .unwrap_or_else(|| chapters.iter().map(count_chapter_learned).sum());

        Ok(CoursePackageDetail {
            package_id: val_str(prod, &["productId", "id"])
                .unwrap_or_else(|| package_id.to_owned()),
            course_id: val_str(prod, &["id", "productId"]).unwrap_or_else(|| package_id.to_owned()),
            sku_id: resolved_sku.or_else(|| val_str(prod, &["skuId", "productSpecId"])),
            title: val_str(prod, &["title", "productName", "name"])
                .or_else(|| static_prod.and_then(|sp| val_str(sp, &["title", "productName"])))
                .unwrap_or_default(),
            subtitle: val_str(prod, &["sellPoint", "subtitle"])
                .or_else(|| static_prod.and_then(|sp| val_str(sp, &["sellPoint", "subtitle"]))),
            cover_url: val_str(prod, &["thumbnail", "coverUrl", "detailPage"])
                .or_else(|| static_prod.and_then(|sp| val_str(sp, &["thumbnail", "coverUrl"]))),
            intro_html: val_str(prod, &["description", "details", "introHtml"])
                .or_else(|| static_prod.and_then(|sp| val_str(sp, &["description", "details"]))),
            learned_rule_desc: val_str(&raw, &["learnedRuleDesc", "studyRuleDesc"]),
            teachers,
            total_lessons,
            learned_lessons,
            chapters,
        })
    }

    fn expand_course_node_owned<'b>(
        &'b self,
        product_id: &'b str,
        sku_id: &'b str,
        uid: &'b str,
        raw_node: Value,
        mut node: CourseChapterNode,
        depth: u8,
    ) -> std::pin::Pin<Box<dyn std::future::Future<Output = CourseChapterNode> + Send + 'b>> {
        Box::pin(async move {
            if depth >= 4 {
                return node;
            }
            let cat_flag = val_bool(&raw_node, &["catFlag"]).unwrap_or(false);
            let cata_id = raw_node
                .get("cataId")
                .or_else(|| raw_node.get("catId"))
                .or_else(|| raw_node.get("id"))
                .cloned()
                .unwrap_or(Value::Null);
            let pkg_id = raw_node
                .get("packageId")
                .cloned()
                .unwrap_or_else(|| json_id_value(product_id));
            let mut req_body = json!({
                "packageId": pkg_id,
                "cataId": cata_id,
                "productId": val_str(&raw_node, &["productId"]).unwrap_or_else(|| product_id.to_owned()),
                "skuId": sku_id,
                "userId": uid,
                "catFlag": cat_flag,
                "hasBuy": val_bool(&raw_node, &["hasBuy"]).unwrap_or(true),
                "sortFlag": val_u64(&raw_node, &["sortFlag"]).unwrap_or(0),
                "level": val_u64(&raw_node, &["level"]).unwrap_or(u64::from(depth)),
            });
            for extra in [
                "productValid",
                "transferFlag",
                "refundLockStatus",
                "coursePackageOrCatalog",
            ] {
                if let Some(v) = raw_node.get(extra) {
                    req_body[extra] = v.clone();
                }
            }

            if cat_flag {
                req_body["knowledgeLevel"] = json!(["A", "B", "C", "D", "E"]);
                if let Ok(Some(v)) = post_main_opt::<Value>(
                    self.client,
                    "/api/app/emall/product/queryMainVideo",
                    &req_body,
                )
                .await
                {
                    let arr = v
                        .as_array()
                        .or_else(|| v.get("list").and_then(Value::as_array))
                        .cloned()
                        .unwrap_or_default();
                    node.lessons = arr
                        .iter()
                        .enumerate()
                        .map(|(i, l)| parse_lesson_node(l, i as i32))
                        .collect();
                    if node.lesson_count == 0 {
                        node.lesson_count = node.lessons.len() as u32;
                    }
                    if node.learned_count == 0 {
                        node.learned_count =
                            node.lessons.iter().filter(|l| l.is_learned).count() as u32;
                    }
                }
            } else if let Ok(Some(v)) = post_main_opt::<Value>(
                self.client,
                "/api/app/emall/product/queryCatalogLayer",
                &req_body,
            )
            .await
            {
                let arr = v
                    .as_array()
                    .or_else(|| v.get("list").and_then(Value::as_array))
                    .cloned()
                    .unwrap_or_default();
                let parent_id = node.id.clone();
                let child_futs: Vec<_> = arr
                    .into_iter()
                    .map(|child_raw| {
                        let child_node = parse_chapter_node(&child_raw, Some(parent_id.clone()));
                        async move {
                            if child_node.lessons.is_empty() && child_node.children.is_empty() {
                                self.expand_course_node_owned(
                                    product_id,
                                    sku_id,
                                    uid,
                                    child_raw,
                                    child_node,
                                    depth + 1,
                                )
                                .await
                            } else {
                                child_node
                            }
                        }
                    })
                    .collect();
                node.children = run_bounded(child_futs, 6).await;
                if node.lesson_count == 0 {
                    node.lesson_count = node.children.iter().map(count_chapter_lessons).sum();
                }
                if node.learned_count == 0 {
                    node.learned_count = node.children.iter().map(count_chapter_learned).sum();
                }
            }
            node
        })
    }

    /// Fetches main video tree nodes (`POST /api/app/emall/product/queryMainVideo`).
    pub async fn video_tree(
        &self,
        package_id: &str,
        parent_id: Option<&str>,
    ) -> QingMeiResult<Vec<CourseChapterNode>> {
        self.video_tree_with_sku(package_id, parent_id, None).await
    }

    /// Fetches main video tree nodes with optional `skuId`.
    pub async fn video_tree_with_sku(
        &self,
        package_id: &str,
        parent_id: Option<&str>,
        sku_id: Option<&str>,
    ) -> QingMeiResult<Vec<CourseChapterNode>> {
        let uid = current_user_id(self.client).unwrap_or_default();
        let (resolved_sku, _) = self
            .resolve_static_product_and_sku(package_id, sku_id)
            .await;
        let body = json!({
            "productId": package_id,
            "packageId": json_id_value(package_id),
            "cataId": parent_id.map(json_id_value).unwrap_or(Value::Null),
            "skuId": resolved_sku.as_deref().unwrap_or(""),
            "userId": uid,
            "sortFlag": 0,
            "knowledgeLevel": ["A", "B", "C", "D", "E"],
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
        self.sub_videos_with_sku(package_id, lesson_id, None).await
    }

    /// Fetches sub-videos attached to a main lesson with optional `skuId`.
    pub async fn sub_videos_with_sku(
        &self,
        package_id: &str,
        lesson_id: &str,
        sku_id: Option<&str>,
    ) -> QingMeiResult<Vec<CourseLessonNode>> {
        let uid = current_user_id(self.client).unwrap_or_default();
        let (resolved_sku, _) = self
            .resolve_static_product_and_sku(package_id, sku_id)
            .await;
        let body = json!({
            "lessonsId": lesson_id,
            "productId": package_id,
            "packageId": json_id_value(package_id),
            "skuId": resolved_sku.as_deref().unwrap_or(""),
            "userId": uid,
            "knowledgeLevel": ["A", "B", "C", "D", "E"],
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
            .map(|(i, l)| {
                let mut node = parse_lesson_node(l, i as i32);
                node.is_sub_video = true;
                node
            })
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
        let mut effective_is_sub = is_sub_video;
        let mut detected_video_mark: i32 = if is_sub_video { 1 } else { 0 };

        // Mirror official Zhuma web client: probe `selectLessonsInfo` to detect `videoMark`
        // (`0` = main video -> `getLessonsInfoV3`, `1` = sub-video -> `getSubLessonsInfoV2`).
        if !is_sub_video {
            if let Ok(Some(meta)) = post_main_opt::<Value>(
                self.client,
                "/api/office/package/lesson/selectLessonsInfo",
                &json!({ "lessonId": lesson_id }),
            )
            .await
            {
                if let Some(mark) = val_u64(&meta, &["videoMark"]) {
                    detected_video_mark = mark as i32;
                    if mark == 1 {
                        effective_is_sub = true;
                    }
                }
            }
        }

        let path = if effective_is_sub {
            "/api/app/emall/product/getSubLessonsInfoV2"
        } else {
            "/api/office/emall/product/getLessonsInfoV3"
        };

        let (resolved_sku, _) = if sku_id.map(str::trim).is_none_or(str::is_empty) {
            if let Some(pid) = product_id.filter(|s| !s.trim().is_empty()) {
                self.resolve_static_product_and_sku(pid, None).await
            } else {
                (None, None)
            }
        } else {
            (sku_id.map(str::to_owned), None)
        };

        let body = json!({
            "productId": product_id.unwrap_or(""),
            "lessonId": lesson_id,
            "skuId": resolved_sku.as_deref().unwrap_or(""),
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
        // Upstream `getLessonsInfoV3` / `getSubLessonsInfoV2` returns `lastPlayPosition` in milliseconds.
        // Convert to seconds here so all downstream consumers (FFI, Flutter TCPlayer `startTime`, UI)
        // share unified seconds semantics.
        if info.last_play_position > 0 {
            info.last_play_position /= 1000;
        }
        if info.lesson_id.is_empty() {
            info.lesson_id = lesson_id.to_owned();
        }
        if info.video_mark == 0 {
            info.video_mark = detected_video_mark;
        }
        if info.app_id.is_none() {
            info.app_id = info.video_sign.as_ref().map(|vs| vs.app_id.clone());
        }
        if info.license_url.is_none() {
            info.license_url = Some(DEFAULT_LICENSE_URL.to_owned());
        }
        if let Some(ref mut wm) = info.water_mark_dto {
            if wm.phone.is_none() && wm.text.is_none() {
                if let Ok(Some(creds)) = self.client.session_store().load() {
                    if let Some(phone) = creds
                        .masked_phone
                        .filter(|m| !m.is_empty())
                        .or_else(|| creds.nickname.filter(|n| !n.is_empty()))
                    {
                        wm.phone = Some(phone.clone());
                        wm.text = Some(format!("用户{phone}"));
                    }
                }
            }
        }
        info.supports_audio_only = info.audio_psign.as_deref().is_some_and(|s| !s.is_empty())
            || info.audio_url.as_deref().is_some_and(|s| !s.is_empty());

        Ok(info)
    }

    /// Reports lesson playback progress & study duration heartbeat (`POST /api/heart/beat/jump`).
    ///
    /// Mirrors `chunk.LessonsVideo.js` (`yt`): converts seconds to milliseconds for `playPos` / `duration`,
    /// formats `moment` in Beijing time (`UTC+8`), and sends `playStatus` (`0` paused / `1` playing).
    pub async fn report_heartbeat(&self, req: &LessonHeartbeatRequest) -> QingMeiResult<()> {
        let now_cn = Utc::now() + chrono::Duration::hours(8);
        let moment = now_cn.format("%Y-%m-%d %H:%M:%S").to_string();
        let play_pos_ms = (req.play_pos_secs.max(0.0) * 1000.0).floor() as u64;
        let duration_ms = (req.duration_secs.max(0.0) * 1000.0).floor() as u64;
        let view_time = if req.view_time_ms == 0 {
            60_000
        } else {
            req.view_time_ms
        };
        let playback_rate = if req.playback_rate <= 0.0 {
            1.0
        } else {
            req.playback_rate
        };

        let body = json!({
            "tips": req.tips.as_deref().unwrap_or(""),
            "playbackRate": playback_rate,
            "duration": duration_ms,
            "playStatus": if req.is_paused { 0 } else { 1 },
            "clientType": "PC",
            "productId": req.product_id,
            "playPos": play_pos_ms,
            "viewTime": view_time,
            "playStats": if req.is_live { "live" } else { "vod" },
            "lessonId": req.lesson_id,
            "skuId": req.sku_id.as_deref().unwrap_or(""),
            "moment": moment,
            "whetherAudition": i32::from(req.whether_audition),
            "isTerminus": i32::from(req.is_ended),
        });
        post_main_unit(self.client, "/api/heart/beat/jump", &body).await
    }

    /// Fetches TalkCloud live classroom entry parameters (`POST /api/office/live/tencent/entryParams`).
    pub async fn live_entry_params(
        &self,
        serial: &str,
        product_id: &str,
        sku_id: Option<&str>,
    ) -> QingMeiResult<LiveEntryInfo> {
        let uid = current_user_id(self.client).unwrap_or_default();
        let resolved_sku =
            if sku_id.map(str::trim).is_none_or(str::is_empty) && !product_id.trim().is_empty() {
                self.resolve_static_product_and_sku(product_id, None)
                    .await
                    .0
            } else {
                sku_id.map(str::to_owned)
            };
        let raw: Value = self
            .client
            .post_main(
                "/api/office/live/tencent/entryParams",
                &json!({
                    "serial": serial,
                    "productId": product_id,
                    "skuId": resolved_sku.as_deref().unwrap_or(""),
                    "userType": "2",
                }),
            )
            .await?;

        let domain = val_str(&raw, &["domain"]);
        let ts = val_str(&raw, &["ts"]).unwrap_or_default();
        let auth = val_str(&raw, &["auth"]).unwrap_or_default();
        let username = val_str(&raw, &["username"]).unwrap_or_default();
        let userpassword = val_str(&raw, &["userpassword"]).unwrap_or_default();
        let extradata = val_str(&raw, &["extradata"]).unwrap_or_default();

        let encoded_user = crate::signer::encode_path_segment(&username);
        let entry_url = if let Some(ref d) = domain {
            let enc_domain = crate::signer::encode_path_segment(d);
            let enc_serial = crate::signer::encode_path_segment(serial);
            let enc_uid = crate::signer::encode_path_segment(&uid);
            let enc_ts = crate::signer::encode_path_segment(&ts);
            let enc_auth = crate::signer::encode_path_segment(&auth);
            let enc_pwd = crate::signer::encode_path_segment(&userpassword);
            let mut url = format!(
                "https://global.talk-cloud.net/WebAPI/entry/domain/{enc_domain}/serial/{enc_serial}/username/{encoded_user}/usertype/2/pid/{enc_uid}/ts/{enc_ts}/auth/{enc_auth}/userpassword/{enc_pwd}"
            );
            if !extradata.is_empty() {
                let enc_extra = crate::signer::encode_path_segment(&extradata);
                url.push_str(&format!("/extradata/{enc_extra}"));
            }
            url
        } else {
            val_str(&raw, &["url", "entryUrl"]).unwrap_or_default()
        };

        Ok(LiveEntryInfo {
            serial: serial.to_owned(),
            domain,
            entry_url,
        })
    }

    /// Lists downloadable handouts / PDF wares (`POST /api/office/emall/product/getLessonWareListV2`).
    pub async fn lesson_wares(&self, lesson_id: &str) -> QingMeiResult<Vec<LessonWareItem>> {
        self.lesson_wares_for_course(lesson_id, None, None).await
    }

    /// Lists downloadable handouts / PDF wares with optional `productId`/`skuId` context
    /// so watermarked PDF URLs can be resolved via `getWareWithWatermarkV2`.
    pub async fn lesson_wares_for_course(
        &self,
        lesson_id: &str,
        product_id: Option<&str>,
        sku_id: Option<&str>,
    ) -> QingMeiResult<Vec<LessonWareItem>> {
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
            .or_else(|| raw.get("wareList").and_then(Value::as_array))
            .or_else(|| raw.get("records").and_then(Value::as_array))
            .cloned()
            .unwrap_or_default();

        let prod_opt = product_id
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(str::to_owned);
        let sku_opt = sku_id
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(str::to_owned);

        Ok(arr
            .iter()
            .map(|w| {
                let id = val_str(w, &["fileId", "id", "wareId"]).unwrap_or_default();
                let title = val_str(w, &["showName", "wareName", "fileName", "title", "name"])
                    .unwrap_or_default();
                let file_url = val_str(w, &["fileUrl", "wareUrl", "url"]).unwrap_or_default();
                let file_type = val_str(w, &["fileType", "type"])
                    .or_else(|| infer_ware_file_type(&title, &file_url));
                LessonWareItem {
                    id,
                    lesson_id: lesson_id.to_owned(),
                    title,
                    file_url,
                    file_type,
                    file_size_bytes: val_u64(w, &["fileSize", "size"]),
                    local_cached_path: None,
                    product_id: prod_opt.clone(),
                    sku_id: sku_opt.clone(),
                }
            })
            .collect())
    }

    /// Resolves a watermarked downloadable URL for a lesson ware via
    /// `POST /api/office/app/emall/getWareWithWatermarkV2`, falling back to `ware.file_url`.
    pub async fn resolve_ware_download_url(&self, ware: &LessonWareItem) -> QingMeiResult<String> {
        let raw_url = ware.file_url.trim();
        let has_context = ware
            .product_id
            .as_deref()
            .is_some_and(|s| !s.trim().is_empty());

        if has_context || !raw_url.starts_with("https://") {
            let uid = current_user_id(self.client).unwrap_or_default();
            let product_id = ware.product_id.as_deref().unwrap_or("");
            let resolved_sku = if ware
                .sku_id
                .as_deref()
                .map(str::trim)
                .is_none_or(str::is_empty)
                && !product_id.is_empty()
            {
                self.resolve_static_product_and_sku(product_id, None)
                    .await
                    .0
            } else {
                ware.sku_id.clone()
            };

            if let Ok(Some(resp)) = post_main_opt::<Value>(
                self.client,
                "/api/office/app/emall/getWareWithWatermarkV2",
                &json!({
                    "userId": uid,
                    "productId": product_id,
                    "skuId": resolved_sku.as_deref().unwrap_or(""),
                    "fileId": ware.id,
                    "fileUrl": raw_url,
                }),
            )
            .await
            {
                if let Some(signed_url) = val_str(&resp, &["fileUrl", "wareUrl", "url"]) {
                    let trimmed = signed_url.trim();
                    if trimmed.starts_with("https://") || trimmed.starts_with("http://") {
                        return Ok(trimmed.to_owned());
                    }
                }
            }
        }

        if raw_url.is_empty() {
            return Err(QingMeiError::InvalidInput("讲义链接无效".into()));
        }
        Ok(raw_url.to_owned())
    }

    /// Streams a validated ware URL to `dest_path` using a unique temporary file (`create_new(true)`
    /// + Drop cleanup + size limit + atomic rename).
    pub async fn download_ware_to_path(
        &self,
        url: &str,
        dest_path: &Path,
        policy: &WareDownloadPolicy,
    ) -> QingMeiResult<u64> {
        static WARE_TMP_SEQ: AtomicU64 = AtomicU64::new(0);

        let validated = validate_ware_download_url(url, policy)?;
        let parent = dest_path
            .parent()
            .filter(|p| !p.as_os_str().is_empty())
            .ok_or_else(|| QingMeiError::InvalidInput("讲义缓存目标路径无效".into()))?;
        std::fs::create_dir_all(parent)?;

        let custom_client;
        let http = if policy == &WareDownloadPolicy::default() {
            self.client.download_http()
        } else {
            custom_client = build_ware_download_client(policy)?;
            &custom_client
        };

        let mut resp = http.get(validated).send().await?;
        if !resp.status().is_success() {
            return Err(QingMeiError::Api {
                status: i32::from(resp.status().as_u16()),
                code: Some(resp.status().as_u16().to_string()),
                message: format!("讲义下载失败（HTTP {}）", resp.status().as_u16()),
                trace_id: None,
            });
        }
        if let Some(content_len) = resp.content_length() {
            if content_len > policy.max_bytes {
                return Err(QingMeiError::InvalidInput(format!(
                    "讲义文件超过大小上限（{} MB）",
                    policy.max_bytes / (1024 * 1024)
                )));
            }
        }

        let file_name = dest_path
            .file_name()
            .and_then(|n| n.to_str())
            .unwrap_or("ware.pdf");
        let pid = std::process::id();
        let seq = WARE_TMP_SEQ.fetch_add(1, Ordering::Relaxed);
        let tmp_path = parent.join(format!(".{file_name}.tmp.{pid}.{seq}"));

        struct TempFileGuard<'a> {
            path: &'a Path,
            disarmed: bool,
        }
        impl Drop for TempFileGuard<'_> {
            fn drop(&mut self) {
                if !self.disarmed {
                    let _ = std::fs::remove_file(self.path);
                }
            }
        }

        let mut guard = TempFileGuard {
            path: &tmp_path,
            disarmed: false,
        };

        let total_bytes = {
            let file = std::fs::OpenOptions::new()
                .write(true)
                .create_new(true)
                .open(&tmp_path)?;
            let mut writer = BufWriter::new(file);
            let mut written: u64 = 0;

            while let Some(chunk) = resp.chunk().await? {
                written = written.saturating_add(chunk.len() as u64);
                if written > policy.max_bytes {
                    return Err(QingMeiError::InvalidInput(format!(
                        "讲义文件超过大小上限（{} MB）",
                        policy.max_bytes / (1024 * 1024)
                    )));
                }
                writer.write_all(&chunk)?;
            }
            writer.flush()?;
            writer
                .into_inner()
                .map_err(|e| QingMeiError::Storage(e.to_string()))?
                .sync_all()?;
            written
        };

        std::fs::rename(&tmp_path, dest_path)?;
        guard.disarmed = true;
        Ok(total_bytes)
    }

    /// Downloads a PDF ware into `cache_dir` (checking local DB and disk cache first for offline
    /// support) and records it in SQLite `cached_wares`.
    pub async fn cache_ware_pdf(
        &self,
        db: &QingMeiDatabase,
        cache_dir: &Path,
        ware: &LessonWareItem,
    ) -> QingMeiResult<LessonWareItem> {
        self.cache_ware_pdf_with_policy(db, cache_dir, ware, &WareDownloadPolicy::default())
            .await
    }

    /// Same as [`Self::cache_ware_pdf`] with an explicit [`WareDownloadPolicy`] (e.g. custom host
    /// allowlist, size cap, or local loopback mock server in integration tests).
    pub async fn cache_ware_pdf_with_policy(
        &self,
        db: &QingMeiDatabase,
        cache_dir: &Path,
        ware: &LessonWareItem,
        policy: &WareDownloadPolicy,
    ) -> QingMeiResult<LessonWareItem> {
        // 1. Offline-first check via SQLite `cached_wares`.
        if let Some(existing_path) = db.get_cached_ware_path(&ware.id)? {
            let mut updated = ware.clone();
            if let Ok(meta) = std::fs::metadata(&existing_path) {
                updated.file_size_bytes = Some(meta.len());
            }
            updated.local_cached_path = Some(existing_path);
            return Ok(updated);
        }

        // 2. Offline-first check via deterministic sanitized disk cache path.
        let dest_path = ware_cache_file_path(cache_dir, ware);
        if !dest_path.starts_with(cache_dir) {
            return Err(QingMeiError::InvalidInput("讲义缓存路径越界".into()));
        }
        if dest_path.exists() {
            let path_str = dest_path.to_string_lossy().into_owned();
            let _ = db.upsert_cached_ware(
                &ware.id,
                &ware.lesson_id,
                &ware.title,
                &ware.file_url,
                &path_str,
            );
            let mut updated = ware.clone();
            if let Ok(meta) = std::fs::metadata(&dest_path) {
                updated.file_size_bytes = Some(meta.len());
            }
            updated.local_cached_path = Some(path_str);
            return Ok(updated);
        }

        // 3. Cache miss: resolve watermarked download URL, validate, stream-download, and record.
        let download_url = self.resolve_ware_download_url(ware).await?;
        let total_bytes = self
            .download_ware_to_path(&download_url, &dest_path, policy)
            .await?;

        let path_str = dest_path.to_string_lossy().into_owned();
        db.upsert_cached_ware(
            &ware.id,
            &ware.lesson_id,
            &ware.title,
            &download_url,
            &path_str,
        )?;

        let mut updated = ware.clone();
        updated.file_url = download_url;
        updated.file_size_bytes = Some(total_bytes);
        updated.local_cached_path = Some(path_str);
        Ok(updated)
    }

    /// Fetches AI video summary and knowledge nodes
    /// (`GET /api/video/summery/node/{fileId}` + `POST /api/crmKnowledgeVideo/queryVideoKnowledgeList`).
    pub async fn ai_video_summary(&self, file_id: &str) -> QingMeiResult<AiVideoSummary> {
        let path = format!("/api/video/summery/node/{file_id}");
        let knowledge_body = json!({ "videoId": file_id });
        let (summery_res, knowledge_res) = tokio::join!(
            get_main_opt::<Value>(self.client, &path, &[]),
            post_main_opt::<Value>(
                self.client,
                "/api/crmKnowledgeVideo/queryVideoKnowledgeList",
                &knowledge_body,
            ),
        );
        if let Err(QingMeiError::SessionExpired(msg)) = summery_res {
            return Err(QingMeiError::SessionExpired(msg));
        }
        if let Err(QingMeiError::SessionExpired(msg)) = knowledge_res {
            return Err(QingMeiError::SessionExpired(msg));
        }

        let summery_raw = summery_res.ok().flatten().unwrap_or(Value::Null);
        let knowledge_raw = knowledge_res.ok().flatten().unwrap_or(Value::Null);

        let mut summary_text = val_str(&summery_raw, &["summary", "summaryText", "title"]);
        let mut outline_html = val_str(&summery_raw, &["outlineHtml", "html"]);

        // 1. Parse `queryVideoKnowledgeList` -> `{ knowledge: [{ videoTime, knowledgeContent: [...] }] }`
        let mut knowledge_nodes = Vec::new();
        if let Some(arr) = knowledge_raw
            .get("knowledge")
            .and_then(Value::as_array)
            .or_else(|| knowledge_raw.as_array())
        {
            for (group_idx, node) in arr.iter().enumerate() {
                let start_secs = if let Some(vt) = node.get("videoTime") {
                    parse_video_time_ms_to_secs(Some(vt))
                } else {
                    parse_video_time_secs(node.get("startSecs").or_else(|| node.get("startTime")))
                };
                let end_secs = node
                    .get("endSecs")
                    .or_else(|| node.get("endTime"))
                    .map(|v| parse_video_time_secs(Some(v)));

                if let Some(kc_arr) = node.get("knowledgeContent").and_then(Value::as_array) {
                    for (item_idx, entry) in kc_arr.iter().enumerate() {
                        let text = match entry {
                            Value::String(s) => s.trim().to_owned(),
                            Value::Object(_) => {
                                val_str(entry, &["knowledge", "title", "name", "content"])
                                    .unwrap_or_default()
                            }
                            _ => String::new(),
                        };
                        if text.is_empty() {
                            continue;
                        }
                        let item_id = if entry.is_object() {
                            val_str(entry, &["knowledgeId", "setId", "id"])
                        } else {
                            None
                        }
                        .unwrap_or_else(|| format!("kv-{group_idx}-{item_idx}"));
                        knowledge_nodes.push(AiKnowledgeNode {
                            id: item_id,
                            title: text,
                            start_secs,
                            end_secs,
                            summary: None,
                        });
                    }
                    continue;
                }

                let title =
                    val_str(node, &["title", "name", "content", "knowledge"]).unwrap_or_default();
                if !title.is_empty() {
                    knowledge_nodes.push(AiKnowledgeNode {
                        id: val_str(node, &["id", "knowledgeId", "setId"])
                            .unwrap_or_else(|| format!("kv-{group_idx}")),
                        title,
                        start_secs,
                        end_secs,
                        summary: val_str(node, &["summary", "desc", "description"]),
                    });
                }
            }
        }

        // 2. Parse `/api/video/summery/node/{fileId}` mind-map tree (`content`, `time`, `timeLong`, `children`)
        let mut summery_nodes = Vec::new();
        let mut outline_buf = String::new();
        let mut top_topics = Vec::new();

        let roots: Vec<&Value> = match &summery_raw {
            Value::Array(arr) => arr.iter().collect(),
            Value::Object(_) => {
                if let Some(children) = summery_raw.get("children").and_then(Value::as_array) {
                    if val_str(&summery_raw, &["content"]).is_some() {
                        vec![&summery_raw]
                    } else {
                        children.iter().collect()
                    }
                } else if val_str(&summery_raw, &["content"]).is_some() {
                    vec![&summery_raw]
                } else {
                    Vec::new()
                }
            }
            _ => Vec::new(),
        };

        if !roots.is_empty() {
            outline_buf.push_str("<ul>");
            let mut counter = 0usize;
            for root in &roots {
                if let Some(c) = val_str(root, &["content", "title", "name", "topic"]) {
                    top_topics.push(c);
                }
                collect_summery_tree(root, 0, &mut counter, &mut summery_nodes, &mut outline_buf);
            }
            outline_buf.push_str("</ul>");
        }

        if summary_text.is_none() && !top_topics.is_empty() {
            summary_text = Some(top_topics.join(" · "));
        }
        if outline_html.is_none() && !summery_nodes.is_empty() && outline_buf != "<ul></ul>" {
            outline_html = Some(outline_buf);
        }
        if knowledge_nodes.is_empty() && !summery_nodes.is_empty() {
            knowledge_nodes = summery_nodes;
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
        self.after_class_exercises_full(lesson_id, None, None, false)
            .await
    }

    /// Full variant forwarding `productId`, `videoId`, and `childFlag` to `getAfterClassExercises`.
    pub async fn after_class_exercises_full(
        &self,
        lesson_id: &str,
        product_id: Option<&str>,
        video_id: Option<&str>,
        is_sub_video: bool,
    ) -> QingMeiResult<Vec<AfterClassExerciseItem>> {
        let raw: Value = post_main_opt(
            self.client,
            "/api/question/catalog/getAfterClassExercises",
            &json!({
                "productId": product_id.unwrap_or(""),
                "lessonId": lesson_id,
                "videoId": video_id.unwrap_or(""),
                "childFlag": is_sub_video,
            }),
        )
        .await?
        .unwrap_or(Value::Null);

        let items: Vec<Value> = if let Some(arr) = raw
            .as_array()
            .or_else(|| raw.get("list").and_then(Value::as_array))
            .or_else(|| raw.get("records").and_then(Value::as_array))
        {
            arr.clone()
        } else if raw.is_object()
            && (val_str(
                &raw,
                &[
                    "id",
                    "afterClassExercisesId",
                    "catalogId",
                    "paperId",
                    "content",
                    "title",
                    "name",
                ],
            )
            .is_some()
                || raw.get("checkReport").is_some())
        {
            vec![raw]
        } else {
            Vec::new()
        };

        Ok(items
            .iter()
            .map(|e| AfterClassExerciseItem {
                exercise_id: val_str(
                    e,
                    &["afterClassExercisesId", "id", "exerciseId", "catalogId"],
                )
                .unwrap_or_default(),
                lesson_id: lesson_id.to_owned(),
                paper_id: val_str(e, &["catalogId", "paperId", "id", "afterClassExercisesId"])
                    .unwrap_or_default(),
                title: val_str(e, &["content", "title", "name", "catalogName"])
                    .unwrap_or_else(|| "随堂课后练习".to_owned()),
                question_count: val_u64(e, &["questionCount", "count", "totalCount"]).unwrap_or(0)
                    as u32,
                done_count: val_u64(e, &["doneCount", "schedule", "finishCount"]).unwrap_or(0)
                    as u32,
                accuracy: val_f32(e, &["accuracy"]),
                question_type_id: val_str(e, &["questionTypeId"]),
                answer_id: val_str(e, &["answerId"]),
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
        self.course_notes_with_spec(course_id, lesson_id, None, page_num, page_size)
            .await
    }

    /// Lists course notes with an explicit or auto-resolved `productSpecId` (`skuId`).
    pub async fn course_notes_with_spec(
        &self,
        course_id: Option<&str>,
        lesson_id: Option<&str>,
        spec_id: Option<&str>,
        page_num: u32,
        page_size: u32,
    ) -> QingMeiResult<PageResult<CourseNoteItem>> {
        let page_num = page_num.max(1);
        let page_size = if page_size == 0 { 10 } else { page_size };

        if let (Some(cid), Some(lid)) = (
            course_id.filter(|s| !s.is_empty()),
            lesson_id.filter(|s| !s.is_empty()),
        ) {
            let resolved_spec = if spec_id.map(str::trim).is_none_or(str::is_empty) {
                self.resolve_static_product_and_sku(cid, None).await.0
            } else {
                spec_id.map(str::to_owned)
            };

            let raw = post_main_opt::<Value>(
                self.client,
                "/api/mynote/one",
                &json!({
                    "productId": cid,
                    "lessonId": lid,
                    "productSpecId": resolved_spec.as_deref().unwrap_or("")
                }),
            )
            .await?;

            let mut records = match raw {
                Some(ref v)
                    if v.is_object() && val_str(v, &["id", "noteContent", "content"]).is_some() =>
                {
                    let mut note = parse_course_note(v, Some(cid), Some(lid));
                    if note.spec_id.is_none() {
                        note.spec_id = resolved_spec.clone();
                    }
                    vec![note]
                }
                _ => Vec::new(),
            };
            // Fallback to paginated course notes filtered by `lessonId` when `/api/mynote/one` is empty
            // (matches `docs/ipc-contract.md`).
            if records.is_empty() {
                if let Ok(Some(page_raw)) = post_main_opt::<Value>(
                    self.client,
                    "/api/mynote/my/note/list/page",
                    &json!({
                        "productId": cid,
                        "productSpecId": resolved_spec.as_deref().unwrap_or(""),
                        "pageSize": 50,
                        "pageNum": 1,
                    }),
                )
                .await
                {
                    let page_arr = page_raw
                        .get("records")
                        .and_then(Value::as_array)
                        .or_else(|| page_raw.get("list").and_then(Value::as_array))
                        .or_else(|| page_raw.as_array())
                        .cloned()
                        .unwrap_or_default();
                    for item in &page_arr {
                        let parsed = parse_course_note(item, Some(cid), None);
                        if parsed.lesson_id == lid {
                            records.push(parsed);
                        }
                    }
                }
            }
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
            let resolved_spec = if spec_id.map(str::trim).is_none_or(str::is_empty) {
                self.resolve_static_product_and_sku(cid, None).await.0
            } else {
                spec_id.map(str::to_owned)
            };
            (
                "/api/mynote/my/note/list/page",
                json!({
                    "productId": cid,
                    "productSpecId": resolved_spec.as_deref().unwrap_or(""),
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

        // `/api/mynote/my/note/list/productspec` returns course-spec summary rows
        // (`productId`, `productSpecId`, `noteNum`) without `noteContent`. When listing all
        // notes, hydrate individual notes concurrently via `/api/mynote/my/note/list/page`.
        if course_id.is_none()
            && !arr.is_empty()
            && arr.iter().all(|v| {
                val_str(v, &["noteContent", "content"]).is_none()
                    && val_str(v, &["productId"]).is_some()
            })
        {
            let outer_total = val_u64(&raw, &["total"]).unwrap_or(arr.len() as u64);
            let spec_targets: Vec<(String, String, Option<String>)> = arr
                .iter()
                .take(10)
                .filter_map(|group| {
                    let pid = val_str(group, &["productId"])?;
                    let spec_id = val_str(group, &["productSpecId", "skuId"]).unwrap_or_default();
                    let course_title = val_str(group, &["productName", "title", "courseTitle"]);
                    Some((pid, spec_id, course_title))
                })
                .collect();

            let note_futs: Vec<_> = spec_targets
                .into_iter()
                .map(|(pid, spec_id, course_title)| async move {
                    let body = json!({
                        "productId": pid,
                        "productSpecId": spec_id,
                        "pageSize": page_size,
                        "pageNum": 1,
                    });
                    let res =
                        post_main_opt::<Value>(self.client, "/api/mynote/my/note/list/page", &body)
                            .await;
                    match res {
                        Err(QingMeiError::SessionExpired(msg)) => {
                            Err(QingMeiError::SessionExpired(msg))
                        }
                        Ok(Some(page_raw)) => {
                            let page_arr = page_raw
                                .get("records")
                                .and_then(Value::as_array)
                                .or_else(|| page_raw.get("list").and_then(Value::as_array))
                                .or_else(|| page_raw.as_array())
                                .cloned()
                                .unwrap_or_default();
                            let notes: Vec<CourseNoteItem> = page_arr
                                .iter()
                                .map(|item| {
                                    let mut note = parse_course_note(item, Some(&pid), None);
                                    if note.course_title.is_none() {
                                        note.course_title = course_title.clone();
                                    }
                                    if note.spec_id.is_none() && !spec_id.is_empty() {
                                        note.spec_id = Some(spec_id.clone());
                                    }
                                    note
                                })
                                .collect();
                            Ok(notes)
                        }
                        _ => Ok(Vec::new()),
                    }
                })
                .collect();
            let batches = run_bounded(note_futs, 6).await;

            let mut expanded = Vec::new();
            for batch in batches {
                expanded.extend(batch?);
            }
            let total = expanded.len() as u64;
            let has_more = (u64::from(page_num) * u64::from(page_size)) < outer_total;
            return Ok(PageResult {
                records: expanded,
                total,
                page_num,
                page_size,
                has_more,
            });
        }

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
        let resolved_spec = if request
            .spec_id
            .as_deref()
            .map(str::trim)
            .is_none_or(str::is_empty)
            && !request.course_id.trim().is_empty()
        {
            self.resolve_static_product_and_sku(&request.course_id, None)
                .await
                .0
        } else {
            request.spec_id.clone()
        };

        let (path, body) =
            if let Some(ref note_id) = request.note_id.as_deref().filter(|s| !s.is_empty()) {
                (
                    "/api/mynote/update",
                    json!({
                        "id": note_id,
                        "noteContent": request.content,
                        "noteStatus": 0,
                    }),
                )
            } else {
                (
                    "/api/mynote/add",
                    json!({
                        "noteContent": request.content,
                        "productId": request.course_id,
                        "productSpecId": resolved_spec.as_deref().unwrap_or(""),
                        "lessonId": request.lesson_id,
                        "noteStatus": 0,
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
            spec_id: resolved_spec,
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
    pub async fn duration_rank(
        &self,
        period: RankPeriod,
    ) -> QingMeiResult<CourseDurationRankBoard> {
        self.duration_rank_for_course("", None, period).await
    }

    /// Fetches the course play duration rank leaderboard for a specific course and spec.
    ///
    /// Zhuma's live `/api/course/duration/rank` expects integer `statisticsUnit`:
    /// `1` = 日榜 (Daily), `2` = 周榜 (Weekly), `3` = 月榜 (Monthly), `0` = 总榜 (Total).
    pub async fn duration_rank_for_course(
        &self,
        course_id: &str,
        spec_id: Option<&str>,
        period: RankPeriod,
    ) -> QingMeiResult<CourseDurationRankBoard> {
        let unit: u8 = match period {
            RankPeriod::Daily => 1,
            RankPeriod::Weekly => 2,
            RankPeriod::Monthly => 3,
            RankPeriod::Total => 0,
        };
        let resolved_spec =
            if spec_id.map(str::trim).is_none_or(str::is_empty) && !course_id.trim().is_empty() {
                self.resolve_static_product_and_sku(course_id, None).await.0
            } else {
                spec_id.map(str::to_owned)
            };
        let raw: Value = post_main_opt(
            self.client,
            "/api/course/duration/rank",
            &json!({
                "productId": course_id,
                "productSpecId": resolved_spec.as_deref().unwrap_or(""),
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
            .filter(|v| {
                val_str(v, &["nickname", "userName", "name", "userId"]).is_some()
                    || v.get("rankOrder").is_some()
                    || v.get("rank").is_some()
                    || v.get("hourNum").is_some()
                    || v.get("minuteNum").is_some()
            })
            .map(|v| parse_rank_entry(v, 0, true));

        Ok(CourseDurationRankBoard {
            period,
            my_rank,
            entries,
        })
    }

    /// Fetches course companion Daily Question header, today's question, and paginated past questions
    /// (`selectTitleThumbSkuNameByProductIdAndSkuId`, `todayQuestion`, `getPastQuestions`).
    pub async fn daily_questions(
        &self,
        product_id: &str,
        sku_id: Option<&str>,
        page_num: u32,
        page_size: u32,
    ) -> QingMeiResult<DailyQuestionPage> {
        let page_num = page_num.max(1);
        let page_size = if page_size == 0 { 10 } else { page_size };
        let resolved_sku =
            if sku_id.map(str::trim).is_none_or(str::is_empty) && !product_id.trim().is_empty() {
                self.resolve_static_product_and_sku(product_id, None)
                    .await
                    .0
                    .unwrap_or_default()
            } else {
                sku_id.unwrap_or("").trim().to_owned()
            };

        let header_body = json!({
            "skuId": resolved_sku,
            "productId": product_id,
        });
        let today_body = json!({ "skuId": resolved_sku });
        let past_body = json!({
            "skuId": resolved_sku,
            "pageSize": page_size,
            "pageNum": page_num,
        });
        let (header_res, today_res, past_res) = tokio::join!(
            post_main_opt::<Value>(
                self.client,
                "/api/office/emall/product/selectTitleThumbSkuNameByProductIdAndSkuId",
                &header_body,
            ),
            post_main_opt::<Value>(
                self.client,
                "/api/office/everydayOneQuestion/todayQuestion",
                &today_body,
            ),
            post_main_opt::<Value>(
                self.client,
                "/api/office/everydayOneQuestion/getPastQuestions",
                &past_body,
            ),
        );

        if let Err(QingMeiError::SessionExpired(msg)) = header_res {
            return Err(QingMeiError::SessionExpired(msg));
        }
        if let Err(QingMeiError::SessionExpired(msg)) = today_res {
            return Err(QingMeiError::SessionExpired(msg));
        }
        let past_raw = past_res?.unwrap_or(Value::Null);

        let header = header_res.ok().flatten().and_then(|v| {
            let pname = val_str(&v, &["productName", "title"])?;
            Some(DailyQuestionCourseHeader {
                product_id: product_id.to_owned(),
                sku_id: resolved_sku.clone(),
                product_name: pname,
                sku_name: val_str(&v, &["skuName"]),
                detail_page: val_str(&v, &["detailPage", "thumbnail"]),
            })
        });

        let today = today_res
            .ok()
            .flatten()
            .and_then(|v| parse_daily_question_item(&v));

        let arr = past_raw
            .get("records")
            .and_then(Value::as_array)
            .or_else(|| past_raw.get("list").and_then(Value::as_array))
            .or_else(|| past_raw.as_array())
            .cloned()
            .unwrap_or_default();

        let records: Vec<DailyQuestionItem> =
            arr.iter().filter_map(parse_daily_question_item).collect();
        let total = val_u64(&past_raw, &["total"]).unwrap_or(records.len() as u64);
        let has_more = (u64::from(page_num) * u64::from(page_size)) < total;

        Ok(DailyQuestionPage {
            header,
            today,
            past: PageResult {
                records,
                total,
                page_num,
                page_size,
                has_more,
            },
        })
    }

    /// Fetches full Daily Question detail including ban check, reference answer, user's answer,
    /// and peer answers (`getTodayQuestion`, `banned/check/result`, `myAnswer`, `otherAnswer`).
    pub async fn daily_question_detail(
        &self,
        question_id: &str,
        product_id: Option<&str>,
    ) -> QingMeiResult<DailyQuestionDetail> {
        let ban_fut = async {
            if let Some(pid) = product_id.filter(|s| !s.is_empty()) {
                post_main_opt::<Value>(
                    self.client,
                    "/api/user/banned/check/result",
                    &json!({
                        "bannedSource": "2",
                        "productId": pid,
                        "bannedMode": "1",
                    }),
                )
                .await
            } else {
                Ok(None)
            }
        };

        let q_body = json!({ "id": json_id_value(question_id) });
        let ans_body = json!({ "questionId": json_id_value(question_id) });
        let (q_res, ban_res, my_res, other_res) = tokio::join!(
            self.client
                .post_main::<Value>("/api/office/everydayOneQuestion/getTodayQuestion", &q_body,),
            ban_fut,
            post_main_opt::<Value>(
                self.client,
                "/api/office/everydayOneQuestion/myAnswer",
                &ans_body,
            ),
            post_main_opt::<Value>(
                self.client,
                "/api/office/everydayOneQuestion/otherAnswer",
                &ans_body,
            ),
        );

        let q_raw = q_res?;
        if let Err(QingMeiError::SessionExpired(msg)) = ban_res {
            return Err(QingMeiError::SessionExpired(msg));
        }
        if let Err(QingMeiError::SessionExpired(msg)) = my_res {
            return Err(QingMeiError::SessionExpired(msg));
        }
        if let Err(QingMeiError::SessionExpired(msg)) = other_res {
            return Err(QingMeiError::SessionExpired(msg));
        }

        let question = parse_daily_question_item(&q_raw).unwrap_or_else(|| DailyQuestionItem {
            id: question_id.to_owned(),
            ..DailyQuestionItem::default()
        });

        let (is_banned, banned_message) = match ban_res.ok().flatten() {
            Some(v) => {
                let banned = val_bool(&v, &["banned", "isBanned", "banFlag"])
                    .or_else(|| v.as_bool())
                    .unwrap_or(false);
                let msg = val_str(&v, &["msg", "message", "reason"]);
                (banned, msg)
            }
            None => (false, None),
        };

        let my_answer = my_res.ok().flatten().and_then(|v| {
            let item = v
                .get("records")
                .and_then(Value::as_array)
                .and_then(|a| a.first())
                .unwrap_or(&v);
            parse_daily_question_peer_answer(item, true)
        });

        let other_answers = other_res
            .ok()
            .flatten()
            .map(|v| {
                let arr = v
                    .get("records")
                    .and_then(Value::as_array)
                    .or_else(|| v.get("list").and_then(Value::as_array))
                    .or_else(|| v.as_array())
                    .cloned()
                    .unwrap_or_default();
                arr.iter()
                    .filter_map(|x| parse_daily_question_peer_answer(x, false))
                    .collect()
            })
            .unwrap_or_default();

        Ok(DailyQuestionDetail {
            question,
            is_banned,
            banned_message,
            my_answer,
            other_answers,
        })
    }

    /// Submits a student's written answer to a course Daily Question
    /// (`POST /api/office/everydayOneQuestion/answer`).
    pub async fn daily_question_submit(
        &self,
        req: &DailyQuestionSubmitRequest,
    ) -> QingMeiResult<()> {
        post_main_unit(
            self.client,
            "/api/office/everydayOneQuestion/answer",
            &json!({
                "userAnswer": req.user_answer,
                "questionId": json_id_value(&req.question_id),
                "productId": req.product_id,
                "skuId": req.sku_id,
            }),
        )
        .await
    }
}

fn parse_daily_question_item(v: &Value) -> Option<DailyQuestionItem> {
    let id = val_str(v, &["id", "questionId"])?;
    if id.is_empty() {
        return None;
    }
    let question_time_ms = v.get("questionTime").and_then(|t| {
        t.as_i64()
            .or_else(|| t.as_str().and_then(|s| s.parse::<i64>().ok()))
    });
    Some(DailyQuestionItem {
        id,
        question_time_ms,
        question_time: val_str(v, &["questionTime", "createTime"]),
        question_html: val_str(v, &["question", "questionHtml", "content", "title"])
            .unwrap_or_default(),
        reference_answer_html: val_str(v, &["answer", "referenceAnswer", "analysis"]),
        answer_count: val_u64(v, &["answerCount", "count"]).unwrap_or(0) as u32,
        is_answered: val_bool(v, &["isAnswer", "isAnswered", "answered"]).unwrap_or(false),
    })
}

fn parse_daily_question_peer_answer(v: &Value, is_mine: bool) -> Option<DailyQuestionPeerAnswer> {
    let user_answer = val_str(v, &["userAnswer", "answer", "content"])?;
    if user_answer.trim().is_empty() {
        return None;
    }
    let answer_time_ms = v
        .get("questionTime")
        .or_else(|| v.get("createTime"))
        .and_then(|t| {
            t.as_i64()
                .or_else(|| t.as_str().and_then(|s| s.parse::<i64>().ok()))
        });
    Some(DailyQuestionPeerAnswer {
        id: val_str(v, &["id"]).unwrap_or_default(),
        nickname: val_str(v, &["nickname", "userName", "name"]).unwrap_or_else(|| {
            if is_mine {
                "我".into()
            } else {
                "同学".into()
            }
        }),
        avatar_url: val_str(v, &["headimgUrl", "headimgurl", "avatarUrl"]),
        answer_time_ms,
        answer_time: val_str(v, &["questionTime", "createTime", "answerTime"]),
        user_answer,
        is_mine,
    })
}

fn parse_course_summary(c: &Value, default_biz: BusinessType, is_open: bool) -> CourseSummary {
    let teacher_names: Vec<String> = c
        .get("teachers")
        .and_then(Value::as_array)
        .map(|arr| arr.iter().filter_map(|t| val_str(t, &["name"])).collect())
        .unwrap_or_default();

    let total_lessons =
        val_u64(c, &["totalLessons", "lessonCount", "videoCount"]).unwrap_or(0) as u32;
    let learned_lessons = val_u64(
        c,
        &[
            "studyLessons",
            "learnedLessons",
            "studyLessonCount",
            "finishCount",
        ],
    )
    .unwrap_or(0) as u32;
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
        cover_url: val_str(c, &["detailPage", "thumbnail", "coverUrl", "imgUrl"]),
        teacher_names,
        business_type,
        category_name: val_str(
            c,
            &[
                "productTypeTitle",
                "productSpecName",
                "categoryName",
                "sellPoint",
            ],
        ),
        total_lessons,
        learned_lessons,
        progress_percent,
        is_expired: val_bool(c, &["whetherExpiration", "isExpired", "expired"]).unwrap_or(false),
        is_open_course: is_open || val_u64(c, &["saleModel"]) == Some(0),
        expire_date: val_str(c, &["expireTimeLabel", "expireDate", "validityTime"]),
        last_lesson_id: val_str(c, &["lastLessonId"]),
        last_lesson_title: val_str(c, &["lastLessonTitle", "lastLessonName"]),
    }
}

fn count_chapter_lessons(node: &CourseChapterNode) -> u32 {
    if !node.children.is_empty() {
        node.children.iter().map(count_chapter_lessons).sum::<u32>() + node.lessons.len() as u32
    } else if node.lesson_count > 0 {
        node.lesson_count
    } else {
        node.lessons.len() as u32
    }
}

fn count_chapter_learned(node: &CourseChapterNode) -> u32 {
    if !node.children.is_empty() {
        node.children.iter().map(count_chapter_learned).sum::<u32>()
            + node.lessons.iter().filter(|l| l.is_learned).count() as u32
    } else if node.learned_count > 0 {
        node.learned_count
    } else {
        node.lessons.iter().filter(|l| l.is_learned).count() as u32
    }
}

fn parse_chapter_node(c: &Value, parent_id: Option<String>) -> CourseChapterNode {
    let id = val_str(c, &["cataId", "catId", "packageId", "id"]).unwrap_or_default();
    let title = val_str(c, &["cataName", "packageName", "name", "title"]).unwrap_or_default();
    let children: Vec<CourseChapterNode> = c
        .get("children")
        .or_else(|| c.get("coursePackageList"))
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
        .or_else(|| c.get("videoList"))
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
    // Upstream `chunk.LessonsVideo.js`: studyStatus 0 = not learned, 1 = recently studied, 2 = learned.
    let raw_study_status = val_u64(l, &["studyStatus"]).map(|n| n as i32);
    let is_learned = match raw_study_status {
        Some(2) => true,
        Some(0 | 1) => false,
        _ => val_bool(l, &["isLearned"]).unwrap_or(false),
    };
    let study_status = raw_study_status.unwrap_or(if is_learned { 2 } else { 0 });

    let learned_secs = if let Some(lp_ms) = l
        .get("courseInfo")
        .and_then(|ci| val_u64(ci, &["learningProgress"]))
        .or_else(|| val_u64(l, &["learningProgress"]))
    {
        lp_ms / 1000
    } else if let Some(pos_ms) = val_u64(l, &["lastPlayPosition"]) {
        pos_ms / 1000
    } else {
        val_u64(l, &["learnedSecs", "playTime"]).unwrap_or(0)
    };

    let has_sub_video = val_bool(l, &["hasGradeSubVideo", "hasSubVideo"]).unwrap_or(false)
        || val_u64(l, &["videoMark"]) == Some(1);
    let is_live = val_bool(l, &["isLive"]).unwrap_or(false)
        || val_u64(l, &["type"]) == Some(1)
        || val_u64(l, &["videoType"]) == Some(4);

    CourseLessonNode {
        lesson_id: val_str(l, &["lessonId", "lessonsId", "id"]).unwrap_or_default(),
        video_id: val_str(l, &["videoId"]),
        file_id: val_str(l, &["fileId", "videoId"]),
        title: val_str(l, &["lessonName", "title", "name"]).unwrap_or_default(),
        duration_secs: val_u64(l, &["duration", "durationSecs", "videoDuration"]).unwrap_or(0),
        learned_secs,
        is_learned,
        study_status,
        is_live,
        has_sub_video,
        is_sub_video: false,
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
    let parsed_rank = e
        .get("rankOrder")
        .and_then(|v| match v {
            Value::Number(n) => n.as_i64(),
            Value::String(s) => s.trim().parse::<i64>().ok(),
            _ => None,
        })
        .map(|r| if r > 0 { r as u32 } else { 0 })
        .or_else(|| val_u64(e, &["rank", "rankNo", "sort"]).map(|n| n as u32))
        .unwrap_or(fallback_rank);

    let duration_secs = if e.get("hourNum").is_some() || e.get("minuteNum").is_some() {
        let hours = val_u64(e, &["hourNum"]).unwrap_or(0);
        let mins = val_u64(e, &["minuteNum"]).unwrap_or(0);
        hours
            .saturating_mul(3600)
            .saturating_add(mins.saturating_mul(60))
    } else {
        val_u64(e, &["duration", "durationSecs", "studyDuration"]).unwrap_or(0)
    };

    CourseDurationRankEntry {
        rank: parsed_rank,
        user_id: val_str(e, &["userId", "id"]).unwrap_or_default(),
        nickname: val_str(e, &["nickname", "userName", "name"]).unwrap_or_default(),
        avatar_url: val_str(e, &["headimgurl", "avatarUrl", "avatar"]),
        duration_secs,
        is_me: val_bool(e, &["isMe", "selfFlag"]).unwrap_or(default_is_me),
    }
}

fn infer_ware_file_type(title: &str, url: &str) -> Option<String> {
    let candidate = if !title.trim().is_empty() { title } else { url };
    let clean = candidate.split('?').next().unwrap_or(candidate);
    let ext = clean.rsplit('.').next()?.trim().to_ascii_lowercase();
    if matches!(
        ext.as_str(),
        "pdf" | "doc" | "docx" | "ppt" | "pptx" | "xls" | "xlsx" | "png" | "jpg" | "jpeg"
    ) {
        Some(ext)
    } else {
        Some("pdf".to_owned())
    }
}

fn parse_hms_to_secs(raw: &str) -> Option<u64> {
    let trimmed = raw.trim();
    if !trimmed.contains(':') {
        return None;
    }
    let parts: Vec<u64> = trimmed
        .split(':')
        .map(|p| p.trim().parse::<u64>().ok())
        .collect::<Option<Vec<_>>>()?;
    match parts.as_slice() {
        [m, s] => Some(m.saturating_mul(60).saturating_add(*s)),
        [h, m, s] => Some(
            h.saturating_mul(3600)
                .saturating_add(m.saturating_mul(60))
                .saturating_add(*s),
        ),
        _ => None,
    }
}

/// Converts a millisecond timestamp (`videoTime`, `timeLong`) unconditionally to seconds (`val / 1000`).
/// Supports `HH:MM:SS` / `MM:SS` strings as well.
fn parse_video_time_ms_to_secs(val: Option<&Value>) -> u64 {
    let Some(v) = val else {
        return 0;
    };
    match v {
        Value::String(s) => {
            if let Some(secs) = parse_hms_to_secs(s) {
                return secs;
            }
            let n = s.trim().parse::<f64>().unwrap_or(0.0);
            if n > 0.0 {
                (n / 1000.0).floor() as u64
            } else {
                0
            }
        }
        Value::Number(n) => {
            let f = n.as_f64().unwrap_or(0.0);
            if f > 0.0 {
                (f / 1000.0).floor() as u64
            } else {
                0
            }
        }
        _ => 0,
    }
}

fn parse_video_time_secs(val: Option<&Value>) -> u64 {
    let Some(v) = val else {
        return 0;
    };
    match v {
        Value::String(s) => {
            if let Some(secs) = parse_hms_to_secs(s) {
                return secs;
            }
            let n = s.trim().parse::<f64>().unwrap_or(0.0);
            if n > 0.0 {
                n.floor() as u64
            } else {
                0
            }
        }
        Value::Number(n) => {
            let f = n.as_f64().unwrap_or(0.0);
            if f > 0.0 {
                f.floor() as u64
            } else {
                0
            }
        }
        _ => 0,
    }
}

fn escape_html(s: &str) -> String {
    s.replace('&', "&amp;")
        .replace('<', "&lt;")
        .replace('>', "&gt;")
        .replace('"', "&quot;")
}

fn collect_summery_tree(
    node: &Value,
    depth: usize,
    counter: &mut usize,
    out_nodes: &mut Vec<AiKnowledgeNode>,
    outline_html: &mut String,
) {
    let text = val_str(node, &["content", "title", "name", "topic"]).unwrap_or_default();
    let time_str = val_str(node, &["time"]);
    let start_secs = time_str
        .as_deref()
        .and_then(parse_hms_to_secs)
        .or_else(|| {
            node.get("timeLong")
                .or_else(|| node.get("videoTime"))
                .map(|v| parse_video_time_ms_to_secs(Some(v)))
        })
        .or_else(|| {
            node.get("startTime")
                .or_else(|| node.get("startSecs"))
                .map(|v| parse_video_time_secs(Some(v)))
        })
        .unwrap_or(0);
    let end_secs = node
        .get("endTime")
        .or_else(|| node.get("endSecs"))
        .map(|v| parse_video_time_secs(Some(v)));

    let children = node
        .get("children")
        .and_then(Value::as_array)
        .map(Vec::as_slice)
        .unwrap_or(&[]);

    if !text.is_empty() {
        *counter += 1;
        let has_timestamp = time_str.as_deref().is_some_and(|s| !s.is_empty()) || start_secs > 0;
        if has_timestamp || depth > 0 || children.is_empty() {
            out_nodes.push(AiKnowledgeNode {
                id: val_str(node, &["id"]).unwrap_or_else(|| format!("sum-{counter}")),
                title: text.clone(),
                start_secs,
                end_secs,
                summary: val_str(node, &["summary", "desc"]),
            });
        }

        outline_html.push_str("<li>");
        if let Some(ref ts) = time_str.filter(|s| !s.is_empty()) {
            outline_html.push_str("<code>");
            outline_html.push_str(&escape_html(ts));
            outline_html.push_str("</code> ");
        }
        outline_html.push_str(&escape_html(&text));
        if !children.is_empty() {
            outline_html.push_str("<ul>");
            for child in children {
                collect_summery_tree(child, depth + 1, counter, out_nodes, outline_html);
            }
            outline_html.push_str("</ul>");
        }
        outline_html.push_str("</li>");
    } else if !children.is_empty() {
        for child in children {
            collect_summery_tree(child, depth + 1, counter, out_nodes, outline_html);
        }
    }
}

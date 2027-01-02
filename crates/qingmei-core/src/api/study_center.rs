use chrono::Utc;
use qingmei_shared::{
    BusinessType, DiagnosticAnswerInput, DiagnosticOption, DiagnosticQuestion, NoticeGroupSummary,
    NoticeGroupType, NoticeItem, PageResult, QaAnswerItem, QaAnswerRequest, QaAskRequest, QaItem,
    QaModifyRequest, QaReviewConfig, QaReviewSubmitRequest, QaSubjectFilter, QaTab,
    QaThankCloseRequest, QaThreadDetail, QaUnansweredCheck, QaUnreadStatus, ScheduleDayCard,
    ScheduleItem, ScheduleStatus, ScheduleViewMode, StudyPlanStage, StudyPlanSummary,
    TaskCalendarDay, TodayTaskItem, WatchHistoryItem,
};
use serde_json::{json, Value};

use crate::api::{
    current_business_type, current_user_id, get_main_opt, json_id_value, post_main_opt,
    post_main_unit, strip_html_to_text, val_bool, val_f32, val_str, val_u64,
};
use crate::client::QingMeiClient;
use crate::error::{QingMeiError, QingMeiResult};

/// Study center: today tasks, schedule, watch history, study diagnostics/plan, Q&A, notifications.
pub struct StudyCenterApi<'a> {
    client: &'a QingMeiClient,
}

impl<'a> StudyCenterApi<'a> {
    pub(crate) fn new(client: &'a QingMeiClient) -> Self {
        Self { client }
    }

    /// Fetches today's scheduled learning tasks (`POST /api/office/today/task/taskDetail`).
    pub async fn today_tasks(&self, date: Option<&str>) -> QingMeiResult<Vec<TodayTaskItem>> {
        self.today_tasks_for_course(None, None, date).await
    }

    /// Fetches course-scoped today tasks (`POST /api/office/today/task/taskDetail`) using a
    /// 13-digit millisecond `taskDate` timestamp and parsing both `dailyTaskInfo` (object or array),
    /// `courseTaskList`, and `exerciseTaskList`.
    pub async fn today_tasks_for_course(
        &self,
        product_id: Option<&str>,
        sku_id: Option<&str>,
        date: Option<&str>,
    ) -> QingMeiResult<Vec<TodayTaskItem>> {
        let task_date_ms = date
            .filter(|s| !s.trim().is_empty())
            .and_then(parse_beijing_date_to_ms)
            .unwrap_or_else(beijing_today_start_ms);

        let raw: Value = post_main_opt(
            self.client,
            "/api/office/today/task/taskDetail",
            &json!({
                "productId": product_id.unwrap_or(""),
                "skuId": sku_id.unwrap_or(""),
                "taskDate": task_date_ms
            }),
        )
        .await?
        .unwrap_or(Value::Null);

        let mut items = Vec::new();
        let pid_opt = product_id.filter(|s| !s.is_empty()).map(str::to_owned);
        let sku_opt = sku_id.filter(|s| !s.is_empty()).map(str::to_owned);

        // 1. Upstream `dailyTaskInfo` is a single object (`{ practiceName, practiceId, taskStatus, ... }`),
        //    while older mock fixtures may send an array.
        if let Some(dti) = raw.get("dailyTaskInfo") {
            if let Some(arr) = dti.as_array() {
                for t in arr {
                    items.push(parse_today_task_item(
                        t,
                        pid_opt.clone(),
                        sku_opt.clone(),
                        None,
                    ));
                }
            } else if dti.is_object()
                && val_str(dti, &["practiceName", "title", "taskName", "practiceId"]).is_some()
            {
                items.push(parse_today_task_item(
                    dti,
                    pid_opt.clone(),
                    sku_opt.clone(),
                    Some("daily"),
                ));
            }
        }

        // 2. Course tasks & exercise tasks arrays.
        for (key, default_type) in [
            ("courseTaskList", Some("course")),
            ("exerciseTaskList", Some("exercise")),
            ("tasks", None),
            ("list", None),
        ] {
            if let Some(arr) = raw.get(key).and_then(Value::as_array) {
                for t in arr {
                    items.push(parse_today_task_item(
                        t,
                        pid_opt.clone(),
                        sku_opt.clone(),
                        default_type,
                    ));
                }
            }
        }

        if items.is_empty() {
            if let Some(arr) = raw.as_array() {
                for t in arr {
                    items.push(parse_today_task_item(
                        t,
                        pid_opt.clone(),
                        sku_opt.clone(),
                        None,
                    ));
                }
            }
        }

        Ok(items)
    }

    /// Fetches task calendar summary for a month (`POST /api/today/task/taskCalendar`).
    pub async fn task_calendar(&self, year_month: &str) -> QingMeiResult<Vec<TaskCalendarDay>> {
        self.task_calendar_for_course(None, None, year_month, 2)
            .await
    }

    /// Fetches task calendar (`POST /api/today/task/taskCalendar`, no `/office` prefix) with
    /// `productId`, `skuId`, 13-digit ms `taskDate`, and `calendarType` (`1` = week, `2` = month),
    /// parsing `data.calendarDataList`.
    pub async fn task_calendar_for_course(
        &self,
        product_id: Option<&str>,
        sku_id: Option<&str>,
        year_month: &str,
        calendar_type: i32,
    ) -> QingMeiResult<Vec<TaskCalendarDay>> {
        let task_date_ms =
            parse_beijing_date_to_ms(year_month).unwrap_or_else(beijing_today_start_ms);

        let raw: Value = post_main_opt(
            self.client,
            "/api/today/task/taskCalendar",
            &json!({
                "productId": product_id.unwrap_or(""),
                "skuId": sku_id.unwrap_or(""),
                "taskDate": task_date_ms,
                "calendarType": if calendar_type == 1 { 1 } else { 2 }
            }),
        )
        .await?
        .unwrap_or(Value::Null);

        let arr = raw
            .get("calendarDataList")
            .and_then(Value::as_array)
            .or_else(|| raw.as_array())
            .or_else(|| raw.get("days").and_then(Value::as_array))
            .or_else(|| raw.get("list").and_then(Value::as_array))
            .cloned()
            .unwrap_or_default();

        Ok(arr
            .iter()
            .map(|d| {
                let date = format_task_calendar_date(d);
                let raw_ts = val_u64(d, &["taskStatus"]).map(|v| v as i32).unwrap_or(0);
                let task_date_ms = d
                    .get("taskDate")
                    .and_then(|v| {
                        v.as_i64()
                            .or_else(|| v.as_str().and_then(|s| s.parse::<i64>().ok()))
                    })
                    .or_else(|| parse_beijing_date_to_ms(&date));
                let day_num = val_u64(d, &["dayNum"])
                    .map(|n| n as u32)
                    .unwrap_or_else(|| {
                        date.rsplit('-')
                            .next()
                            .and_then(|s| s.parse::<u32>().ok())
                            .unwrap_or(0)
                    });
                let in_current_month = val_bool(d, &["nowPeriodFlag"]).unwrap_or(true);
                // Upstream `taskStatus`: 1 = not started, 2 = missed/unchecked, 3 = checked-in, 4 = makeup checked-in
                let (status, default_total, default_done) = if raw_ts > 0 {
                    match raw_ts {
                        3 | 4 => (ScheduleStatus::Learned, 1, 1),
                        2 => (ScheduleStatus::Pending, 1, 0),
                        _ => (ScheduleStatus::Unlearned, 0, 0),
                    }
                } else {
                    (
                        parse_schedule_status(val_u64(d, &["studyStatus", "status"])),
                        0,
                        0,
                    )
                };
                TaskCalendarDay {
                    date,
                    task_date_ms,
                    day_num,
                    in_current_month,
                    task_status: raw_ts,
                    total_tasks: val_u64(d, &["totalTasks", "courseCount", "total"])
                        .map(|n| n as u32)
                        .unwrap_or(default_total),
                    completed_tasks: val_u64(d, &["completedTasks", "finishCount", "doneCount"])
                        .map(|n| n as u32)
                        .unwrap_or(default_done),
                    has_live: val_bool(d, &["hasLive", "liveFlag"]).unwrap_or(false),
                    status,
                }
            })
            .collect())
    }

    /// Fetches week or month course schedule cards
    /// (`course/table/list/course/table` / `.../week`).
    pub async fn schedule(
        &self,
        mode: ScheduleViewMode,
        anchor_date: &str,
    ) -> QingMeiResult<Vec<ScheduleDayCard>> {
        let path = match mode {
            ScheduleViewMode::Week => "/api/course/table/list/course/table/week",
            ScheduleViewMode::Month => "/api/course/table/list/course/table",
        };
        let raw: Value = post_main_opt(self.client, path, &json!({ "tableDate": anchor_date }))
            .await?
            .unwrap_or(Value::Array(Vec::new()));

        let arr = raw
            .as_array()
            .or_else(|| raw.get("list").and_then(Value::as_array))
            .or_else(|| raw.get("days").and_then(Value::as_array))
            .cloned()
            .unwrap_or_default();

        Ok(arr.iter().map(parse_schedule_day_card).collect())
    }

    /// Fetches the lesson cards for a single selected calendar day
    /// (`POST /api/course/table/list/course/table/card`).
    pub async fn schedule_day_card(&self, date: &str) -> QingMeiResult<ScheduleDayCard> {
        let raw: Value = post_main_opt(
            self.client,
            "/api/course/table/list/course/table/card",
            &json!({ "tableDate": date }),
        )
        .await?
        .unwrap_or(Value::Null);

        if raw.is_object() {
            let mut card = parse_schedule_day_card(&raw);
            if card.date.is_empty() {
                card.date = date.to_owned();
            }
            return Ok(card);
        }

        let items = raw
            .as_array()
            .map(|arr| {
                arr.iter()
                    .map(|l| parse_schedule_item(l, date))
                    .collect::<Vec<_>>()
            })
            .unwrap_or_default();
        let statuses = items.iter().map(|i| i.status).collect();
        Ok(ScheduleDayCard {
            date: date.to_owned(),
            statuses,
            items,
        })
    }

    /// Fetches recent video watch history (`POST /api/course/history/page`).
    pub async fn watch_history(
        &self,
        page_num: u32,
        page_size: u32,
    ) -> QingMeiResult<PageResult<WatchHistoryItem>> {
        let page_num = page_num.max(1);
        let page_size = if page_size == 0 { 20 } else { page_size };
        let uid = current_user_id(self.client).unwrap_or_default();

        let raw: Value = post_main_opt(
            self.client,
            "/api/course/history/page",
            &json!({
                "pageSize": page_size,
                "pageNum": page_num,
                "userId": uid
            }),
        )
        .await?
        .unwrap_or(Value::Array(Vec::new()));

        let groups = raw
            .as_array()
            .or_else(|| raw.get("records").and_then(Value::as_array))
            .or_else(|| raw.get("list").and_then(Value::as_array))
            .cloned()
            .unwrap_or_default();

        let mut records = Vec::new();
        for g in &groups {
            if let Some(courses) = g.get("userCourseVos").and_then(Value::as_array) {
                let day = val_str(g, &["historyTimeFormat", "date"]).unwrap_or_default();
                for c in courses {
                    records.push(parse_watch_history_item(c, &day));
                }
            } else {
                records.push(parse_watch_history_item(g, ""));
            }
        }

        let explicit_total = val_u64(&raw, &["total"]);
        let (total, has_more) = match explicit_total {
            Some(t) => (t, (u64::from(page_num) * u64::from(page_size)) < t),
            None => {
                // Upstream `course/history/page` omits `total`; pagination continues while a full page is returned.
                let full_page = !records.is_empty() && (records.len() as u32) >= page_size;
                let estimated_total = if full_page {
                    u64::from(page_num) * u64::from(page_size) + 1
                } else {
                    u64::from(page_num.saturating_sub(1)) * u64::from(page_size)
                        + (records.len() as u64)
                };
                (estimated_total, full_page)
            }
        };
        Ok(PageResult {
            records,
            total,
            page_num,
            page_size,
            has_more,
        })
    }

    /// Fetches the user's personalized study plan (`POST /api/studyDiagnostics/getDiagnosticsByUserId`).
    pub async fn study_plan(&self, business_type: BusinessType) -> QingMeiResult<StudyPlanSummary> {
        let uid = current_user_id(self.client).unwrap_or_default();
        let raw = match post_main_opt::<Value>(
            self.client,
            "/api/studyDiagnostics/getDiagnosticsByUserId",
            &json!({
                "userId": uid,
                "businessTypeId": business_type.id()
            }),
        )
        .await
        {
            Ok(v) => v,
            // Server returns a business error ("用户不存在学习计划") when the user has not
            // created a study plan yet; map this to `has_plan: false` so UI launches the wizard.
            Err(QingMeiError::Api { ref message, .. })
                if message.contains("不存在")
                    || message.contains("暂无")
                    || message.contains("未制定")
                    || message.contains("没有学习计划") =>
            {
                return Ok(StudyPlanSummary {
                    has_plan: false,
                    business_type,
                    ..StudyPlanSummary::default()
                });
            }
            Err(err) => return Err(err),
        };

        Ok(match raw {
            Some(ref v) if v.is_object() => parse_study_plan(v, business_type),
            _ => StudyPlanSummary {
                has_plan: false,
                business_type,
                ..StudyPlanSummary::default()
            },
        })
    }

    /// Fetches the study diagnostics questionnaire (`GET /api/studyDiagnostics/questionList`).
    pub async fn diagnostic_questions(
        &self,
        business_type: BusinessType,
    ) -> QingMeiResult<Vec<DiagnosticQuestion>> {
        let raw: Value = get_main_opt(
            self.client,
            "/api/studyDiagnostics/questionList",
            &[("businessTypeId", business_type.id().to_string())],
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
            .enumerate()
            .map(|(idx, q)| {
                let options = q
                    .get("options")
                    .or_else(|| q.get("answerList"))
                    .and_then(Value::as_array)
                    .map(|opts| {
                        opts.iter()
                            .enumerate()
                            .map(|(opt_idx, o)| {
                                let value = val_str(o, &["value", "id", "code"])
                                    .unwrap_or_else(|| (opt_idx + 1).to_string());
                                let label = val_str(o, &["title", "label", "name", "content"])
                                    .or_else(|| {
                                        val_str(o, &["timeRangeEnd"]).map(|end| format!("{end} 前"))
                                    })
                                    .unwrap_or_else(|| value.clone());
                                DiagnosticOption { value, label }
                            })
                            .collect()
                    })
                    .unwrap_or_default();

                DiagnosticQuestion {
                    id: val_str(q, &["id", "questionId"]).unwrap_or_else(|| (idx + 1).to_string()),
                    title: val_str(q, &["title", "question", "content"]).unwrap_or_default(),
                    multi_select: val_bool(q, &["multiSelect", "isMulti"]).unwrap_or(false),
                    options,
                    selected_values: Vec::new(),
                }
            })
            .collect())
    }

    /// Submits completed study diagnostic questionnaire answers (`POST /api/studyDiagnostics/saveDiagnostics`).
    pub async fn submit_diagnostics(
        &self,
        business_type: BusinessType,
        answers: &[DiagnosticAnswerInput],
    ) -> QingMeiResult<StudyPlanSummary> {
        let uid = current_user_id(self.client).unwrap_or_default();
        let joined: String = answers
            .iter()
            .flat_map(|a| a.selected_values.iter().map(String::as_str))
            .collect::<Vec<_>>()
            .join(",");
        let select_date = beijing_today_str();

        let raw = post_main_opt::<Value>(
            self.client,
            "/api/studyDiagnostics/saveDiagnostics",
            &json!({
                "userId": uid,
                "businessTypeId": business_type.id(),
                "studyPlanAnswers": joined,
                "selectDate": select_date
            }),
        )
        .await?;

        Ok(match raw {
            Some(ref v) if v.is_object() => parse_study_plan(v, business_type),
            _ => StudyPlanSummary {
                has_plan: true,
                business_type,
                ..StudyPlanSummary::default()
            },
        })
    }

    /// Lists Q&A business/subject filter choices (`POST /api/emall/product/selectBusinessAndSubjectInfoV2`).
    pub async fn qa_subjects(&self) -> QingMeiResult<Vec<QaSubjectFilter>> {
        let raw: Value = post_main_opt(
            self.client,
            "/api/emall/product/selectBusinessAndSubjectInfoV2",
            &json!({}),
        )
        .await?
        .unwrap_or(Value::Array(Vec::new()));

        let mut filters = Vec::new();
        if let Some(groups) = raw.as_array() {
            for g in groups {
                let biz = val_u64(g, &["businessTypeId"])
                    .and_then(|id| BusinessType::from_id(id as i32))
                    .unwrap_or(BusinessType::Fakao);
                if let Some(subjs) = g.get("resultList").and_then(Value::as_array) {
                    for s in subjs {
                        let subject_name = val_str(s, &["label", "name", "subjectName", "title"])
                            .unwrap_or_default();
                        if subject_name.trim().is_empty() {
                            continue;
                        }
                        let subject_id = val_str(s, &["code", "id", "subjectId", "value"])
                            .unwrap_or_else(|| subject_name.clone());
                        filters.push(QaSubjectFilter {
                            subject_id,
                            subject_name,
                            business_type: biz,
                        });
                    }
                }
            }
        }
        Ok(filters)
    }

    /// Checks unread Q&A replies (`POST /api/app/professionalQa/getUnReadQaFlag`).
    pub async fn qa_unread_status(&self) -> QingMeiResult<QaUnreadStatus> {
        let uid = current_user_id(self.client).unwrap_or_default();
        let raw = post_main_opt::<Value>(
            self.client,
            "/api/app/professionalQa/getUnReadQaFlag",
            &json!({ "userId": uid }),
        )
        .await?
        .unwrap_or(Value::Bool(false));

        match raw {
            Value::Bool(b) => Ok(QaUnreadStatus {
                has_unread: b,
                unread_count: u32::from(b),
            }),
            Value::Number(n) => {
                let count = n.as_u64().unwrap_or(0) as u32;
                Ok(QaUnreadStatus {
                    has_unread: count > 0,
                    unread_count: count,
                })
            }
            Value::Object(_) => {
                let unread_count = val_u64(&raw, &["unreadCount", "count"]).unwrap_or(0) as u32;
                let has_unread =
                    val_bool(&raw, &["hasUnread", "flag", "unread"]).unwrap_or(unread_count > 0);
                Ok(QaUnreadStatus {
                    has_unread,
                    unread_count,
                })
            }
            _ => Ok(QaUnreadStatus::default()),
        }
    }

    /// Lists Q&A threads (`qaUserList` / `qaCollectList`).
    pub async fn qa_list(
        &self,
        tab: QaTab,
        subject_id: Option<&str>,
        page_num: u32,
        page_size: u32,
    ) -> QingMeiResult<PageResult<QaItem>> {
        let biz = current_business_type(self.client);
        self.qa_list_full(biz, tab, subject_id, None, None, None, page_num, page_size)
            .await
    }

    /// Lists Q&A threads with explicit `business_type`, `productId`, `skuId`, and `word` search.
    #[allow(clippy::too_many_arguments)]
    pub async fn qa_list_full(
        &self,
        business_type: BusinessType,
        tab: QaTab,
        subject_id: Option<&str>,
        product_id: Option<&str>,
        sku_id: Option<&str>,
        keyword: Option<&str>,
        page_num: u32,
        page_size: u32,
    ) -> QingMeiResult<PageResult<QaItem>> {
        let page_num = page_num.max(1);
        let page_size = if page_size == 0 { 10 } else { page_size };

        let (path, body) = match tab {
            QaTab::Collected => (
                "/api/app/professionalQa/qaCollectList",
                json!({
                    "pageSize": page_size,
                    "pageNum": page_num,
                    "businessTypeId": business_type.id().to_string(),
                }),
            ),
            QaTab::MyQuestions | QaTab::MyAnswers => (
                "/api/office/professionalQa/qaUserList",
                json!({
                    "pageSize": page_size,
                    "pageNum": page_num,
                    "type": if tab == QaTab::MyQuestions { 1 } else { 2 },
                    "businessType": business_type.id().to_string(),
                    "subject": subject_id.unwrap_or(""),
                    "productId": product_id.unwrap_or(""),
                    "skuId": sku_id.unwrap_or(""),
                    "word": keyword.unwrap_or(""),
                }),
            ),
        };

        let raw: Value = post_main_opt(self.client, path, &body)
            .await?
            .unwrap_or(Value::Null);

        let arr = raw
            .get("list")
            .and_then(Value::as_array)
            .or_else(|| raw.get("records").and_then(Value::as_array))
            .or_else(|| raw.as_array())
            .cloned()
            .unwrap_or_default();

        let records: Vec<QaItem> = arr
            .iter()
            .map(|q| parse_qa_item(q, business_type))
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

    /// Submits a new Q&A question (`POST /api/office/professionalQa/qaAsk`).
    pub async fn qa_ask(&self, request: &QaAskRequest) -> QingMeiResult<QaItem> {
        self.qa_ask_full(request, None, None, None, &[]).await
    }

    /// Submits a new Q&A question with optional course/lesson context and image URLs.
    pub async fn qa_ask_full(
        &self,
        request: &QaAskRequest,
        product_id: Option<&str>,
        sku_id: Option<&str>,
        lesson_id: Option<&str>,
        icon_list: &[String],
    ) -> QingMeiResult<QaItem> {
        let qa_text = if request.title.trim().is_empty() {
            request.content.clone()
        } else {
            format!("{}\n{}", request.title.trim(), request.content)
        };
        let mut body = json!({
            "businessTypeId": request.business_type.id(),
            "productId": product_id.unwrap_or(""),
            "skuId": sku_id.unwrap_or(""),
            "subject": request.subject_id,
            "qaText": qa_text,
            "iconList": icon_list,
            "categoryId": 2,
        });
        if let Some(lid) = lesson_id.filter(|s| !s.trim().is_empty()) {
            body["lessonId"] = json!(lid);
        }

        let raw = post_main_opt::<Value>(self.client, "/api/office/professionalQa/qaAsk", &body)
            .await?
            .unwrap_or(Value::Null);

        Ok(QaItem {
            id: val_str(&raw, &["id", "qaId"]).unwrap_or_default(),
            pri_id: val_str(&raw, &["priId"]),
            product_id: product_id.map(str::to_owned),
            sku_id: sku_id.map(str::to_owned),
            lesson_id: lesson_id.map(str::to_owned),
            product_name: val_str(&raw, &["productName"]),
            category_id: Some(2),
            title: request.title.clone(),
            content_html: request.content.clone(),
            icon_list: icon_list.to_vec(),
            business_type: request.business_type,
            subject_id: Some(request.subject_id.clone()),
            subject_name: val_str(&raw, &["subjectName"]),
            author_name: val_str(&raw, &["authorName", "userName"]),
            created_at: val_str(&raw, &["createdAt", "createTime"])
                .unwrap_or_else(|| Utc::now().to_rfc3339()),
            reply_count: 0,
            is_collected: false,
            is_resolved: false,
            is_closed: false,
            is_featured: false,
            is_unread: false,
            answers: Vec::new(),
        })
    }

    /// Submits an answer to a Q&A thread (`POST /api/office/professionalQa/qaAnswer`).
    ///
    /// Upstream `chunk.courseQuizDetail.js` requires `{ parentId, qaText, iconList, skuId }`.
    pub async fn qa_answer(&self, request: &QaAnswerRequest) -> QingMeiResult<()> {
        self.qa_answer_full(request, None, &[]).await
    }

    /// Submits an answer to a Q&A thread with optional `skuId` and `iconList`.
    pub async fn qa_answer_full(
        &self,
        request: &QaAnswerRequest,
        sku_id: Option<&str>,
        icon_list: &[String],
    ) -> QingMeiResult<()> {
        post_main_unit(
            self.client,
            "/api/office/professionalQa/qaAnswer",
            &json!({
                "parentId": request.qa_id,
                "qaText": request.content,
                "iconList": icon_list,
                "skuId": sku_id.unwrap_or(""),
            }),
        )
        .await
    }

    /// Fetches full conversation thread detail (`POST /api/office/professionalQa/qaAskAnAnswerListByProductId`),
    /// marks the thread read (`POST /api/app/professionalQa/updateReadFlag`), and loads quick thank templates.
    pub async fn qa_thread_detail(
        &self,
        parent_id: &str,
        product_id: Option<&str>,
        sku_id: Option<&str>,
        page_num: u32,
        page_size: u32,
    ) -> QingMeiResult<QaThreadDetail> {
        let page_num = page_num.max(1);
        let page_size = if page_size == 0 { 20 } else { page_size };
        let biz = current_business_type(self.client);
        let uid = current_user_id(self.client).unwrap_or_default();

        let raw: Value = post_main_opt(
            self.client,
            "/api/office/professionalQa/qaAskAnAnswerListByProductId",
            &json!({
                "parentId": parent_id,
                "productId": product_id.unwrap_or(""),
                "skuId": sku_id.unwrap_or(""),
                "pageNum": page_num,
                "pageSize": page_size,
            }),
        )
        .await?
        .unwrap_or(Value::Null);

        // Best-effort read receipt on page 1
        if page_num == 1 && !uid.is_empty() {
            let _ = post_main_unit(
                self.client,
                "/api/app/professionalQa/updateReadFlag",
                &json!({
                    "productId": product_id.unwrap_or(""),
                    "parentId": parent_id,
                    "skuId": sku_id.unwrap_or(""),
                    "userId": uid,
                }),
            )
            .await;
        }

        let parent_ask = raw.get("parentAsk").unwrap_or(&raw);
        let mut parent = parse_qa_item(parent_ask, biz);
        if parent.id.is_empty() {
            parent.id = parent_id.to_owned();
        }
        if parent.product_id.is_none() {
            parent.product_id =
                val_str(&raw, &["productId"]).or_else(|| product_id.map(str::to_owned));
        }
        if parent.sku_id.is_none() {
            parent.sku_id = val_str(&raw, &["skuId"]).or_else(|| sku_id.map(str::to_owned));
        }
        if parent.product_name.is_none() {
            parent.product_name = val_str(
                &raw,
                &["productName", "lessonName", "classroomPracticeTitle"],
            );
        }
        if parent.category_id.is_none() {
            parent.category_id = val_u64(&raw, &["categoryId"]).map(|n| n as i32);
        }
        if parent.lesson_id.is_none() {
            parent.lesson_id = val_str(&raw, &["lessonId"]);
        }

        let replies: Vec<QaAnswerItem> = raw
            .get("professionalQaList")
            .or_else(|| raw.get("list"))
            .and_then(Value::as_array)
            .map(|arr| arr.iter().map(parse_qa_answer_item).collect())
            .unwrap_or_default();

        let total = val_u64(&raw, &["total", "totalAnswerNum"]).unwrap_or(replies.len() as u64);
        parent.reply_count = total as u32;
        parent.answers = replies.clone();

        let btn_style = val_u64(&raw, &["btnStyle"]).unwrap_or(3) as i32;
        let show_button = val_bool(&raw, &["showButton"]).unwrap_or(true)
            && val_bool(&raw, &["showAuditButton"]).unwrap_or(true);
        let is_closed =
            parent.is_closed || val_bool(&raw, &["closed", "qaClosed"]).unwrap_or(false);
        let is_banned = val_bool(&raw, &["banStatus"]).unwrap_or(false);

        let thank_messages = if page_num == 1 && !is_closed {
            self.qa_thank_messages().await.unwrap_or_default()
        } else {
            Vec::new()
        };

        Ok(QaThreadDetail {
            parent,
            replies,
            total,
            has_more: (u64::from(page_num) * u64::from(page_size)) < total,
            btn_style,
            show_button,
            is_closed,
            is_banned,
            thank_messages,
        })
    }

    /// Submits a follow-up question (`POST /api/office/professionalQa/qaReplenishAsk`).
    pub async fn qa_replenish_ask(
        &self,
        request: &QaAnswerRequest,
        sku_id: Option<&str>,
        icon_list: &[String],
    ) -> QingMeiResult<()> {
        post_main_unit(
            self.client,
            "/api/office/professionalQa/qaReplenishAsk",
            &json!({
                "parentId": request.qa_id,
                "qaText": request.content,
                "iconList": icon_list,
                "skuId": sku_id.unwrap_or(""),
            }),
        )
        .await
    }

    /// Checks if a Q&A thread is closed or has an unanswered question (`qaUnansweredCheck`),
    /// and if unanswered, loads the editable original text via `qaDetailByQaId`.
    pub async fn qa_unanswered_check(&self, qa_id: &str) -> QingMeiResult<QaUnansweredCheck> {
        let raw: Value = post_main_opt(
            self.client,
            "/api/app/professionalQa/qaUnansweredCheck",
            &json!({ "qaId": json_id_value(qa_id) }),
        )
        .await?
        .unwrap_or(Value::Null);

        let qa_closed = val_bool(&raw, &["qaClosed"]).unwrap_or(false);
        let has_unanswered = val_bool(&raw, &["hasUnanswered"]).unwrap_or(false);
        let latest_unanswered_id = val_str(&raw, &["latestUnansweredId"]);

        let mut latest_text = None;
        let mut latest_icons = Vec::new();
        let mut is_follow_up = false;

        if has_unanswered {
            if let Some(ref edit_id) = latest_unanswered_id {
                if let Ok(Some(detail)) = post_main_opt::<Value>(
                    self.client,
                    "/api/app/professionalQa/qaDetailByQaId",
                    &json!({ "qaId": json_id_value(edit_id) }),
                )
                .await
                {
                    latest_text = val_str(&detail, &["qaText", "content"]);
                    latest_icons = detail
                        .get("iconList")
                        .and_then(Value::as_array)
                        .map(|arr| {
                            arr.iter()
                                .filter_map(|v| v.as_str().map(str::to_owned))
                                .collect()
                        })
                        .unwrap_or_default();
                    is_follow_up = val_u64(&detail, &["actionFlag"]) == Some(1);
                }
            }
        }

        Ok(QaUnansweredCheck {
            qa_closed,
            has_unanswered,
            latest_unanswered_id,
            latest_unanswered_text: latest_text,
            latest_unanswered_icons: latest_icons,
            is_follow_up,
        })
    }

    /// Modifies an unanswered original question or follow-up (`POST /api/app/professionalQa/qaStudentModify`).
    pub async fn qa_modify(&self, request: &QaModifyRequest) -> QingMeiResult<()> {
        post_main_unit(
            self.client,
            "/api/app/professionalQa/qaStudentModify",
            &json!({
                "qaId": json_id_value(&request.qa_id),
                "qaText": request.content,
                "iconList": request.icon_list,
                "productId": request.product_id.as_deref().unwrap_or(""),
            }),
        )
        .await
    }

    /// Toggles favorite status on a Q&A thread (`POST /api/app/professionalQa/qaCollect`).
    pub async fn qa_toggle_collect(&self, qa_id: &str, collected: bool) -> QingMeiResult<()> {
        let uid = current_user_id(self.client).unwrap_or_default();
        post_main_unit(
            self.client,
            "/api/app/professionalQa/qaCollect",
            &json!({
                "userId": uid,
                "qaId": json_id_value(qa_id),
                "collectStatus": if collected { 1 } else { 0 },
            }),
        )
        .await
    }

    /// Fetches teacher answer review dimensions (`POST /api/app/professionalQa/getReviewConfig`).
    pub async fn qa_review_config(&self) -> QingMeiResult<QaReviewConfig> {
        let raw: Value = post_main_opt(
            self.client,
            "/api/app/professionalQa/getReviewConfig",
            &json!({}),
        )
        .await?
        .unwrap_or(Value::Null);

        let dimensions = raw
            .get("reviewDimensions")
            .and_then(Value::as_array)
            .map(|arr| {
                arr.iter()
                    .filter_map(|v| v.as_str().map(str::to_owned))
                    .collect()
            })
            .unwrap_or_default();

        Ok(QaReviewConfig {
            config_id: val_str(&raw, &["id", "configId"]).unwrap_or_default(),
            description: val_str(&raw, &["reviewDescription", "description"]),
            dimensions,
        })
    }

    /// Submits a multi-dimension teacher review (`POST /api/app/professionalQa/saveQaData`).
    pub async fn qa_submit_review(&self, request: &QaReviewSubmitRequest) -> QingMeiResult<()> {
        let uid = current_user_id(self.client).unwrap_or_default();
        let dims: Vec<Value> = request
            .dimensions
            .iter()
            .map(|d| json!({ "key": d.key, "value": d.value.clamp(1, 5) }))
            .collect();
        post_main_unit(
            self.client,
            "/api/app/professionalQa/saveQaData",
            &json!({
                "id": json_id_value(&request.answer_id),
                "configId": json_id_value(&request.config_id),
                "desc": request.desc,
                "reviewDimensions": dims,
                "parentId": json_id_value(&request.parent_id),
                "businessTypeId": request.business_type.id(),
                "productId": request.product_id.as_deref().unwrap_or(""),
                "userId": uid,
                "teacherId": request.teacher_id.as_deref().unwrap_or(""),
            }),
        )
        .await
    }

    /// Fetches quick thank-you phrase templates (`POST /api/app/professionalQa/qaThankMsgList`).
    pub async fn qa_thank_messages(&self) -> QingMeiResult<Vec<String>> {
        let raw: Value = post_main_opt(
            self.client,
            "/api/app/professionalQa/qaThankMsgList",
            &json!({}),
        )
        .await?
        .unwrap_or(Value::Null);

        Ok(raw
            .get("qaThankMsgList")
            .and_then(Value::as_array)
            .or_else(|| raw.as_array())
            .map(|arr| {
                arr.iter()
                    .filter_map(|v| v.as_str().map(str::to_owned))
                    .collect()
            })
            .unwrap_or_default())
    }

    /// Thanks the teacher and closes the Q&A thread (`POST /api/app/professionalQa/qaThankAndClose`).
    pub async fn qa_thank_close(&self, request: &QaThankCloseRequest) -> QingMeiResult<()> {
        post_main_unit(
            self.client,
            "/api/app/professionalQa/qaThankAndClose",
            &json!({
                "qaId": json_id_value(&request.qa_id),
                "thankTextList": request.thank_texts,
            }),
        )
        .await
    }

    /// Lists notification groups (`POST /api/crmMessageGroup/client/groupList`).
    pub async fn notice_groups(&self) -> QingMeiResult<Vec<NoticeGroupSummary>> {
        let raw: Value = post_main_opt(
            self.client,
            "/api/crmMessageGroup/client/groupList",
            &json!({ "publishClient": "pc" }),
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
            .map(|g| {
                let title = val_str(g, &["title", "groupName", "name"]).unwrap_or_default();
                let group_type = classify_notice_group(&title);
                NoticeGroupSummary {
                    group_id: val_str(g, &["messageGroupId", "groupId", "id"]).unwrap_or_default(),
                    group_type,
                    title,
                    unread_count: val_u64(g, &["count", "unreadCount", "unReadCount"]).unwrap_or(0)
                        as u32,
                    latest_preview: val_str(g, &["latestPreview", "lastContent", "content"]),
                    latest_time: val_str(g, &["latestTime", "lastTime", "updatedAt"]),
                }
            })
            .collect())
    }

    /// Lists notifications in a group (`POST /api/crmUserPushMessage/client/list`).
    ///
    /// When `group_id` is `None` or empty, resolves the default group via
    /// `/api/crmMessageGroup/client/groupList` first, since the backend requires a non-empty
    /// `messageGroupId` ("分组Id不能为空").
    pub async fn notices(
        &self,
        group_id: Option<&str>,
        page_num: u32,
        page_size: u32,
    ) -> QingMeiResult<PageResult<NoticeItem>> {
        let page_num = page_num.max(1);
        let page_size = if page_size == 0 { 20 } else { page_size };

        let resolved_group_id: String =
            if let Some(gid) = group_id.map(str::trim).filter(|s| !s.is_empty()) {
                gid.to_owned()
            } else {
                let groups = self.notice_groups().await?;
                let chosen = groups
                    .iter()
                    .find(|g| g.title.contains("全部"))
                    .or_else(|| groups.first());
                match chosen {
                    Some(g) if !g.group_id.is_empty() => g.group_id.clone(),
                    _ => {
                        return Ok(PageResult {
                            records: Vec::new(),
                            total: 0,
                            page_num,
                            page_size,
                            has_more: false,
                        });
                    }
                }
            };

        let raw: Value = post_main_opt(
            self.client,
            "/api/crmUserPushMessage/client/list",
            &json!({
                "pageNum": page_num,
                "pageSize": page_size,
                "messageGroupId": resolved_group_id,
                "removerRedDot": 1,
                "publishClient": "pc"
            }),
        )
        .await?
        .unwrap_or(Value::Null);

        let outer = raw
            .get("list")
            .and_then(Value::as_array)
            .or_else(|| raw.get("records").and_then(Value::as_array))
            .or_else(|| raw.as_array())
            .cloned()
            .unwrap_or_default();

        // Live API returns `data.list` grouped by date where each entry has a nested `list: [...]`.
        // Flatten nested lists while also supporting flat notice objects (e.g. unit test fixtures).
        let mut flat_items: Vec<Value> = Vec::new();
        for entry in &outer {
            if let Some(inner_list) = entry.get("list").and_then(Value::as_array) {
                flat_items.extend(inner_list.iter().cloned());
            } else {
                flat_items.push(entry.clone());
            }
        }

        let records: Vec<NoticeItem> = flat_items
            .iter()
            .map(|m| {
                let content_html = val_str(
                    m,
                    &[
                        "systemMessageBody",
                        "content",
                        "messageContent",
                        "contentHtml",
                    ],
                )
                .unwrap_or_default();
                let title = val_str(m, &["title", "messageTitle"]).unwrap_or_else(|| {
                    let plain = strip_html_to_text(&content_html);
                    let preview: String = plain.chars().take(36).collect();
                    if preview.is_empty() {
                        "系统通知".to_owned()
                    } else if plain.chars().count() > 36 {
                        format!("{preview}…")
                    } else {
                        preview
                    }
                });
                let group_label = val_str(m, &["groupName", "messageGroupName"])
                    .unwrap_or_else(|| format!("{title} {content_html}"));
                NoticeItem {
                    id: val_str(m, &["messageId", "id"]).unwrap_or_default(),
                    group_type: classify_notice_group(&group_label),
                    title,
                    content_html,
                    created_at: val_str(m, &["receiveTime", "createdAt", "pushTime", "sendTime"])
                        .unwrap_or_default(),
                    is_read: val_bool(m, &["isRead", "readStatus", "readFlag"]).unwrap_or(false),
                }
            })
            .collect();

        let explicit_total = val_u64(&raw, &["total"]);
        let (total, has_more) = match explicit_total {
            Some(t) => (t, (u64::from(page_num) * u64::from(page_size)) < t),
            None => {
                // Upstream `crmUserPushMessage/client/list` may omit `total`; paginate while a full page is returned.
                let full_page = !records.is_empty() && (records.len() as u32) >= page_size;
                let estimated_total = if full_page {
                    u64::from(page_num) * u64::from(page_size) + 1
                } else {
                    u64::from(page_num.saturating_sub(1)) * u64::from(page_size)
                        + (records.len() as u64)
                };
                (estimated_total, full_page)
            }
        };
        Ok(PageResult {
            records,
            total,
            page_num,
            page_size,
            has_more,
        })
    }

    /// Marks all notifications as read (`POST /api/crmUserPushMessageUnread/updateRead`).
    pub async fn mark_all_notices_read(&self) -> QingMeiResult<()> {
        post_main_unit(
            self.client,
            "/api/crmUserPushMessageUnread/updateRead",
            &json!({ "publishClient": "pc" }),
        )
        .await
    }
}

fn parse_schedule_status(code: Option<u64>) -> ScheduleStatus {
    match code {
        Some(1) => ScheduleStatus::Learned,
        Some(2) => ScheduleStatus::Pending,
        Some(3) => ScheduleStatus::LiveUpcoming,
        _ => ScheduleStatus::Unlearned,
    }
}

fn parse_live_day_study_status(code: Option<u64>) -> ScheduleStatus {
    // Live `course/table/list/course/table` (`chunk.schedule.f72ad3ab.js`):
    // 2 = 已学习 (yixue), 0 = 未学习 (weixue), 3 = 待学习 (daixue)
    match code {
        Some(2) => ScheduleStatus::Learned,
        Some(3) => ScheduleStatus::Pending,
        Some(1) => ScheduleStatus::Learned,
        _ => ScheduleStatus::Unlearned,
    }
}

fn format_schedule_date(v: &Value) -> String {
    if let Some(fmt) = val_str(v, &["tableDateFormat", "date"]) {
        return fmt;
    }
    if let Some(raw_dt) = v.get("tableDate") {
        if let Some(s) = raw_dt.as_str() {
            return s.to_owned();
        }
        if let Some(ms) = raw_dt.as_i64() {
            if let Some(dt) = chrono::DateTime::from_timestamp_millis(ms) {
                let cn = dt + chrono::Duration::hours(8);
                return cn.format("%Y-%m-%d").to_string();
            }
        }
    }
    String::new()
}

fn parse_schedule_day_card(v: &Value) -> ScheduleDayCard {
    let date = format_schedule_date(v);
    let mut raw_items: Vec<Value> = Vec::new();

    if let Some(arr) = v.get("userCourseCardItemVos").and_then(Value::as_array) {
        raw_items.extend(arr.iter().cloned());
    }
    if let Some(info) = v.get("userCourseTableInfo") {
        if let Some(arr) = info.as_array() {
            raw_items.extend(arr.iter().cloned());
        } else if info.is_object() {
            for key in ["morningList", "afternoonList", "eveningList"] {
                if let Some(arr) = info.get(key).and_then(Value::as_array) {
                    raw_items.extend(arr.iter().cloned());
                }
            }
        }
    }
    if raw_items.is_empty() {
        if let Some(arr) = v
            .get("lessons")
            .or_else(|| v.get("items"))
            .or_else(|| v.get("courseList"))
            .and_then(Value::as_array)
        {
            raw_items.extend(arr.iter().cloned());
        }
    }

    let items: Vec<ScheduleItem> = raw_items
        .iter()
        .map(|l| parse_schedule_item(l, &date))
        .collect();

    let mut statuses: Vec<ScheduleStatus> = items.iter().map(|i| i.status).collect();
    if statuses.is_empty() {
        if v.get("tableDateFormat").is_some() {
            if let Some(code) = val_u64(v, &["studyStatus"]) {
                statuses.push(parse_live_day_study_status(Some(code)));
            }
        } else if let Some(code) = val_u64(v, &["studyStatus", "status"]) {
            statuses.push(parse_schedule_status(Some(code)));
        }
    }

    ScheduleDayCard {
        date,
        statuses,
        items,
    }
}

fn parse_schedule_item(l: &Value, fallback_date: &str) -> ScheduleItem {
    let status = if val_u64(l, &["courseType"]) == Some(2) || val_u64(l, &["videoType"]) == Some(4)
    {
        ScheduleStatus::LiveUpcoming
    } else if let Some(live_code) = val_u64(l, &["studyStatus"]) {
        parse_live_day_study_status(Some(live_code))
    } else {
        parse_schedule_status(val_u64(l, &["status"]))
    };
    ScheduleItem {
        id: val_str(l, &["id", "lessonId"]).unwrap_or_default(),
        date: {
            let d = format_schedule_date(l);
            if d.is_empty() {
                fallback_date.to_owned()
            } else {
                d
            }
        },
        start_time: val_str(
            l,
            &[
                "startTime",
                "morningPeriod",
                "afternoonPeriod",
                "eveningPeriod",
                "showLabel",
            ],
        ),
        end_time: val_str(l, &["endTime"]),
        course_id: val_str(l, &["productId", "courseId"]).unwrap_or_default(),
        course_title: val_str(l, &["productName", "typeName", "courseTitle"]).unwrap_or_default(),
        lesson_id: val_str(l, &["lessonId"]),
        lesson_title: val_str(l, &["lessonName", "departmentMethod", "title", "name"])
            .unwrap_or_default(),
        teacher_name: val_str(l, &["teacherName", "teacher"]),
        status,
    }
}

fn beijing_today_str() -> String {
    (Utc::now() + chrono::Duration::hours(8))
        .format("%Y-%m-%d")
        .to_string()
}

fn beijing_today_start_ms() -> i64 {
    let cn = Utc::now() + chrono::Duration::hours(8);
    let date_str = cn.format("%Y-%m-%d").to_string();
    parse_beijing_date_to_ms(&date_str).unwrap_or_else(|| Utc::now().timestamp_millis())
}

fn parse_beijing_date_to_ms(input: &str) -> Option<i64> {
    let trimmed = input.trim();
    if trimmed.is_empty() {
        return None;
    }
    if let Ok(ms) = trimmed.parse::<i64>() {
        if ms > 1_000_000_000_000 {
            return Some(ms);
        } else if ms > 1_000_000_000 {
            return Some(ms * 1000);
        }
    }
    let normalized = if trimmed.len() == 7 && trimmed.chars().nth(4) == Some('-') {
        format!("{trimmed}-01")
    } else {
        trimmed.to_owned()
    };
    let naive = chrono::NaiveDate::parse_from_str(&normalized, "%Y-%m-%d").ok()?;
    let dt_cn = naive.and_hms_opt(0, 0, 0)?;
    // Convert Beijing midnight (UTC+8) to UTC epoch milliseconds.
    Some(
        (dt_cn - chrono::Duration::hours(8))
            .and_utc()
            .timestamp_millis(),
    )
}

fn format_task_calendar_date(d: &Value) -> String {
    if let Some(s) = d.get("date").and_then(Value::as_str) {
        if !s.is_empty() {
            return s.to_owned();
        }
    }
    if let Some(td) = d.get("taskDate") {
        if let Some(s) = td.as_str() {
            if let Ok(ms) = s.parse::<i64>() {
                if ms > 1_000_000_000_000 {
                    if let Some(dt) = chrono::DateTime::from_timestamp_millis(ms) {
                        return (dt + chrono::Duration::hours(8))
                            .format("%Y-%m-%d")
                            .to_string();
                    }
                }
            }
            return s.to_owned();
        }
        if let Some(ms) = td.as_i64() {
            if let Some(dt) = chrono::DateTime::from_timestamp_millis(ms) {
                return (dt + chrono::Duration::hours(8))
                    .format("%Y-%m-%d")
                    .to_string();
            }
        }
    }
    String::new()
}

fn parse_today_task_item(
    t: &Value,
    fallback_course_id: Option<String>,
    fallback_sku_id: Option<String>,
    default_type: Option<&str>,
) -> TodayTaskItem {
    let status = if let Some(ts) = val_u64(t, &["taskStatus"]) {
        match ts {
            3 | 4 => ScheduleStatus::Learned,
            2 => ScheduleStatus::Pending,
            _ => ScheduleStatus::Unlearned,
        }
    } else if let Some(ss) = val_u64(t, &["studyStatus"]) {
        match ss {
            2 | 1 => ScheduleStatus::Learned,
            3 => ScheduleStatus::Pending,
            _ => ScheduleStatus::Unlearned,
        }
    } else {
        parse_schedule_status(val_u64(t, &["status"]))
    };
    let scheduled_time = val_str(t, &["scheduledTime", "startTime"]).or_else(|| {
        let d = format_task_calendar_date(t);
        if d.is_empty() {
            None
        } else {
            Some(d)
        }
    });
    TodayTaskItem {
        id: val_str(t, &["id", "taskId", "practiceId", "lessonId"]).unwrap_or_default(),
        title: val_str(t, &["practiceName", "title", "taskName", "lessonName"]).unwrap_or_default(),
        course_id: val_str(t, &["productId", "courseId"]).or(fallback_course_id),
        sku_id: val_str(t, &["skuId", "productSpecId"]).or(fallback_sku_id),
        course_title: val_str(t, &["productName", "courseTitle"]),
        lesson_id: val_str(t, &["lessonId"]),
        paper_id: val_str(t, &["practiceId", "catalogId", "paperId"]),
        practice_answer_id: val_str(t, &["practiceAnswerId", "answerId"]),
        task_type: val_str(t, &["taskType", "type"]).or_else(|| default_type.map(str::to_owned)),
        status,
        scheduled_time,
        duration_secs: val_u64(t, &["duration", "durationSecs"]),
    }
}

fn parse_watch_history_item(c: &Value, fallback_day: &str) -> WatchHistoryItem {
    let base_course = val_str(c, &["productName", "courseTitle", "title"]).unwrap_or_default();
    let course_title = match val_str(c, &["productSpecName"]) {
        Some(spec) if !base_course.is_empty() && !base_course.contains(&spec) => {
            format!("{base_course} - {spec}")
        }
        _ => base_course,
    };
    // Upstream `lastPlayPosition` is milliseconds (consistent with `courses.rs`);
    // fall back to seconds-valued `playPosition`/`playTime` when `lastPlayPosition` is absent.
    let last_play_position = if let Some(ms) = val_u64(c, &["lastPlayPosition"]) {
        ms / 1000
    } else {
        val_u64(c, &["playPosition", "playTime"]).unwrap_or(0)
    };
    WatchHistoryItem {
        id: val_str(c, &["id", "lessonId"]).unwrap_or_default(),
        course_id: val_str(c, &["productId", "courseId"]).unwrap_or_default(),
        spec_id: val_str(c, &["productSpecId", "skuId", "specId"]),
        course_title,
        lesson_id: val_str(c, &["lessonId"]).unwrap_or_default(),
        lesson_title: val_str(c, &["lessonName", "lessonTitle"]).unwrap_or_default(),
        cover_url: val_str(c, &["detailPage", "thumbnail", "coverUrl"]),
        last_play_position,
        duration_secs: val_u64(c, &["duration", "durationSecs", "videoDuration"]).unwrap_or(0),
        last_study_rate: val_f32(c, &["lastStudyRate", "studyRate"]),
        is_expired: val_bool(c, &["whetherExpiration", "isExpired", "expired"]).unwrap_or(false),
        watched_at: val_str(c, &["watchedAt", "updateTime", "updatedAt"])
            .unwrap_or_else(|| fallback_day.to_owned()),
    }
}

fn parse_study_plan(raw: &Value, business_type: BusinessType) -> StudyPlanSummary {
    // Per docs/protocol-spec.md: `stages` may arrive as a JSON-encoded string OR a JSON array!
    let stages_val: Option<Value> = match raw.get("stages") {
        Some(Value::String(s)) if !s.trim().is_empty() => serde_json::from_str(s).ok(),
        Some(arr @ Value::Array(_)) => Some(arr.clone()),
        _ => None,
    };

    let stages: Vec<StudyPlanStage> = stages_val
        .as_ref()
        .and_then(Value::as_array)
        .map(|arr| {
            arr.iter()
                .enumerate()
                .map(|(idx, s)| {
                    let description =
                        val_str(s, &["description", "desc", "content"]).or_else(|| {
                            let mut parts = Vec::new();
                            if let Some(goal) = val_str(s, &["goal"]) {
                                parts.push(format!("学习目标：{goal}"));
                            }
                            if let Some(reqs) = s.get("requirements").and_then(Value::as_array) {
                                for r in reqs {
                                    if let Some(t) = val_str(r, &["text"]) {
                                        parts.push(t);
                                    }
                                }
                            }
                            if let Some(eff) = val_str(s, &["effect"]) {
                                parts.push(format!("学习效果：{eff}"));
                            }
                            if parts.is_empty() {
                                None
                            } else {
                                Some(parts.join("\n"))
                            }
                        });
                    StudyPlanStage {
                        stage_id: val_str(s, &["stageId", "id"])
                            .unwrap_or_else(|| (idx + 1).to_string()),
                        name: val_str(s, &["name", "stageName", "title"]).unwrap_or_default(),
                        start_date: val_str(s, &["startDate", "startTime", "beginDate"]),
                        end_date: val_str(s, &["endDate", "endTime"]),
                        description,
                        progress_percent: val_f32(s, &["progressPercent", "progress"])
                            .unwrap_or(0.0),
                    }
                })
                .collect()
        })
        .unwrap_or_default();

    let plan_id = val_str(raw, &["id", "planId"]);
    let has_plan = val_bool(raw, &["hasPlan"]).unwrap_or(
        plan_id.is_some() || !stages.is_empty() || val_str(raw, &["analysis"]).is_some(),
    );

    StudyPlanSummary {
        has_plan,
        plan_id,
        title: val_str(raw, &["title", "planName"]),
        business_type,
        daily_hours: val_f32(raw, &["dailyHours", "studyHours", "hours"]),
        start_date: val_str(raw, &["startDate", "selectDate"]),
        end_date: val_str(raw, &["endDate"]),
        summary_html: val_str(raw, &["summaryHtml", "analysis", "summary", "advice"]),
        stages,
    }
}

fn parse_qa_answer_item(a: &Value) -> QaAnswerItem {
    let role_code = val_u64(a, &["roleCode"]).unwrap_or(0) as i32;
    let action_flag = val_u64(a, &["actionFlag"]).unwrap_or(0) as i32;
    let author_role = val_str(a, &["authorRole", "role"]).or_else(|| match role_code {
        3 => Some("老师".to_owned()),
        2 if action_flag == 1 => Some("追问".to_owned()),
        2 => Some("学员".to_owned()),
        _ => None,
    });
    let icon_list = a
        .get("iconList")
        .and_then(Value::as_array)
        .map(|arr| {
            arr.iter()
                .filter_map(|v| v.as_str().map(str::to_owned))
                .collect()
        })
        .unwrap_or_default();

    QaAnswerItem {
        id: val_str(a, &["id", "answerId"]).unwrap_or_default(),
        parent_id: val_str(a, &["parentId"]),
        author_name: val_str(a, &["nickName", "authorName", "teacherName", "userName"])
            .unwrap_or_default(),
        author_role,
        role_code,
        action_flag,
        teacher_id: val_str(a, &["teacherId"]),
        is_best: val_bool(a, &["optimumType", "isBest"]).unwrap_or(false),
        show_comment: val_u64(a, &["showComment"]).unwrap_or(3) as i32,
        content_html: val_str(a, &["qaText", "answerText", "content", "contentHtml"])
            .unwrap_or_default(),
        icon_list,
        created_at: val_str(a, &["qaAt", "createdAt", "createTime"]).unwrap_or_default(),
    }
}

fn parse_qa_item(q: &Value, default_biz: BusinessType) -> QaItem {
    let answers = q
        .get("answers")
        .or_else(|| q.get("answerList"))
        .and_then(Value::as_array)
        .map(|arr| arr.iter().map(parse_qa_answer_item).collect())
        .unwrap_or_default();

    let icon_list = q
        .get("iconList")
        .and_then(Value::as_array)
        .map(|arr| {
            arr.iter()
                .filter_map(|v| v.as_str().map(str::to_owned))
                .collect()
        })
        .unwrap_or_default();

    let reply_count =
        val_u64(q, &["answerNumber", "replyCount", "answerCount"]).unwrap_or(0) as u32;
    QaItem {
        id: val_str(q, &["id", "qaId"]).unwrap_or_default(),
        pri_id: val_str(q, &["priId"]),
        product_id: val_str(q, &["productId"]),
        sku_id: val_str(q, &["skuId", "productSpecId"]),
        lesson_id: val_str(q, &["lessonId"]),
        product_name: val_str(q, &["productName", "lessonName", "classroomPracticeTitle"]),
        category_id: val_u64(q, &["categoryId"]).map(|n| n as i32),
        title: val_str(q, &["title", "qaTitle", "qaText", "highLightQaText"]).unwrap_or_default(),
        content_html: val_str(q, &["highLightQaText", "qaText", "content", "contentHtml"])
            .unwrap_or_default(),
        icon_list,
        business_type: val_u64(q, &["businessTypeId"])
            .and_then(|id| BusinessType::from_id(id as i32))
            .unwrap_or(default_biz),
        subject_id: val_str(q, &["subject", "subjectId"]),
        subject_name: val_str(q, &["subjectName", "subjectLabel"]),
        author_name: val_str(q, &["nickName", "authorName", "userName", "nickname"]),
        created_at: val_str(q, &["questionAt", "qaAt", "createdAt", "createTime"])
            .unwrap_or_default(),
        reply_count,
        is_collected: val_bool(q, &["collectFlag", "isCollected", "collectStatus"])
            .unwrap_or(false),
        is_resolved: val_bool(q, &["isResolved", "resolveStatus"]).unwrap_or(reply_count > 0),
        is_closed: val_bool(q, &["closed", "qaClosed"]).unwrap_or(false),
        is_featured: val_bool(q, &["markFlag"]).unwrap_or(false),
        is_unread: val_bool(q, &["showRedPointFlag", "isUnread", "unRead"]).unwrap_or(false),
        answers,
    }
}

fn classify_notice_group(label: &str) -> NoticeGroupType {
    if label.contains("模考") || label.contains("大赛") {
        NoticeGroupType::MockContest
    } else if label.contains("系统") || label.contains("通知") {
        NoticeGroupType::System
    } else {
        NoticeGroupType::Other
    }
}

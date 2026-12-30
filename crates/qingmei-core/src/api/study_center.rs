use chrono::Utc;
use serde_json::{json, Value};
use qingmei_shared::{
    BusinessType, DiagnosticAnswerInput, DiagnosticOption, DiagnosticQuestion, NoticeGroupSummary,
    NoticeGroupType, NoticeItem, PageResult, QaAnswerItem, QaAnswerRequest, QaAskRequest, QaItem,
    QaSubjectFilter, QaTab, QaUnreadStatus, ScheduleDayCard, ScheduleItem, ScheduleStatus,
    ScheduleViewMode, StudyPlanStage, StudyPlanSummary, TaskCalendarDay, TodayTaskItem,
    WatchHistoryItem,
};

use crate::api::{
    current_business_type, current_user_id, get_main_opt, post_main_opt, post_main_unit, val_bool,
    val_f32, val_str, val_u64,
};
use crate::client::QingMeiClient;
use crate::error::QingMeiResult;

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
        let task_date = date
            .filter(|s| !s.is_empty())
            .map(str::to_owned)
            .unwrap_or_else(|| Utc::now().format("%Y-%m-%d").to_string());

        let raw: Value = post_main_opt(
            self.client,
            "/api/office/today/task/taskDetail",
            &json!({
                "productId": "",
                "skuId": "",
                "taskDate": task_date
            }),
        )
        .await?
        .unwrap_or(Value::Null);

        let arr = raw
            .get("dailyTaskInfo")
            .and_then(Value::as_array)
            .or_else(|| raw.get("tasks").and_then(Value::as_array))
            .or_else(|| raw.get("list").and_then(Value::as_array))
            .or_else(|| raw.as_array())
            .cloned()
            .unwrap_or_default();

        Ok(arr
            .iter()
            .map(|t| TodayTaskItem {
                id: val_str(t, &["id", "taskId", "lessonId"]).unwrap_or_default(),
                title: val_str(t, &["title", "taskName", "lessonName"]).unwrap_or_default(),
                course_id: val_str(t, &["productId", "courseId"]),
                course_title: val_str(t, &["productName", "courseTitle"]),
                lesson_id: val_str(t, &["lessonId"]),
                task_type: val_str(t, &["taskType", "type"]),
                status: parse_schedule_status(val_u64(t, &["studyStatus", "status"])),
                scheduled_time: val_str(t, &["scheduledTime", "startTime", "taskDate"]),
                duration_secs: val_u64(t, &["duration", "durationSecs"]),
            })
            .collect())
    }

    /// Fetches task calendar summary for a month (`POST /api/office/today/task/taskCalendar`).
    pub async fn task_calendar(&self, year_month: &str) -> QingMeiResult<Vec<TaskCalendarDay>> {
        let raw: Value = post_main_opt(
            self.client,
            "/api/office/today/task/taskCalendar",
            &json!({ "taskDate": year_month, "yearMonth": year_month }),
        )
        .await?
        .unwrap_or(Value::Array(Vec::new()));

        let arr = raw
            .as_array()
            .or_else(|| raw.get("days").and_then(Value::as_array))
            .or_else(|| raw.get("list").and_then(Value::as_array))
            .cloned()
            .unwrap_or_default();

        Ok(arr
            .iter()
            .map(|d| TaskCalendarDay {
                date: val_str(d, &["date", "taskDate"]).unwrap_or_default(),
                total_tasks: val_u64(d, &["totalTasks", "courseCount", "total"]).unwrap_or(0)
                    as u32,
                completed_tasks: val_u64(d, &["completedTasks", "finishCount", "doneCount"])
                    .unwrap_or(0) as u32,
                has_live: val_bool(d, &["hasLive", "liveFlag"]).unwrap_or(false),
                status: parse_schedule_status(val_u64(d, &["studyStatus", "status"])),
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
                let day = val_str(g, &["date"]).unwrap_or_default();
                for c in courses {
                    records.push(parse_watch_history_item(c, &day));
                }
            } else {
                records.push(parse_watch_history_item(g, ""));
            }
        }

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

    /// Fetches the user's personalized study plan (`POST /api/studyDiagnostics/getDiagnosticsByUserId`).
    pub async fn study_plan(&self, business_type: BusinessType) -> QingMeiResult<StudyPlanSummary> {
        let uid = current_user_id(self.client).unwrap_or_default();
        let raw = post_main_opt::<Value>(
            self.client,
            "/api/studyDiagnostics/getDiagnosticsByUserId",
            &json!({
                "userId": uid,
                "businessTypeId": business_type.id()
            }),
        )
        .await?;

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
            .map(|q| {
                let options = q
                    .get("options")
                    .or_else(|| q.get("answerList"))
                    .and_then(Value::as_array)
                    .map(|opts| {
                        opts.iter()
                            .map(|o| DiagnosticOption {
                                value: val_str(o, &["value", "id", "code"]).unwrap_or_default(),
                                label: val_str(o, &["label", "title", "name", "content"])
                                    .unwrap_or_default(),
                            })
                            .collect()
                    })
                    .unwrap_or_default();

                DiagnosticQuestion {
                    id: val_str(q, &["id", "questionId"]).unwrap_or_default(),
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
        let select_date = Utc::now().format("%Y-%m-%d").to_string();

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
                        filters.push(QaSubjectFilter {
                            subject_id: val_str(s, &["id", "subjectId", "code"])
                                .unwrap_or_default(),
                            subject_name: val_str(s, &["name", "subjectName", "title"])
                                .unwrap_or_default(),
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
        let page_num = page_num.max(1);
        let page_size = if page_size == 0 { 10 } else { page_size };
        let biz = current_business_type(self.client);

        let (path, body) = match tab {
            QaTab::Collected => (
                "/api/app/professionalQa/qaCollectList",
                json!({
                    "pageSize": page_size,
                    "pageNum": page_num,
                    "businessTypeId": biz.id().to_string(),
                }),
            ),
            QaTab::MyQuestions | QaTab::MyAnswers => (
                "/api/office/professionalQa/qaUserList",
                json!({
                    "pageSize": page_size,
                    "pageNum": page_num,
                    "type": if tab == QaTab::MyQuestions { 1 } else { 2 },
                    "businessType": biz.id().to_string(),
                    "subject": subject_id.unwrap_or(""),
                    "productId": "",
                    "skuId": "",
                    "word": "",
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

        let records: Vec<QaItem> = arr.iter().map(|q| parse_qa_item(q, biz)).collect();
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
        let qa_text = if request.title.trim().is_empty() {
            request.content.clone()
        } else {
            format!("{}\n{}", request.title.trim(), request.content)
        };
        let body = json!({
            "businessTypeId": request.business_type.id(),
            "productId": "",
            "skuId": "",
            "subject": request.subject_id,
            "qaText": qa_text,
            "iconList": [],
            "categoryId": 2,
        });

        let raw = post_main_opt::<Value>(self.client, "/api/office/professionalQa/qaAsk", &body)
            .await?
            .unwrap_or(Value::Null);

        Ok(QaItem {
            id: val_str(&raw, &["id", "qaId"]).unwrap_or_default(),
            title: request.title.clone(),
            content_html: request.content.clone(),
            business_type: request.business_type,
            subject_id: Some(request.subject_id.clone()),
            subject_name: val_str(&raw, &["subjectName"]),
            author_name: val_str(&raw, &["authorName", "userName"]),
            created_at: val_str(&raw, &["createdAt", "createTime"])
                .unwrap_or_else(|| Utc::now().to_rfc3339()),
            reply_count: 0,
            is_collected: false,
            is_resolved: false,
            is_unread: false,
            answers: Vec::new(),
        })
    }

    /// Submits an answer to a Q&A thread (`POST /api/office/professionalQa/qaAnswer`).
    pub async fn qa_answer(&self, request: &QaAnswerRequest) -> QingMeiResult<()> {
        post_main_unit(
            self.client,
            "/api/office/professionalQa/qaAnswer",
            &json!({
                "qaId": request.qa_id,
                "answerText": request.content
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
                let title = val_str(g, &["groupName", "title", "name"]).unwrap_or_default();
                let group_type = classify_notice_group(&title);
                NoticeGroupSummary {
                    group_id: val_str(g, &["messageGroupId", "groupId", "id"]).unwrap_or_default(),
                    group_type,
                    title,
                    unread_count: val_u64(g, &["unreadCount", "unReadCount"]).unwrap_or(0) as u32,
                    latest_preview: val_str(g, &["latestPreview", "lastContent", "content"]),
                    latest_time: val_str(g, &["latestTime", "lastTime", "updatedAt"]),
                }
            })
            .collect())
    }

    /// Lists notifications in a group (`POST /api/crmUserPushMessage/client/list`).
    pub async fn notices(
        &self,
        group_id: Option<&str>,
        page_num: u32,
        page_size: u32,
    ) -> QingMeiResult<PageResult<NoticeItem>> {
        let page_num = page_num.max(1);
        let page_size = if page_size == 0 { 20 } else { page_size };

        let raw: Value = post_main_opt(
            self.client,
            "/api/crmUserPushMessage/client/list",
            &json!({
                "pageNum": page_num,
                "pageSize": page_size,
                "messageGroupId": group_id.unwrap_or(""),
                "removerRedDot": 1,
                "publishClient": "pc"
            }),
        )
        .await?
        .unwrap_or(Value::Null);

        let arr = raw
            .get("list")
            .and_then(Value::as_array)
            .or_else(|| raw.get("records").and_then(Value::as_array))
            .or_else(|| raw.as_array())
            .cloned()
            .unwrap_or_default();

        let records: Vec<NoticeItem> = arr
            .iter()
            .map(|m| {
                let title = val_str(m, &["title", "messageTitle"]).unwrap_or_default();
                let group_label = val_str(m, &["groupName"]).unwrap_or_else(|| title.clone());
                NoticeItem {
                    id: val_str(m, &["id", "messageId"]).unwrap_or_default(),
                    group_type: classify_notice_group(&group_label),
                    title,
                    content_html: val_str(m, &["content", "messageContent", "contentHtml"])
                        .unwrap_or_default(),
                    created_at: val_str(m, &["createdAt", "pushTime", "sendTime"])
                        .unwrap_or_default(),
                    is_read: val_bool(m, &["isRead", "readStatus"]).unwrap_or(false),
                }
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

fn parse_schedule_day_card(v: &Value) -> ScheduleDayCard {
    let date = val_str(v, &["date", "tableDate"]).unwrap_or_default();
    let items: Vec<ScheduleItem> = v
        .get("lessons")
        .or_else(|| v.get("items"))
        .or_else(|| v.get("courseList"))
        .and_then(Value::as_array)
        .map(|arr| arr.iter().map(|l| parse_schedule_item(l, &date)).collect())
        .unwrap_or_default();

    let mut statuses: Vec<ScheduleStatus> = items.iter().map(|i| i.status).collect();
    if statuses.is_empty() {
        if let Some(code) = val_u64(v, &["studyStatus", "status"]) {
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
    ScheduleItem {
        id: val_str(l, &["id", "lessonId"]).unwrap_or_default(),
        date: val_str(l, &["date", "tableDate"]).unwrap_or_else(|| fallback_date.to_owned()),
        start_time: val_str(l, &["startTime"]),
        end_time: val_str(l, &["endTime"]),
        course_id: val_str(l, &["productId", "courseId"]).unwrap_or_default(),
        course_title: val_str(l, &["productName", "courseTitle"]).unwrap_or_default(),
        lesson_id: val_str(l, &["lessonId"]),
        lesson_title: val_str(l, &["lessonName", "title", "name"]).unwrap_or_default(),
        teacher_name: val_str(l, &["teacherName"]),
        status: parse_schedule_status(val_u64(l, &["status", "studyStatus"])),
    }
}

fn parse_watch_history_item(c: &Value, fallback_day: &str) -> WatchHistoryItem {
    WatchHistoryItem {
        id: val_str(c, &["id", "lessonId"]).unwrap_or_default(),
        course_id: val_str(c, &["productId", "courseId"]).unwrap_or_default(),
        course_title: val_str(c, &["productName", "courseTitle", "title"]).unwrap_or_default(),
        lesson_id: val_str(c, &["lessonId"]).unwrap_or_default(),
        lesson_title: val_str(c, &["lessonName", "lessonTitle"]).unwrap_or_default(),
        cover_url: val_str(c, &["thumbnail", "coverUrl"]),
        last_play_position: val_u64(c, &["lastPlayPosition", "playPosition", "playTime"])
            .unwrap_or(0),
        duration_secs: val_u64(c, &["duration", "durationSecs", "videoDuration"]).unwrap_or(0),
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
                .map(|(idx, s)| StudyPlanStage {
                    stage_id: val_str(s, &["stageId", "id"])
                        .unwrap_or_else(|| (idx + 1).to_string()),
                    name: val_str(s, &["name", "stageName", "title"]).unwrap_or_default(),
                    start_date: val_str(s, &["startDate", "beginDate"]),
                    end_date: val_str(s, &["endDate"]),
                    description: val_str(s, &["description", "desc", "content"]),
                    progress_percent: val_f32(s, &["progressPercent", "progress"]).unwrap_or(0.0),
                })
                .collect()
        })
        .unwrap_or_default();

    let plan_id = val_str(raw, &["id", "planId"]);
    let has_plan = val_bool(raw, &["hasPlan"]).unwrap_or(plan_id.is_some() || !stages.is_empty());

    StudyPlanSummary {
        has_plan,
        plan_id,
        title: val_str(raw, &["title", "planName"]),
        business_type,
        daily_hours: val_f32(raw, &["dailyHours", "studyHours"]),
        start_date: val_str(raw, &["startDate", "selectDate"]),
        end_date: val_str(raw, &["endDate"]),
        summary_html: val_str(raw, &["summaryHtml", "summary", "advice"]),
        stages,
    }
}

fn parse_qa_item(q: &Value, default_biz: BusinessType) -> QaItem {
    let answers = q
        .get("answers")
        .or_else(|| q.get("answerList"))
        .and_then(Value::as_array)
        .map(|arr| {
            arr.iter()
                .map(|a| QaAnswerItem {
                    id: val_str(a, &["id", "answerId"]).unwrap_or_default(),
                    author_name: val_str(a, &["authorName", "teacherName", "userName"])
                        .unwrap_or_default(),
                    author_role: val_str(a, &["authorRole", "role"]),
                    content_html: val_str(a, &["answerText", "content", "contentHtml"])
                        .unwrap_or_default(),
                    created_at: val_str(a, &["createdAt", "createTime"]).unwrap_or_default(),
                })
                .collect()
        })
        .unwrap_or_default();

    QaItem {
        id: val_str(q, &["id", "qaId"]).unwrap_or_default(),
        title: val_str(q, &["title", "qaTitle", "qaText"]).unwrap_or_default(),
        content_html: val_str(q, &["qaText", "content", "contentHtml"]).unwrap_or_default(),
        business_type: val_u64(q, &["businessTypeId"])
            .and_then(|id| BusinessType::from_id(id as i32))
            .unwrap_or(default_biz),
        subject_id: val_str(q, &["subject", "subjectId"]),
        subject_name: val_str(q, &["subjectName"]),
        author_name: val_str(q, &["authorName", "userName", "nickname"]),
        created_at: val_str(q, &["createdAt", "createTime"]).unwrap_or_default(),
        reply_count: val_u64(q, &["replyCount", "answerCount"]).unwrap_or(0) as u32,
        is_collected: val_bool(q, &["isCollected", "collectStatus"]).unwrap_or(false),
        is_resolved: val_bool(q, &["isResolved", "resolveStatus"]).unwrap_or(false),
        is_unread: val_bool(q, &["isUnread", "unRead"]).unwrap_or(false),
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

use std::collections::HashMap;
use std::fs;
use std::path::PathBuf;
use std::sync::{Arc, Mutex};

use qingmei_core::client::{MemorySessionStore, SessionCredentials, SessionStore};
use qingmei_core::storage::sync_queue::compute_backoff_ms;
use qingmei_core::storage::{QingMeiDatabase, SyncEngine};
use qingmei_core::{QingMeiClient, QingMeiError};
use qingmei_shared::{
    AiSubjectiveScoreRequest, AnswerItemPayload, BusinessType, CatalogMode, ClearRecordRequest,
    ClearRecordScope, CourseFilterTab, DiagnosticAnswerInput, ExportFormat, ExportQuestionsRequest,
    OpenCourseQuery, PersonalBankGroupMode, PersonalBankSection, PracticeHistoryTab,
    PracticeSettings, QaAnswerRequest, QaAskRequest, QaTab, QuestionSearchRequest, QuizCategory,
    QuizFilterParams, RankPeriod, ReciteGraspStatus, SaveAnswerRequest, SaveCourseNoteRequest,
    SaveQuestionNoteRequest, ScheduleViewMode, SelectedCaseMode, SmartVolumeRequest,
    SubmitPracticeRequest, SyncState, TeacherVideoSignRequest, UpdateReciteCardStatusRequest,
    WrongRemovalRule,
};
use serde_json::{json, Value};
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::TcpListener;

fn read_fixture(name: &str) -> String {
    let path = PathBuf::from(env!("CARGO_MANIFEST_DIR"))
        .join("..")
        .join("..")
        .join("docs")
        .join("fixtures")
        .join(name);
    fs::read_to_string(&path).unwrap_or_else(|e| panic!("failed to read {}: {e}", path.display()))
}

#[derive(Debug, Clone)]
struct RecordedRequest {
    method: String,
    path: String,
    query: String,
    headers: HashMap<String, String>,
    body: String,
}

type MockHandler =
    Arc<dyn Fn(&RecordedRequest) -> (u16, &'static str, Vec<u8>) + Send + Sync + 'static>;

fn ok_json(data: Value) -> (u16, &'static str, Vec<u8>) {
    let env = json!({
        "status": 0,
        "code": 200,
        "msg": "成功",
        "traceId": "test-trace-id",
        "data": data,
        "notifyInfo": null
    });
    (200, "application/json", env.to_string().into_bytes())
}

fn raw_fixture(name: &str) -> (u16, &'static str, Vec<u8>) {
    (200, "application/json", read_fixture(name).into_bytes())
}

async fn spawn_mock_server(
    handler: MockHandler,
) -> (
    String,
    Arc<Mutex<Vec<RecordedRequest>>>,
    tokio::task::JoinHandle<()>,
) {
    let listener = TcpListener::bind("127.0.0.1:0")
        .await
        .expect("bind local mock listener");
    let addr = listener.local_addr().unwrap();
    let recorded = Arc::new(Mutex::new(Vec::new()));
    let recorded_clone = recorded.clone();

    let handle = tokio::spawn(async move {
        while let Ok((mut socket, _)) = listener.accept().await {
            let handler = handler.clone();
            let recorded = recorded_clone.clone();
            tokio::spawn(async move {
                let mut buf = Vec::new();
                let mut chunk = [0u8; 4096];
                let mut header_end = None;
                while header_end.is_none() {
                    let n = match socket.read(&mut chunk).await {
                        Ok(0) | Err(_) => return,
                        Ok(n) => n,
                    };
                    buf.extend_from_slice(&chunk[..n]);
                    if let Some(pos) = buf.windows(4).position(|w| w == b"\r\n\r\n") {
                        header_end = Some(pos + 4);
                    }
                }
                let hdr_end = header_end.unwrap();
                let hdr_text = String::from_utf8_lossy(&buf[..hdr_end]).into_owned();
                let mut lines = hdr_text.lines();
                let req_line = lines.next().unwrap_or("");
                let mut parts = req_line.split_whitespace();
                let method = parts.next().unwrap_or("GET").to_owned();
                let full_target = parts.next().unwrap_or("/");
                let (path, query) = match full_target.split_once('?') {
                    Some((p, q)) => (p.to_owned(), q.to_owned()),
                    None => (full_target.to_owned(), String::new()),
                };

                let mut headers = HashMap::new();
                let mut content_len = 0usize;
                for line in lines {
                    if let Some((k, v)) = line.split_once(':') {
                        let key = k.trim().to_ascii_lowercase();
                        let val = v.trim().to_owned();
                        if key == "content-length" {
                            content_len = val.parse::<usize>().unwrap_or(0);
                        }
                        headers.insert(key, val);
                    }
                }

                while buf.len() < hdr_end + content_len {
                    let n = match socket.read(&mut chunk).await {
                        Ok(0) | Err(_) => break,
                        Ok(n) => n,
                    };
                    buf.extend_from_slice(&chunk[..n]);
                }

                let body =
                    String::from_utf8_lossy(&buf[hdr_end..(hdr_end + content_len).min(buf.len())])
                        .into_owned();

                let rec = RecordedRequest {
                    method,
                    path,
                    query,
                    headers,
                    body,
                };
                recorded.lock().unwrap().push(rec.clone());

                let (status, content_type, resp_body) = handler(&rec);
                let reason = match status {
                    200 => "OK",
                    410 => "Gone",
                    500 => "Internal Server Error",
                    _ => "OK",
                };
                let head = format!(
                    "HTTP/1.1 {status} {reason}\r\nContent-Type: {content_type}\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
                    resp_body.len()
                );
                let _ = socket.write_all(head.as_bytes()).await;
                let _ = socket.write_all(&resp_body).await;
                let _ = socket.shutdown().await;
            });
        }
    });

    (
        format!("http://127.0.0.1:{}", addr.port()),
        recorded,
        handle,
    )
}

fn authed_store() -> Arc<MemorySessionStore> {
    Arc::new(MemorySessionStore::new(Some(SessionCredentials {
        mtoken: "mock-token-abcdef123456".into(),
        stoken: "mock-token-abcdef123456".into(),
        x_sld: "device-0123456789abcdef0123456789ab".into(),
        business_type: BusinessType::Fakao,
        user_id: Some("100000000000000001".into()),
        nickname: Some("测试考生".into()),
        avatar_url: None,
        masked_phone: Some("138****0000".into()),
    })))
}

#[tokio::test]
async fn all_8_domain_apis_end_to_end_against_local_mock_server() {
    let handler: MockHandler = Arc::new(|req: &RecordedRequest| match req.path.as_str() {
        // Signing session issue
        "/api/x/sgn/issue" => raw_fixture("synthetic_sgn_issue_ok.json"),
        // Domain 1: Session
        "/api/office/userLogin/isGrey" => raw_fixture("live_is_grey.json"),
        "/api/office/user/getSimpleUserByTokenV2" => raw_fixture("synthetic_user_info_v2.json"),
        "/api/office/student/businessType/selectBusinessV2" => {
            raw_fixture("synthetic_business_select_v2.json")
        }
        "/api/office/student/businessType/insert" => ok_json(Value::Null),
        "/api/office/p3/module/show/getNavbarExpressV2" => {
            if req.query.contains("businessTypeId=90") {
                raw_fixture("live_navbar_express_fashuo.json")
            } else {
                raw_fixture("live_navbar_express_fakao.json")
            }
        }
        // Domain 2: Question Bank
        "/api/p3/question/list/questionTypeV2" => {
            if req.query.contains("kindId=6") {
                raw_fixture("live_question_type_selected_case.json")
            } else if req.query.contains("businessType=90") {
                raw_fixture("live_question_type_fashuo.json")
            } else {
                raw_fixture("live_question_type_fakao_obj.json")
            }
        }
        "/api/office/question/catalog/listCatalogByParentIdWithUserInfo"
        | "/api/office/question/list/selectCatalogByParentIdUserV2"
        | "/api/office/question/catalog/listCatalogCommonInfoByParentId"
        | "/api/office/question/list/selectCatalogByParentIdV2" => {
            raw_fixture("live_catalog_fakao_obj.json")
        }
        "/api/office/question/list/questionType" => ok_json(json!([
            { "id": 702, "name": "客观题真题", "catalogId": 267, "legalQuestionType": 0 }
        ])),
        "/api/p3/question/list/appCatalog" => ok_json(json!([
            {
                "id": 9000,
                "content": "2025年",
                "subList": [
                    { "id": 9001, "content": "法考客观题卷一", "count": 100, "schedule": 40 }
                ]
            },
            {
                "id": 9010,
                "content": "2024年",
                "subList": [
                    { "id": 9002, "content": "法考客观题卷一", "count": 100, "schedule": 100 }
                ]
            }
        ])),
        "/api/intelligentTestPaper/getFilterCondition/104" => ok_json(json!({
            "typeDto": [{
                "testPaperType": "1",
                "name": "智能专项",
                "volumeTypeDtoList": [{ "volumeType": "hard", "volumeTypeName": "难题" }]
            }],
            "years": ["2025", "2024"]
        })),
        "/api/question/catalog/listSmartGroupVolumesCatalog" => ok_json(json!([
            { "catalogId": 5001, "name": "刑法高频错题卷", "count": 20, "doneCount": 10 }
        ])),
        "/api/intelligentTestPaper/getAiQuestionList" => ok_json(json!({
            "id": "smart-99",
            "catalogName": "AI刑法组卷",
            "questions": [{ "id": "q1" }, { "id": "q2" }]
        })),
        "/api/question/bank/selectQuestionByLike" => ok_json(json!({
            "totality": 1,
            "questions": [{ "id": "1876543210987654001", "kind": "01", "question": "<p>关于法的本质</p>", "qcloudFileId": "vid-1" }]
        })),
        "/api/question/bank/selectQuestionByIds" => ok_json(json!({
            "questions": [{
                "id": "1876543210987654001",
                "kind": "01",
                "question": "<p>关于法的本质</p>",
                "options": [{ "option": "A", "content": "<p>统治阶级意志</p>" }],
                "answer": "A",
                "analysis": "<p>解析内容</p>",
                "noteValue": "我的笔记"
            }]
        })),
        "/api/question/answer/record/delete" => ok_json(Value::Null),
        // Domain 3: Exercise
        "/api/question/v2/selectByCatalogId" => raw_fixture("synthetic_question_paper.json"),
        "/api/question/v2/getQuestionList" => ok_json(json!({
            "questions": [{ "id": "q-lazy-1", "kind": "01", "question": "<p>懒加载题目</p>" }]
        })),
        "/api/question/answer/record/answerV2" => ok_json(json!({
            "answerId": "rec-500",
            "catalogId": "1500",
            "catalogName": "法理学",
            "totalCount": 2,
            "answeredCount": 2,
            "correctCount": 1,
            "wrongCount": 1,
            "accuracy": 50.0
        })),
        "/api/question/v2/preSelectVerify" => ok_json(json!({ "canPop": 0 })),
        "/api/question/answer/answerResule" => ok_json(json!({
            "id": "rec-500",
            "catalogId": "1500",
            "catalogName": "法理学",
            "questions": [{ "id": "q1", "userOptions": "A", "answer": "A", "resultType": "1" }]
        })),
        "/api/office/question/answer/aiSemanticScoreStatus" => ok_json(json!({
            "earnedScore": 14.5,
            "maxScore": 20.0,
            "overallComment": "采分点准确，论证清晰",
            "points": [{ "point": "合同有效要件", "hit": true, "earnedScore": 10.0, "maxScore": 10.0 }]
        })),
        // Domain 4: Personal Bank
        "/api/common/question/bank/mineQuestionBankV2" => {
            raw_fixture("synthetic_mine_question_bank.json")
        }
        "/api/remove/config/queryUserRemoveConfig" => ok_json(json!({ "id": 11, "times": 2 })),
        "/api/remove/config/updateUserRemoveConfig" => ok_json(Value::Null),
        "/api/error/question/list/selectCatalogByUserIdV2"
        | "/api/collection/question/listByKnowledgePoints"
        | "/api/note/question/list/selectCatalogByUserIdV2" => ok_json(json!([
            { "id": 1500, "content": "法理学", "count": 5 }
        ])),
        "/api/collection/question/detailByKnowledgePoints"
        | "/api/note/question/mineQuestionListV2" => ok_json(json!({
            "total": 1,
            "questions": [{ "id": "q-wrong-1", "kind": "01", "question": "<p>错题干</p>" }]
        })),
        "/api/student/collect/insert" | "/api/student/collect/delete" => ok_json(Value::Null),
        "/api/student/note/insertNotes" => ok_json(json!({ "id": "note-77" })),
        "/api/question/history/allPracticeHistoryList" => ok_json(json!({
            "total": 1,
            "records": [{ "answerId": "h-1", "catalogId": "1500", "catalogName": "法理学", "count": 15, "schedule": 15, "correctNum": 12, "answerStatus": 1 }]
        })),
        "/api/office/tencent/sign" => raw_fixture("synthetic_tencent_sign.json"),
        // Domain 5: Laws & Recite
        "/api/office/laws/lawVersion" => raw_fixture("live_law_version.json"),
        "/api/laws/listV2" => raw_fixture("live_laws_tree.json"),
        "/api/laws/infoV2" => raw_fixture("live_laws_detail.json"),
        "/api/student/grasp/selectIndexGraspStatistics" => ok_json(
            json!({ "reciteNum": 985, "graspNum": 120, "notGraspNum": 30, "todayGraspNum": 15 }),
        ),
        "/api/office/student/grasp/emphasisGraspStatistics" => {
            ok_json(json!({ "emphasisNum": 48 }))
        }
        "/api/student/grasp/save" | "/api/question/answer/emphasis" => ok_json(Value::Null),
        // Domain 6: Courses
        "/api/course/page/myCourseProductTypeList" => {
            ok_json(json!([{ "typeId": 1, "typeTitle": "精讲班", "count": 3 }]))
        }
        "/api/course/page/mycourse" => ok_json(json!({
            "total": 1,
            "records": [{ "productId": "p-100", "productName": "2027刑法精讲", "detailPage": "https://cdn.example.com/c.png", "totalLessons": 20, "studyLessons": 5, "expireTimeLabel": "2027-12-31到期" }]
        })),
        "/api/office/zhuma/emall/getOpenClass" => ok_json(json!({ "id": 108 })),
        "/api/office/zhuma/emall/listByTypeId" => ok_json(json!([
            { "propertyName": "科目分类", "propertyValueInfoList": [{ "id": 1, "propertyValue": "民法" }] },
            { "propertyName": "授课名师", "propertyValueInfoList": [{ "id": 59, "propertyValue": "孟献贵" }] }
        ])),
        "/api/office/zhuma/emall/getOpenClassList"
        | "/api/office/school/emall/listProductOpenClass" => {
            raw_fixture("live_open_class_list.json")
        }
        "/api/emall/product/detail/static" => ok_json(json!({ "skuId": "sku-p-100" })),
        "/api/office/package/lesson/selectLessonsInfo" => ok_json(json!({ "videoMark": 0 })),
        "/api/office/app/emall/getWareWithWatermarkV2" => ok_json(Value::Null),
        "/api/app/emall/product/coursePackage" => ok_json(json!({
            "product": { "productId": "p-100", "title": "2027刑法精讲", "teachers": [{ "id": 45, "name": "柏浪涛" }] },
            "packageProgressDTOList": [{ "cataId": "c-1", "cataName": "第一章 总则", "lessonCount": 4, "learnedCount": 1 }]
        })),
        "/api/app/emall/product/queryMainVideo" => ok_json(json!([
            { "lessonId": "L1", "lessonName": "第1讲 刑法概说", "duration": 1800, "studyStatus": 1 }
        ])),
        "/api/app/emall/product/querySubVideo" => ok_json(json!([
            { "lessonId": "L1-sub", "lessonName": "第1讲 子视频", "duration": 600, "studyStatus": 0 }
        ])),
        "/api/office/emall/product/getLessonsInfoV3" => {
            raw_fixture("synthetic_lesson_info_v3.json")
        }
        "/api/office/emall/product/getLessonWareListV2" => ok_json(json!([
            { "id": "ware-1", "wareName": "第1讲配套讲义.pdf", "wareUrl": "", "fileType": "pdf" }
        ])),
        "/mock/ware-1.pdf" => (
            200,
            "application/pdf",
            b"%PDF-1.4 fake pdf content".to_vec(),
        ),
        "/api/video/summery/node/387702300000000999" => ok_json(json!({
            "summary": "本讲介绍罪刑法定原则与刑法解释方法"
        })),
        "/api/crmKnowledgeVideo/queryVideoKnowledgeList" => ok_json(json!({
            "knowledge": [{ "id": "k1", "title": "罪刑法定原则", "videoTime": 120 }]
        })),
        "/api/question/catalog/getAfterClassExercises" => ok_json(json!([
            { "id": "ex-1", "catalogId": "cat-1", "title": "第1讲课后习题", "questionCount": 10, "doneCount": 5 }
        ])),
        "/api/mynote/one" => ok_json(json!({
            "id": "cn-1", "productId": "p-100", "lessonId": "L1", "noteContent": "随堂重点笔记"
        })),
        "/api/mynote/add" => ok_json(json!({ "id": "cn-2" })),
        "/api/course/duration/rank" => ok_json(json!({
            "myRank": { "rank": 12, "userId": "u1", "nickname": "我", "duration": 3600 },
            "durationRankVos": [{ "rank": 1, "userId": "u2", "nickname": "学霸", "duration": 7200 }]
        })),
        // Domain 7: Study Center
        "/api/office/today/task/taskDetail" => ok_json(json!({
            "dailyTaskInfo": { "id": "t1", "practiceName": "今日民法任务", "taskStatus": 3 }
        })),
        "/api/today/task/taskCalendar" => ok_json(json!({
            "yearMonthLabel": "2026-12",
            "calendarDataList": [
                { "taskDate": 1798560000000i64, "dayNum": 30, "taskStatus": 3 }
            ]
        })),
        "/api/course/table/list/course/table" | "/api/course/table/list/course/table/week" => {
            raw_fixture("synthetic_study_schedule_month.json")
        }
        "/api/course/table/list/course/table/card" => ok_json(json!({
            "date": "2026-12-30",
            "lessons": [{ "lessonId": "L1", "lessonName": "民法精讲第1讲", "status": 1 }]
        })),
        "/api/course/history/page" => ok_json(json!([
            { "date": "2026-12-30", "userCourseVos": [{ "productId": "p-100", "lessonId": "L1", "lessonName": "第1讲", "lastPlayPosition": 300 }] }
        ])),
        "/api/studyDiagnostics/getDiagnosticsByUserId" => ok_json(json!({
            "id": "plan-1",
            "title": "2027法考通关计划",
            "dailyHours": 3.5,
            "stages": "[{\"stageId\":\"1\",\"name\":\"基础精讲阶段\",\"progressPercent\":45.0}]"
        })),
        "/api/studyDiagnostics/questionList" => ok_json(json!([
            { "id": "dq1", "title": "每日可用备考时长？", "options": [{ "value": "1", "label": "3小时以上" }] }
        ])),
        "/api/studyDiagnostics/saveDiagnostics" => ok_json(json!({
            "id": "plan-2",
            "title": "更新后的学习计划",
            "stages": [{ "stageId": "1", "name": "冲刺阶段", "progressPercent": 0.0 }]
        })),
        "/api/emall/product/selectBusinessAndSubjectInfoV2" => ok_json(json!([
            { "businessTypeId": 104, "resultList": [{ "id": "s1", "name": "刑法" }] }
        ])),
        "/api/app/professionalQa/getUnReadQaFlag" => ok_json(json!(true)),
        "/api/office/professionalQa/qaUserList" | "/api/app/professionalQa/qaCollectList" => {
            ok_json(json!({
                "total": 1,
                "list": [{ "id": "qa-1", "qaText": "不作为犯的义务来源有哪些？", "replyCount": 1 }]
            }))
        }
        "/api/office/professionalQa/qaAsk" => ok_json(json!({ "id": "qa-2" })),
        "/api/office/professionalQa/qaAnswer" => ok_json(Value::Null),
        "/api/crmMessageGroup/client/groupList" => ok_json(json!([
            { "messageGroupId": "g-sys", "groupName": "系统通知", "unreadCount": 2 }
        ])),
        "/api/crmUserPushMessage/client/list" => ok_json(json!({
            "total": 1,
            "list": [{ "id": "m-1", "title": "模考大赛开启", "content": "欢迎参加", "isRead": false }]
        })),
        "/api/crmUserPushMessageUnread/updateRead" => ok_json(Value::Null),
        // Domain 8: Quiz, Experience & News
        "/api/simulation/classroom/getTypeV2" => ok_json(
            json!([{ "id": "topic", "name": "随堂测试" }, { "id": "mokao", "name": "模考" }, { "id": "daily", "name": "每日打卡" }]),
        ),
        "/api/classroom/listUserSkuFromClassroom" => {
            ok_json(json!([{ "skuId": "sku-1", "title": "2027先锋全程班" }]))
        }
        "/api/simulation/classroom/pcClassroomList" | "/api/simulation/classroom/getTaskList" => {
            ok_json(json!({
                "total": 1,
                "records": [{ "id": "qz-1", "title": "民法随堂测验", "questionCount": 20, "doneCount": 20 }]
            }))
        }
        "/api/experience/category/getCategoryTab" => raw_fixture("live_experience_tabs.json"),
        "/api/experience/sharing/queryPageList" => raw_fixture("live_experience_list.json"),
        "/api/experience/sharing/getExperienceSharingDetails" => {
            raw_fixture("live_experience_detail.json")
        }
        "/api/experience/group/pcDetail" => ok_json(json!([
            { "id": 77, "postTitle": "30+在职上岸感悟", "actualViews": "999+", "actualLikes": "99+" }
        ])),
        "/api/experience/sharing/update" => ok_json(Value::Null),
        "/api/pcNews/getPcCategoryList" => raw_fixture("live_news_categories.json"),
        "/api/pcNews/list" | "/api/pcNews/getTagsNewsList" => raw_fixture("live_news_list.json"),
        "/api/pcNews/getNewsDetail" => raw_fixture("live_news_detail.json"),
        "/api/pcNews/getHotNews" => raw_fixture("live_news_hot_news.json"),
        "/api/pcNews/getHotTags" => raw_fixture("live_news_hot_tags.json"),
        other => panic!("unexpected mock path: {other}"),
    });

    let (base_url, recorded, handle) = spawn_mock_server(handler).await;
    let client = QingMeiClient::with_base_urls(authed_store(), &base_url, &base_url).unwrap();

    // Domain 1: Session
    assert_eq!(client.session().is_grey().await.unwrap(), 0);
    let biz_types = client.session().business_types().await.unwrap();
    assert_eq!(biz_types, vec![BusinessType::Fakao, BusinessType::Fashuo]);
    client
        .session()
        .switch_business_type(BusinessType::Fashuo)
        .await
        .unwrap();
    let fk_nav = client
        .session()
        .navbar_express(BusinessType::Fakao)
        .await
        .unwrap();
    assert!(!fk_nav.title.is_empty());
    let fs_nav = client
        .session()
        .navbar_express(BusinessType::Fashuo)
        .await
        .unwrap();
    assert_eq!(fs_nav.business_type, BusinessType::Fashuo);

    // Domain 2: Question Bank
    let lobby = client
        .question_bank()
        .lobby(BusinessType::Fakao)
        .await
        .unwrap();
    assert!(!lobby.subjects.is_empty());
    let catalog = client
        .question_bank()
        .catalog_tree(
            BusinessType::Fakao,
            "702",
            Some("267"),
            CatalogMode::KnowledgeNetwork,
        )
        .await
        .unwrap();
    assert_eq!(catalog.len(), 3);
    assert_eq!(catalog[0].name, "法理学");

    let past = client
        .question_bank()
        .past_exams(BusinessType::Fakao, false)
        .await
        .unwrap();
    assert_eq!(past.len(), 2);
    assert_eq!(past[0].year, "2025");

    let cases = client
        .question_bank()
        .selected_cases(SelectedCaseMode::Comprehensive, None)
        .await
        .unwrap();
    assert!(!cases.is_empty());

    let filters = client
        .question_bank()
        .smart_volume_filters(BusinessType::Fakao)
        .await
        .unwrap();
    assert_eq!(filters.question_types.len(), 1);
    let vols = client
        .question_bank()
        .smart_volumes(BusinessType::Fakao)
        .await
        .unwrap();
    assert_eq!(vols[0].title, "刑法高频错题卷");
    let gen = client
        .question_bank()
        .generate_smart_volume(&SmartVolumeRequest {
            business_type: BusinessType::Fakao,
            question_count: 15,
            ..SmartVolumeRequest::default()
        })
        .await
        .unwrap();
    assert_eq!(gen.id, "smart-99");

    let search = client
        .question_bank()
        .search_questions(&QuestionSearchRequest {
            business_type: BusinessType::Fakao,
            keyword: "法的本质".into(),
            question_ids: vec![],
            page_num: 1,
            page_size: 10,
        })
        .await
        .unwrap();
    assert_eq!(search.total, 1);
    assert!(search.records[0].has_video_analysis);

    client
        .question_bank()
        .clear_records(&ClearRecordRequest {
            business_type: BusinessType::Fakao,
            scope: ClearRecordScope::Objective1,
            catalog_ids: vec!["1500".into()],
            clear_all: false,
        })
        .await
        .unwrap();

    // Domain 3: Exercise
    let paper = client
        .exercise()
        .load_paper(BusinessType::Fakao, "1500", &PracticeSettings::default())
        .await
        .unwrap();
    assert_eq!(paper.questions.len(), 2);
    assert_eq!(paper.questions[0].options.len(), 4);
    assert_eq!(paper.questions[1].sub_questions.len(), 1);

    let lazy_qs = client
        .exercise()
        .get_question_list("rec-1", &["q-lazy-1".into()])
        .await
        .unwrap();
    assert_eq!(lazy_qs[0].id, "q-lazy-1");

    client
        .exercise()
        .save_answer(&SaveAnswerRequest {
            paper_id: "1500".into(),
            record_id: Some("rec-500".into()),
            item: AnswerItemPayload {
                question_id: "1876543210987654001".into(),
                sub_question_id: None,
                answer: "A".into(),
                elapsed_ms: 1500,
                is_marked: false,
            },
        })
        .await
        .unwrap();
    assert!(client.exercise().pre_submit_verify("1500").await.unwrap());
    let report = client
        .exercise()
        .submit_practice(&SubmitPracticeRequest {
            paper_id: "1500".into(),
            record_id: Some("rec-500".into()),
            elapsed_secs: 60,
            answers: vec![AnswerItemPayload {
                question_id: "1876543210987654001".into(),
                sub_question_id: None,
                answer: "A".into(),
                elapsed_ms: 1500,
                is_marked: false,
            }],
        })
        .await
        .unwrap();
    assert_eq!(report.record_id, "rec-500");
    let loaded_report = client.exercise().practice_report("rec-500").await.unwrap();
    assert_eq!(loaded_report.correct_count, 1);

    let ai = client
        .exercise()
        .ai_score_subjective(&AiSubjectiveScoreRequest {
            question_id: "q-sub".into(),
            sub_question_id: None,
            user_answer: "合同依法成立生效".into(),
            paper_id: None,
            record_id: None,
        })
        .await
        .unwrap();
    assert_eq!(ai.earned_score, 14.5);
    assert_eq!(ai.points.len(), 1);

    // Domain 4: Personal Bank
    let pb_stats = client
        .personal_bank()
        .stats(BusinessType::Fakao)
        .await
        .unwrap();
    assert_eq!(pb_stats.wrong_count, 42);
    assert_eq!(pb_stats.wrong_removal_rule, WrongRemovalRule::CorrectTwice);
    let wrong_groups = client
        .personal_bank()
        .wrong_groups(BusinessType::Fakao, PersonalBankGroupMode::ByKnowledgePoint)
        .await
        .unwrap();
    assert_eq!(wrong_groups[0].name, "法理学");
    let note_qs = client
        .personal_bank()
        .section_group_questions(
            BusinessType::Fakao,
            PersonalBankSection::Note,
            "1500",
            1,
            10,
        )
        .await
        .unwrap();
    assert_eq!(note_qs.records.len(), 1);
    client
        .personal_bank()
        .set_wrong_removal_rule(BusinessType::Fakao, WrongRemovalRule::CorrectThreeTimes)
        .await
        .unwrap();
    client
        .personal_bank()
        .set_favorite("1876543210987654001", true)
        .await
        .unwrap();

    // Note > 1000 chars must be rejected locally
    let too_long = "法".repeat(1001);
    assert!(matches!(
        client
            .personal_bank()
            .save_note(&SaveQuestionNoteRequest {
                question_id: "q1".into(),
                content: too_long,
            })
            .await,
        Err(QingMeiError::InvalidInput(_))
    ));
    let saved_note = client
        .personal_bank()
        .save_note(&SaveQuestionNoteRequest {
            question_id: "q1".into(),
            content: "法理学核心笔记".into(),
        })
        .await
        .unwrap();
    assert_eq!(saved_note.note_id.as_deref(), Some("note-77"));

    let history = client
        .personal_bank()
        .practice_history(BusinessType::Fakao, PracticeHistoryTab::Chapter, 1, 10)
        .await
        .unwrap();
    assert_eq!(history.records.len(), 1);

    let tv_sign = client
        .personal_bank()
        .sign_teacher_video(&TeacherVideoSignRequest {
            question_id: "q1".into(),
            video_id: "vid-123".into(),
        })
        .await
        .unwrap();
    assert_eq!(tv_sign.app_id, "1256142582");
    assert_eq!(tv_sign.file_id, "vid-123");

    let exported = client
        .personal_bank()
        .export_questions(&ExportQuestionsRequest {
            title: "错题导出".into(),
            question_ids: vec!["1876543210987654001".into()],
            include_analysis: true,
            include_notes: true,
            format: ExportFormat::Markdown,
        })
        .await
        .unwrap();
    assert_eq!(exported.exported_count, 1);
    assert!(exported.content.contains("解析内容"));

    // Domain 5: Laws & Recite
    let law_ver = client.laws_recite().law_version().await.unwrap();
    assert!(!law_ver.version.is_empty());
    let (law_tree, law_articles) = client.laws_recite().fetch_laws_bundle().await.unwrap();
    assert_eq!(law_tree.len(), 2);
    assert!(law_articles.len() >= 30);
    let r_stats = client.laws_recite().recite_stats().await.unwrap();
    assert_eq!(r_stats.total_cards, 985);
    assert_eq!(r_stats.important_count, 48);
    assert!(!client
        .laws_recite()
        .recite_subjects()
        .await
        .unwrap()
        .is_empty());
    assert!(!client
        .laws_recite()
        .recite_cards("604")
        .await
        .unwrap()
        .is_empty());
    client
        .laws_recite()
        .update_recite_card(&UpdateReciteCardStatusRequest {
            card_id: "c1".into(),
            grasp_status: Some(ReciteGraspStatus::Grasped),
            is_important: Some(true),
        })
        .await
        .unwrap();

    // Domain 6: Courses & PDF Ware Cache
    assert_eq!(
        client
            .courses()
            .my_course_types(BusinessType::Fakao)
            .await
            .unwrap()
            .len(),
        1
    );
    assert_eq!(
        client
            .courses()
            .my_courses(BusinessType::Fakao, CourseFilterTab::Active, None, 1, 10)
            .await
            .unwrap()
            .records
            .len(),
        1
    );
    let oc_filters = client
        .courses()
        .open_course_filters(BusinessType::Fakao)
        .await
        .unwrap();
    assert_eq!(oc_filters.categories[0].name, "民法");
    assert_eq!(oc_filters.teachers[0].name, "孟献贵");
    let open = client
        .courses()
        .open_courses(&OpenCourseQuery {
            business_type: BusinessType::Fakao,
            category_id: None,
            teacher_id: None,
            page_num: 1,
            page_size: 10,
        })
        .await
        .unwrap();
    assert_eq!(open.records.len(), 2);
    let pkg = client.courses().package_detail("p-100").await.unwrap();
    assert_eq!(pkg.teachers[0].name, "柏浪涛");
    assert_eq!(
        client
            .courses()
            .video_tree("p-100", None)
            .await
            .unwrap()
            .len(),
        1
    );
    assert_eq!(
        client
            .courses()
            .sub_videos("p-100", "L1")
            .await
            .unwrap()
            .len(),
        1
    );
    let play = client.courses().lesson_play_info("L1").await.unwrap();
    assert_eq!(play.file_id.as_deref(), Some("387702300000000999"));
    assert_eq!(
        play.psign.as_deref(),
        Some("sample_video_psign_jwt_placeholder")
    );
    assert_eq!(
        play.audio_psign.as_deref(),
        Some("sample_audio_psign_jwt_placeholder")
    );
    assert!(play.supports_audio_only);

    let mut wares = client.courses().lesson_wares("L1").await.unwrap();
    assert_eq!(wares.len(), 1);
    wares[0].file_url = format!("{base_url}/mock/ware-1.pdf");
    let db = QingMeiDatabase::open_in_memory().unwrap();
    let cache_dir =
        std::env::temp_dir().join(format!("qingmei_ware_test_{}", uuid::Uuid::new_v4()));
    // Default strict policy rejects loopback HTTP URLs (SSRF / plaintext downgrade protection).
    assert!(client
        .courses()
        .cache_ware_pdf(&db, &cache_dir, &wares[0])
        .await
        .is_err());
    let local_policy = qingmei_core::api::courses::WareDownloadPolicy {
        allow_loopback_http: true,
        ..Default::default()
    };
    let cached_ware = client
        .courses()
        .cache_ware_pdf_with_policy(&db, &cache_dir, &wares[0], &local_policy)
        .await
        .unwrap();
    let local_pdf = PathBuf::from(cached_ware.local_cached_path.as_ref().unwrap());
    assert!(local_pdf.exists());
    assert_eq!(db.cache_stats().unwrap().cached_ware_count, 1);
    let cleared = db.clear_cache().unwrap();
    assert_eq!(cleared.cached_ware_count, 0);
    assert!(!local_pdf.exists());
    let _ = fs::remove_dir_all(&cache_dir);

    let ai_sum = client
        .courses()
        .ai_video_summary("387702300000000999")
        .await
        .unwrap();
    assert_eq!(ai_sum.knowledge_nodes.len(), 1);
    assert_eq!(
        client
            .courses()
            .after_class_exercises("L1")
            .await
            .unwrap()
            .len(),
        1
    );
    let c_notes = client
        .courses()
        .course_notes(Some("p-100"), Some("L1"), 1, 10)
        .await
        .unwrap();
    assert_eq!(c_notes.records[0].content, "随堂重点笔记");
    let saved_cn = client
        .courses()
        .save_course_note(&SaveCourseNoteRequest {
            note_id: None,
            course_id: "p-100".into(),
            spec_id: None,
            lesson_id: "L1".into(),
            video_position_secs: Some(42),
            content: "新增随堂笔记".into(),
        })
        .await
        .unwrap();
    assert_eq!(saved_cn.id, "cn-2");
    let rank = client
        .courses()
        .duration_rank(RankPeriod::Weekly)
        .await
        .unwrap();
    assert_eq!(rank.entries[0].nickname, "学霸");
    assert_eq!(rank.my_rank.unwrap().rank, 12);

    // Domain 7: Study Center
    assert_eq!(
        client
            .study_center()
            .today_tasks(Some("2026-12-30"))
            .await
            .unwrap()
            .len(),
        1
    );
    assert_eq!(
        client
            .study_center()
            .task_calendar("2026-12")
            .await
            .unwrap()
            .len(),
        1
    );
    let month_sched = client
        .study_center()
        .schedule(ScheduleViewMode::Month, "2026-12-30")
        .await
        .unwrap();
    assert_eq!(month_sched[0].items[0].lesson_title, "民法精讲第1讲");
    let day_card = client
        .study_center()
        .schedule_day_card("2026-12-30")
        .await
        .unwrap();
    assert_eq!(day_card.items.len(), 1);
    assert_eq!(
        client
            .study_center()
            .watch_history(1, 20)
            .await
            .unwrap()
            .records
            .len(),
        1
    );
    let plan = client
        .study_center()
        .study_plan(BusinessType::Fakao)
        .await
        .unwrap();
    assert!(plan.has_plan);
    assert_eq!(plan.stages.len(), 1);
    assert_eq!(plan.stages[0].name, "基础精讲阶段");
    assert_eq!(
        client
            .study_center()
            .diagnostic_questions(BusinessType::Fakao)
            .await
            .unwrap()
            .len(),
        1
    );
    let updated_plan = client
        .study_center()
        .submit_diagnostics(
            BusinessType::Fakao,
            &[DiagnosticAnswerInput {
                question_id: "dq1".into(),
                selected_values: vec!["1".into()],
            }],
        )
        .await
        .unwrap();
    assert_eq!(updated_plan.plan_id.as_deref(), Some("plan-2"));
    assert_eq!(client.study_center().qa_subjects().await.unwrap().len(), 1);
    assert!(
        client
            .study_center()
            .qa_unread_status()
            .await
            .unwrap()
            .has_unread
    );
    assert_eq!(
        client
            .study_center()
            .qa_list(QaTab::MyQuestions, None, 1, 10)
            .await
            .unwrap()
            .records
            .len(),
        1
    );
    assert_eq!(
        client
            .study_center()
            .qa_ask(&QaAskRequest {
                business_type: BusinessType::Fakao,
                subject_id: "s1".into(),
                title: "不作为犯".into(),
                content: "先行行为义务来源".into(),
            })
            .await
            .unwrap()
            .id,
        "qa-2"
    );
    client
        .study_center()
        .qa_answer(&QaAnswerRequest {
            qa_id: "qa-1".into(),
            content: "法律、职务、法律行为、先行行为".into(),
        })
        .await
        .unwrap();
    assert_eq!(
        client.study_center().notice_groups().await.unwrap().len(),
        1
    );
    assert_eq!(
        client
            .study_center()
            .notices(Some("g-sys"), 1, 10)
            .await
            .unwrap()
            .records
            .len(),
        1
    );
    client.study_center().mark_all_notices_read().await.unwrap();

    // Domain 8: Quiz, Experience & News
    assert_eq!(
        client
            .quiz_news()
            .quiz_skus(BusinessType::Fakao)
            .await
            .unwrap()
            .len(),
        1
    );
    assert_eq!(
        client
            .quiz_news()
            .quizzes(&QuizFilterParams {
                business_type: BusinessType::Fakao,
                category: QuizCategory::Classroom,
                page_num: 1,
                page_size: 10,
                ..QuizFilterParams::default()
            })
            .await
            .unwrap()
            .records
            .len(),
        1
    );
    assert!(!client
        .quiz_news()
        .experience_categories()
        .await
        .unwrap()
        .is_empty());
    let exp_page = client
        .quiz_news()
        .experience_posts(None, 1, 12)
        .await
        .unwrap();
    assert_eq!(exp_page.records.len(), 2);
    assert!(exp_page.records[0].score_badge.is_some());
    let exp_det = client
        .quiz_news()
        .experience_post_detail("77")
        .await
        .unwrap();
    assert!(exp_det.content_html.contains("data-lark-html-role"));
    assert_eq!(
        client
            .quiz_news()
            .experience_recommended(None)
            .await
            .unwrap()
            .len(),
        1
    );
    client
        .quiz_news()
        .experience_set_like("77", true)
        .await
        .unwrap();
    assert!(!client
        .quiz_news()
        .news_categories(BusinessType::Fakao)
        .await
        .unwrap()
        .is_empty());
    assert!(!client
        .quiz_news()
        .news_list(BusinessType::Fakao, None, None, 1, 10)
        .await
        .unwrap()
        .records
        .is_empty());
    let news_det = client.quiz_news().news_detail("1000").await.unwrap();
    assert_eq!(news_det.summary.title, "竹马法考");
    assert_eq!(news_det.author.as_deref(), Some("方圆众合法考"));
    assert!(!client
        .quiz_news()
        .hot_news(BusinessType::Fakao)
        .await
        .unwrap()
        .is_empty());
    assert!(!client
        .quiz_news()
        .hot_tags(BusinessType::Fakao)
        .await
        .unwrap()
        .is_empty());

    // Verify signed requests carried `accept-s`, `x-sld`, `x-ts`, `x-sn` headers
    let reqs = recorded.lock().unwrap();
    let signed_req = reqs
        .iter()
        .find(|r| r.path == "/api/common/question/bank/mineQuestionBankV2")
        .expect("mineQuestionBankV2 recorded");
    assert_eq!(signed_req.method, "POST");
    assert!(signed_req.headers.contains_key("accept-s"));
    assert!(signed_req.headers.contains_key("x-sld"));
    assert!(signed_req.headers.contains_key("x-ts"));
    assert!(signed_req.headers.contains_key("x-sn"));

    handle.abort();
}

#[tokio::test]
async fn sync_engine_offline_fallback_coalescing_ordered_replay_backoff_and_session_expired() {
    assert_eq!(compute_backoff_ms(0), 1_000);
    assert_eq!(compute_backoff_ms(1), 2_000);
    assert_eq!(compute_backoff_ms(2), 4_000);
    assert_eq!(compute_backoff_ms(10), 60_000);

    let db = QingMeiDatabase::open_in_memory().unwrap();

    // Step 1: Offline client (points to unused closed localhost port)
    let dead_listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let dead_port = dead_listener.local_addr().unwrap().port();
    drop(dead_listener);
    let dead_url = format!("http://127.0.0.1:{dead_port}");

    let offline_client =
        Arc::new(QingMeiClient::with_base_urls(authed_store(), &dead_url, &dead_url).unwrap());
    let offline_sync = SyncEngine::new(db.clone(), offline_client);

    // Save q1 twice (must coalesce into 1 pending row with latest answer "AB")
    let summary1 = offline_sync
        .save_answer_with_fallback(&SaveAnswerRequest {
            paper_id: "paper-99".into(),
            record_id: Some("rec-99".into()),
            item: AnswerItemPayload {
                question_id: "q1".into(),
                sub_question_id: None,
                answer: "A".into(),
                elapsed_ms: 500,
                is_marked: false,
            },
        })
        .await
        .unwrap();
    assert_eq!(summary1.pending_count, 1);

    let summary2 = offline_sync
        .save_answer_with_fallback(&SaveAnswerRequest {
            paper_id: "paper-99".into(),
            record_id: Some("rec-99".into()),
            item: AnswerItemPayload {
                question_id: "q1".into(),
                sub_question_id: None,
                answer: "AB".into(),
                elapsed_ms: 900,
                is_marked: true,
            },
        })
        .await
        .unwrap();
    assert_eq!(summary2.pending_count, 1);

    // Submit paper offline -> returns Ok(None) and queues final submit
    let submit_res = offline_sync
        .submit_paper_with_fallback(&SubmitPracticeRequest {
            paper_id: "paper-99".into(),
            record_id: Some("rec-99".into()),
            elapsed_secs: 45,
            answers: vec![AnswerItemPayload {
                question_id: "q1".into(),
                sub_question_id: None,
                answer: "AB".into(),
                elapsed_ms: 900,
                is_marked: true,
            }],
        })
        .await
        .unwrap();
    assert!(submit_res.is_none());
    assert_eq!(offline_sync.list_pending().unwrap().len(), 2);

    // Step 2: Server returns 30007 (SessionExpired) -> must halt WITHOUT dropping drafts!
    let expired_handler: MockHandler = Arc::new(|req: &RecordedRequest| match req.path.as_str() {
        "/api/x/sgn/issue" => raw_fixture("synthetic_sgn_issue_ok.json"),
        _ => raw_fixture("live_session_expired.json"),
    });
    let (exp_url, _, exp_handle) = spawn_mock_server(expired_handler).await;
    let exp_store = authed_store();
    let exp_client =
        Arc::new(QingMeiClient::with_base_urls(exp_store.clone(), &exp_url, &exp_url).unwrap());
    let exp_sync = SyncEngine::new(db.clone(), exp_client);

    let err = exp_sync.flush_pending().await.unwrap_err();
    assert!(matches!(err, QingMeiError::SessionExpired(_)));
    // Credentials cleared on SessionExpired, but BOTH drafts are preserved as Pending!
    assert!(exp_store.load().unwrap().is_none());
    let still_pending = exp_sync.list_pending().unwrap();
    assert_eq!(still_pending.len(), 2);
    assert!(still_pending
        .iter()
        .all(|d| d.sync_state == SyncState::Pending));
    exp_handle.abort();

    // Step 3: Server returns API error -> marks Failed with backoff; immediate flush skips it!
    let fail_handler: MockHandler = Arc::new(|req: &RecordedRequest| match req.path.as_str() {
        "/api/x/sgn/issue" => raw_fixture("synthetic_sgn_issue_ok.json"),
        _ => (
            200,
            "application/json",
            json!({ "status": 500, "code": 500, "msg": "temporary server error", "data": null })
                .to_string()
                .into_bytes(),
        ),
    });
    let (fail_url, fail_reqs, fail_handle) = spawn_mock_server(fail_handler).await;
    let fail_client =
        Arc::new(QingMeiClient::with_base_urls(authed_store(), &fail_url, &fail_url).unwrap());
    let fail_sync = SyncEngine::new(db.clone(), fail_client);

    let after_fail = fail_sync.flush_pending().await.unwrap();
    assert_eq!(after_fail.failed_count, 2);
    let calls_before_backoff = fail_reqs.lock().unwrap().len();
    // Immediate second flush_pending honors backoff and issues zero new requests!
    let _ = fail_sync.flush_pending().await.unwrap();
    assert_eq!(fail_reqs.lock().unwrap().len(), calls_before_backoff);
    fail_handle.abort();

    // Step 4: Online server recovers -> flush_pending_now replays in order (draft -> final submit)
    let ok_handler: MockHandler = Arc::new(|req: &RecordedRequest| match req.path.as_str() {
        "/api/x/sgn/issue" => raw_fixture("synthetic_sgn_issue_ok.json"),
        "/api/question/answer/record/answerV2" => ok_json(json!({ "answerId": "rec-99" })),
        other => panic!("unexpected path during replay: {other}"),
    });
    let (ok_url, ok_reqs, ok_handle) = spawn_mock_server(ok_handler).await;
    let ok_client =
        Arc::new(QingMeiClient::with_base_urls(authed_store(), &ok_url, &ok_url).unwrap());
    let ok_sync = SyncEngine::new(db.clone(), ok_client);

    let final_summary = ok_sync.flush_pending_now().await.unwrap();
    assert_eq!(final_summary.pending_count, 0);
    assert_eq!(final_summary.failed_count, 0);
    assert!(final_summary.last_synced_at.is_some());
    assert!(ok_sync.list_pending().unwrap().is_empty());

    // Verify replay order: answerStatus "0" (draft with "AB") came BEFORE answerStatus "1" (final submit)
    let replay_bodies: Vec<Value> = ok_reqs
        .lock()
        .unwrap()
        .iter()
        .filter(|r| r.path == "/api/question/answer/record/answerV2")
        .map(|r| serde_json::from_str(&r.body).unwrap())
        .collect();
    assert_eq!(replay_bodies.len(), 2);
    assert_eq!(replay_bodies[0]["answerStatus"], "0");
    assert_eq!(
        replay_bodies[0]["questions"][0]["userOptions"],
        json!(["A", "B"])
    );
    assert_eq!(replay_bodies[1]["answerStatus"], "1");

    ok_handle.abort();
}

#[tokio::test]
async fn zhuma_login_optimizations_mobile_risk_control_qr_states_and_biz_hydration() {
    use qingmei_core::auth::normalize_cn_mobile;
    use qingmei_shared::QrLoginPollStatus;

    assert_eq!(
        normalize_cn_mobile(" 138 0013-8000 ").unwrap(),
        "13800138000"
    );
    assert_eq!(
        normalize_cn_mobile("+86 13800138000").unwrap(),
        "13800138000"
    );
    assert!(normalize_cn_mobile("23800138000").is_err());
    assert!(normalize_cn_mobile("1380013").is_err());

    let handler: MockHandler = Arc::new(|req: &RecordedRequest| match req.path.as_str() {
        "/api/x/sgn/issue" => raw_fixture("synthetic_sgn_issue_ok.json"),
        "/api/office/userLogin/sendSmsLoginCode" => {
            let captcha = req
                .headers
                .get("captchaverifyparam")
                .map(String::as_str)
                .unwrap_or("");
            match captcha {
                "rate-limit-case" => (
                    200,
                    "application/json",
                    json!({
                        "status": 1,
                        "code": 1,
                        "msg": "短信验证码发送过于频繁，请稍后再试",
                        "data": null
                    })
                    .to_string()
                    .into_bytes(),
                ),
                "bad-captcha-case" => (
                    200,
                    "application/json",
                    json!({
                        "status": 1,
                        "code": 1,
                        "msg": "滑块安全验证失败，请重试",
                        "data": null
                    })
                    .to_string()
                    .into_bytes(),
                ),
                _ => ok_json(json!({})),
            }
        }
        "/api/userLogin/userLogin" => {
            let body: Value = serde_json::from_str(&req.body).unwrap();
            match body["qrCode"].as_str().unwrap_or("") {
                "qr-waiting" => raw_fixture("live_qr_login_pending.json"),
                "qr-scanned" => (
                    200,
                    "application/json",
                    json!({ "status": 30029, "code": 30029, "msg": "已扫码，请在手机端确认", "data": null })
                        .to_string()
                        .into_bytes(),
                ),
                "qr-expired" => (
                    200,
                    "application/json",
                    json!({ "status": 30030, "code": 30030, "msg": "二维码已过期", "data": null })
                        .to_string()
                        .into_bytes(),
                ),
                "qr-cancelled" => (
                    200,
                    "application/json",
                    json!({ "status": 30031, "code": 30031, "msg": "用户已取消登录", "data": null })
                        .to_string()
                        .into_bytes(),
                ),
                "qr-confirmed" => ok_json(json!({ "token": "fresh-hex-token-90" })),
                other => panic!("unexpected qrCode: {other}"),
            }
        }
        "/api/office/user/getSimpleUserByTokenV2" => ok_json(json!({
            "userId": "900000000000000090",
            "nickname": "法硕学霸",
            "headimgurl": "https://img.example/avatar.png",
            "mobile": "138****8000"
        })),
        "/api/office/student/businessType/selectBusinessV2" => ok_json(json!([
            { "businessTypeId": 90 },
            { "businessTypeId": 104 }
        ])),
        other => panic!("unexpected path in auth test: {other}"),
    });

    let (base_url, _, handle) = spawn_mock_server(handler).await;
    let store = Arc::new(MemorySessionStore::new(None));
    let client = QingMeiClient::with_base_urls(store.clone(), &base_url, &base_url).unwrap();

    // Missing captcha param -> RiskControlRequired
    let missing_err = client.send_sms("138 0013 8000", None).await.unwrap_err();
    assert!(matches!(missing_err, QingMeiError::RiskControlRequired(_)));

    // Rate-limit message containing "验证码" must NOT be misclassified as Captcha risk control
    let rate_err = client
        .send_sms("+86 138-0013-8000", Some("rate-limit-case"))
        .await
        .unwrap_err();
    assert!(matches!(rate_err, QingMeiError::Api { .. }));

    // Genuine slider captcha failure -> risk_control_required = true
    let risk_res = client
        .send_sms("13800138000", Some("bad-captcha-case"))
        .await
        .unwrap();
    assert!(!risk_res.success);
    assert!(risk_res.risk_control_required);

    // Valid captcha param -> success
    let ok_res = client
        .send_sms("138 0013 8000", Some("valid-param"))
        .await
        .unwrap();
    assert!(ok_res.success);
    assert!(!ok_res.risk_control_required);

    // QR poll state mapping
    assert_eq!(
        client.poll_qr_login("qr-waiting").await.unwrap().status,
        QrLoginPollStatus::Waiting
    );
    assert_eq!(
        client.poll_qr_login("qr-scanned").await.unwrap().status,
        QrLoginPollStatus::Scanned
    );
    assert_eq!(
        client.poll_qr_login("qr-expired").await.unwrap().status,
        QrLoginPollStatus::Expired
    );
    assert_eq!(
        client.poll_qr_login("qr-cancelled").await.unwrap().status,
        QrLoginPollStatus::Cancelled
    );

    // Confirmed QR login persists token and hydrates both user profile AND BusinessType::Fashuo
    let confirmed = client.poll_qr_login("qr-confirmed").await.unwrap();
    assert_eq!(confirmed.status, QrLoginPollStatus::Confirmed);
    let session = confirmed.session.expect("hydrated session");
    assert!(session.is_authenticated);
    assert_eq!(session.nickname.as_deref(), Some("法硕学霸"));
    assert_eq!(session.business_type, BusinessType::Fashuo);

    handle.abort();
}

#[tokio::test]
async fn live_protocol_regressions_all_8_reported_issues() {
    use qingmei_shared::ScheduleStatus;

    let handler: MockHandler = Arc::new(|req: &RecordedRequest| match req.path.as_str() {
        "/api/x/sgn/issue" => raw_fixture("synthetic_sgn_issue_ok.json"),
        // 1. Exercise & Question Types: server rejects missing `code` with "出题来源为空"
        "/api/p3/question/list/questionTypeV2" => ok_json(json!([
            { "id": 702, "name": "客观题", "catalogId": 267, "kindId": 1, "code": 1 }
        ])),
        "/api/question/v2/selectByCatalogId" => {
            let body: Value = serde_json::from_str(&req.body).unwrap();
            if body.get("code").and_then(|v| v.as_u64()).is_none() {
                return (
                    200,
                    "application/json",
                    json!({ "status": 500, "code": 500, "msg": "出题来源为空", "data": null })
                        .to_string()
                        .into_bytes(),
                );
            }
            assert_eq!(body["code"], 1);
            assert_eq!(body["kindId"], 1);
            assert!(body["questionTypeId"] == 702 || body["questionTypeId"] == "702");
            raw_fixture("synthetic_question_paper.json")
        }
        // 2. Search Question + Single-Question CBT mode
        "/api/question/bank/selectQuestionByLike" => ok_json(json!({
            "totality": 1,
            "questions": [{
                "id": "q-search-99",
                "kind": "01",
                "snText": "2024-01-12",
                "searchValue": "<p>关于<em>善意取得</em>的构成要件</p>",
                "tagName": "民法"
            }]
        })),
        "/api/question/bank/selectQuestionByIds" => {
            let body: Value = serde_json::from_str(&req.body).unwrap();
            assert_eq!(body["ids"][0], "q-search-99");
            ok_json(json!({
                "questions": [{
                    "id": "q-search-99",
                    "kind": "01",
                    "snText": "2024-01-12",
                    "searchValue": "<p>关于善意取得的构成要件</p>",
                    "options": [{ "option": "A", "content": "<p>受让人善意</p>" }],
                    "answer": "A",
                    "analysis": "<p>民法典第311条</p>"
                }]
            }))
        }
        // 3. Wrong book: chapter V2 requires kindId == 1 & questionTypeId, else rejects
        "/api/error/question/list/selectCatalogByUserIdV2" => {
            let body: Value = serde_json::from_str(&req.body).unwrap();
            if body.get("kindId").and_then(|v| v.as_u64()) != Some(1) {
                return (
                    200,
                    "application/json",
                    json!({ "status": 500, "code": 500, "msg": "只能查询章节练习的错题记录", "data": null })
                        .to_string()
                        .into_bytes(),
                );
            }
            assert!(body["questionTypeId"] == 702 || body["questionTypeId"] == "702");
            assert!(body["catId"] == 267 || body["catId"] == "267");
            ok_json(json!([
                { "id": 1500, "content": "法理学", "count": 6 },
                { "id": 1500, "content": "法理学", "count": 6 }
            ]))
        }
        "/api/office/question/list/selectCatalogByUserId" => {
            let body: Value = serde_json::from_str(&req.body).unwrap();
            assert_eq!(body["kindId"], 2);
            assert_eq!(body["pageFlag"], true);
            ok_json(json!({
                "list": [{ "id": 9001, "content": "2025年法考客观题卷一", "count": 3 }]
            }))
        }
        // 4. Course package detail: requires skuId, resolved from static product detail
        "/api/emall/product/detail/static" => {
            assert!(req.query.contains("productId=open-prod-1"));
            ok_json(json!({
                "productId": "open-prod-1",
                "title": "刑法-2026专题讲座精讲卷",
                "productSpecVoList": [{ "skuId": "sku-auto-88" }]
            }))
        }
        "/api/app/emall/product/coursePackage" => {
            let body: Value = serde_json::from_str(&req.body).unwrap();
            if body
                .get("skuId")
                .and_then(|v| v.as_str())
                .unwrap_or("")
                .is_empty()
            {
                return (
                    200,
                    "application/json",
                    json!({ "status": 500, "code": 500, "msg": "skuId不能为空", "data": null })
                        .to_string()
                        .into_bytes(),
                );
            }
            assert_eq!(body["skuId"], "sku-auto-88");
            ok_json(json!({
                "product": { "productId": "open-prod-1", "title": "刑法-2026专题讲座精讲卷" },
                "packageProgressDTOList": [{
                    "cataId": "cat-layer-1",
                    "cataName": "刑法总则",
                    "catFlag": false,
                    "lessonCount": 1
                }]
            }))
        }
        "/api/app/emall/product/queryCatalogLayer" => ok_json(json!([{
            "cataId": "cat-leaf-1",
            "cataName": "第一讲 刑法概说",
            "catFlag": true
        }])),
        "/api/app/emall/product/queryMainVideo" => ok_json(json!([{
            "lessonId": "lesson-xf-1",
            "lessonName": "罪刑法定原则",
            "duration": 2400,
            "studyStatus": 0
        }])),
        // 5. Schedule: real web response shape with tableDateFormat & morning/afternoon/evening lists
        "/api/course/table/list/course/table/week" => ok_json(json!([
            {
                "tableDate": 1798560000000_i64,
                "tableDateFormat": "2026-12-30",
                "userCourseCardItemVos": [
                    {
                        "lessonId": "live-1",
                        "lessonName": "民法典物权编直播",
                        "productName": "2027法考全程班",
                        "teacher": "孟献贵",
                        "courseType": 2,
                        "studyStatus": 3,
                        "startTime": "19:00",
                        "endTime": "21:00"
                    }
                ],
                "userCourseTableInfo": {
                    "morningPeriod": "09:00-11:30",
                    "morningList": [{
                        "lessonId": "rec-1",
                        "departmentMethod": "刑法",
                        "lessonName": "犯罪构成要件精讲",
                        "teacher": "柏浪涛",
                        "studyStatus": 2
                    }],
                    "afternoonList": [],
                    "eveningList": []
                }
            }
        ])),
        // 6. Study plan: "用户不存在学习计划" maps to has_plan = false instead of error
        "/api/studyDiagnostics/getDiagnosticsByUserId" => (
            200,
            "application/json",
            json!({
                "status": 500,
                "code": 500,
                "msg": "用户不存在学习计划",
                "data": null
            })
            .to_string()
            .into_bytes(),
        ),
        // 7. QA subjects: returns `label` + `code`
        "/api/emall/product/selectBusinessAndSubjectInfoV2" => ok_json(json!([
            {
                "businessTypeId": 104,
                "resultList": [
                    { "code": "201", "label": "刑法" },
                    { "code": "202", "label": "民法" },
                    { "code": "203", "label": "" }
                ]
            }
        ])),
        // 8. Notices: requires messageGroupId & returns date-grouped nested list[*].list[*]
        "/api/crmMessageGroup/client/groupList" => ok_json(json!([
            { "messageGroupId": "grp-all", "title": "全部", "count": 1 },
            { "messageGroupId": "grp-sys", "title": "系统通知", "count": 1 }
        ])),
        "/api/crmUserPushMessage/client/list" => {
            let body: Value = serde_json::from_str(&req.body).unwrap();
            if body
                .get("messageGroupId")
                .and_then(|v| v.as_str())
                .unwrap_or("")
                .is_empty()
            {
                return (
                    200,
                    "application/json",
                    json!({ "status": 500, "code": 500, "msg": "分组Id不能为空", "data": null })
                        .to_string()
                        .into_bytes(),
                );
            }
            assert_eq!(body["messageGroupId"], "grp-all");
            ok_json(json!({
                "total": 1,
                "list": [{
                    "date": "2026-12-30",
                    "list": [{
                        "messageId": "msg-101",
                        "title": "模考大赛通知",
                        "systemMessageBody": "2027年第一期模考大赛即将开始",
                        "receiveTime": "2026-12-30 10:00",
                        "readFlag": false
                    }]
                }]
            }))
        }
        other => panic!("unexpected mock path in regression test: {other}"),
    });

    let (base_url, _recorded, handle) = spawn_mock_server(handler).await;
    let client = QingMeiClient::with_base_urls(authed_store(), &base_url, &base_url).unwrap();

    // 1. Exercise loads with resolved code + questionTypeId
    let paper = client
        .exercise()
        .load_paper(BusinessType::Fakao, "1500", &PracticeSettings::default())
        .await
        .unwrap();
    assert_eq!(paper.questions.len(), 2);

    // 2. Search parses searchValue/snText/tagName & single-question CBT calls selectQuestionByIds
    let search = client
        .question_bank()
        .search_questions(&QuestionSearchRequest {
            business_type: BusinessType::Fakao,
            keyword: "善意取得".into(),
            question_ids: vec![],
            page_num: 1,
            page_size: 10,
        })
        .await
        .unwrap();
    assert_eq!(search.records[0].question_no.as_deref(), Some("2024-01-12"));
    assert_eq!(search.records[0].subject_name.as_deref(), Some("民法"));
    assert!(search.records[0].stem_snippet_html.contains("善意取得"));

    let single_paper = client
        .exercise()
        .load_paper(
            BusinessType::Fakao,
            "q-search-99",
            &PracticeSettings {
                single_question_mode: true,
                ..PracticeSettings::default()
            },
        )
        .await
        .unwrap();
    assert_eq!(single_paper.questions.len(), 1);
    assert_eq!(single_paper.questions[0].id, "q-search-99");

    // 3. Wrong book by knowledge point (deduped) & by paper
    let kp_groups = client
        .personal_bank()
        .wrong_groups(BusinessType::Fakao, PersonalBankGroupMode::ByKnowledgePoint)
        .await
        .unwrap();
    assert_eq!(kp_groups.len(), 1);
    assert_eq!(kp_groups[0].name, "法理学");

    let paper_groups = client
        .personal_bank()
        .wrong_groups(BusinessType::Fakao, PersonalBankGroupMode::ByPaper)
        .await
        .unwrap();
    assert_eq!(paper_groups.len(), 1);
    assert_eq!(paper_groups[0].name, "2025年法考客观题卷一");

    // 4. Course package detail auto-resolves skuId and expands 2-level catalog into lessons
    let pkg = client
        .courses()
        .package_detail("open-prod-1")
        .await
        .unwrap();
    assert_eq!(pkg.sku_id.as_deref(), Some("sku-auto-88"));
    assert_eq!(pkg.chapters.len(), 1);
    assert_eq!(pkg.chapters[0].children.len(), 1);
    assert_eq!(pkg.chapters[0].children[0].lessons.len(), 1);
    assert_eq!(pkg.chapters[0].children[0].lessons[0].title, "罪刑法定原则");

    // 5. Schedule parses tableDateFormat + card items + morningList
    let sched = client
        .study_center()
        .schedule(ScheduleViewMode::Week, "2026-12-30")
        .await
        .unwrap();
    assert_eq!(sched.len(), 1);
    assert_eq!(sched[0].date, "2026-12-30");
    assert_eq!(sched[0].items.len(), 2);
    assert!(sched[0].items.iter().any(|i| {
        i.status == ScheduleStatus::LiveUpcoming && i.teacher_name.as_deref() == Some("孟献贵")
    }));
    assert!(sched[0].items.iter().any(|i| {
        i.lesson_id.as_deref() == Some("rec-1") && i.status == ScheduleStatus::Learned
    }));

    // 6. Study plan "用户不存在学习计划" -> has_plan == false
    let plan = client
        .study_center()
        .study_plan(BusinessType::Fakao)
        .await
        .unwrap();
    assert!(!plan.has_plan);

    // 7. QA subjects parse `label`/`code` and omit blank names
    let subjects = client.study_center().qa_subjects().await.unwrap();
    assert_eq!(subjects.len(), 2);
    assert_eq!(subjects[0].subject_id, "201");
    assert_eq!(subjects[0].subject_name, "刑法");
    assert_eq!(subjects[1].subject_name, "民法");

    // 8. Notices auto-resolve messageGroupId from groupList and flatten nested list[*].list[*]
    let notice_page = client.study_center().notices(None, 1, 20).await.unwrap();
    assert_eq!(notice_page.records.len(), 1);
    assert_eq!(notice_page.records[0].id, "msg-101");
    assert_eq!(notice_page.records[0].title, "模考大赛通知");
    assert!(notice_page.records[0].content_html.contains("模考大赛"));

    handle.abort();
}

#[tokio::test]
async fn live_protocol_regressions_options_subjective_ai_grading_and_recite() {
    let handler: MockHandler = Arc::new(|req: &RecordedRequest| match req.path.as_str() {
        "/api/x/sgn/issue" => raw_fixture("synthetic_sgn_issue_ok.json"),
        "/api/p3/question/list/questionTypeV2" => {
            if req.query.contains("kindId=4") {
                ok_json(json!([
                    { "id": 701, "name": "背诵", "catalogId": 266, "kindId": "4" }
                ]))
            } else if req.query.contains("kindId=3") {
                ok_json(json!([
                    { "id": 706, "name": "速记", "catalogId": 271, "kindId": "3" }
                ]))
            } else {
                ok_json(json!([
                    { "id": 702, "name": "客观题", "catalogId": 267, "kindId": "1" }
                ]))
            }
        }
        "/api/office/question/list/selectCatalogByParentIdUserV2"
        | "/api/office/question/list/selectCatalogByParentIdV2" => {
            if req.query.contains("parentId=266") {
                ok_json(json!([]))
            } else if req.query.contains("parentId=271") {
                ok_json(json!([
                    { "id": 5454, "content": "法理学", "count": 188 }
                ]))
            } else if req.query.contains("parentId=5454") {
                ok_json(json!([
                    { "id": 5464, "content": "法的本体", "count": 116 }
                ]))
            } else {
                ok_json(json!([]))
            }
        }
        "/api/question/v2/selectByCatalogId" => ok_json(json!({
            "id": "ans-rec-888",
            "catalogId": 1500,
            "catalogName": "法的本体",
            "businessTypeId": 104,
            "questions": [
                {
                    "id": "q-obj-1",
                    "kind": "01",
                    "questionWithHtml": "<p>下列哪一说法是正确的？</p>",
                    "options": [
                        { "id": "A", "text": "选项一" },
                        { "id": "B", "text": "选项二" },
                        { "id": "C", "text": "选项三" },
                        { "id": "D", "text": "选项四" }
                    ],
                    "answer": ["D"],
                    "userOptions": [],
                    "resultType": 0
                },
                {
                    "id": "q-sub-1",
                    "kind": "05",
                    "questionWithHtml": "<p>全佳酒店有限公司案情材料</p>",
                    "subList": [
                        {
                            "subId": "sub-101",
                            "subQuestion": "刘某签订租赁合同的效力如何？",
                            "subScore": 8,
                            "answer": "有效，由公司承担责任"
                        },
                        {
                            "subId": "sub-102",
                            "subQuestion": "公司担保是否有效？",
                            "score": 0
                        }
                    ]
                }
            ]
        })),
        "/api/question/answer/record/answerV2" => {
            let body: Value = serde_json::from_str(&req.body).unwrap();
            assert_eq!(body["executeAiScore"], 1);
            ok_json(json!({ "answerId": "ans-rec-888" }))
        }
        "/api/office/question/answer/aiSemanticScoreStatus" => ok_json(json!({ "status": 2 })),
        "/api/question/answer/answerResule" => ok_json(json!({
            "answerResult": {
                "questions": [{
                    "id": "q-sub-1",
                    "subList": [{
                        "subId": "sub-101",
                        "subScore": 8.0,
                        "userSubScore": 5.0,
                        "subKeyWordList": [
                            { "id": "kw-1", "isSubKeyWord": "1", "text": "合同有效", "score": 5.0 },
                            { "id": "kw-2", "isSubKeyWord": "1", "text": "设立中公司责任", "score": 3.0 }
                        ],
                        "userAnswerKeyWords": [
                            { "id": "kw-1", "isSubKeyWord": "1", "text": "合同有效", "score": 5.0, "userScore": 5.0 }
                        ]
                    }]
                }]
            }
        })),
        "/api/question/bank/shorthandQuestionList" => {
            let body: Value = serde_json::from_str(&req.body).unwrap();
            assert_eq!(body["catalogId"], 5464);
            assert_eq!(body["kindId"], 3);
            ok_json(json!({
                "catalogName": "法的本体",
                "questions": [{
                    "id": "suji-1",
                    "question": "法的规范作用包括哪些？",
                    "answer": "指引、评价、预测、教育、强制作用",
                    "graspType": 1,
                    "isEmphasis": 1
                }]
            }))
        }
        other => panic!("unexpected mock path: {other}"),
    });

    let (base_url, _recorded, handle) = spawn_mock_server(handler).await;
    let client = QingMeiClient::with_base_urls(authed_store(), &base_url, &base_url).unwrap();

    // 1. Objective options parse `id` + `text`, and resultType=0 is None (unanswered, NOT wrong)
    let paper = client
        .exercise()
        .load_paper(BusinessType::Fakao, "1500", &PracticeSettings::default())
        .await
        .unwrap();
    let obj = &paper.questions[0];
    assert_eq!(obj.options.len(), 4);
    assert_eq!(obj.options[0].key, "A");
    assert_eq!(obj.options[0].content_html, "选项一");
    assert_eq!(obj.options[3].key, "D");
    assert_eq!(obj.correct_answer.as_deref(), Some("D"));
    assert_eq!(obj.is_correct, None);

    // 2. Subjective subList parses `subQuestion`, `subId`, `subScore` (and hides 0 score)
    let subj = &paper.questions[1];
    assert_eq!(subj.sub_questions.len(), 2);
    assert_eq!(subj.sub_questions[0].id, "sub-101");
    assert_eq!(
        subj.sub_questions[0].prompt_html,
        "刘某签订租赁合同的效力如何？"
    );
    assert_eq!(subj.sub_questions[0].max_score, Some(8.0));
    assert_eq!(subj.sub_questions[1].max_score, None);

    // 3. AI grading submits via answerV2, sees status=2 COMPLETED, fetches rubric from answerResule
    let ai = client
        .exercise()
        .ai_score_subjective(&AiSubjectiveScoreRequest {
            question_id: "q-sub-1".into(),
            sub_question_id: Some("sub-101".into()),
            user_answer: "合同有效".into(),
            paper_id: Some("1500".into()),
            record_id: Some("ans-rec-888".into()),
        })
        .await
        .unwrap();
    assert_eq!(ai.earned_score, 5.0);
    assert_eq!(ai.max_score, 8.0);
    assert_eq!(ai.points.len(), 2);
    assert!(ai.points[0].hit);
    assert!(!ai.points[1].hit);
    assert_ne!(ai.overall_comment, "2");
    assert!(ai.overall_comment.contains("1 / 2"));

    // 4. Recite cards expand catalog tree and fall back to Fakao shorthand cards when 266 is empty
    let cards = client.laws_recite().recite_cards("").await.unwrap();
    assert_eq!(cards.len(), 1);
    assert_eq!(cards[0].id, "suji-1");
    assert!(cards[0].front_html.contains("法的规范作用"));
    assert!(cards[0].back_html.contains("指引"));

    handle.abort();
}

#[tokio::test]
async fn lesson_player_live_zhuma_protocol_shapes_work_end_to_end() {
    let handler: MockHandler = Arc::new(|req: &RecordedRequest| match req.path.as_str() {
        "/api/x/sgn/issue" => ok_json(json!({
            "sId": "sid-live-lesson",
            "sKey": "MDEyMzQ1Njc4OWFiY2RlZjAxMjM0NTY3ODlhYmNkZWY=",
            "aId": "aid-live-lesson",
            "expireAt": 4_102_444_800_000i64,
            "expireSeconds": 3600,
            "dateTime": 1_767_088_800_000i64
        })),
        "/api/office/package/lesson/selectLessonsInfo" => {
            let body: Value = serde_json::from_str(&req.body).unwrap();
            let lid = body["lessonId"].as_str().unwrap_or("");
            let mark = if lid == "L-SUB" { 1 } else { 0 };
            ok_json(json!({ "videoMark": mark }))
        }
        "/api/office/emall/product/getLessonsInfoV3" => ok_json(json!({
            "lessonId": 1876543210987659001i64,
            "lessonName": "第01讲 第01节：刑法的解释",
            "hasBuy": 1,
            "audition": 0,
            "saleModel": 1,
            "validityPeriod": 0,
            "nowTime": 1767088800000i64,
            "lastPlayPosition": 185000,
            "duration": 3600,
            "videoId": "387702300000001234",
            "videoSign": {
                "appId": 1256142582,
                "t": "6953a100",
                "us": "nonce123",
                "sign": "vod_sign_live"
            },
            "psign": {
                "psign": "live.video.psign",
                "yinpin": "live.audio.psign"
            },
            "waterMarkDto": {
                "waterSelfMark": 1,
                "waterThirdMark": 1
            }
        })),
        "/api/app/emall/product/getSubLessonsInfoV2" => ok_json(json!({
            "lessonId": "L-SUB",
            "lessonName": "子视频：罪刑法定案例精析",
            "hasBuy": 1,
            "audition": 1,
            "videoId": "387702300000009999",
            "psign": { "psign": "sub.video.psign" },
            "waterMarkDto": { "waterSelfMark": 0, "waterThirdMark": 1 }
        })),
        "/api/video/summery/node/387702300000001234" => ok_json(json!([
            {
                "content": "刑法的解释方法",
                "time": "00:00",
                "timeLong": 0,
                "children": [
                    {
                        "content": "文理解释与论理解释的区分",
                        "time": "05:30",
                        "timeLong": 330,
                        "children": []
                    }
                ]
            }
        ])),
        "/api/crmKnowledgeVideo/queryVideoKnowledgeList" => ok_json(json!({
            "knowledge": [
                {
                    "videoTime": 330000,
                    "knowledgeContent": [
                        { "knowledgeId": "k1", "knowledge": "扩大解释与类推解释的界限" },
                        "有利于被告人的类推解释被允许"
                    ]
                }
            ]
        })),
        "/api/question/catalog/getAfterClassExercises" => {
            let body: Value = serde_json::from_str(&req.body).unwrap();
            assert_eq!(body["productId"].as_str(), Some("prod-99"));
            assert_eq!(body["videoId"].as_str(), Some("387702300000001234"));
            assert_eq!(body["childFlag"].as_bool(), Some(false));
            ok_json(json!({
                "id": 9900112233445566i64,
                "afterClassExercisesId": 880011,
                "content": "刑法的解释课后巩固",
                "questionTypeId": 101,
                "businessTypeId": 104,
                "checkReport": 0,
                "answerId": 776655,
                "count": 10,
                "schedule": 3
            }))
        }
        "/api/office/emall/product/getLessonWareListV2" => ok_json(json!([
            {
                "fileId": "file-pdf-1",
                "showName": "第01讲 刑法的解释讲义.pdf",
                "fileUrl": "oss/path/xingfa_01.pdf"
            }
        ])),
        "/api/office/app/emall/getWareWithWatermarkV2" => {
            let body: Value = serde_json::from_str(&req.body).unwrap();
            assert_eq!(body["productId"].as_str(), Some("prod-99"));
            assert_eq!(body["skuId"].as_str(), Some("sku-99"));
            assert_eq!(body["fileId"].as_str(), Some("file-pdf-1"));
            ok_json(json!({
                "fileUrl": "https://cdn.example.com/watermarked/xingfa_01.pdf"
            }))
        }
        "/api/mynote/one" => {
            let body: Value = serde_json::from_str(&req.body).unwrap();
            assert_eq!(body["productId"].as_str(), Some("prod-99"));
            assert_eq!(body["productSpecId"].as_str(), Some("sku-99"));
            ok_json(json!({
                "id": 554433,
                "noteContent": "类推解释禁止不利于被告人",
                "noteStatus": 0
            }))
        }
        "/api/course/duration/rank" => {
            let body: Value = serde_json::from_str(&req.body).unwrap();
            assert_eq!(body["productId"].as_str(), Some("prod-99"));
            assert_eq!(body["productSpecId"].as_str(), Some("sku-99"));
            assert_eq!(body["statisticsUnit"].as_u64(), Some(1));
            ok_json(json!({
                "durationRankVos": [
                    {
                        "userId": "u1",
                        "nickname": "卷王一号",
                        "headimgurl": "https://cdn.example.com/a.png",
                        "hourNum": 3,
                        "minuteNum": 25
                    }
                ],
                "myRank": {
                    "nickname": "学员_36936269",
                    "rankOrder": -1,
                    "hourNum": 0,
                    "minuteNum": 40
                }
            }))
        }
        other => panic!("unexpected mock path in lesson player live test: {other}"),
    });

    let (base_url, _recorded, handle) = spawn_mock_server(handler).await;
    let store = Arc::new(MemorySessionStore::default());
    store
        .save(&SessionCredentials {
            mtoken: "live-lesson-token".into(),
            stoken: "live-lesson-token".into(),
            x_sld: "sid-live-lesson".into(),
            business_type: BusinessType::Fakao,
            user_id: Some("u-live".into()),
            nickname: Some("学员_36936269".into()),
            avatar_url: None,
            masked_phone: Some("138****8000".into()),
        })
        .unwrap();
    let client = QingMeiClient::with_base_urls(store, &base_url, &base_url).unwrap();

    // 1. Play info with integer booleans succeeds and unpacks cleanly
    let play = client
        .courses()
        .lesson_play_info_full(
            "1876543210987659001",
            Some("prod-99"),
            Some("sku-99"),
            false,
        )
        .await
        .unwrap();
    assert!(play.has_buy);
    assert!(!play.audition);
    assert_eq!(play.video_mark, 0);
    assert_eq!(play.duration_secs, 3600);
    assert_eq!(play.last_play_position, 185);
    assert_eq!(play.file_id.as_deref(), Some("387702300000001234"));
    assert!(play.water_mark_dto.as_ref().unwrap().water_self_mark);
    assert_eq!(
        play.water_mark_dto.as_ref().unwrap().text.as_deref(),
        Some("用户138****8000")
    );

    // Sub-video auto-detection via selectLessonsInfo
    let sub_play = client
        .courses()
        .lesson_play_info_full("L-SUB", Some("prod-99"), Some("sku-99"), false)
        .await
        .unwrap();
    assert_eq!(sub_play.video_mark, 1);
    assert_eq!(sub_play.file_id.as_deref(), Some("387702300000009999"));

    // 2. AI summary parses ms timestamps, knowledgeContent, AND mindmap outline_html
    let ai = client
        .courses()
        .ai_video_summary("387702300000001234")
        .await
        .unwrap();
    assert_eq!(ai.knowledge_nodes.len(), 2);
    assert_eq!(ai.knowledge_nodes[0].start_secs, 330);
    assert_eq!(ai.knowledge_nodes[0].title, "扩大解释与类推解释的界限");
    assert_eq!(ai.knowledge_nodes[1].title, "有利于被告人的类推解释被允许");
    assert!(ai
        .outline_html
        .as_deref()
        .unwrap()
        .contains("文理解释与论理解释的区分"));
    assert_eq!(ai.summary_text.as_deref(), Some("刑法的解释方法"));

    // 3. After-class exercise parses single object response
    let exs = client
        .courses()
        .after_class_exercises_full(
            "1876543210987659001",
            Some("prod-99"),
            Some("387702300000001234"),
            false,
        )
        .await
        .unwrap();
    assert_eq!(exs.len(), 1);
    assert_eq!(exs[0].title, "刑法的解释课后巩固");
    assert_eq!(exs[0].paper_id, "9900112233445566");
    assert_eq!(exs[0].exercise_id, "880011");
    assert_eq!(exs[0].question_type_id.as_deref(), Some("101"));
    assert_eq!(exs[0].question_count, 10);
    assert_eq!(exs[0].done_count, 3);

    // 4. Wares parse `showName`/`fileId` and resolve watermark download URL
    let wares = client
        .courses()
        .lesson_wares_for_course("1876543210987659001", Some("prod-99"), Some("sku-99"))
        .await
        .unwrap();
    assert_eq!(wares.len(), 1);
    assert_eq!(wares[0].id, "file-pdf-1");
    assert_eq!(wares[0].title, "第01讲 刑法的解释讲义.pdf");
    let wm_url = client
        .courses()
        .resolve_ware_download_url(&wares[0])
        .await
        .unwrap();
    assert_eq!(wm_url, "https://cdn.example.com/watermarked/xingfa_01.pdf");

    // 5. Course note sends `productSpecId` to `mynote/one`
    let notes = client
        .courses()
        .course_notes_with_spec(
            Some("prod-99"),
            Some("1876543210987659001"),
            Some("sku-99"),
            1,
            10,
        )
        .await
        .unwrap();
    assert_eq!(notes.records.len(), 1);
    assert_eq!(notes.records[0].content, "类推解释禁止不利于被告人");

    // 6. Duration rank sends integer `statisticsUnit` and computes `hourNum*3600 + minuteNum*60`
    let rank = client
        .courses()
        .duration_rank_for_course("prod-99", Some("sku-99"), RankPeriod::Daily)
        .await
        .unwrap();
    assert_eq!(rank.entries.len(), 1);
    assert_eq!(rank.entries[0].nickname, "卷王一号");
    assert_eq!(rank.entries[0].duration_secs, 3 * 3600 + 25 * 60);
    let my = rank.my_rank.unwrap();
    assert_eq!(my.rank, 0);
    assert_eq!(my.duration_secs, 40 * 60);

    handle.abort();
}

/// Comprehensive regression test covering all 12 P0 and core P1 audit fixes:
/// - P0-01: PersonalBankStats `faultNum`/`collectNum`/`noteNum`/`answerNum`
/// - P0-02: `answerResule` nested `answerResult` + `listQuestionAnalysis` + `getQuestionAnalysisById`
/// - P0-03: Past exams `appCatalog` unpacking `subList`
/// - P0-04: `clear_records` `cleanUpType` ("0"/"1"/"2") + `userId`/`questionTypeId`/`includeSingleJudgeQuestions`
/// - P0-05: Smart volumes `typeName`/`volumeName`, recursive catalog tree, free-drill vs AI mock split
/// - P0-06: Recite card importance -> `/api/question/answer/emphasis` without mutating grasp status
/// - P0-07: `taskCalendar` path `/api/today/task/taskCalendar` + ms timestamp + `calendarDataList`
/// - P0-08: Quizzes `getTypeV2` dynamic type + integer status filters
/// - P0-09: `qa_answer` `{ parentId, qaText, iconList, skuId }`
/// - P0-10: `LessonPlayInfo::last_play_position` ms -> seconds conversion
/// - P0-11: News tag filter -> `/api/pcNews/getTagsNewsList` numeric `tagId`
/// - P0-12: Playback heartbeat -> `POST /api/heart/beat/jump` (ms `playPos`/`duration`, Beijing `moment`)
/// - P1-01: `logout` unsigned (does NOT re-issue `/api/x/sgn/issue`)
/// - P1-02: `switch_business_type` rejects non-200 without mutating local store
/// - P1-10/11/13/14/16/18: `my_courses` (`typeTitle`/`detailPage`/`studyLessons`/`expireTimeLabel`),
///   `studyStatus` (2=learned vs 1=recent), CDN `detail/static`, AI 500ms -> 0s, `watch_history` full-page
///   `has_more`, Fashuo `90` experience posts.
#[tokio::test]
async fn p0_and_p1_audit_regression_suite_verified_end_to_end() {
    use qingmei_shared::{LessonHeartbeatRequest, ScheduleStatus};
    use std::sync::atomic::{AtomicUsize, Ordering};

    let sgn_issue_count = Arc::new(AtomicUsize::new(0));
    let grasp_save_count = Arc::new(AtomicUsize::new(0));
    let emphasis_count = Arc::new(AtomicUsize::new(0));

    let issue_c = sgn_issue_count.clone();
    let grasp_c = grasp_save_count.clone();
    let emph_c = emphasis_count.clone();

    let handler: MockHandler = Arc::new(move |req: &RecordedRequest| {
        if req.path == "/api/office/student/businessType/insert" {
            let env = json!({
                "status": 1,
                "code": 1,
                "msg": "切换考种失败",
                "data": null
            });
            return (200, "application/json", env.to_string().into_bytes());
        }

        let data: Value = match req.path.as_str() {
            "/api/x/sgn/issue" => {
                issue_c.fetch_add(1, Ordering::SeqCst);
                json!({
                    "sId": "sid-p0-reg",
                    "sKey": "MDEyMzQ1Njc4OWFiY2RlZjAxMjM0NTY3ODlhYmNkZWY=",
                    "aId": "qingmei-test",
                    "expireSeconds": 3600,
                    "dateTime": chrono::Utc::now().timestamp_millis()
                })
            }
            "/api/x/sgn/revoke" => json!({}),
            "/api/office/userLogin/logout" => json!({}),
            // P0-01: PersonalBankStats
            "/api/common/question/bank/mineQuestionBankV2" => json!({
                "faultNum": 42,
                "collectNum": 18,
                "noteNum": 9,
                "answerNum": 256,
                "accuracy": 81.5
            }),
            "/api/remove/config/queryUserRemoveConfig" => json!({ "id": "rc1", "times": 2 }),
            // P0-02: answerResule nested answerResult + listQuestionAnalysis + getQuestionAnalysisById
            "/api/question/answer/answerResule" => json!({
                "answerResult": {
                    "id": "ans-p0",
                    "catalogId": "cat-p0",
                    "catalogName": "刑法模考",
                    "questionNum": 2,
                    "faultNum": 1,
                    "totalPoints": 15.5,
                    "fullMark": 30.0,
                    "elapsedTime": 120
                }
            }),
            "/api/office/question/v2/listQuestionAnalysis" => json!([
                {
                    "questionId": "q-101",
                    "answerRecordId": "rec-501",
                    "userOptions": "A",
                    "rightOptions": "A",
                    "isRight": 1
                },
                {
                    "questionId": "q-102",
                    "answerRecordId": "rec-502",
                    "userOptions": "B",
                    "rightOptions": "C",
                    "isRight": 0
                }
            ]),
            "/api/office/question/v2/getQuestionAnalysisById" => json!({
                "questionId": "q-102",
                "userScore": 8.0,
                "subScore": 12.0,
                "aiComment": "踩分准确",
                "subKeyWordList": [
                    {
                        "id": "kw-1",
                        "text": "正当防卫",
                        "score": 4.0,
                        "userScore": 4.0,
                        "isHit": true,
                        "suggestionAnalysis": "阐述清晰"
                    }
                ]
            }),
            "/api/question/answer/record/answerV2" => json!({ "answerId": "ans-p0" }),
            "/api/office/question/answer/aiSemanticScoreStatus" => json!({ "status": 2 }),
            // P0-03: appCatalog subList unpacking
            "/api/office/question/list/questionType" => json!([
                { "id": "700", "catalogId": "900", "name": "客观真题" }
            ]),
            "/api/p3/question/list/appCatalog" => json!([
                {
                    "id": "yr-2025",
                    "content": "2025年真题",
                    "subList": [
                        { "id": "paper-2025-1", "content": "2025年客观题卷一", "count": 100, "schedule": 20 },
                        { "id": "paper-2025-2", "content": "2025年客观题卷二", "count": 100, "schedule": 0 }
                    ]
                }
            ]),
            // P0-04: clear_records
            "/api/question/answer/record/delete" => json!({}),
            // P0-05: smart volume filters + catalog + free-drill vs AI mock
            "/api/intelligentTestPaper/getFilterCondition/104" => json!({
                "typeDto": [
                    {
                        "testPaperType": 1,
                        "typeName": "全真模拟",
                        "volumeTypeDtoList": [
                            { "volumeType": 11, "volumeName": "卷一" },
                            { "volumeType": 12, "volumeName": "卷二" }
                        ]
                    }
                ]
            }),
            "/api/question/catalog/listSmartGroupVolumesCatalog" => json!([
                {
                    "catalogId": "sv-root-1",
                    "subjectCode": "xingfa",
                    "name": "刑法",
                    "children": [
                        { "catalogId": "sv-leaf-1", "name": "犯罪构成", "count": 50 }
                    ]
                }
            ]),
            "/api/question/v2/selectByCatalogId" => json!({
                "id": "ans-smart-free",
                "catalogId": "sv-leaf-1",
                "catalogName": "自由组卷",
                "questions": [
                    { "id": "q-sv-1", "kind": "00", "stem": "<p>测试题</p>", "options": [] }
                ]
            }),
            "/api/intelligentTestPaper/getAiQuestionList" => json!({
                "id": "ans-smart-ai",
                "catalogId": "11",
                "catalogName": "AI整卷模考",
                "questions": [
                    { "id": "q-ai-1", "kind": "01", "stem": "<p>AI题</p>", "options": [] }
                ]
            }),
            // P0-06: recite emphasis vs grasp/save
            "/api/question/answer/emphasis" => {
                emph_c.fetch_add(1, Ordering::SeqCst);
                json!({})
            }
            "/api/student/grasp/save" => {
                grasp_c.fetch_add(1, Ordering::SeqCst);
                json!({})
            }
            // P0-07: taskCalendar (without /office)
            "/api/today/task/taskCalendar" => json!({
                "calendarDataList": [
                    { "taskDate": "2026-12-01", "taskStatus": 3, "totalTasks": 3, "completedTasks": 3 },
                    { "taskDate": "2026-12-02", "taskStatus": 1, "totalTasks": 2, "completedTasks": 0 }
                ]
            }),
            // P0-08: quiz getTypeV2 + pcClassroomList
            "/api/simulation/classroom/getTypeV2" => json!([
                { "id": "topic", "name": "随堂测试" },
                { "id": "mokao", "name": "模考大赛" }
            ]),
            "/api/simulation/classroom/pcClassroomList" => json!({
                "total": 1,
                "list": [
                    {
                        "id": "quiz-1",
                        "paperId": "p-quiz-1",
                        "practiceAnswerId": "ans-quiz-1",
                        "title": "刑法随堂测",
                        "questionNum": 10,
                        "doneNum": 10
                    }
                ]
            }),
            // P0-09: qaAnswer
            "/api/office/professionalQa/qaAnswer" => json!({}),
            // P0-10 & P1-13: detail/static + getLessonsInfoV3 (ms -> s)
            "/api/emall/product/detail/static" => json!({
                "product": { "productId": "prod-cdn-1" },
                "productSku": { "skuId": "sku-cdn-1" }
            }),
            "/api/office/package/lesson/selectLessonsInfo" => json!({ "videoMark": 0 }),
            "/api/office/emall/product/getLessonsInfoV3" => json!({
                "lessonId": "L-MS",
                "lessonName": "毫秒进度测试",
                "hasBuy": true,
                "duration": 1800,
                "lastPlayPosition": 300000
            }),
            // P0-11: news getTagsNewsList
            "/api/pcNews/getTagsNewsList" => json!({
                "total": 1,
                "list": [{ "id": "n-tag-1", "title": "民法典新规" }]
            }),
            // P0-12: heartbeat jump
            "/api/heart/beat/jump" => json!({}),
            // P1-10 & P1-11: my_course_types, my_courses, queryMainVideo
            "/api/course/page/myCourseProductTypeList" => json!([
                { "typeId": "1", "typeTitle": "系统班" }
            ]),
            "/api/course/page/mycourse" => json!({
                "detailPage": {
                    "total": 1,
                    "records": [{
                        "productId": "prod-1",
                        "packageId": "pkg-1",
                        "productName": "2026客观系统班",
                        "lessonNum": 100,
                        "studyLessons": 25,
                        "expireTimeLabel": "2026-12-31到期",
                        "whetherExpiration": 0
                    }]
                }
            }),
            "/api/app/emall/product/queryMainVideo" => json!([
                { "lessonId": "L-DONE", "lessonName": "已学完课时", "studyStatus": 2, "duration": 1200 },
                { "lessonId": "L-RECENT", "lessonName": "最近学习课时", "studyStatus": 1, "duration": 1200 }
            ]),
            // P1-14: AI summary 500ms -> 0s (not 500s!)
            "/api/video/summery/node/vid-500ms" => json!({
                "content": "总览",
                "children": [
                    { "content": "开场导学", "time": 500, "timeLong": 65000 }
                ]
            }),
            "/api/crmKnowledgeVideo/queryVideoKnowledgeList" => json!({
                "knowledge": [
                    { "videoTime": 500, "knowledgeContent": ["第一句开场"] }
                ]
            }),
            // P1-16: watch_history without total (full-page has_more)
            "/api/course/history/page" => json!([
                {
                    "date": "2026-12-30",
                    "userCourseVos": [
                        {
                            "productId": "prod-1",
                            "productSpecId": "sku-1",
                            "lessonId": "L1",
                            "lessonName": "第1讲",
                            "lastStudyRate": 0.5
                        },
                        {
                            "productId": "prod-1",
                            "productSpecId": "sku-1",
                            "lessonId": "L2",
                            "lessonName": "第2讲",
                            "lastStudyRate": 0.8
                        }
                    ]
                }
            ]),
            // P1-18: experience Fashuo 90
            "/api/experience/sharing/queryPageList" => json!({
                "total": 1,
                "records": [{ "id": "exp-90", "postTitle": "法硕非法学一战上岸" }]
            }),
            other => panic!("unexpected path in regression suite: {other}"),
        };

        ok_json(data)
    });

    let (base_url, recorded, handle) = spawn_mock_server(handler).await;
    let store = Arc::new(MemorySessionStore::default());
    store
        .save(&SessionCredentials {
            mtoken: "tok-p0-reg".into(),
            stoken: "tok-p0-reg".into(),
            x_sld: String::new(),
            user_id: Some("u-p0".into()),
            nickname: Some("回归测试".into()),
            masked_phone: Some("138****8000".into()),
            avatar_url: None,
            business_type: BusinessType::Fakao,
        })
        .unwrap();
    let client = QingMeiClient::with_base_urls(store.clone(), base_url.clone(), base_url).unwrap();

    // P0-01
    let stats = client
        .personal_bank()
        .stats(BusinessType::Fakao)
        .await
        .unwrap();
    assert_eq!(stats.wrong_count, 42);
    assert_eq!(stats.favorite_count, 18);
    assert_eq!(stats.note_count, 9);
    assert_eq!(stats.history_count, 256);

    // P0-02
    let report = client.exercise().practice_report("ans-p0").await.unwrap();
    assert_eq!(report.total_count, 2);
    assert_eq!(report.wrong_count, 1);
    assert_eq!(report.correct_count, 1);
    assert_eq!(report.score, Some(15.5));
    assert_eq!(report.max_score, Some(30.0));
    assert_eq!(report.items.len(), 2);

    let ai_score = client
        .exercise()
        .ai_score_subjective(&AiSubjectiveScoreRequest {
            question_id: "q-102".into(),
            sub_question_id: None,
            user_answer: "构成正当防卫".into(),
            paper_id: Some("cat-p0".into()),
            record_id: Some("ans-p0".into()),
        })
        .await
        .unwrap();
    assert_eq!(ai_score.earned_score, 8.0);
    assert_eq!(ai_score.max_score, 12.0);
    assert_eq!(ai_score.points.len(), 1);
    assert!(ai_score.points[0].hit);

    // P0-03
    let past = client
        .question_bank()
        .past_exams(BusinessType::Fakao, false)
        .await
        .unwrap();
    assert_eq!(past.len(), 1);
    assert_eq!(past[0].papers.len(), 2);
    assert_eq!(past[0].papers[0].paper_id, "paper-2025-1");

    // P0-04
    client
        .question_bank()
        .clear_records_full(
            BusinessType::Fakao,
            "1",
            &["cat-1".into()],
            Some("101"),
            &[],
        )
        .await
        .unwrap();

    // P0-05
    let sv_filters = client
        .question_bank()
        .smart_volume_filters(BusinessType::Fakao)
        .await
        .unwrap();
    assert_eq!(sv_filters.question_types[0].label, "全真模拟");
    assert_eq!(sv_filters.difficulties[0].label, "卷一");
    let sv_tree = client
        .question_bank()
        .smart_volumes(BusinessType::Fakao)
        .await
        .unwrap();
    assert_eq!(sv_tree[0].subject_code.as_deref(), Some("xingfa"));
    assert_eq!(sv_tree[0].children.len(), 1);
    let free_paper = client
        .question_bank()
        .generate_smart_volume_paper(&SmartVolumeRequest {
            business_type: BusinessType::Fakao,
            subject_ids: vec!["xingfa".into()],
            years: vec![],
            question_type_ids: vec![],
            difficulty: None,
            question_count: 10,
            exclude_done: true,
        })
        .await
        .unwrap();
    assert_eq!(free_paper.paper_id, "sv-leaf-1");
    let ai_paper = client
        .question_bank()
        .generate_smart_volume_paper(&SmartVolumeRequest {
            business_type: BusinessType::Fakao,
            subject_ids: vec![],
            years: vec![],
            question_type_ids: vec!["1".into()],
            difficulty: Some("11".into()),
            question_count: 100,
            exclude_done: false,
        })
        .await
        .unwrap();
    assert_eq!(ai_paper.paper_id, "11");

    // P0-06: importance-only does NOT call grasp/save
    client
        .laws_recite()
        .update_recite_card_full(
            &UpdateReciteCardStatusRequest {
                card_id: "card-9".into(),
                grasp_status: None,
                is_important: Some(true),
            },
            Some("ans-card-9"),
            Some(BusinessType::Fashuo),
        )
        .await
        .unwrap();
    assert_eq!(emphasis_count.load(Ordering::SeqCst), 1);
    assert_eq!(grasp_save_count.load(Ordering::SeqCst), 0);

    // P0-07
    let cal = client
        .study_center()
        .task_calendar_for_course(Some("prod-1"), Some("sku-1"), "2026-12", 2)
        .await
        .unwrap();
    assert_eq!(cal.len(), 2);
    assert_eq!(cal[0].status, ScheduleStatus::Learned);

    // P0-08
    let qtypes = client
        .quiz_news()
        .quiz_types(BusinessType::Fakao)
        .await
        .unwrap();
    assert_eq!(qtypes.len(), 2);
    let quizzes = client
        .quiz_news()
        .quizzes_full(
            &QuizFilterParams {
                business_type: BusinessType::Fakao,
                category: QuizCategory::Classroom,
                sku_id: None,
                subject_id: None,
                status: Some("2".into()),
                completion: Some("1".into()),
                page_num: 1,
                page_size: 10,
            },
            Some("topic"),
            Some("刑法"),
        )
        .await
        .unwrap();
    assert_eq!(
        quizzes.records[0].practice_answer_id.as_deref(),
        Some("ans-quiz-1")
    );

    // P0-09
    client
        .study_center()
        .qa_answer_full(
            &QaAnswerRequest {
                qa_id: "qa-88".into(),
                content: "补充追问内容".into(),
            },
            Some("sku-1"),
            &[],
        )
        .await
        .unwrap();

    // P0-10 & P1-13
    let play = client
        .courses()
        .lesson_play_info_full("L-MS", Some("prod-cdn-1"), None, false)
        .await
        .unwrap();
    assert_eq!(play.last_play_position, 300);

    // P0-11
    let tagged_news = client
        .quiz_news()
        .news_list(BusinessType::Fakao, None, Some("888"), 1, 10)
        .await
        .unwrap();
    assert_eq!(tagged_news.records[0].id, "n-tag-1");

    // P0-12
    client
        .courses()
        .report_heartbeat(&LessonHeartbeatRequest {
            lesson_id: "L-MS".into(),
            product_id: "prod-cdn-1".into(),
            sku_id: Some("sku-cdn-1".into()),
            play_pos_secs: 120.0,
            duration_secs: 1800.0,
            playback_rate: 1.5,
            is_paused: false,
            is_ended: false,
            is_live: false,
            whether_audition: false,
            view_time_ms: 60_000,
            tips: None,
        })
        .await
        .unwrap();

    // P1-10 & P1-11
    let c_types = client
        .courses()
        .my_course_types(BusinessType::Fakao)
        .await
        .unwrap();
    assert_eq!(c_types[0].name, "系统班");
    let my_c = client
        .courses()
        .my_courses(BusinessType::Fakao, CourseFilterTab::All, Some("1"), 1, 10)
        .await
        .unwrap();
    assert_eq!(my_c.records[0].learned_lessons, 25);
    assert_eq!(
        my_c.records[0].expire_date.as_deref(),
        Some("2026-12-31到期")
    );

    // P1-14: 500ms -> 0s (not 500s)
    let ai_500 = client
        .courses()
        .ai_video_summary("vid-500ms")
        .await
        .unwrap();
    assert_eq!(ai_500.knowledge_nodes[0].start_secs, 0);

    // P1-16: watch_history has_more heuristic when total omitted
    let wh = client.study_center().watch_history(1, 2).await.unwrap();
    assert_eq!(wh.records.len(), 2);
    assert!(wh.has_more);
    assert_eq!(wh.records[0].spec_id.as_deref(), Some("sku-1"));

    // P1-18: Fashuo 90 experience posts
    let exp90 = client
        .quiz_news()
        .experience_posts_for(BusinessType::Fashuo, None, 1, 10)
        .await
        .unwrap();
    assert_eq!(exp90.records[0].id, "exp-90");

    // P1-02: switch_business_type rejects 30007 without mutating local store
    assert!(client
        .switch_business_type(BusinessType::Fashuo)
        .await
        .is_err());
    assert_eq!(
        store.load().unwrap().unwrap().business_type,
        BusinessType::Fakao
    );

    // P1-01: logout is unsigned (does NOT trigger another /api/x/sgn/issue)
    let issues_before_logout = sgn_issue_count.load(Ordering::SeqCst);
    client.logout().await.unwrap();
    assert_eq!(sgn_issue_count.load(Ordering::SeqCst), issues_before_logout);

    // Verify wire request payloads captured by mock server
    let log = recorded.lock().unwrap();
    let parse_body = |path: &str| -> Value {
        let req = log
            .iter()
            .find(|r| r.path == path)
            .unwrap_or_else(|| panic!("missing recorded request for {path}"));
        serde_json::from_str(&req.body).unwrap_or_else(|_| json!({}))
    };

    let clear_req = parse_body("/api/question/answer/record/delete");
    assert_eq!(clear_req["cleanUpType"], "1");
    assert_eq!(clear_req["userId"], "u-p0");
    assert_eq!(clear_req["questionTypeId"], 101);
    assert_eq!(clear_req["includeSingleJudgeQuestions"], true);

    let ai_save_req = parse_body("/api/question/answer/record/answerV2");
    assert_eq!(ai_save_req["answerStatus"], "0");

    let qa_req = parse_body("/api/office/professionalQa/qaAnswer");
    assert_eq!(qa_req["parentId"], "qa-88");
    assert_eq!(qa_req["qaText"], "补充追问内容");
    assert_eq!(qa_req["skuId"], "sku-1");

    let hb_req = parse_body("/api/heart/beat/jump");
    assert_eq!(hb_req["playPos"], 120_000);
    assert_eq!(hb_req["duration"], 1_800_000);
    assert_eq!(hb_req["moment"].as_str().unwrap_or("").len(), 19);

    let news_tag_req = parse_body("/api/pcNews/getTagsNewsList");
    assert_eq!(news_tag_req["tagId"], 888);

    let exp_req = parse_body("/api/experience/sharing/queryPageList");
    assert_eq!(exp_req["businessType"], 90);

    handle.abort();
}

/// P1-05 regression: offline sync queue coalescing key distinguishes distinct
/// `sub_question_id` values under the same subjective `question_id`.
#[test]
fn sync_queue_coalesces_distinct_sub_questions_separately() {
    let db = QingMeiDatabase::open_in_memory().unwrap();
    let store = Arc::new(MemorySessionStore::default());
    let client = Arc::new(
        QingMeiClient::with_base_urls(store, "http://127.0.0.1:9", "http://127.0.0.1:9").unwrap(),
    );
    let sync = SyncEngine::new(db.clone(), client);

    sync.enqueue_answer_draft(&SaveAnswerRequest {
        paper_id: "p-subj-1".into(),
        record_id: Some("rec-1".into()),
        item: AnswerItemPayload {
            question_id: "q-subj-1".into(),
            sub_question_id: Some("sub-1".into()),
            answer: "第一问答案".into(),
            elapsed_ms: 1000,
            is_marked: false,
        },
    })
    .unwrap();
    sync.enqueue_answer_draft(&SaveAnswerRequest {
        paper_id: "p-subj-1".into(),
        record_id: Some("rec-1".into()),
        item: AnswerItemPayload {
            question_id: "q-subj-1".into(),
            sub_question_id: Some("sub-2".into()),
            answer: "第二问答案".into(),
            elapsed_ms: 2000,
            is_marked: false,
        },
    })
    .unwrap();
    // Updating sub-1 again should coalesce sub-1 without affecting sub-2
    sync.enqueue_answer_draft(&SaveAnswerRequest {
        paper_id: "p-subj-1".into(),
        record_id: Some("rec-1".into()),
        item: AnswerItemPayload {
            question_id: "q-subj-1".into(),
            sub_question_id: Some("sub-1".into()),
            answer: "第一问修改版".into(),
            elapsed_ms: 3000,
            is_marked: false,
        },
    })
    .unwrap();

    let pending = db.list_pending_drafts().unwrap();
    assert_eq!(pending.len(), 2);
}

#[tokio::test]
async fn module1_data_report_overview_chapters_and_drilldown_fakao_and_fashuo() {
    use qingmei_shared::DataReportPeriod;

    let handler: MockHandler = Arc::new(|req: &RecordedRequest| match req.path.as_str() {
        "/api/x/sgn/issue" => raw_fixture("synthetic_sgn_issue_ok.json"),
        "/api/office/question/answer/record/graspingOrder" => ok_json(json!({
            "userName": "青梅考生",
            "headimgurl": "https://img.example/u.png",
            "intervalDayNum": 45,
            "masterOrder": 128,
            "allOrder": 5000,
            "dayCount": 30,
            "exCount": 62,
            "times": 5430
        })),
        "/api/objective/question/statistics/report/indexImpAnswerStatistics" => ok_json(json!({
            "sumAnswerNum": 1200,
            "masteryDegreePercent": 0.68,
            "accuracy": 0.79,
            "surpassPercent": 0.84,
            "titleHonour": { "name": "法考进阶" }
        })),
        "/api/office/question/answer/indexImpAnswerStatistics" => ok_json(json!({
            "sumAnswerNum": 480,
            "masteryDegreePercent": 0.52,
            "accuracy": 0.71,
            "surpassPercent": 0.66,
            "titleHonour": { "name": "法硕启航" }
        })),
        "/api/objective/question/statistics/report/selectCatalogStatistics"
        | "/api/office/question/selectCatalogStatisticsByParentId" => ok_json(json!({
            "sumAnswerNum": 80,
            "correctNum": 64,
            "falseNum": 16,
            "accuracy": 0.8,
            "crmQuestionCatalogs": [
                { "id": "cat-1", "content": "正当防卫", "proficiency": 4, "schedule": 20, "count": 25 }
            ]
        })),
        "/api/objective/question/statistics/report/graspingState"
        | "/api/office/question/answer/record/graspingState" => ok_json(json!({
            "radarData": [
                { "catalogName": "刑法", "masteryDegree": 0.82 },
                { "catalogName": "民法", "masteryDegree": 0.64 }
            ]
        })),
        "/api/objective/question/statistics/report/selectTopThreeCatalog"
        | "/api/question/selectTopThreeCatalogByParentId" => ok_json(json!([
            { "id": "weak-1", "content": "共同犯罪", "schedule": 5, "count": 40 },
            { "id": "weak-2", "content": "担保物权", "schedule": 10, "count": 50 }
        ])),
        "/api/office/question/list/questionType" => ok_json(json!([
            { "id": "qt-104", "catalogId": "root-104", "name": "客观题卷一" }
        ])),
        "/api/objective/question/statistics/report/selectStatisticsCatalogByParentId"
        | "/api/question/selectStatisticsCatalogByParentId" => ok_json(json!([
            {
                "id": "ch-1",
                "questionTypeId": "qt-104",
                "content": "刑法总则",
                "sumAnswerNum": 320,
                "masteryDegree": 0.72,
                "accuracy": 0.81,
                "crmTitleHonour": { "name": "刑法能手", "surpassPercent": 0.88 }
            }
        ])),
        "/api/objective/question/statistics/report/catalogImpAnswerStatistics"
        | "/api/office/question/answer/catalogImpAnswerStatistics" => ok_json(json!({
            "catalogName": "刑法总则",
            "sumAnswerNum": 320,
            "masteryDegreePercent": 0.72,
            "accuracy": 0.81,
            "crmTitleHonour": { "name": "刑法能手", "surpassPercent": 0.88 }
        })),
        other => panic!("unexpected data report path: {other}"),
    });

    let (base_url, recorded, handle) = spawn_mock_server(handler).await;
    let client = QingMeiClient::with_base_urls(authed_store(), base_url.clone(), base_url).unwrap();

    // Fakao 104 V2 paths
    let ov104 = client
        .question_bank()
        .data_report_overview(BusinessType::Fakao, DataReportPeriod::Week)
        .await
        .unwrap();
    assert_eq!(ov104.user.user_name, "青梅考生");
    assert_eq!(ov104.user.total_answered, 1200);
    assert!((ov104.user.accuracy_percent - 79.0).abs() < 0.01);
    assert_eq!(ov104.period_stats.correct_count, 64);
    assert_eq!(ov104.period_stats.proficiency_top3[0].proficiency, 4);
    assert_eq!(ov104.mastery_top10.len(), 2);
    assert_eq!(ov104.distribution_top3[0].title, "共同犯罪");
    assert_eq!(ov104.chapter_tabs[0].catalog_id, "root-104");

    let chapters = client
        .question_bank()
        .data_report_chapters(BusinessType::Fakao, "qt-104", "root-104")
        .await
        .unwrap();
    assert_eq!(chapters.len(), 1);
    assert_eq!(chapters[0].title, "刑法总则");
    assert!((chapters[0].surpass_percent - 88.0).abs() < 0.01);

    let detail = client
        .question_bank()
        .data_report_chapter_detail(
            BusinessType::Fakao,
            "ch-1",
            Some("qt-104"),
            DataReportPeriod::Month,
        )
        .await
        .unwrap();
    assert_eq!(detail.catalog_name, "刑法总则");
    assert_eq!(detail.distribution_top3.len(), 2);
    assert_eq!(detail.period_stats.period, DataReportPeriod::Month);

    // Fashuo 90 paths
    let ov90 = client
        .question_bank()
        .data_report_overview(BusinessType::Fashuo, DataReportPeriod::Today)
        .await
        .unwrap();
    assert_eq!(ov90.user.total_answered, 480);

    let log = recorded.lock().unwrap();
    assert!(log
        .iter()
        .any(|r| r.path == "/api/objective/question/statistics/report/indexImpAnswerStatistics"));
    assert!(log
        .iter()
        .any(|r| r.path == "/api/office/question/answer/indexImpAnswerStatistics"));
    assert!(log
        .iter()
        .any(|r| r.path == "/api/objective/question/statistics/report/catalogImpAnswerStatistics"));

    handle.abort();
}

#[tokio::test]
async fn module2_law_tree_articles_and_recite_subjects_with_week_trend() {
    let handler: MockHandler = Arc::new(|req: &RecordedRequest| match req.path.as_str() {
        "/api/x/sgn/issue" => raw_fixture("synthetic_sgn_issue_ok.json"),
        "/api/laws/listV2" => ok_json(json!([
            {
                "id": "cat-civil",
                "type": 0,
                "title": "民商法",
                "parentId": "0",
                "children": [
                    {
                        "id": "law-civil-code",
                        "type": 1,
                        "title": "中华人民共和国民法典",
                        "parentId": "cat-civil",
                        "children": [
                            {
                                "id": "ch-general",
                                "type": 2,
                                "title": "第一编 总则",
                                "parentId": "law-civil-code",
                                "children": []
                            }
                        ]
                    }
                ]
            }
        ])),
        "/api/laws/infoV2" => ok_json(json!([
            {
                "id": "sec-1",
                "parentId": "law-civil-code",
                "position": 1,
                "title": "第一编 总则",
                "content": "第一条 为了保护民事主体的合法权益，调整民事关系。\n第二条 民法调整平等主体的自然人、法人和非法人组织之间的人身关系和财产关系。"
            }
        ])),
        "/api/student/grasp/selectIndexGraspStatistics" => ok_json(json!({
            "reciteNum": 120,
            "notGraspNum": 30,
            "graspNum": 18
        })),
        "/api/office/student/grasp/emphasisGraspStatistics" => ok_json(json!({
            "graspNum": 90,
            "notGraspNum": 30,
            "emphasisNum": 22
        })),
        "/api/office/student/grasp/weekGraspStatistics" => ok_json(json!([
            { "graspNum": 2 },
            { "graspNum": 4 },
            { "graspNum": 1 },
            { "graspNum": 6 },
            { "graspNum": 3 },
            { "graspNum": 0 },
            { "graspNum": 2 }
        ])),
        "/api/p3/question/list/questionTypeV2" => ok_json(json!([
            { "id": "qt-recite-root", "catalogId": "cat-recite-root", "name": "985背诵卡片" }
        ])),
        "/api/office/question/list/selectCatalogByParentIdUserV2" => ok_json(json!([
            { "id": "subj-xingfa", "content": "刑法学", "questionTypeId": "qt-recite-root", "count": 80, "graspNum": 45 },
            { "id": "subj-minfa", "content": "民法学", "questionTypeId": "qt-recite-root", "count": 95, "graspNum": 60 }
        ])),
        other => panic!("unexpected module2 path: {other}"),
    });

    let (base_url, _recorded, handle) = spawn_mock_server(handler).await;
    let client = QingMeiClient::with_base_urls(authed_store(), base_url.clone(), base_url).unwrap();

    // 1. Hierarchical law tree preserves node_type (0=category, 1=law, 2=chapter)
    let tree = client.laws_recite().fetch_law_tree().await.unwrap();
    assert_eq!(tree.len(), 1);
    assert_eq!(tree[0].node_type, 0);
    assert_eq!(tree[0].children[0].node_type, 1);
    assert_eq!(tree[0].children[0].children[0].node_type, 2);

    // 2. Local SQLite storage supports law tree cache + law/chapter article listing + fallback tree
    let db = QingMeiDatabase::open_in_memory().unwrap();
    let (_, articles) = client.laws_recite().fetch_laws_bundle().await.unwrap();
    assert_eq!(articles.len(), 2);
    db.replace_statutes("2026.2", &articles).unwrap();
    db.cache_law_tree(&tree).unwrap();
    let cached_tree = db.get_cached_law_tree().unwrap().unwrap();
    assert_eq!(cached_tree[0].title, "民商法");
    let listed = db
        .list_statutes_by_law("law-civil-code", Some("第一编 总则"), 0, 50)
        .unwrap();
    assert_eq!(listed.len(), 2);
    assert_eq!(listed[0].article_no, "第一条");
    let fallback_tree = db.build_fallback_law_tree().unwrap();
    assert_eq!(fallback_tree[0].id, "law-civil-code");

    // 3. Recite stats include 7-day week trend & recite_subjects expands level-1 subjects
    let stats = client.laws_recite().recite_stats().await.unwrap();
    assert_eq!(stats.week_trend, vec![2, 4, 1, 6, 3, 0, 2]);
    let subjects = client
        .laws_recite()
        .recite_subjects_for(BusinessType::Fashuo)
        .await
        .unwrap();
    assert_eq!(subjects.len(), 2);
    assert_eq!(subjects[0].subject_name, "刑法学");
    assert_eq!(subjects[1].grasped_count, 60);

    handle.abort();
}

#[tokio::test]
async fn module3_qa_full_interactions_detail_followup_modify_collect_review_close() {
    use qingmei_shared::{
        QaModifyRequest, QaReviewDimensionScore, QaReviewSubmitRequest, QaThankCloseRequest,
    };

    let handler: MockHandler = Arc::new(|req: &RecordedRequest| match req.path.as_str() {
        "/api/x/sgn/issue" => raw_fixture("synthetic_sgn_issue_ok.json"),
        "/api/office/professionalQa/qaAskAnAnswerListByProductId" => ok_json(json!({
            "productId": "prod-55",
            "skuId": "sku-55",
            "productName": "2026刑法精讲",
            "categoryId": 2,
            "btnStyle": 3,
            "showButton": true,
            "showAuditButton": true,
            "banStatus": false,
            "total": 1,
            "parentAsk": {
                "id": "9001",
                "priId": "90010",
                "qaText": "请问防卫过当的罪过形式有哪些？",
                "nickName": "测试考生",
                "collectFlag": false,
                "closed": false,
                "markFlag": true
            },
            "professionalQaList": [
                {
                    "id": "9101",
                    "parentId": "9001",
                    "nickName": "张老师",
                    "roleCode": 3,
                    "teacherId": "t-88",
                    "showComment": 0,
                    "qaText": "一般为过失，少数情形也可能构成间接故意。",
                    "qaAt": "2026-12-30 12:00:00"
                }
            ]
        })),
        "/api/app/professionalQa/updateReadFlag" => ok_json(json!({})),
        "/api/app/professionalQa/qaThankMsgList" => ok_json(json!({
            "qaThankMsgList": ["非常清晰，谢谢老师！", "已解决我的疑惑"]
        })),
        "/api/office/professionalQa/qaReplenishAsk" => ok_json(json!({})),
        "/api/app/professionalQa/qaUnansweredCheck" => ok_json(json!({
            "qaClosed": false,
            "hasUnanswered": true,
            "latestUnansweredId": "9001"
        })),
        "/api/app/professionalQa/qaDetailByQaId" => ok_json(json!({
            "id": "9001",
            "qaText": "原始未回复提问文本",
            "actionFlag": 0,
            "iconList": []
        })),
        "/api/app/professionalQa/qaStudentModify" => ok_json(json!({})),
        "/api/app/professionalQa/qaCollect" => ok_json(json!({})),
        "/api/app/professionalQa/getReviewConfig" => ok_json(json!({
            "id": "cfg-1",
            "reviewDescription": "请为老师的解答打分",
            "reviewDimensions": ["专业度", "响应速度"]
        })),
        "/api/app/professionalQa/saveQaData" => ok_json(json!(true)),
        "/api/app/professionalQa/qaThankAndClose" => ok_json(json!({})),
        other => panic!("unexpected module3 path: {other}"),
    });

    let (base_url, recorded, handle) = spawn_mock_server(handler).await;
    let client = QingMeiClient::with_base_urls(authed_store(), base_url.clone(), base_url).unwrap();

    let detail = client
        .study_center()
        .qa_thread_detail("9001", Some("prod-55"), Some("sku-55"), 1, 20)
        .await
        .unwrap();
    assert_eq!(detail.parent.id, "9001");
    assert!(detail.parent.is_featured);
    assert_eq!(detail.btn_style, 3);
    assert_eq!(detail.replies.len(), 1);
    assert_eq!(detail.replies[0].role_code, 3);
    assert_eq!(detail.replies[0].show_comment, 0);
    assert_eq!(detail.thank_messages.len(), 2);

    // Follow-up
    client
        .study_center()
        .qa_replenish_ask(
            &QaAnswerRequest {
                qa_id: "9001".into(),
                content: "如果属于特殊防卫呢？".into(),
            },
            Some("sku-55"),
            &[],
        )
        .await
        .unwrap();

    // Unanswered check + edit original question
    let chk = client
        .study_center()
        .qa_unanswered_check("9001")
        .await
        .unwrap();
    assert!(chk.has_unanswered);
    assert_eq!(
        chk.latest_unanswered_text.as_deref(),
        Some("原始未回复提问文本")
    );

    client
        .study_center()
        .qa_modify(&QaModifyRequest {
            qa_id: "9001".into(),
            product_id: Some("prod-55".into()),
            content: "修改后的完整问题".into(),
            icon_list: vec![],
        })
        .await
        .unwrap();

    // Toggle collect
    client
        .study_center()
        .qa_toggle_collect("90010", true)
        .await
        .unwrap();

    // Teacher review config & submit
    let cfg = client.study_center().qa_review_config().await.unwrap();
    assert_eq!(cfg.config_id, "cfg-1");
    assert_eq!(cfg.dimensions.len(), 2);
    client
        .study_center()
        .qa_submit_review(&QaReviewSubmitRequest {
            answer_id: "9101".into(),
            parent_id: "9001".into(),
            config_id: cfg.config_id,
            teacher_id: Some("t-88".into()),
            product_id: Some("prod-55".into()),
            business_type: BusinessType::Fakao,
            desc: "讲解非常透彻".into(),
            dimensions: vec![
                QaReviewDimensionScore {
                    key: "专业度".into(),
                    value: 5,
                },
                QaReviewDimensionScore {
                    key: "响应速度".into(),
                    value: 5,
                },
            ],
        })
        .await
        .unwrap();

    // Thank and close
    client
        .study_center()
        .qa_thank_close(&QaThankCloseRequest {
            qa_id: "9001".into(),
            thank_texts: vec!["非常清晰，谢谢老师！".into()],
        })
        .await
        .unwrap();

    let log = recorded.lock().unwrap();
    let collect_body: Value = serde_json::from_str(
        &log.iter()
            .find(|r| r.path == "/api/app/professionalQa/qaCollect")
            .unwrap()
            .body,
    )
    .unwrap();
    assert_eq!(collect_body["collectStatus"], 1);
    assert_eq!(collect_body["qaId"], 90010);

    let review_body: Value = serde_json::from_str(
        &log.iter()
            .find(|r| r.path == "/api/app/professionalQa/saveQaData")
            .unwrap()
            .body,
    )
    .unwrap();
    assert_eq!(review_body["reviewDimensions"][0]["value"], 5);
    assert_eq!(review_body["teacherId"], "t-88");

    handle.abort();
}

#[tokio::test]
async fn module4_quiz_subjects_calendar_task_start_and_four_books() {
    use qingmei_shared::{QuizBookGroupMode, QuizBookSection};

    let handler = Arc::new(|req: &RecordedRequest| match req.path.as_str() {
        "/api/x/sgn/issue" => raw_fixture("synthetic_sgn_issue_ok.json"),
        "/api/classroom/listUserSkuFromClassroom" => ok_json(json!([
            { "skuId": "sku-900", "productId": "prod-900", "title": "2026客观题全程班" }
        ])),
        "/api/simulation/classroom/getSubject" => ok_json(json!([
            { "id": "sub-1", "name": "刑法" },
            { "id": "sub-2", "name": "民法" }
        ])),
        "/api/simulation/classroom/getTaskStatus" => ok_json(json!([
            { "status": "2", "statusLabel": "未打卡" },
            { "status": "3", "statusLabel": "已打卡" }
        ])),
        "/api/today/task/taskCalendar" => ok_json(json!({
            "yearMonthLabel": "2026-12",
            "calendarDataList": [
                {
                    "taskDate": 1796054400000i64,
                    "dayNum": 1,
                    "nowPeriodFlag": true,
                    "taskStatus": 3
                },
                {
                    "taskDate": 1796140800000i64,
                    "dayNum": 2,
                    "nowPeriodFlag": true,
                    "taskStatus": 2
                },
                {
                    "taskDate": 1796227200000i64,
                    "dayNum": 3,
                    "nowPeriodFlag": true,
                    "taskStatus": 4
                }
            ]
        })),
        "/api/today/task/taskStart" => ok_json(json!({
            "code": 1,
            "answerStatus": 1,
            "practiceAnswerId": "pa-777",
            "questionSetId": "qs-777",
            "practiceId": "p-777",
            "skuId": "sku-900",
            "businessTypeId": 104,
            "isContinue": true
        })),
        "/api/classRoomPracticeExtend/pageRecordByTestPaper" => ok_json(json!({
            "total": 1,
            "records": [{
                "id": "rec-1",
                "classroomPracticeId": "cp-1",
                "classroomPracticeName": "刑法总则随堂测",
                "subjectName": "刑法",
                "wrongCount": 3,
                "questionNum": 20
            }]
        })),
        "/api/classRoomPracticeExtend/countWrongQuestionTotal" => ok_json(json!({
            "totalCount": 14
        })),
        "/api/classRoomPracticeExtend/pageRecordByDate" => ok_json(json!({
            "total": 1,
            "records": [{
                "id": "date-1",
                "answerDate": "2026-12-30",
                "count": 5
            }]
        })),
        "/api/classRoomPracticeExtend/pageRecordBySingleQuestion" => ok_json(json!({
            "total": 1,
            "records": [{
                "id": "sq-1",
                "questionId": "q-501",
                "questionStem": "关于正当防卫下列说法正确的是",
                "noteValue": "注意特殊防卫条件"
            }]
        })),
        "/api/classRoomPracticeExtend/pageClassroomAnswerHistory" => ok_json(json!({
            "total": 1,
            "records": [{
                "practiceAnswerId": "hist-1",
                "classroomPracticeId": "cp-1",
                "classroomPracticeName": "民法物权分科测",
                "userScore": 86.5,
                "questionNum": 50,
                "treatedCount": 50
            }]
        })),
        other => panic!("unexpected module4 path: {other}"),
    });

    let (base_url, recorded, handle) = spawn_mock_server(handler).await;
    let client = QingMeiClient::with_base_urls(authed_store(), base_url.clone(), base_url).unwrap();

    let skus = client
        .quiz_news()
        .quiz_skus_for_type(BusinessType::Fakao, "daily")
        .await
        .unwrap();
    assert_eq!(skus.len(), 1);
    assert_eq!(skus[0].product_id.as_deref(), Some("prod-900"));

    let subjects = client
        .quiz_news()
        .quiz_subjects(BusinessType::Fakao)
        .await
        .unwrap();
    assert_eq!(subjects.len(), 2);
    assert_eq!(subjects[0].name, "刑法");

    let statuses = client
        .quiz_news()
        .quiz_task_statuses(BusinessType::Fakao)
        .await
        .unwrap();
    assert_eq!(statuses.len(), 2);
    assert_eq!(statuses[1].label, "已打卡");

    let cal = client
        .study_center()
        .task_calendar_for_course(Some("prod-900"), Some("sku-900"), "2026-12", 2)
        .await
        .unwrap();
    assert_eq!(cal.len(), 3);
    assert_eq!(cal[0].day_num, 1);
    assert_eq!(cal[0].task_status, 3);
    assert_eq!(cal[1].task_status, 2);
    assert_eq!(cal[2].task_status, 4);

    let start = client
        .quiz_news()
        .quiz_task_start(1796140800000, "p-777", "每日一练", Some("sku-900"), 1)
        .await
        .unwrap();
    assert_eq!(start.code, 1);
    assert!(start.is_continue);
    assert_eq!(start.practice_answer_id.as_deref(), Some("pa-777"));

    let wrong = client
        .quiz_news()
        .quiz_book_records(
            BusinessType::Fakao,
            QuizBookSection::Wrong,
            QuizBookGroupMode::ByTestPaper,
            0,
            Some("sub-1"),
            Some("sku-900"),
            None,
            false,
            1,
            20,
        )
        .await
        .unwrap();
    assert_eq!(wrong.wrong_dedup_total, Some(14));
    assert_eq!(wrong.records[0].wrong_count, 3);

    let col_by_date = client
        .quiz_news()
        .quiz_book_records(
            BusinessType::Fakao,
            QuizBookSection::Collected,
            QuizBookGroupMode::ByDate,
            0,
            None,
            Some("sku-900"),
            None,
            false,
            1,
            20,
        )
        .await
        .unwrap();
    assert_eq!(
        col_by_date.records[0].date_label.as_deref(),
        Some("2026-12-30")
    );

    let notes_single = client
        .quiz_news()
        .quiz_book_records(
            BusinessType::Fakao,
            QuizBookSection::Notes,
            QuizBookGroupMode::BySingleQuestion,
            1,
            None,
            Some("sku-900"),
            None,
            false,
            1,
            20,
        )
        .await
        .unwrap();
    assert_eq!(
        notes_single.records[0].note_text.as_deref(),
        Some("注意特殊防卫条件")
    );

    let hist = client
        .quiz_news()
        .quiz_book_records(
            BusinessType::Fakao,
            QuizBookSection::History,
            QuizBookGroupMode::ByTestPaper,
            0,
            None,
            Some("sku-900"),
            Some("topic"),
            true,
            1,
            20,
        )
        .await
        .unwrap();
    assert_eq!(hist.records[0].score, Some(86.5));

    let log = recorded.lock().unwrap();
    let hist_body: Value = serde_json::from_str(
        &log.iter()
            .find(|r| r.path == "/api/classRoomPracticeExtend/pageClassroomAnswerHistory")
            .unwrap()
            .body,
    )
    .unwrap();
    assert_eq!(hist_body["wrongQuestionHistory"], true);
    assert_eq!(hist_body["type"], "topic");

    handle.abort();
}

#[tokio::test]
async fn module5_suji_practice_system_and_course_daily_question() {
    use qingmei_shared::{DailyQuestionSubmitRequest, SujiSubmitAnswerItem, SujiSubmitRequest};

    let handler = Arc::new(|req: &RecordedRequest| match req.path.as_str() {
        "/api/x/sgn/issue" => raw_fixture("synthetic_sgn_issue_ok.json"),
        // --- Module 5A: Suji (kindId=3) ---
        "/api/question/answer/indexShorthandDataStatistics" => ok_json(json!({
            "sumAnswerNum": 360,
            "todayAnswerNum": 25,
            "accuracy": 88.5
        })),
        "/api/question/answer/mineQuestionBank" => ok_json(json!({
            "faultNum": 18,
            "collectNum": 12,
            "noteNum": 5
        })),
        "/api/office/question/list/questionType" => ok_json(json!([
            { "id": "301", "catalogId": "3000", "name": "法考速记", "subStatus": true }
        ])),
        "/api/office/question/list/selectCatalogByParentIdUserV2"
        | "/api/office/question/list/selectCatalogByParentIdV2" => {
            if req.body.contains("3000") {
                ok_json(json!([
                    { "id": "3100", "content": "刑法速记", "count": 120, "schedule": 40, "subStatus": true }
                ]))
            } else {
                ok_json(json!([
                    { "id": "3101", "content": "犯罪论速记", "count": 30, "schedule": 10, "subStatus": false }
                ]))
            }
        }
        "/api/office/question/answer/getAnswerByTypeId" => ok_json(json!({
            "catalogId": "3101",
            "catalogName": "犯罪论速记",
            "questionTypeId": "301",
            "schedule": 10,
            "count": 30
        })),
        "/api/question/v2/lastAnswerPop" => ok_json(json!({
            "canPop": true,
            "popMsg": "上次已刷完本节，是否重新开始？"
        })),
        "/api/question/bank/shorthandQuestionList" => ok_json(json!({
            "id": "sess-999",
            "answerType": "1",
            "catalogId": "3101",
            "catalogName": "犯罪论速记",
            "fullMark": 100.0,
            "questions": [{
                "id": "sq-101",
                "kind": 3,
                "answer": "02",
                "testingCentreOne": "刑法总则",
                "testingCentreTwo": "正当防卫",
                "shortHand": {
                    "question": [
                        { "text": "对正在进行行凶等严重危及人身安全的暴力犯罪，", "isKeyWord": false },
                        { "text": "不存在防卫过当", "isKeyWord": true }
                    ],
                    "rightAnswer": [
                        { "text": "属于", "isKeyWord": false },
                        { "text": "特殊防卫", "isKeyWord": true }
                    ]
                },
                "userAnswerData": { "sumAnswerNum": 2 },
                "globalAnswerData": { "accuracy": 91.5, "sumAnswerNum": 4200 },
                "testingCentres": [{ "testingCentre": "特殊防卫", "path": "刑法>总则>正当防卫", "frequency": 5 }],
                "collectStatus": true,
                "noteValue": "重点记忆"
            }]
        })),
        "/api/question/answer/record/answer" => ok_json(json!({})),
        "/api/question/answer/catalogImpAnswerStatistics" => ok_json(json!({
            "isComplete": true,
            "parentName": "刑法速记",
            "catalogName": "犯罪论速记",
            "sumAnswerNum": 30,
            "accuracy": 93.3,
            "elapsedTime": 180
        })),
        "/api/question/v2/lastAnswerPopClear" => ok_json(json!({})),
        "/api/question/list/selectCatalogByUserId" => ok_json(json!([
            { "id": "3101", "content": "犯罪论错题", "count": 5 }
        ])),
        // --- Module 5B: Course Companion Daily Question ---
        "/api/office/emall/product/selectTitleThumbSkuNameByProductIdAndSkuId" => ok_json(json!({
            "productName": "2026客观题尊享班",
            "skuName": "全科精讲",
            "detailPage": "https://cdn.example.com/c.png"
        })),
        "/api/office/everydayOneQuestion/todayQuestion" => ok_json(json!({
            "id": "dq-today",
            "questionTime": 1798646400000i64,
            "question": "<p>简述善意取得的构成要件。</p>",
            "answerCount": 42,
            "isAnswer": false
        })),
        "/api/office/everydayOneQuestion/getPastQuestions" => ok_json(json!({
            "total": 1,
            "records": [{
                "id": "dq-past-1",
                "questionTime": 1798560000000i64,
                "question": "<p>简述表见代理的构成要件。</p>",
                "answerCount": 128,
                "isAnswer": true
            }]
        })),
        "/api/office/everydayOneQuestion/getTodayQuestion" => ok_json(json!({
            "id": "dq-today",
            "questionTime": 1798646400000i64,
            "question": "<p>简述善意取得的构成要件。</p>",
            "answer": "<p>1.无权处分；2.受让人善意；3.合理价格；4.已登记或交付。</p>",
            "answerCount": 43,
            "isAnswer": true
        })),
        "/api/user/banned/check/result" => ok_json(json!({ "banned": false })),
        "/api/office/everydayOneQuestion/answer" => ok_json(json!({})),
        "/api/office/everydayOneQuestion/myAnswer" => ok_json(json!({
            "id": "ma-1",
            "nickname": "青梅考生",
            "userAnswer": "无权处分+善意+合理对价+公示"
        })),
        "/api/office/everydayOneQuestion/otherAnswer" => ok_json(json!({
            "records": [{
                "id": "oa-1",
                "nickname": "上岸学长",
                "userAnswer": "参考民法典第311条四要件。"
            }]
        })),
        other => panic!("unexpected module5 path: {other}"),
    });

    let (base_url, recorded, handle) = spawn_mock_server(handler).await;
    let client = QingMeiClient::with_base_urls(authed_store(), base_url.clone(), base_url).unwrap();

    // 5A: Suji overview -> children -> question set -> submit -> restart -> mine catalog
    let ov = client
        .laws_recite()
        .suji_overview(BusinessType::Fakao)
        .await
        .unwrap();
    assert_eq!(ov.sum_answer_num, 360);
    assert_eq!(ov.fault_num, 18);
    assert_eq!(ov.catalogs.len(), 1);
    assert_eq!(ov.last_practice.as_ref().unwrap().catalog_id, "3101");

    let children = client
        .laws_recite()
        .suji_children(BusinessType::Fakao, "3100", "301")
        .await
        .unwrap();
    assert_eq!(children.len(), 1);
    assert_eq!(children[0].id, "3101");

    let qset = client
        .laws_recite()
        .suji_question_list(BusinessType::Fakao, "3101", Some("301"), None)
        .await
        .unwrap();
    assert!(qset.can_restart_pop);
    assert_eq!(qset.cards.len(), 1);
    assert_eq!(qset.cards[0].correct_code, "02");
    assert_eq!(qset.cards[0].question_segments.len(), 2);
    assert!(qset.cards[0].question_segments[1].is_keyword);
    assert!(qset.cards[0].is_collected);

    let comp = client
        .laws_recite()
        .suji_submit_answer(&SujiSubmitRequest {
            session_id: qset.session_id.clone(),
            catalog_id: "3101".into(),
            question_type_id: Some("301".into()),
            answer_type: qset.answer_type.clone(),
            full_mark: qset.full_mark,
            business_type: BusinessType::Fakao,
            answers: vec![SujiSubmitAnswerItem {
                question_id: "sq-101".into(),
                kind: 3,
                user_answer: "02".into(),
                elapsed_time: 12,
            }],
        })
        .await
        .unwrap();
    assert!(comp.is_complete);
    assert_eq!(comp.sum_answer_num, 30);

    client
        .laws_recite()
        .suji_restart_catalog(BusinessType::Fakao, "3101", "301")
        .await
        .unwrap();

    let mine_cats = client
        .laws_recite()
        .suji_mine_catalog(BusinessType::Fakao, "01", Some("301"), None)
        .await
        .unwrap();
    assert_eq!(mine_cats.len(), 1);

    // 5B: Course companion Daily Question
    let dq_page = client
        .courses()
        .daily_questions("prod-88", Some("sku-88"), 1, 10)
        .await
        .unwrap();
    assert_eq!(
        dq_page.header.as_ref().unwrap().product_name,
        "2026客观题尊享班"
    );
    assert_eq!(dq_page.today.as_ref().unwrap().id, "dq-today");
    assert_eq!(dq_page.past.records.len(), 1);

    client
        .courses()
        .daily_question_submit(&DailyQuestionSubmitRequest {
            question_id: "dq-today".into(),
            product_id: "prod-88".into(),
            sku_id: "sku-88".into(),
            user_answer: "无权处分+善意+合理对价+公示".into(),
        })
        .await
        .unwrap();

    let detail = client
        .courses()
        .daily_question_detail("dq-today", Some("prod-88"))
        .await
        .unwrap();
    assert!(!detail.is_banned);
    assert!(detail.question.is_answered);
    assert!(detail.question.reference_answer_html.is_some());
    assert!(detail.my_answer.is_some());
    assert_eq!(detail.other_answers.len(), 1);

    let log = recorded.lock().unwrap();
    let ans_body: Value = serde_json::from_str(
        &log.iter()
            .find(|r| r.path == "/api/office/everydayOneQuestion/answer")
            .unwrap()
            .body,
    )
    .unwrap();
    assert_eq!(ans_body["skuId"], "sku-88");
    assert_eq!(ans_body["productId"], "prod-88");

    handle.abort();
}

use std::collections::HashMap;
use std::fs;
use std::path::PathBuf;
use std::sync::{Arc, Mutex};

use serde_json::{json, Value};
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::TcpListener;
use qingmei_core::client::{MemorySessionStore, SessionCredentials, SessionStore};
use qingmei_core::storage::sync_queue::compute_backoff_ms;
use qingmei_core::storage::{SyncEngine, QingMeiDatabase};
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
        "/api/p3/question/list/appCatalog" => ok_json(json!([
            { "id": 9001, "content": "2025年法考客观题卷一", "count": 100, "schedule": 40, "year": "2025" },
            { "id": 9002, "content": "2024年法考客观题卷一", "count": 100, "schedule": 100, "year": "2024" }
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
        "/api/student/grasp/save" => ok_json(Value::Null),
        // Domain 6: Courses
        "/api/course/page/myCourseProductTypeList" => {
            ok_json(json!([{ "typeId": 1, "typeName": "精讲班", "count": 3 }]))
        }
        "/api/course/page/mycourse" => ok_json(json!({
            "total": 1,
            "records": [{ "productId": "p-100", "title": "2027刑法精讲", "totalLessons": 20, "learnedLessons": 5 }]
        })),
        "/api/office/zhuma/emall/getOpenClass" => ok_json(json!({ "id": 108 })),
        "/api/office/zhuma/emall/listByTypeId" => ok_json(json!([
            { "propertyName": "科目分类", "propertyValueInfoList": [{ "id": 1, "propertyValue": "民法" }] },
            { "propertyName": "授课名师", "propertyValueInfoList": [{ "id": 59, "propertyValue": "孟献贵" }] }
        ])),
        "/api/office/school/emall/listProductOpenClass" => raw_fixture("live_open_class_list.json"),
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
            "dailyTaskInfo": [{ "id": "t1", "lessonName": "今日民法任务", "studyStatus": 1 }]
        })),
        "/api/office/today/task/taskCalendar" => ok_json(json!([
            { "date": "2026-12-30", "totalTasks": 3, "completedTasks": 2, "studyStatus": 2 }
        ])),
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
        "/api/pcNews/list" => raw_fixture("live_news_list.json"),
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
    let cache_dir = std::env::temp_dir().join(format!("qingmei_ware_test_{}", uuid::Uuid::new_v4()));
    let cached_ware = client
        .courses()
        .cache_ware_pdf(&db, &cache_dir, &wares[0])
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

    assert_eq!(normalize_cn_mobile(" 138 0013-8000 ").unwrap(), "13800138000");
    assert_eq!(normalize_cn_mobile("+86 13800138000").unwrap(), "13800138000");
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
    let pkg = client.courses().package_detail("open-prod-1").await.unwrap();
    assert_eq!(pkg.sku_id.as_deref(), Some("sku-auto-88"));
    assert_eq!(pkg.chapters.len(), 1);
    assert_eq!(pkg.chapters[0].children.len(), 1);
    assert_eq!(pkg.chapters[0].children[0].lessons.len(), 1);
    assert_eq!(
        pkg.chapters[0].children[0].lessons[0].title,
        "罪刑法定原则"
    );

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
    assert_eq!(subj.sub_questions[0].prompt_html, "刘某签订租赁合同的效力如何？");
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
            "playTime": 185,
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

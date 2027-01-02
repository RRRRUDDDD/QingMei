use std::fs;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Arc, Mutex};

use serde_json::{json, Value};
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::TcpListener;

use qingmei_core::api::courses::{
    sanitize_ware_extension, validate_ware_download_url, ware_cache_file_path, WareDownloadPolicy,
};
use qingmei_core::{
    FileSessionStore, MemorySessionStore, QingMeiClient, QingMeiDatabase, QingMeiError,
    SessionCredentials, SessionStore, SyncEngine,
};
use qingmei_shared::{
    AnswerItemPayload, BusinessType, LessonWareItem, OfflineDraftItem, PracticeSettings,
    SaveAnswerRequest, SubmitPracticeRequest, SyncState,
};

#[derive(Debug, Clone)]
struct RecordedReq {
    path: String,
    body: String,
}

type HandlerFn = Arc<dyn Fn(&RecordedReq) -> (u16, Vec<(String, String)>, Vec<u8>) + Send + Sync>;

async fn spawn_http_mock(
    handler: HandlerFn,
) -> (
    String,
    Arc<Mutex<Vec<RecordedReq>>>,
    tokio::task::JoinHandle<()>,
) {
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    let recorded = Arc::new(Mutex::new(Vec::<RecordedReq>::new()));
    let recorded_bg = recorded.clone();

    let handle = tokio::spawn(async move {
        while let Ok((mut socket, _)) = listener.accept().await {
            let handler = handler.clone();
            let recorded_bg = recorded_bg.clone();
            tokio::spawn(async move {
                let mut buf = Vec::new();
                let mut tmp = [0u8; 4096];
                let mut header_end = None;
                let mut content_len = 0usize;
                loop {
                    let n = match socket.read(&mut tmp).await {
                        Ok(0) | Err(_) => break,
                        Ok(n) => n,
                    };
                    buf.extend_from_slice(&tmp[..n]);
                    if header_end.is_none() {
                        if let Some(pos) = buf.windows(4).position(|w| w == b"\r\n\r\n") {
                            header_end = Some(pos + 4);
                            let hdr_str = String::from_utf8_lossy(&buf[..pos]);
                            for line in hdr_str.lines() {
                                if let Some((k, v)) = line.split_once(':') {
                                    if k.eq_ignore_ascii_case("content-length") {
                                        content_len = v.trim().parse().unwrap_or(0);
                                    }
                                }
                            }
                        }
                    }
                    if let Some(end) = header_end {
                        if buf.len() >= end + content_len {
                            break;
                        }
                    }
                }
                let Some(end) = header_end else {
                    return;
                };
                let hdr_text = String::from_utf8_lossy(&buf[..end - 4]);
                let mut lines = hdr_text.lines();
                let first_line = lines.next().unwrap_or("");
                let raw_target = first_line.split_whitespace().nth(1).unwrap_or("/");
                let path = raw_target
                    .split('?')
                    .next()
                    .unwrap_or(raw_target)
                    .to_owned();
                let body = String::from_utf8_lossy(&buf[end..end + content_len]).into_owned();
                let req = RecordedReq { path, body };
                recorded_bg.lock().unwrap().push(req.clone());

                let (status, extra_hdrs, resp_body) = handler(&req);
                let reason = match status {
                    200 => "OK",
                    302 => "Found",
                    410 => "Gone",
                    429 => "Too Many Requests",
                    _ => "Error",
                };
                let mut raw = format!(
                    "HTTP/1.1 {status} {reason}\r\nContent-Length: {}\r\nConnection: close\r\n",
                    resp_body.len()
                );
                for (k, v) in extra_hdrs {
                    raw.push_str(&format!("{k}: {v}\r\n"));
                }
                raw.push_str("\r\n");
                let _ = socket.write_all(raw.as_bytes()).await;
                let _ = socket.write_all(&resp_body).await;
                let _ = socket.shutdown().await;
            });
        }
    });

    (format!("http://{addr}"), recorded, handle)
}

fn json_ok(data: Value) -> (u16, Vec<(String, String)>, Vec<u8>) {
    let body = json!({
        "status": 0,
        "code": 200,
        "msg": "success",
        "data": data,
    })
    .to_string()
    .into_bytes();
    (
        200,
        vec![("Content-Type".into(), "application/json".into())],
        body,
    )
}

fn sgn_issue_resp(sid: &str) -> (u16, Vec<(String, String)>, Vec<u8>) {
    json_ok(json!({
        "sId": sid,
        "sKey": "MDEyMzQ1Njc4OWFiY2RlZjAxMjM0NTY3ODlhYmNkZWY=",
        "aId": "zhuma-web",
        "expireAt": chrono::Utc::now().timestamp_millis() + 3_600_000,
        "expireSeconds": 3600,
        "dateTime": chrono::Utc::now().timestamp_millis(),
    }))
}

fn sample_creds() -> SessionCredentials {
    SessionCredentials {
        mtoken: "secret-mtoken-value".into(),
        stoken: "secret-stoken-value".into(),
        x_sld: "dev-001".into(),
        business_type: BusinessType::Fakao,
        user_id: Some("u-100".into()),
        nickname: Some("测试学员".into()),
        avatar_url: None,
        masked_phone: Some("138****0000".into()),
    }
}

#[test]
fn session_credentials_debug_redacts_tokens_and_file_store_writes_atomically() {
    let creds = sample_creds();
    let dbg = format!("{creds:?}");
    assert!(!dbg.contains("secret-mtoken-value"));
    assert!(!dbg.contains("secret-stoken-value"));
    assert!(dbg.contains("[REDACTED]"));
    assert!(dbg.contains("dev-001"));

    let dir = std::env::temp_dir().join(format!("qingmei_store_test_{}", uuid::Uuid::new_v4()));
    let path = dir.join("session.json");
    let store = FileSessionStore::new(&path);
    store.save(&creds).unwrap();
    assert_eq!(store.load().unwrap(), Some(creds.clone()));

    // Overwrite atomically and ensure no stray `.tmp.` files remain.
    let mut updated = creds;
    updated.business_type = BusinessType::Fashuo;
    store.save(&updated).unwrap();
    assert_eq!(
        store.load().unwrap().unwrap().business_type,
        BusinessType::Fashuo
    );
    let entries: Vec<_> = fs::read_dir(&dir)
        .unwrap()
        .map(|e| e.unwrap().file_name().to_string_lossy().into_owned())
        .collect();
    assert_eq!(entries, vec!["session.json"]);

    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        let mode = fs::metadata(&path).unwrap().permissions().mode() & 0o777;
        assert_eq!(mode, 0o600);
    }

    let _ = fs::remove_dir_all(&dir);
}

#[tokio::test]
async fn logout_succeeds_even_when_local_session_file_is_corrupted() {
    let dir = std::env::temp_dir().join(format!("qingmei_corrupt_logout_{}", uuid::Uuid::new_v4()));
    fs::create_dir_all(&dir).unwrap();
    let path = dir.join("session.json");
    fs::write(&path, "{not-valid-json").unwrap();

    let handler: HandlerFn = Arc::new(|_| json_ok(Value::Null));
    let (base, _, handle) = spawn_http_mock(handler).await;

    let store = Arc::new(FileSessionStore::new(&path));
    let client = QingMeiClient::with_base_urls(store.clone(), &base, &base).unwrap();
    client
        .logout()
        .await
        .expect("logout must recover from corrupt session file");
    assert!(!path.exists());

    handle.abort();
    let _ = fs::remove_dir_all(&dir);
}

#[tokio::test]
async fn client_envelope_handles_408_410_30007_with_incompatible_data_and_single_flight_and_429() {
    let issue_calls = Arc::new(AtomicUsize::new(0));
    let retry_calls = Arc::new(AtomicUsize::new(0));

    let ic = issue_calls.clone();
    let rc = retry_calls.clone();
    let handler: HandlerFn = Arc::new(move |req| match req.path.as_str() {
        "/api/x/sgn/issue" => {
            let n = ic.fetch_add(1, Ordering::SeqCst) + 1;
            std::thread::sleep(std::time::Duration::from_millis(40));
            sgn_issue_resp(&format!("sid-{n}"))
        }
        "/api/test/concurrent" => json_ok(json!([1, 2, 3])),
        "/api/test/retry-408-bad-data" => {
            let n = rc.fetch_add(1, Ordering::SeqCst);
            if n == 0 {
                // Incompatible `data: ""` when caller expects `Vec<i32>` + code 408 SESSION_EXPIRED
                (
                    200,
                    vec![("Content-Type".into(), "application/json".into())],
                    json!({
                        "status": 408,
                        "code": 408,
                        "msg": "SESSION_EXPIRED",
                        "data": ""
                    })
                    .to_string()
                    .into_bytes(),
                )
            } else {
                json_ok(json!([42]))
            }
        }
        "/api/test/expired-30007-bad-data" => (
            200,
            vec![("Content-Type".into(), "application/json".into())],
            json!({
                "status": 0,
                "code": 30007,
                "msg": "登录态已失效",
                "data": ""
            })
            .to_string()
            .into_bytes(),
        ),
        _ => json_ok(Value::Null),
    });

    let (base, _, handle) = spawn_http_mock(handler).await;
    let store = Arc::new(MemorySessionStore::new(Some(sample_creds())));
    let client = Arc::new(QingMeiClient::with_base_urls(store.clone(), &base, &base).unwrap());

    // 1. Single-flight: 6 concurrent signed requests trigger `/api/x/sgn/issue` only ONCE.
    let mut futs = Vec::new();
    for _ in 0..6 {
        let c = client.clone();
        futs.push(tokio::spawn(async move {
            c.get_main::<Vec<i32>>("/api/test/concurrent", &[]).await
        }));
    }
    for f in futs {
        assert_eq!(f.await.unwrap().unwrap(), vec![1, 2, 3]);
    }
    assert_eq!(
        issue_calls.load(Ordering::SeqCst),
        1,
        "single-flight issue_lock must coalesce concurrent signing session issues"
    );

    // 2. 408 with incompatible `data: ""` retries cleanly and returns `vec![42]`.
    let retried: Vec<i32> = client
        .get_main("/api/test/retry-408-bad-data", &[])
        .await
        .unwrap();
    assert_eq!(retried, vec![42]);
    assert_eq!(issue_calls.load(Ordering::SeqCst), 2);

    // 3. 30007 with incompatible `data: ""` maps to SessionExpired and clears local store.
    let expired_err = client
        .get_main::<Vec<i32>>("/api/test/expired-30007-bad-data", &[])
        .await
        .unwrap_err();
    assert!(matches!(expired_err, QingMeiError::SessionExpired(_)));
    assert!(store.load().unwrap().is_none());

    handle.abort();

    // 4. JSON `code == 429` sets clamped cooldown (`1..=300` seconds).
    let handler_429: HandlerFn = Arc::new(|req| match req.path.as_str() {
        "/api/x/sgn/issue" => (
            200,
            vec![("Content-Type".into(), "application/json".into())],
            json!({
                "status": 0,
                "code": 429,
                "msg": "too many requests",
                "data": { "retryAfter": 999999 }
            })
            .to_string()
            .into_bytes(),
        ),
        _ => json_ok(Value::Null),
    });
    let (base_429, _, handle_429) = spawn_http_mock(handler_429).await;
    let store_429 = Arc::new(MemorySessionStore::new(Some(sample_creds())));
    let client_429 = QingMeiClient::with_base_urls(store_429, &base_429, &base_429).unwrap();
    let err = client_429
        .get_main::<Value>("/api/test/any", &[])
        .await
        .unwrap_err();
    assert!(matches!(err, QingMeiError::Sign(_)));
    assert!(
        err.user_message().contains("300 秒"),
        "retry_secs must be clamped to 300, got: {}",
        err.user_message()
    );
    handle_429.abort();
}

#[tokio::test]
async fn exercise_parse_object_array_questions_ids_and_lazy_loads_concurrently() {
    let handler: HandlerFn = Arc::new(|req| match req.path.as_str() {
        "/api/x/sgn/issue" => sgn_issue_resp("sid-ex"),
        "/api/question/v2/selectByCatalogId" => json_ok(json!({
            "id": "ans-100",
            "catalogId": "cat-1",
            "catalogName": "对象数组题目回归卷",
            "questionsIds": [
                { "id": "q-1", "kind": "01" },
                { "id": "q-2", "kind": "01" },
                { "questionId": "q-3", "kind": "02" }
            ],
            "questions": [
                { "id": "q-1", "kind": "01", "question": "<p>第一题</p>" }
            ]
        })),
        "/api/question/v2/getQuestionList" => {
            let body: Value = serde_json::from_str(&req.body).unwrap_or(Value::Null);
            let ids: Vec<String> = body["questionIds"]
                .as_array()
                .unwrap()
                .iter()
                .filter_map(|v| v.as_str().map(str::to_owned))
                .collect();
            let qs: Vec<Value> = ids
                .into_iter()
                .map(|id| json!({ "id": id, "kind": "01", "question": format!("<p>懒加载 {id}</p>") }))
                .collect();
            json_ok(json!({ "questions": qs }))
        }
        _ => json_ok(Value::Null),
    });

    let (base, _, handle) = spawn_http_mock(handler).await;
    let store = Arc::new(MemorySessionStore::new(Some(sample_creds())));
    let client = QingMeiClient::with_base_urls(store, &base, &base).unwrap();

    let paper = client
        .exercise()
        .load_paper(
            BusinessType::Fakao,
            "cat-1",
            &PracticeSettings {
                question_type_id: Some("qt-1".into()),
                question_count: 15,
                ..PracticeSettings::default()
            },
        )
        .await
        .unwrap();

    assert_eq!(paper.total_count, 3);
    assert_eq!(paper.questions.len(), 3);
    assert_eq!(paper.questions[0].id, "q-1");
    assert_eq!(paper.questions[1].id, "q-2");
    assert_eq!(paper.questions[2].id, "q-3");
    assert!(paper.pending_question_ids.is_empty());

    handle.abort();
}

#[tokio::test]
async fn sync_queue_recovers_stale_syncing_isolates_corrupt_json_and_marks_paper_synced() {
    let handler: HandlerFn = Arc::new(|req| match req.path.as_str() {
        "/api/x/sgn/issue" => sgn_issue_resp("sid-sync"),
        "/api/question/answer/record/answerV2" => json_ok(json!({
            "id": "rec-1",
            "totalCount": 1,
            "correctCount": 1
        })),
        _ => json_ok(Value::Null),
    });

    let (base, _, handle) = spawn_http_mock(handler).await;
    let store = Arc::new(MemorySessionStore::new(Some(sample_creds())));
    let client = Arc::new(QingMeiClient::with_base_urls(store, &base, &base).unwrap());
    let db = QingMeiDatabase::open_in_memory().unwrap();

    // 1. Seed a stale `'syncing'` draft (simulating crash mid-flush)
    let valid_save = SaveAnswerRequest {
        paper_id: "paper-1".into(),
        record_id: Some("rec-1".into()),
        item: AnswerItemPayload {
            question_id: "q-1".into(),
            sub_question_id: None,
            answer: "A".into(),
            elapsed_ms: 1500,
            is_marked: false,
        },
    };
    let stale_id = db
        .upsert_offline_draft(&OfflineDraftItem {
            id: 0,
            paper_id: "paper-1".into(),
            question_id: "q-1".into(),
            question_type: None,
            answer_payload: serde_json::to_string(&valid_save).unwrap(),
            elapsed_ms: 1500,
            is_final_submit: false,
            updated_at: 100,
            sync_state: SyncState::Syncing,
            retry_count: 0,
            last_error: None,
        })
        .unwrap();

    // 2. Seed a corrupted JSON draft on another paper (must NOT block valid drafts!)
    let bad_id = db
        .upsert_offline_draft(&OfflineDraftItem {
            id: 0,
            paper_id: "paper-bad".into(),
            question_id: "q-bad".into(),
            question_type: None,
            answer_payload: "{corrupt-json".into(),
            elapsed_ms: 0,
            is_final_submit: false,
            updated_at: 150,
            sync_state: SyncState::Pending,
            retry_count: 0,
            last_error: None,
        })
        .unwrap();

    // 3. Seed an older failed draft + a valid final submit for `paper-2`
    db.upsert_offline_draft(&OfflineDraftItem {
        id: 0,
        paper_id: "paper-2".into(),
        question_id: "q-old".into(),
        question_type: None,
        answer_payload: "{stale-old-draft".into(),
        elapsed_ms: 0,
        is_final_submit: false,
        updated_at: 200,
        sync_state: SyncState::Failed,
        retry_count: 2,
        last_error: Some("old err".into()),
    })
    .unwrap();
    let final_submit = SubmitPracticeRequest {
        paper_id: "paper-2".into(),
        record_id: Some("rec-2".into()),
        elapsed_secs: 60,
        answers: vec![AnswerItemPayload {
            question_id: "q-old".into(),
            sub_question_id: None,
            answer: "B".into(),
            elapsed_ms: 1000,
            is_marked: false,
        }],
    };
    db.upsert_offline_draft(&OfflineDraftItem {
        id: 0,
        paper_id: "paper-2".into(),
        question_id: "__PAPER_SUBMIT__".into(),
        question_type: None,
        answer_payload: serde_json::to_string(&final_submit).unwrap(),
        elapsed_ms: 60_000,
        is_final_submit: true,
        updated_at: 300,
        sync_state: SyncState::Pending,
        retry_count: 0,
        last_error: None,
    })
    .unwrap();

    // SyncEngine::new must immediately recover stale `'syncing'` -> `'pending'`
    let engine = SyncEngine::new(db.clone(), client);
    let pending_before = db.list_pending_drafts().unwrap();
    assert!(pending_before
        .iter()
        .any(|d| d.id == stale_id && d.sync_state == SyncState::Pending));

    // Flush must replay valid drafts, isolate the corrupt draft as Failed, and mark all `paper-2` drafts Synced!
    let summary = engine.flush_pending().await.unwrap();
    assert_eq!(summary.pending_count, 0);
    assert_eq!(
        summary.failed_count, 1,
        "only the corrupt draft should remain failed"
    );

    let remaining = db.list_pending_drafts().unwrap();
    assert_eq!(remaining.len(), 1);
    assert_eq!(remaining[0].id, bad_id);
    assert_eq!(remaining[0].sync_state, SyncState::Failed);
    // Corrupt draft has dead-letter backoff so immediate non-forced eligible query skips it.
    assert!(db
        .list_eligible_drafts(chrono::Utc::now().timestamp_millis())
        .unwrap()
        .is_empty());

    handle.abort();
}

#[tokio::test]
async fn ware_pdf_security_traversal_ssrf_redirect_size_limit_and_offline_cache() {
    // 1. Extension sanitization prevents path traversal
    assert_eq!(sanitize_ware_extension(Some("../../etc/passwd")), "pdf");
    assert_eq!(sanitize_ware_extension(Some("pdf/../../evil")), "pdf");
    assert_eq!(sanitize_ware_extension(Some("PDF")), "pdf");
    assert_eq!(sanitize_ware_extension(Some(".docx")), "docx");
    assert_eq!(sanitize_ware_extension(Some("toolongext")), "pdf");

    let cache_dir = std::env::temp_dir().join(format!("qingmei_sec_ware_{}", uuid::Uuid::new_v4()));
    let malicious_ware = LessonWareItem {
        id: "../../evil/id".into(),
        lesson_id: "L1".into(),
        title: "讲义".into(),
        file_url: "https://cdn.zhumavip.com/a.pdf".into(),
        file_type: Some("../../sh".into()),
        ..LessonWareItem::default()
    };
    let path = ware_cache_file_path(&cache_dir, &malicious_ware);
    assert!(path.starts_with(&cache_dir));
    assert_eq!(path.extension().and_then(|e| e.to_str()), Some("pdf"));

    // 2. URL validation rejects HTTP, untrusted domains, private/metadata IPs, and userinfo
    let strict = WareDownloadPolicy::default();
    assert!(validate_ware_download_url("https://cdn.zhumavip.com/handout.pdf", &strict).is_ok());
    assert!(validate_ware_download_url(
        "https://bucket.oss-cn-beijing.aliyuncs.com/1.pdf",
        &strict
    )
    .is_ok());
    assert!(
        validate_ware_download_url("https://cos.ap-beijing.myqcloud.com/1.pdf", &strict).is_ok()
    );
    assert!(validate_ware_download_url("http://cdn.zhumavip.com/handout.pdf", &strict).is_err());
    assert!(validate_ware_download_url("https://evil.example.com/a.pdf", &strict).is_err());
    assert!(
        validate_ware_download_url("https://169.254.169.254/latest/meta-data", &strict).is_err()
    );
    assert!(validate_ware_download_url("https://127.0.0.1/a.pdf", &strict).is_err());
    assert!(
        validate_ware_download_url("https://user:pass@cdn.zhumavip.com/a.pdf", &strict).is_err()
    );

    // 3. Redirect to untrusted domain / oversized payload rejected, and cached file opens offline!
    let dl_hits = Arc::new(AtomicUsize::new(0));
    let dh = dl_hits.clone();
    let handler: HandlerFn = Arc::new(move |req| match req.path.as_str() {
        "/redirect-evil" => (
            302,
            vec![("Location".into(), "https://evil.example.com/x.pdf".into())],
            Vec::new(),
        ),
        "/oversize.pdf" => (
            200,
            vec![("Content-Type".into(), "application/pdf".into())],
            vec![b'A'; 4096],
        ),
        "/good.pdf" => {
            dh.fetch_add(1, Ordering::SeqCst);
            (
                200,
                vec![("Content-Type".into(), "application/pdf".into())],
                b"%PDF-1.7 sample".to_vec(),
            )
        }
        _ => json_ok(Value::Null),
    });

    let (base, _, handle) = spawn_http_mock(handler).await;
    let store = Arc::new(MemorySessionStore::new(Some(sample_creds())));
    let client = QingMeiClient::with_base_urls(store, &base, &base).unwrap();
    let db = QingMeiDatabase::open_in_memory().unwrap();

    let test_policy = WareDownloadPolicy {
        max_bytes: 1024,
        allowed_host_suffixes: Vec::new(),
        allow_loopback_http: true,
    };

    // Redirect to untrusted domain must fail
    let redir_ware = LessonWareItem {
        id: "w-redir".into(),
        lesson_id: "L1".into(),
        title: "重定向测试".into(),
        file_url: format!("{base}/redirect-evil"),
        ..LessonWareItem::default()
    };
    assert!(client
        .courses()
        .cache_ware_pdf_with_policy(&db, &cache_dir, &redir_ware, &test_policy)
        .await
        .is_err());

    // Oversize file (> 1024B) must fail and clean up temporary file
    let big_ware = LessonWareItem {
        id: "w-big".into(),
        lesson_id: "L1".into(),
        title: "超大文件".into(),
        file_url: format!("{base}/oversize.pdf"),
        ..LessonWareItem::default()
    };
    assert!(client
        .courses()
        .cache_ware_pdf_with_policy(&db, &cache_dir, &big_ware, &test_policy)
        .await
        .is_err());

    // Valid download succeeds once, then second call hits local cache with ZERO extra network calls
    let good_ware = LessonWareItem {
        id: "w-good".into(),
        lesson_id: "L1".into(),
        title: "有效讲义".into(),
        file_url: format!("{base}/good.pdf"),
        ..LessonWareItem::default()
    };
    let first = client
        .courses()
        .cache_ware_pdf_with_policy(&db, &cache_dir, &good_ware, &test_policy)
        .await
        .unwrap();
    assert_eq!(first.file_size_bytes, Some(15));
    assert_eq!(dl_hits.load(Ordering::SeqCst), 1);

    handle.abort(); // Shut down server to prove offline cache hit works without network!
    let offline_hit = client
        .courses()
        .cache_ware_pdf_with_policy(&db, &cache_dir, &good_ware, &test_policy)
        .await
        .unwrap();
    assert_eq!(offline_hit.local_cached_path, first.local_cached_path);
    assert_eq!(dl_hits.load(Ordering::SeqCst), 1);

    let _ = fs::remove_dir_all(&cache_dir);
}

#[tokio::test]
async fn protocol_fixes_for_wrong_bank_notices_watch_history_news_and_live_entry() {
    let handler: HandlerFn = Arc::new(|req| match req.path.as_str() {
        "/api/x/sgn/issue" => sgn_issue_resp("sid-proto"),
        "/api/office/question/answer/record/deleteErrorAnswerRecord" => json_ok(Value::Null),
        "/api/question/answer/record/answerErrorQuestion" => json_ok(json!({ "ok": true })),
        "/api/crmUserPushMessage/client/list" => json_ok(json!({
            "total": 1,
            "list": [{ "id": "n-1", "title": "通知", "content": "内容", "readFlag": 1 }]
        })),
        "/api/course/history/page" => json_ok(json!([{
            "date": "2026-12-30",
            "userCourseVos": [{
                "productId": "p1",
                "lessonId": "l1",
                "lessonName": "第一讲",
                "lastPlayPosition": 500
            }]
        }])),
        "/api/pcNews/getTagsNewsList" => json_ok(json!({ "total": 0, "list": [] })),
        "/api/office/live/tencent/entryParams" => json_ok(json!({
            "domain": "demo",
            "ts": "1700000000",
            "auth": "a/b+c",
            "username": "张 三",
            "userpassword": "p w",
            "extradata": "e x"
        })),
        _ => json_ok(Value::Null),
    });

    let (base, recorded, handle) = spawn_http_mock(handler).await;
    let store = Arc::new(MemorySessionStore::new(Some(sample_creds())));
    let client = QingMeiClient::with_base_urls(store, &base, &base).unwrap();

    // 1. delete_wrong_question_full sends businessTypeId
    client
        .personal_bank()
        .delete_wrong_question_full("q-1", BusinessType::Fakao, Some("01"), false)
        .await
        .unwrap();

    // 2. submit_wrong_answer preserves Chinese subjective answer instead of filtering to empty userOptions
    client
        .personal_bank()
        .submit_wrong_answer(
            "err-1",
            Some("cat-1"),
            &AnswerItemPayload {
                question_id: "q-subj".into(),
                sub_question_id: None,
                answer: "甲构成故意伤害罪，理由如下。".into(),
                elapsed_ms: 2500,
                is_marked: false,
            },
            "1",
            None,
            None,
        )
        .await
        .unwrap();

    // 3. notices recognizes `readFlag`
    let notices = client
        .study_center()
        .notices(Some("g-1"), 1, 10)
        .await
        .unwrap();
    assert!(notices.records[0].is_read);

    // 4. watch_history converts 500ms -> 0s (not 500s)
    let wh = client.study_center().watch_history(1, 10).await.unwrap();
    assert_eq!(wh.records[0].last_play_position, 0);

    // 5. news_list with tag includes businessTypeId
    client
        .quiz_news()
        .news_list(BusinessType::Fashuo, None, Some("12"), 1, 10)
        .await
        .unwrap();

    // 6. live_entry_params uses RFC 3986 path-segment encoding (%20, not +)
    let live = client
        .courses()
        .live_entry_params("ser 1", "prod-1", Some("sku-1"))
        .await
        .unwrap();
    assert!(live.entry_url.contains("username/%E5%BC%A0%20%E4%B8%89/"));
    assert!(live.entry_url.contains("serial/ser%201/"));
    assert!(live.entry_url.contains("auth/a%2Fb%2Bc/"));
    assert!(live.entry_url.contains("userpassword/p%20w/"));
    assert!(live.entry_url.contains("extradata/e%20x"));

    // Verify request payloads
    let reqs = recorded.lock().unwrap().clone();
    let del_req = reqs
        .iter()
        .find(|r| r.path == "/api/office/question/answer/record/deleteErrorAnswerRecord")
        .unwrap();
    let del_body: Value = serde_json::from_str(&del_req.body).unwrap();
    assert_eq!(del_body["businessTypeId"], 104);
    assert_eq!(
        del_body["questionType"], "01",
        "leading zero ID must stay string"
    );

    let subj_req = reqs
        .iter()
        .find(|r| r.path == "/api/question/answer/record/answerErrorQuestion")
        .unwrap();
    let subj_body: Value = serde_json::from_str(&subj_req.body).unwrap();
    assert_eq!(subj_body["question"]["kind"], "04");
    assert_eq!(
        subj_body["question"]["userAnswer"],
        "甲构成故意伤害罪，理由如下。"
    );

    let news_req = reqs
        .iter()
        .find(|r| r.path == "/api/pcNews/getTagsNewsList")
        .unwrap();
    let news_body: Value = serde_json::from_str(&news_req.body).unwrap();
    assert_eq!(news_body["businessTypeId"], 90);

    handle.abort();
}

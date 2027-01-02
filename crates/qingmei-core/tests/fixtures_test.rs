use std::fs;
use std::path::PathBuf;

use qingmei_core::client::{ApiEnvelope, MemorySessionStore, SessionCredentials, SessionStore};
use qingmei_core::signer::{sign_request_deterministic, SigningSession};
use qingmei_core::storage::{QingMeiDatabase, SyncEngine};
use qingmei_core::QingMeiClient;
use qingmei_shared::{
    AnswerItemPayload, BusinessType, ExperiencePostSummary, LessonPlayInfo, SaveAnswerRequest,
    SyncState, TeacherVideoSignInfo,
};
use serde::Deserialize;
use serde_json::Value;

fn fixtures_dir() -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR"))
        .join("..")
        .join("..")
        .join("docs")
        .join("fixtures")
}

fn read_fixture(name: &str) -> String {
    let path = fixtures_dir().join(name);
    fs::read_to_string(&path).unwrap_or_else(|e| panic!("failed to read {}: {e}", path.display()))
}

#[test]
fn all_30_fixtures_are_valid_json_and_envelope_compliant() {
    let dir = fixtures_dir();
    let mut entries: Vec<PathBuf> = fs::read_dir(&dir)
        .expect("docs/fixtures directory must exist")
        .filter_map(|e| e.ok().map(|entry| entry.path()))
        .filter(|p| p.extension().and_then(|s| s.to_str()) == Some("json"))
        .collect();
    entries.sort();

    assert!(
        entries.len() >= 30,
        "expected at least 30 fixtures, found {}",
        entries.len()
    );

    for path in entries {
        let filename = path.file_name().unwrap().to_string_lossy();
        let raw = fs::read_to_string(&path).expect("fixture readable");
        let parsed: Value = serde_json::from_str(&raw)
            .unwrap_or_else(|e| panic!("invalid JSON in {filename}: {e}"));

        if filename == "synthetic_sign_test_vectors.json" {
            assert!(parsed["vectors"].is_array());
            continue;
        }

        let env: ApiEnvelope<Value> = serde_json::from_value(parsed)
            .unwrap_or_else(|e| panic!("failed ApiEnvelope deserialize for {filename}: {e}"));

        if filename == "live_qr_login_pending.json" {
            assert!(!env.is_ok());
            assert_eq!(env.code_i64(), Some(30028));
            assert!(!env.is_session_expired());
        } else if filename == "live_session_expired.json" {
            assert!(!env.is_ok());
            assert_eq!(env.code_i64(), Some(30007));
            assert!(env.is_session_expired());
        } else {
            assert!(
                env.is_ok(),
                "expected success envelope for {filename}, got status={} code={:?}",
                env.status,
                env.code
            );
            assert!(
                env.data.is_some(),
                "expected non-null data in success fixture {filename}"
            );
        }
    }
}

#[test]
fn deserializes_signing_issue_and_verifies_all_vectors() {
    let issue_env: ApiEnvelope<SigningSession> =
        serde_json::from_str(&read_fixture("synthetic_sgn_issue_ok.json"))
            .expect("SigningSession envelope");
    assert!(issue_env.is_ok());
    let session = issue_env
        .data
        .expect("session data")
        .with_local_timing(1_767_088_800_000);
    assert_eq!(session.a_id, "zhuma-web-app-01");
    assert_eq!(session.clock_offset_ms, 0);
    assert!(!session.needs_renewal(1_767_088_800_000));
    assert!(session.needs_renewal(1_767_088_800_000 + 3_000_000));

    #[derive(Deserialize)]
    #[serde(rename_all = "camelCase")]
    struct VectorSet {
        vectors: Vec<VectorItem>,
    }

    #[derive(Deserialize)]
    #[serde(rename_all = "camelCase")]
    struct VectorItem {
        name: String,
        method: String,
        api_path: String,
        raw_query: String,
        body_utf8: String,
        a_id: String,
        s_id: String,
        s_key_base64: String,
        x_ts: String,
        x_sn: String,
        expected_body_sha256_hex: String,
        expected_canonical_query: String,
        expected_canonical_string: String,
        expected_accept_s: String,
    }

    let set: VectorSet =
        serde_json::from_str(&read_fixture("synthetic_sign_test_vectors.json")).unwrap();
    for v in set.vectors {
        let meta = sign_request_deterministic(
            &v.a_id,
            &v.s_id,
            &v.s_key_base64,
            &v.method,
            &v.api_path,
            &v.raw_query,
            v.body_utf8.as_bytes(),
            &v.x_ts,
            &v.x_sn,
        )
        .unwrap();
        assert_eq!(
            meta.body_sha256_hex, v.expected_body_sha256_hex,
            "{}",
            v.name
        );
        assert_eq!(
            meta.canonical_query, v.expected_canonical_query,
            "{}",
            v.name
        );
        assert_eq!(
            meta.canonical_string, v.expected_canonical_string,
            "{}",
            v.name
        );
        assert_eq!(meta.accept_s, v.expected_accept_s, "{}", v.name);
    }
}

#[test]
fn deserializes_core_domain_dtos_from_live_and_synthetic_fixtures() {
    let grey: ApiEnvelope<i32> = serde_json::from_str(&read_fixture("live_is_grey.json")).unwrap();
    assert!(grey.is_ok());
    assert_eq!(grey.data, Some(0));

    let law_ver: ApiEnvelope<String> =
        serde_json::from_str(&read_fixture("live_law_version.json")).unwrap();
    assert!(law_ver.is_ok());
    assert!(!law_ver.data.unwrap().is_empty());

    let teacher_sign: ApiEnvelope<TeacherVideoSignInfo> =
        serde_json::from_str(&read_fixture("synthetic_tencent_sign.json")).unwrap();
    let sign_data = teacher_sign.data.unwrap();
    assert_eq!(sign_data.app_id, "1256142582");
    assert_eq!(sign_data.t, "6953a100");

    let lesson_raw: ApiEnvelope<Value> =
        serde_json::from_str(&read_fixture("synthetic_lesson_info_v3.json")).unwrap();
    let lesson_val = lesson_raw.data.unwrap();
    let mut lesson_obj = lesson_val.clone();
    if let Some(obj) = lesson_obj.as_object_mut() {
        let video_psign = obj
            .get("psign")
            .and_then(|p| p.get("psign"))
            .and_then(Value::as_str)
            .map(str::to_owned);
        let audio_psign = obj
            .get("psign")
            .and_then(|p| p.get("yinpin"))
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
    let lesson: LessonPlayInfo = serde_json::from_value(lesson_obj).unwrap();
    assert_eq!(lesson.lesson_id, "1876543210987659001");
    assert_eq!(lesson.last_play_position, 425);
    assert!(lesson.water_mark_dto.unwrap().water_third_mark);

    #[derive(Deserialize)]
    struct ExpPage {
        total: u64,
        records: Vec<ExperiencePostSummary>,
    }
    let exp_env: ApiEnvelope<ExpPage> =
        serde_json::from_str(&read_fixture("live_experience_list.json")).unwrap();
    let exp_page = exp_env.data.unwrap();
    assert!(exp_page.total > 0);
    assert!(!exp_page.records.is_empty());
    assert_eq!(exp_page.records[0].read_count, 999);
    assert_eq!(exp_page.records[0].like_count, 99);
}

#[test]
fn sqlite_migrations_preferences_and_offline_sync_queue_work() {
    let db = QingMeiDatabase::open_in_memory().expect("in-memory SQLite + FTS5");

    let mut prefs = db.get_preferences().expect("default prefs");
    assert_eq!(prefs.default_business_type, BusinessType::Fakao);
    prefs.default_business_type = BusinessType::Fashuo;
    prefs.font_scale = 1.25;
    db.save_preferences(&prefs).expect("save prefs");
    let loaded = db.get_preferences().expect("reload prefs");
    assert_eq!(loaded.default_business_type, BusinessType::Fashuo);
    assert_eq!(loaded.font_scale, 1.25);

    let store = std::sync::Arc::new(MemorySessionStore::new(Some(SessionCredentials {
        mtoken: String::new(),
        stoken: String::new(),
        x_sld: "test-device-id".into(),
        business_type: BusinessType::Fakao,
        user_id: None,
        nickname: None,
        avatar_url: None,
        masked_phone: None,
    })));
    assert!(store.load().unwrap().is_some());

    let client = std::sync::Arc::new(QingMeiClient::new(store).expect("client"));
    let sync = SyncEngine::new(db.clone(), client);

    let req1 = SaveAnswerRequest {
        paper_id: "paper-1".into(),
        record_id: None,
        item: AnswerItemPayload {
            question_id: "q-100".into(),
            sub_question_id: None,
            answer: "A".into(),
            elapsed_ms: 1200,
            is_marked: false,
        },
    };
    let id1 = sync.enqueue_answer_draft(&req1).expect("enqueue 1");

    // Updating the same paper+question merges idempotently into the same row.
    let mut req2 = req1.clone();
    req2.item.answer = "AB".into();
    let id2 = sync.enqueue_answer_draft(&req2).expect("enqueue merge");
    assert_eq!(id1, id2);

    let pending = sync.list_pending().expect("list pending");
    assert_eq!(pending.len(), 1);
    assert_eq!(pending[0].sync_state, SyncState::Pending);
    assert!(pending[0].answer_payload.contains("\"AB\""));

    let summary = sync.summary().expect("summary");
    assert_eq!(summary.pending_count, 1);
    assert_eq!(summary.failed_count, 0);
}

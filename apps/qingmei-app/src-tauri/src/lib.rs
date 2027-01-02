//! Tauri v2 host library for the QingMei pure-Rust cross-platform client (Windows + Android).
//!
//! Wraps `Arc<qingmei_service::QingMeiService>` to expose all 86 legacy Tauri IPC commands
//! matching `apps/qingmei-app/ui/src/ipc.rs` 1-to-1, reuses `qingmei_service::SecureSessionStore`,
//! and relays periodic offline draft background sync status updates to the frontend.
//!
//! Security note on `tauri.conf.json`:
//! - `withGlobalTauri: true` MUST remain enabled while the Leptos/WASM UI in
//!   `apps/qingmei-app/ui/src/ipc.rs` invokes `window.__TAURI__.core.invoke`.
//! - To minimize XSS-to-IPC blast radius, CSP `script-src` removes `'unsafe-inline'` and
//!   multi-tenant wildcard domains (`*.aliyuncs.com`, `*.qcloud.com`), pinning only exact
//!   trusted origins required by TCPlayer and Aliyun Captcha 2.0.

pub mod commands;
pub mod state;

use std::time::Duration;

use tauri::{Emitter, Manager};
use tracing_subscriber::EnvFilter;

use crate::commands::exercise::SYNC_STATUS_CHANGED_EVENT;
use crate::state::AppState;

const SYNC_RELAY_POLL_INTERVAL_MS: u64 = 1000;

fn init_tracing() {
    let filter = EnvFilter::try_from_default_env().unwrap_or_else(|_| {
        EnvFilter::new("qingmei_app_lib=info,qingmei_service=info,qingmei_core=info")
    });
    let _ = tracing_subscriber::fmt().with_env_filter(filter).try_init();
}

fn spawn_background_sync_task(app_handle: tauri::AppHandle) {
    let state = app_handle.state::<AppState>();
    let service = std::sync::Arc::clone(&state.service);
    drop(tauri::async_runtime::spawn(async move {
        let _bg = service.spawn_background_sync();
        let mut interval =
            tokio::time::interval(Duration::from_millis(SYNC_RELAY_POLL_INTERVAL_MS));
        interval.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Skip);

        loop {
            interval.tick().await;
            while let Some(summary) = service.take_sync_event() {
                if let Err(err) = app_handle.emit(SYNC_STATUS_CHANGED_EVENT, &summary) {
                    tracing::warn!(error = %err, "failed to emit sync-status-changed event");
                }
            }
        }
    }));
}

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    init_tracing();

    tauri::Builder::default()
        .setup(|app| {
            let app_data_dir = app.path().app_data_dir()?;
            let app_state = AppState::initialize(app_data_dir)
                .map_err(|e| Box::<dyn std::error::Error>::from(e.to_string()))?;

            app.manage(app_state);
            spawn_background_sync_task(app.handle().clone());
            Ok(())
        })
        .invoke_handler(tauri::generate_handler![
            // 1. Auth & Session (9)
            commands::auth::auth_status,
            commands::auth::auth_fetch_qr,
            commands::auth::auth_poll_qr,
            commands::auth::auth_send_sms,
            commands::auth::auth_login_sms,
            commands::auth::auth_logout,
            commands::auth::session_get_business_types,
            commands::auth::session_switch_business_type,
            commands::auth::session_navbar_express,
            // 2. Question Bank (9)
            commands::question_bank::qb_lobby,
            commands::question_bank::qb_catalog_tree,
            commands::question_bank::qb_past_exams,
            commands::question_bank::qb_selected_cases,
            commands::question_bank::qb_smart_volume_filters,
            commands::question_bank::qb_smart_volumes,
            commands::question_bank::qb_generate_smart_volume,
            commands::question_bank::qb_search_questions,
            commands::question_bank::qb_clear_records,
            // 3. Exercise & Offline Sync (8)
            commands::exercise::exercise_get_paper,
            commands::exercise::exercise_save_answer,
            commands::exercise::exercise_submit_paper,
            commands::exercise::exercise_get_report,
            commands::exercise::exercise_ai_score,
            commands::exercise::sync_get_summary,
            commands::exercise::sync_list_pending,
            commands::exercise::sync_flush_now,
            // 4. Personal Bank & Export (9)
            commands::personal_bank::pb_stats,
            commands::personal_bank::pb_list_by_knowledge,
            commands::personal_bank::pb_detail_by_knowledge,
            commands::personal_bank::pb_set_wrong_removal_rule,
            commands::personal_bank::pb_toggle_favorite,
            commands::personal_bank::pb_save_note,
            commands::personal_bank::pb_practice_history,
            commands::personal_bank::pb_teacher_video_sign,
            commands::personal_bank::pb_export_notes_or_wrong,
            // 5. Electronic Laws & Recite Cards (6)
            commands::laws::law_check_version,
            commands::laws::law_sync_statutes,
            commands::laws::law_search_offline,
            commands::laws::law_recite_stats,
            commands::laws::law_recite_cards,
            commands::laws::law_mark_recite_card,
            // 6. Courses & Playback (14)
            commands::courses::course_my_list,
            commands::courses::course_open_list,
            commands::courses::course_package_detail,
            commands::courses::course_main_videos,
            commands::courses::course_sub_videos,
            commands::courses::course_lesson_play_info,
            commands::courses::course_lesson_wares,
            commands::courses::course_cache_ware_pdf,
            commands::courses::course_ai_summary,
            commands::courses::course_after_class_exercises,
            commands::courses::course_get_note,
            commands::courses::course_save_note,
            commands::courses::course_list_notes,
            commands::courses::course_play_rank,
            // 7. Study Center (16)
            commands::study_center::study_today_tasks,
            commands::study_center::study_task_calendar,
            commands::study_center::study_schedule_week,
            commands::study_center::study_schedule_month,
            commands::study_center::study_schedule_cards,
            commands::study_center::study_watch_history,
            commands::study_center::study_get_diagnostics,
            commands::study_center::study_diagnostic_questions,
            commands::study_center::study_submit_diagnostics,
            commands::study_center::study_qa_list,
            commands::study_center::study_qa_collect_list,
            commands::study_center::study_qa_unread,
            commands::study_center::study_qa_subjects,
            commands::study_center::study_qa_ask,
            commands::study_center::study_notices_list,
            commands::study_center::study_notices_mark_all_read,
            // 8. Learning Effect Quiz, Experience Posts & News (11)
            commands::quiz_news::quiz_list,
            commands::quiz_news::quiz_sku_list,
            commands::quiz_news::exp_category_tabs,
            commands::quiz_news::exp_list,
            commands::quiz_news::exp_detail,
            commands::quiz_news::exp_like,
            commands::quiz_news::news_categories,
            commands::quiz_news::news_list,
            commands::quiz_news::news_detail,
            commands::quiz_news::news_hot,
            commands::quiz_news::news_hot_tags,
            // 9. Local Preferences & Offline Cache (4)
            commands::local::prefs_get,
            commands::local::prefs_save,
            commands::local::cache_get_stats,
            commands::local::cache_clear,
        ])
        .run(tauri::generate_context!())
        .expect("error while running QingMei Tauri application");
}

#[cfg(test)]
mod tests {
    use super::*;
    use qingmei_shared::{
        AnswerItemPayload, BusinessType, CbtTheme, ClientPreferences, SaveAnswerRequest,
    };

    #[test]
    fn app_state_initializes_persists_prefs_and_clears_cache_safely() {
        let tmp = tempfile::tempdir().expect("tempdir");
        let state = AppState::initialize(tmp.path().to_path_buf()).expect("init state");

        // Preferences roundtrip
        let mut prefs = state.db().get_preferences().expect("default prefs");
        assert_eq!(prefs.cbt_theme, CbtTheme::Theme1);
        prefs.cbt_theme = CbtTheme::Theme2;
        prefs.default_business_type = BusinessType::Fashuo;
        state.db().save_preferences(&prefs).expect("save prefs");
        assert_eq!(state.db().get_preferences().expect("reload prefs"), prefs);

        // Enqueue an offline draft + store cached entity + write a dummy ware file
        state
            .sync_engine()
            .enqueue_answer_draft(&SaveAnswerRequest {
                paper_id: "paper-1".into(),
                record_id: None,
                item: AnswerItemPayload {
                    question_id: "q-1".into(),
                    sub_question_id: None,
                    answer: "A".into(),
                    elapsed_ms: 1200,
                    is_marked: false,
                },
            })
            .expect("enqueue draft");
        state
            .db()
            .put_cached_json("question", "104:paper-1", r#"{"ok":true}"#)
            .expect("cache json");
        std::fs::create_dir_all(state.wares_dir()).expect("create wares dir");
        std::fs::write(state.wares_dir().join("sample.pdf"), b"%PDF-1.4 sample")
            .expect("write ware");

        let before = state.service.cache_get_stats().expect("stats before");
        assert_eq!(before.cached_question_count, 1);

        // Clearing cache must remove cached entities & wares while keeping offline drafts & prefs!
        let after = state.service.cache_clear().expect("clear cache");
        assert_eq!(after.cached_question_count, 0);
        assert_eq!(after.cached_ware_count, 0);
        assert!(!state.wares_dir().exists());
        assert_eq!(
            state
                .sync_engine()
                .summary()
                .expect("summary")
                .pending_count,
            1
        );
        assert_eq!(
            state.db().get_preferences().expect("prefs preserved"),
            ClientPreferences {
                cbt_theme: CbtTheme::Theme2,
                default_business_type: BusinessType::Fashuo,
                ..ClientPreferences::default()
            }
        );
    }

    #[test]
    fn tauri_conf_csp_blocks_trackers_wildcards_and_inline_scripts() {
        let conf = include_str!("../tauri.conf.json");
        assert!(conf.contains("\"withGlobalTauri\": true"));
        assert!(conf.contains("crmoss.zhongheschool.com"));
        assert!(conf.contains("osscdn2.zhongheschool.com"));
        assert!(conf.contains("web.sdk.qcloud.com"));
        assert!(conf.contains("*.myqcloud.com"));
        assert!(conf.contains("cdn.tcplayer.cn"));
        assert!(conf.contains("g.alicdn.com"));
        assert!(conf.contains("o.alicdn.com"));
        // Multi-tenant wildcard public cloud script origins must NOT appear anywhere in CSP.
        assert!(!conf.contains("*.aliyuncs.com"));
        assert!(!conf.contains("*.qcloud.com"));
        // `script-src` directive must not allow `'unsafe-inline'`.
        let script_src = conf
            .split("script-src ")
            .nth(1)
            .and_then(|s| s.split(';').next())
            .expect("script-src directive");
        assert!(
            !script_src.contains("'unsafe-inline'"),
            "script-src must not permit 'unsafe-inline'"
        );
        assert!(!conf.to_ascii_lowercase().contains("meiqia"));
        assert!(!conf.to_ascii_lowercase().contains("baidu"));
        assert!(!conf.to_ascii_lowercase().contains("sentry"));
    }

    #[test]
    fn all_86_ipc_commands_match_ui_client_and_are_registered() {
        use std::collections::BTreeSet;

        let ui_ipc = include_str!("../../ui/src/ipc.rs");
        let host_lib = include_str!("lib.rs");

        // Extract every command string invoked by `apps/qingmei-app/ui/src/ipc.rs`.
        let mut ui_cmds = BTreeSet::new();
        for line in ui_ipc.lines() {
            let trimmed = line.trim();
            for prefix in ["invoke_cmd(\"", "invoke_unit(\""] {
                if let Some(rest) = trimmed.strip_prefix(prefix) {
                    if let Some(end) = rest.find('"') {
                        ui_cmds.insert(rest[..end].to_owned());
                    }
                }
            }
            // Handle multi-line invoke_cmd(\n "cmd_name",\n ...)
            if trimmed.starts_with('"') && trimmed.ends_with("\",") {
                let candidate = &trimmed[1..trimmed.len() - 2];
                if candidate
                    .chars()
                    .all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || c == '_')
                    && candidate.contains('_')
                {
                    ui_cmds.insert(candidate.to_owned());
                }
            }
        }

        assert_eq!(
            ui_cmds.len(),
            86,
            "expected exactly 86 IPC commands in ui/src/ipc.rs, found {}",
            ui_cmds.len()
        );

        let handler_section = host_lib
            .split("tauri::generate_handler![")
            .nth(1)
            .and_then(|s| s.split("])").next())
            .expect("generate_handler! block in lib.rs");

        for cmd in &ui_cmds {
            let expected_suffix = format!("::{cmd},");
            assert!(
                handler_section.contains(&expected_suffix),
                "IPC command `{cmd}` from ui/src/ipc.rs is missing from tauri::generate_handler!"
            );
        }
    }
}

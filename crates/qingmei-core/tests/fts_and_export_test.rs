use std::fs;
use std::path::PathBuf;

use serde_json::Value;
use qingmei_core::api::laws_recite::split_chapter_into_articles;
use qingmei_core::api::personal_bank::render_questions_export;
use qingmei_core::client::ApiEnvelope;
use qingmei_core::storage::QingMeiDatabase;
use qingmei_shared::{
    BusinessType, CatalogNode, ClientPreferences, ExportFormat, ExportQuestionsRequest, LawArticle,
    LawSearchQuery, OfflineDraftItem, QuestionItem, QuestionKind, QuestionOption, ReciteCardItem,
    SubQuestionItem, SyncState,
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

#[test]
fn fts5_chinese_multi_keyword_search_snippets_and_version_update() {
    let db = QingMeiDatabase::open_in_memory().expect("in-memory sqlite");

    // Parse real Constitution chapters from live_laws_detail.json into individual articles
    let env: ApiEnvelope<Vec<Value>> =
        serde_json::from_str(&read_fixture("live_laws_detail.json")).unwrap();
    let chapters = env.data.unwrap();

    let mut articles = Vec::new();
    for (idx, ch) in chapters.iter().enumerate() {
        let ch_id = ch["id"].to_string();
        let ch_title = ch["title"].as_str().unwrap_or("");
        let content = ch["content"].as_str().unwrap_or("");
        articles.extend(split_chapter_into_articles(
            &ch_id,
            "1081",
            "中华人民共和国宪法",
            ch_title,
            content,
            (idx as i32) * 1000,
        ));
    }

    // Add a second statute (Civil Code) to test cross-law search and `law_id` filtering
    articles.push(LawArticle {
        id: "civil-502".into(),
        law_id: "2001".into(),
        law_title: "中华人民共和国民法典".into(),
        chapter_title: Some("第三编 合同".into()),
        article_no: "第五百零二条".into(),
        title: None,
        content:
            "第五百零二条　依法成立的合同，自成立时生效，但是法律另有规定或者当事人另有约定的除外。"
                .into(),
        content_html: None,
        sort_order: 5000,
    });

    assert!(
        articles.len() >= 30,
        "expected >= 30 split articles from constitution + civil code, got {}",
        articles.len()
    );

    let indexed = db
        .replace_statutes("20261023182425", &articles)
        .expect("replace_statutes");
    assert_eq!(indexed, articles.len());

    let stats = db.cache_stats().unwrap();
    assert_eq!(stats.statute_version.as_deref(), Some("20261023182425"));
    assert_eq!(stats.statute_article_count, articles.len() as u64);

    // 1. Short 2-char Chinese keyword ("宪法")
    let hits = db
        .search_statutes(&LawSearchQuery {
            keywords: "宪法".into(),
            law_id: None,
            limit: 10,
            offset: 0,
        })
        .unwrap();
    assert!(!hits.is_empty());
    assert!(hits.iter().all(|h| h.law_id == "1081"));

    // 2. Multi-keyword space-separated Chinese query ("依法治国 社会主义") -> Article 5
    let hits_multi = db
        .search_statutes(&LawSearchQuery {
            keywords: "依法治国 社会主义".into(),
            law_id: None,
            limit: 10,
            offset: 0,
        })
        .unwrap();
    assert_eq!(hits_multi.len(), 1);
    assert_eq!(hits_multi[0].article_no, "第五条");
    assert!(hits_multi[0].snippet_html.contains("<mark>依法治国</mark>"));
    assert!(hits_multi[0].snippet_html.contains("<mark>社会主义</mark>"));
    assert_eq!(hits_multi[0].matched_terms.len(), 2);

    // 3. Multi-keyword with full-width Chinese space ("土地\u{3000}集体所有\u{3000}征收") -> Article 10
    let hits_fullwidth = db
        .search_statutes(&LawSearchQuery {
            keywords: "土地\u{3000}集体所有\u{3000}征收".into(),
            law_id: None,
            limit: 10,
            offset: 0,
        })
        .unwrap();
    assert_eq!(hits_fullwidth.len(), 1);
    assert_eq!(hits_fullwidth[0].article_no, "第十条");
    assert!(hits_fullwidth[0].snippet_html.contains("<mark>土地</mark>"));
    assert!(hits_fullwidth[0].snippet_html.contains("<mark>征收</mark>"));

    // 4. Exact phrase order check: "治国依法" must NOT match "依法治国"
    let hits_scrambled = db
        .search_statutes(&LawSearchQuery {
            keywords: "治国依法".into(),
            law_id: None,
            limit: 10,
            offset: 0,
        })
        .unwrap();
    assert!(hits_scrambled.is_empty());

    // 5. Cross-law filter (`law_id = Some("2001")`)
    let hits_civil = db
        .search_statutes(&LawSearchQuery {
            keywords: "合同 生效".into(),
            law_id: Some("2001".into()),
            limit: 10,
            offset: 0,
        })
        .unwrap();
    assert_eq!(hits_civil.len(), 1);
    assert_eq!(hits_civil[0].article_id, "civil-502");
    assert!(hits_civil[0].snippet_html.contains("<mark>合同</mark>"));

    let hits_wrong_law = db
        .search_statutes(&LawSearchQuery {
            keywords: "合同 生效".into(),
            law_id: Some("1081".into()),
            limit: 10,
            offset: 0,
        })
        .unwrap();
    assert!(hits_wrong_law.is_empty());

    // 6. Version update replaces old articles atomically
    let updated_articles = vec![LawArticle {
        id: "v2-art-1".into(),
        law_id: "3001".into(),
        law_title: "中华人民共和国刑法".into(),
        chapter_title: Some("第一章 任务和基本原则".into()),
        article_no: "第三条".into(),
        title: None,
        content: "第三条　法律明文规定为犯罪行为的，依照法律定罪处刑；法律没有明文规定为犯罪行为的，不得定罪处刑。".into(),
        content_html: None,
        sort_order: 1,
    }];
    let new_count = db
        .replace_statutes("20261230000000", &updated_articles)
        .unwrap();
    assert_eq!(new_count, 1);
    assert_eq!(
        db.get_statute_version().unwrap().as_deref(),
        Some("20261230000000")
    );
    // Old constitution hits are gone, new criminal law hits match
    assert!(db
        .search_statutes(&LawSearchQuery {
            keywords: "依法治国".into(),
            law_id: None,
            limit: 10,
            offset: 0,
        })
        .unwrap()
        .is_empty());
    let criminal_hits = db
        .search_statutes(&LawSearchQuery {
            keywords: "犯罪 定罪处刑".into(),
            law_id: None,
            limit: 10,
            offset: 0,
        })
        .unwrap();
    assert_eq!(criminal_hits.len(), 1);
    assert_eq!(criminal_hits[0].article_no, "第三条");
}

#[test]
fn offline_caches_and_clear_cache_preserve_preferences_and_drafts() {
    let db = QingMeiDatabase::open_in_memory().unwrap();

    // Save custom preferences & an unsynced draft
    let prefs = ClientPreferences {
        default_business_type: BusinessType::Fashuo,
        ..ClientPreferences::default()
    };
    db.save_preferences(&prefs).unwrap();

    db.upsert_offline_draft(&OfflineDraftItem {
        id: 0,
        paper_id: "p-1".into(),
        question_id: "q-1".into(),
        question_type: None,
        answer_payload: r#"{"answer":"A"}"#.into(),
        elapsed_ms: 500,
        is_final_submit: false,
        updated_at: 1000,
        sync_state: SyncState::Pending,
        retry_count: 0,
        last_error: None,
    })
    .unwrap();

    // Populate caches
    db.cache_catalog(
        "fakao-obj",
        &[CatalogNode {
            id: "1500".into(),
            name: "法理学".into(),
            total_count: 188,
            ..CatalogNode::default()
        }],
    )
    .unwrap();
    db.cache_question(&QuestionItem {
        id: "q-100".into(),
        stem_html: "<p>法的本质</p>".into(),
        ..QuestionItem::default()
    })
    .unwrap();
    db.cache_recite_cards(
        "subj-1",
        &[ReciteCardItem {
            id: "rc-1".into(),
            title: "罪刑法定原则".into(),
            ..ReciteCardItem::default()
        }],
    )
    .unwrap();

    assert_eq!(
        db.get_cached_catalog("fakao-obj").unwrap().unwrap().len(),
        1
    );
    assert_eq!(
        db.get_cached_question("q-100").unwrap().unwrap().id,
        "q-100"
    );
    assert_eq!(
        db.get_cached_recite_cards("subj-1").unwrap().unwrap().len(),
        1
    );
    assert_eq!(db.cache_stats().unwrap().cached_question_count, 1);

    // Clear cache
    let stats_after = db.clear_cache().unwrap();
    assert_eq!(stats_after.cached_question_count, 0);
    assert_eq!(stats_after.statute_article_count, 0);
    assert!(db.get_cached_catalog("fakao-obj").unwrap().is_none());

    // Preferences and unsynced drafts MUST remain intact!
    assert_eq!(
        db.get_preferences().unwrap().default_business_type,
        BusinessType::Fashuo
    );
    assert_eq!(db.list_pending_drafts().unwrap().len(), 1);
}

#[test]
fn pure_rust_markdown_and_printable_html_exporter() {
    let questions = vec![
        QuestionItem {
            id: "1876543210987654001".into(),
            question_no: Some("2025-FK-01".into()),
            kind: QuestionKind::SingleChoice,
            stem_html: "<p>关于法的本质，下列说法正确的是：</p>".into(),
            options: vec![
                QuestionOption {
                    key: "A".into(),
                    content_html: "<p>法是统治阶级意志的体现</p>".into(),
                },
                QuestionOption {
                    key: "B".into(),
                    content_html: "<p>法不受物质生活条件制约</p>".into(),
                },
            ],
            correct_answer: Some("A".into()),
            analysis_html: Some("<p>【解析】归根结底受社会物质生活条件决定。</p>".into()),
            year: Some("2025".into()),
            global_accuracy: Some(86.5),
            most_wrong_option: Some("B".into()),
            note_content: Some("重点记忆 <script>alert(1)</script> & 物质制约性".into()),
            ..QuestionItem::default()
        },
        QuestionItem {
            id: "1876543210987654002".into(),
            kind: QuestionKind::CaseAnalysis,
            stem_html: "<p>【案情】甲与乙签订房屋买卖合同……</p>".into(),
            sub_questions: vec![SubQuestionItem {
                id: "sub-1".into(),
                index: 1,
                prompt_html: "<p>合同是否有效？</p>".into(),
                reference_answer_html: Some("<p>有效。</p>".into()),
                analysis_html: Some("<p>依据民法典第502条。</p>".into()),
                ..SubQuestionItem::default()
            }],
            ..QuestionItem::default()
        },
    ];

    // Markdown export with analysis + notes
    let md_req = ExportQuestionsRequest {
        title: "法理学错题本".into(),
        question_ids: vec!["1876543210987654001".into(), "1876543210987654002".into()],
        include_analysis: true,
        include_notes: true,
        format: ExportFormat::Markdown,
    };
    let md_res = render_questions_export(&md_req, &questions);
    assert_eq!(md_res.exported_count, 2);
    assert_eq!(md_res.suggested_filename, "法理学错题本.md");
    assert!(md_res.content.contains("# 法理学错题本"));
    assert!(md_res.content.contains("**A.** 法是统治阶级意志的体现"));
    assert!(md_res.content.contains("### 解析"));
    assert!(md_res.content.contains("### 我的笔记"));
    assert!(md_res.content.contains("**小问 1**：合同是否有效？"));

    // HTML export with HTML escaping for untrusted note content + print CSS
    let html_req = ExportQuestionsRequest {
        title: "错题打印 <Test>".into(),
        question_ids: vec!["1876543210987654001".into()],
        include_analysis: true,
        include_notes: true,
        format: ExportFormat::Html,
    };
    let html_res = render_questions_export(&html_req, &questions[..1]);
    assert_eq!(html_res.exported_count, 1);
    assert!(html_res.suggested_filename.ends_with(".html"));
    assert!(html_res.content.contains("<!DOCTYPE html>"));
    assert!(html_res.content.contains("@media print"));
    assert!(html_res
        .content
        .contains("&lt;script&gt;alert(1)&lt;/script&gt;"));
    assert!(!html_res.content.contains("<script>alert(1)</script>"));

    // Exclude analysis & notes
    let minimal_req = ExportQuestionsRequest {
        title: "纯刷题版".into(),
        question_ids: vec!["1876543210987654001".into()],
        include_analysis: false,
        include_notes: false,
        format: ExportFormat::Markdown,
    };
    let minimal_res = render_questions_export(&minimal_req, &questions[..1]);
    assert!(!minimal_res.content.contains("### 解析"));
    assert!(!minimal_res.content.contains("### 我的笔记"));
}

#[test]
fn printable_html_export_sanitizes_xss_in_all_rich_text_fields() {
    let malicious = vec![QuestionItem {
        id: "xss-1".into(),
        kind: QuestionKind::CaseAnalysis,
        material_html: Some(
            r#"<p>案情</p><script>alert('mat')</script><svg onload="alert(1)"><a href="javascript:alert(2)">x</a></svg>"#.into(),
        ),
        stem_html: r#"<p onclick="alert('stem')">题干<scr<script>ipt>alert(3)</script></p>"#.into(),
        options: vec![QuestionOption {
            key: "A".into(),
            content_html: r#"<img src="data:text/html,<script>alert(4)</script>" onerror="alert(5)" /><span>安全选项</span>"#.into(),
        }],
        sub_questions: vec![SubQuestionItem {
            id: "sub-1".into(),
            index: 1,
            prompt_html: r#"<iframe src="https://evil.test"></iframe><p>小问题干</p>"#.into(),
            reference_answer_html: Some(r#"<form action="/x"><input /></form><strong>参考答案</strong>"#.into()),
            analysis_html: Some(r#"<a href="vbscript:evil()">链接</a><em>解析</em>"#.into()),
            ..SubQuestionItem::default()
        }],
        analysis_html: Some(r#"<style>body{display:none}</style><p>总解析</p>"#.into()),
        ..QuestionItem::default()
    }];

    let req = ExportQuestionsRequest {
        title: "XSS 防护导出".into(),
        question_ids: vec!["xss-1".into()],
        include_analysis: true,
        include_notes: false,
        format: ExportFormat::Html,
    };
    let out = render_questions_export(&req, &malicious).content;
    let body = out.split("<body>").nth(1).unwrap_or(&out);
    let lower = body.to_ascii_lowercase();

    for forbidden in [
        "<script",
        "<iframe",
        "<svg",
        "<form",
        "<input",
        "<style",
        "onclick=",
        "onerror=",
        "onload=",
        "javascript:",
        "vbscript:",
        "data:text/html",
    ] {
        assert!(
            !lower.contains(forbidden),
            "HTML export body must not contain `{forbidden}`: {body}"
        );
    }
    assert!(body.contains("案情"));
    assert!(body.contains("题干"));
    assert!(body.contains("安全选项"));
    assert!(body.contains("小问题干"));
    assert!(body.contains("<strong>参考答案</strong>"));
    assert!(body.contains("<em>解析</em>"));
    assert!(body.contains("总解析"));
}

#[test]
fn replace_statutes_deduplicates_duplicate_article_ids_in_fts() {
    let db = QingMeiDatabase::open_in_memory().unwrap();
    let articles = vec![
        LawArticle {
            id: "dup-1".into(),
            law_id: "100".into(),
            law_title: "测试法".into(),
            chapter_title: Some("第一章".into()),
            article_no: "第一条".into(),
            title: None,
            content: "旧版本正当防卫内容".into(),
            content_html: None,
            sort_order: 1,
        },
        LawArticle {
            id: "dup-1".into(),
            law_id: "100".into(),
            law_title: "测试法".into(),
            chapter_title: Some("第一章".into()),
            article_no: "第一条".into(),
            title: None,
            content: "新版本正当防卫内容".into(),
            content_html: None,
            sort_order: 1,
        },
    ];
    let inserted = db.replace_statutes("v-dedup", &articles).unwrap();
    assert_eq!(inserted, 1);

    let hits = db
        .search_statutes(&LawSearchQuery {
            keywords: "正当防卫".into(),
            law_id: None,
            limit: 10,
            offset: 0,
        })
        .unwrap();
    assert_eq!(hits.len(), 1);
    assert!(hits[0].snippet_html.contains("新版本"));
}

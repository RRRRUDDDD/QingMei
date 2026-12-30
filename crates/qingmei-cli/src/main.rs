use std::path::PathBuf;
use std::sync::Arc;
use std::time::Duration;

use clap::{Args, Parser, Subcommand};
use qrcode::render::unicode;
use qrcode::QrCode;
use serde::Deserialize;
use qingmei_core::signer::sign_request_deterministic;
use qingmei_core::{FileSessionStore, QingMeiClient, QingMeiError};
use qingmei_shared::{BusinessType, QrLoginPollStatus};

#[derive(Debug, Parser)]
#[command(
    name = "qingmei-cli",
    version,
    about = "Read-only protocol smoke tester and native login CLI for Zhuma"
)]
struct Cli {
    /// Custom path to store local session credentials JSON.
    #[arg(long, global = true)]
    session: Option<PathBuf>,

    #[command(subcommand)]
    command: Commands,
}

#[derive(Debug, Subcommand)]
enum Commands {
    /// Authenticate natively via Zhonghe App QR scan or Phone + SMS.
    Login(LoginArgs),
    /// Execute strictly read-only smoke checks against live Zhuma endpoints.
    Smoke(SmokeArgs),
    /// Verify `accept-s` request signing algorithm against protocol test vectors.
    SignVerify,
}

#[derive(Debug, Args)]
struct LoginArgs {
    /// Sign in using Zhonghe App QR scan (zero CAPTCHA, recommended).
    #[arg(long, conflicts_with = "sms")]
    qr: bool,

    /// Sign in using phone number + SMS verification code.
    #[arg(long, conflicts_with = "qr")]
    sms: bool,

    /// 11-digit mainland China phone number (for `--sms`).
    #[arg(long)]
    phone: Option<String>,

    /// Official Aliyun Captcha 2.0 `captchaVerifyParam` obtained manually (for `--sms`).
    #[arg(long)]
    captcha_param: Option<String>,

    /// SMS verification code already received (for `--sms`).
    #[arg(long)]
    code: Option<String>,
}

#[derive(Debug, Args)]
struct SmokeArgs {
    /// Only probe public unauthenticated read-only endpoints (zero credentials required).
    #[arg(long)]
    public_only: bool,
}

fn default_session_path() -> PathBuf {
    dirs::config_dir()
        .unwrap_or_else(|| PathBuf::from("."))
        .join("qingmei")
        .join("session.json")
}

#[tokio::main]
async fn main() {
    tracing_subscriber::fmt()
        .with_env_filter(
            tracing_subscriber::EnvFilter::try_from_default_env()
                .unwrap_or_else(|_| tracing_subscriber::EnvFilter::new("warn")),
        )
        .init();

    let cli = Cli::parse();
    let session_path = cli.session.unwrap_or_else(default_session_path);
    let store = Arc::new(FileSessionStore::new(session_path));

    let exit_code = match run(cli.command, store).await {
        Ok(()) => 0,
        Err(err) => {
            eprintln!("error: {err}");
            1
        }
    };
    if exit_code != 0 {
        std::process::exit(exit_code);
    }
}

async fn run(command: Commands, store: Arc<FileSessionStore>) -> Result<(), QingMeiError> {
    match command {
        Commands::SignVerify => run_sign_verify(),
        Commands::Login(args) => run_login(args, store).await,
        Commands::Smoke(args) => run_smoke(args, store).await,
    }
}

fn run_sign_verify() -> Result<(), QingMeiError> {
    #[derive(Deserialize)]
    #[serde(rename_all = "camelCase")]
    struct VectorFile {
        vectors: Vec<Vector>,
    }

    #[derive(Deserialize)]
    #[serde(rename_all = "camelCase")]
    struct Vector {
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

    let raw = include_str!("../../../docs/fixtures/synthetic_sign_test_vectors.json");
    let set: VectorFile = serde_json::from_str(raw)?;
    let mut passed = 0usize;

    for v in &set.vectors {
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
        )?;
        let ok = meta.body_sha256_hex == v.expected_body_sha256_hex
            && meta.canonical_query == v.expected_canonical_query
            && meta.canonical_string == v.expected_canonical_string
            && meta.accept_s == v.expected_accept_s;
        if !ok {
            return Err(QingMeiError::Sign(format!(
                "vector `{}` failed: got accept-s=`{}`, expected `{}`",
                v.name, meta.accept_s, v.expected_accept_s
            )));
        }
        passed += 1;
        println!("[PASS] {} -> accept-s={}", v.name, meta.accept_s);
    }

    println!(
        "All {passed}/{} signing test vectors verified 100% byte-for-byte.",
        set.vectors.len()
    );
    Ok(())
}

async fn run_login(args: LoginArgs, store: Arc<FileSessionStore>) -> Result<(), QingMeiError> {
    let client = QingMeiClient::new(store.clone())?;

    if args.sms {
        let phone = args.phone.ok_or_else(|| {
            QingMeiError::InvalidInput("provide --phone <11-digit mobile> for SMS login".into())
        })?;

        if let Some(code) = args.code {
            let res = client.login_sms(&phone, &code).await?;
            println!(
                "SMS login succeeded! Session saved to {}",
                store.path().display()
            );
            if let Some(sess) = res.session {
                println!(
                    "User: {:?} (business_type={})",
                    sess.nickname,
                    sess.business_type.display_name()
                );
            }
            return Ok(());
        }

        match client.send_sms(&phone, args.captcha_param.as_deref()).await {
            Ok(res) if res.risk_control_required => {
                println!(
                    "Risk control required: region={:?} sceneId={:?} prefix={:?}",
                    res.captcha_region, res.captcha_scene_id, res.captcha_prefix
                );
                println!("Complete the official Aliyun Captcha in the app UI (or pass --captcha-param) and retry.");
                Ok(())
            }
            Ok(res) => {
                println!(
                    "SMS code request status: success={} msg={:?}",
                    res.success, res.message
                );
                println!(
                    "Re-run with `--sms --phone <phone> --code <4-digit-code>` to finish login."
                );
                Ok(())
            }
            Err(QingMeiError::RiskControlRequired(challenge)) => {
                println!(
                    "Official human verification required: {}",
                    challenge.message
                );
                println!(
                    "Aliyun Captcha 2.0: region={}, sceneId={}, prefix={}",
                    challenge.captcha_region, challenge.captcha_scene_id, challenge.captcha_prefix
                );
                if let Some(url) = challenge.captcha_url {
                    println!("Official SDK: {url}");
                }
                println!(
                    "Tip: use `qingmei-cli login --qr` for zero-CAPTCHA Zhonghe App QR scan login."
                );
                Ok(())
            }
            Err(other) => Err(other),
        }
    } else {
        // Default to QR scan login (`--qr` or no flag)
        let qr = client.fetch_qr();
        println!(
            "Scan this QR code with the official Zhonghe / Zhuma App (valid {}s):",
            qr.expires_in_secs
        );
        if let Ok(code) = QrCode::new(qr.qr_content.as_bytes()) {
            let rendered = code
                .render::<unicode::Dense1x2>()
                .dark_color(unicode::Dense1x2::Light)
                .light_color(unicode::Dense1x2::Dark)
                .build();
            println!("{rendered}");
        }
        println!("QR URL: {}", qr.qr_content);

        let deadline = tokio::time::Instant::now() + Duration::from_secs(qr.expires_in_secs);
        while tokio::time::Instant::now() < deadline {
            let poll = client.poll_qr_login(&qr.qr_key).await?;
            match poll.status {
                QrLoginPollStatus::Confirmed => {
                    println!(
                        "QR login confirmed! Credentials saved to {}",
                        store.path().display()
                    );
                    if let Some(sess) = poll.session {
                        println!(
                            "Signed in as {:?} (business={})",
                            sess.nickname,
                            sess.business_type.display_name()
                        );
                    }
                    return Ok(());
                }
                QrLoginPollStatus::Waiting | QrLoginPollStatus::Scanned => {
                    tokio::time::sleep(Duration::from_millis(1500)).await;
                }
                QrLoginPollStatus::Expired | QrLoginPollStatus::Cancelled => {
                    return Err(QingMeiError::SessionExpired(
                        "QR code expired or cancelled".into(),
                    ));
                }
            }
        }
        Err(QingMeiError::SessionExpired(
            "QR login timed out after 120 seconds".into(),
        ))
    }
}

async fn run_smoke(args: SmokeArgs, store: Arc<FileSessionStore>) -> Result<(), QingMeiError> {
    let client = QingMeiClient::new(store.clone())?;

    println!("Running strictly READ-ONLY Zhuma protocol smoke checks...");

    // 1. Main API: isGrey
    let grey = client.session().is_grey().await?;
    println!("[OK] MAIN GET  /api/office/userLogin/isGrey -> {grey}");

    // 2. Main API: lawVersion
    let law_ver = client.laws_recite().law_version().await?;
    println!(
        "[OK] MAIN GET  /api/office/laws/lawVersion -> version={}",
        law_ver.version
    );

    // 3. CDN API: getNavbarExpressV2 (Fakao 104 & Fashuo 90)
    let fk_nav = client.session().navbar_express(BusinessType::Fakao).await?;
    println!(
        "[OK] CDN  GET  /api/office/p3/module/show/getNavbarExpressV2 (Fakao 104) -> title={:?}, days={:?}, shortcuts={}",
        fk_nav.title,
        fk_nav.countdown_days,
        fk_nav.shortcuts.len()
    );
    let fs_nav = client
        .session()
        .navbar_express(BusinessType::Fashuo)
        .await?;
    println!(
        "[OK] CDN  GET  /api/office/p3/module/show/getNavbarExpressV2 (Fashuo 90) -> title={:?}, shortcuts={}",
        fs_nav.title,
        fs_nav.shortcuts.len()
    );

    // 4. Main API: questionTypeV2 (Fakao 104 & Fashuo 90)
    let fk_lobby = client.question_bank().lobby(BusinessType::Fakao).await?;
    println!(
        "[OK] MAIN GET  /api/p3/question/list/questionTypeV2 (Fakao 104) -> {} subjects",
        fk_lobby.subjects.len()
    );
    let fs_lobby = client.question_bank().lobby(BusinessType::Fashuo).await?;
    println!(
        "[OK] MAIN GET  /api/p3/question/list/questionTypeV2 (Fashuo 90) -> {} subjects",
        fs_lobby.subjects.len()
    );

    // 5. Main API: experience category tabs & list
    let exp_tabs = client.quiz_news().experience_categories().await?;
    let exp_posts = client.quiz_news().experience_posts(None, 1, 3).await?;
    println!(
        "[OK] MAIN GET/POST /api/experience/* -> {} categories, total_posts={}, fetched={}",
        exp_tabs.len(),
        exp_posts.total,
        exp_posts.records.len()
    );

    // 6. Main API: public open courses
    let open_courses = client
        .courses()
        .open_courses(&qingmei_shared::OpenCourseQuery {
            business_type: BusinessType::Fakao,
            category_id: None,
            teacher_id: None,
            page_num: 1,
            page_size: 5,
        })
        .await?;
    println!(
        "[OK] MAIN POST /api/office/school/emall/listProductOpenClass -> total={}, fetched={}",
        open_courses.total,
        open_courses.records.len()
    );

    // 7. CDN API: electronic statutes tree
    let law_tree = client.laws_recite().fetch_law_tree().await?;
    println!(
        "[OK] CDN  GET  /api/laws/listV2 -> {} top-level statute categories",
        law_tree.len()
    );

    // 8. Main API: pcNews categories, list, hot news, hot tags
    let news_cats = client
        .quiz_news()
        .news_categories(BusinessType::Fakao)
        .await?;
    let news_page = client
        .quiz_news()
        .news_list(BusinessType::Fakao, None, None, 1, 5)
        .await?;
    let hot_news = client.quiz_news().hot_news(BusinessType::Fakao).await?;
    let hot_tags = client.quiz_news().hot_tags(BusinessType::Fakao).await?;
    println!(
        "[OK] MAIN POST /api/pcNews/* (Fakao 104) -> categories={}, total_news={}, fetched={}, hot_news={}, hot_tags={}",
        news_cats.len(),
        news_page.total,
        news_page.records.len(),
        hot_news.len(),
        hot_tags.len()
    );

    if !args.public_only {
        if let Ok(Some(_)) = client.session_store().load() {
            let info = client.session().check_session().await?;
            let biz = client.session().current_business_type().await?;
            println!(
                "[OK] AUTH GET  session valid -> user={:?}, active_business={}",
                info.nickname,
                biz.display_name()
            );
        } else {
            println!("[SKIP] No local session stored; skipped authenticated read-only probes.");
        }
    }

    println!("All read-only smoke checks passed!");
    Ok(())
}

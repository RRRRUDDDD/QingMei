//! Authentication page:
//! 1. Zhonghe App QR Scan Login (120s TTL countdown, 2s polling via `gloo_timers`, `30028` pending -> scanned -> logged in)
//! 2. Phone + SMS Login (with official Aliyun Captcha 2.0 manual verification prompt on `RiskControlRequired`, zero CAPTCHA bypass)

use gloo_timers::future::TimeoutFuture;
use leptos::prelude::*;
use leptos::task::spawn_local;
use leptos_router::components::A;
use leptos_router::hooks::use_navigate;
use qingmei_shared::QrLoginPollStatus;

use crate::components::common::QrDisplay;
use crate::ipc;
use crate::state::AppContext;

#[derive(Clone, Copy, PartialEq, Eq)]
enum LoginTab {
    Qr,
    Sms,
}

#[derive(Clone, Default)]
struct RiskControlPrompt {
    region: Option<String>,
    scene_id: Option<String>,
    prefix: Option<String>,
    captcha_url: Option<String>,
    app_id: Option<String>,
    message: String,
}

#[component]
pub fn LoginPage() -> impl IntoView {
    let ctx = expect_context::<AppContext>();
    let navigate = use_navigate();

    let active_tab = RwSignal::new(LoginTab::Qr);

    // QR login state
    let qr_content = RwSignal::new(String::new());
    let qr_key_sig = RwSignal::new(Option::<String>::None);
    let qr_status = RwSignal::new("正在获取登录二维码...".to_string());
    let qr_countdown = RwSignal::new(0u64);
    let qr_expired = RwSignal::new(false);
    let qr_loading = RwSignal::new(false);
    let qr_epoch = RwSignal::new(0u64);
    let poll_epoch = RwSignal::new(0u64);

    // SMS login state
    let mobile = RwSignal::new(String::new());
    let sms_code = RwSignal::new(String::new());
    let captcha_ticket = RwSignal::new(String::new());
    let sms_cooldown = RwSignal::new(0u32);
    let sms_sending = RwSignal::new(false);
    let sms_submitting = RwSignal::new(false);
    let sms_error = RwSignal::new(Option::<String>::None);
    let sms_info = RwSignal::new(Option::<String>::None);
    let risk_prompt = RwSignal::new(Option::<RiskControlPrompt>::None);

    let nav_poll = navigate.clone();
    let start_qr_poll = Callback::new(move |()| {
        let Some(qr_key) = qr_key_sig.try_get_untracked().flatten() else {
            return;
        };
        if qr_expired.try_get_untracked() != Some(false)
            || active_tab.try_get_untracked() != Some(LoginTab::Qr)
        {
            return;
        }
        let expected_qr_epoch = qr_epoch.try_get_untracked().unwrap_or(0);
        let my_poll_epoch = poll_epoch
            .try_get_untracked()
            .unwrap_or(0)
            .wrapping_add(1);
        let _ = poll_epoch.try_set(my_poll_epoch);
        let nav = nav_poll.clone();

        spawn_local(async move {
            while qr_epoch.try_get_untracked() == Some(expected_qr_epoch)
                && poll_epoch.try_get_untracked() == Some(my_poll_epoch)
                && qr_expired.try_get_untracked() == Some(false)
                && active_tab.try_get_untracked() == Some(LoginTab::Qr)
            {
                TimeoutFuture::new(2000).await;
                if qr_epoch.try_get_untracked() != Some(expected_qr_epoch)
                    || poll_epoch.try_get_untracked() != Some(my_poll_epoch)
                    || qr_expired.try_get_untracked() != Some(false)
                    || active_tab.try_get_untracked() != Some(LoginTab::Qr)
                {
                    break;
                }
                match ipc::auth_poll_qr(qr_key.clone()).await {
                    Ok(res) => {
                        if qr_epoch.try_get_untracked() != Some(expected_qr_epoch)
                            || poll_epoch.try_get_untracked() != Some(my_poll_epoch)
                        {
                            break;
                        }
                        match res.status {
                            QrLoginPollStatus::Waiting => {
                                let code_hint = res
                                    .raw_code
                                    .as_deref()
                                    .map(|c| format!(" (状态码 {c})"))
                                    .unwrap_or_default();
                                let _ = qr_status
                                    .try_set(format!("等待众合 App 扫码{code_hint}"));
                            }
                            QrLoginPollStatus::Scanned => {
                                let _ = qr_status.try_set(
                                    "已扫码，请在众合 App 中点击确认登录".to_string(),
                                );
                            }
                            QrLoginPollStatus::Confirmed => {
                                let _ = qr_status
                                    .try_set("登录成功，正在进入工作台...".to_string());
                                if let Some(session) = res.session {
                                    let _ = ctx
                                        .business_type
                                        .try_set(session.business_type);
                                    let _ = ctx.auth.try_set(Some(session));
                                } else if let Ok(status) = ipc::auth_status().await {
                                    let _ =
                                        ctx.business_type.try_set(status.business_type);
                                    let _ = ctx.auth.try_set(Some(status));
                                }
                                ctx.notify("众合 App 扫码登录成功");
                                nav("/", Default::default());
                                break;
                            }
                            QrLoginPollStatus::Expired => {
                                let _ = qr_expired.try_set(true);
                                let _ = qr_countdown.try_set(0);
                                let _ = qr_status
                                    .try_set("二维码已过期，请刷新重试".to_string());
                                break;
                            }
                            QrLoginPollStatus::Cancelled => {
                                let _ = qr_expired.try_set(true);
                                let _ = qr_status.try_set(
                                    "您已在手机端取消登录，请刷新重试".to_string(),
                                );
                                break;
                            }
                        }
                    }
                    Err(err) => {
                        if qr_epoch.try_get_untracked() != Some(expected_qr_epoch)
                            || poll_epoch.try_get_untracked() != Some(my_poll_epoch)
                        {
                            break;
                        }
                        let _ = qr_status
                            .try_set(format!("轮询状态暂不可用：{}", err.message));
                    }
                }
            }
        });
    });

    let start_qr_flow = Callback::new(move |()| {
        let next_epoch = qr_epoch.get_untracked().wrapping_add(1);
        qr_epoch.set(next_epoch);
        let _ = poll_epoch.try_update(|e| *e = e.wrapping_add(1));
        qr_loading.set(true);
        qr_expired.set(false);
        qr_content.set(String::new());
        qr_key_sig.set(None);
        qr_status.set("正在获取众合 App 扫码登录二维码...".to_string());

        spawn_local(async move {
            match ipc::auth_fetch_qr().await {
                Ok(payload) => {
                    if qr_epoch.try_get_untracked() != Some(next_epoch) {
                        return;
                    }
                    let ttl = if payload.expires_in_secs == 0 {
                        120
                    } else {
                        payload.expires_in_secs
                    };
                    let _ = qr_content.try_set(payload.qr_content);
                    let _ = qr_key_sig.try_set(Some(payload.qr_key));
                    let _ = qr_countdown.try_set(ttl);
                    let _ =
                        qr_status.try_set("请使用「众合教育 / 竹马 App」扫一扫登录".to_string());
                    let _ = qr_loading.try_set(false);

                    // 1-second TTL countdown loop
                    let countdown_epoch = next_epoch;
                    spawn_local(async move {
                        while qr_epoch.try_get_untracked() == Some(countdown_epoch) {
                            TimeoutFuture::new(1000).await;
                            if qr_epoch.try_get_untracked() != Some(countdown_epoch) {
                                break;
                            }
                            let Some(cur) = qr_countdown.try_get_untracked() else {
                                break;
                            };
                            if cur <= 1 {
                                let _ = qr_countdown.try_set(0);
                                let _ = qr_expired.try_set(true);
                                let _ = qr_status.try_set("二维码已过期，请点击刷新".to_string());
                                break;
                            }
                            let _ = qr_countdown.try_set(cur - 1);
                        }
                    });

                    // Start 2-second QR poll loop
                    start_qr_poll.run(());
                }
                Err(err) => {
                    if qr_epoch.try_get_untracked() != Some(next_epoch) {
                        return;
                    }
                    let _ = qr_loading.try_set(false);
                    let _ = qr_expired.try_set(true);
                    let _ = qr_status.try_set(format!("获取二维码失败：{}", err.message));
                }
            }
        });
    });

    // Start QR login automatically when entering the page on the QR tab.
    let initialized = RwSignal::new(false);
    Effect::new(move |_| {
        if !initialized.get_untracked() {
            initialized.set(true);
            start_qr_flow.run(());
        }
    });

    on_cleanup(move || {
        let _ = qr_epoch.try_update(|e| *e = e.wrapping_add(1));
        let _ = poll_epoch.try_update(|e| *e = e.wrapping_add(1));
    });

    let on_send_sms = move |_| {
        let phone = mobile.get_untracked().trim().to_string();
        if phone.len() < 11 {
            sms_error.set(Some("请输入有效的 11 位中国大陆手机号".to_string()));
            return;
        }
        sms_error.set(None);
        sms_info.set(None);
        sms_sending.set(true);

        let verify_param = {
            let t = captcha_ticket.get_untracked().trim().to_string();
            if t.is_empty() {
                None
            } else {
                Some(t)
            }
        };

        spawn_local(async move {
            match ipc::auth_send_sms(phone, verify_param).await {
                Ok(res) => {
                    if res.risk_control_required {
                        let _ = risk_prompt.try_set(Some(RiskControlPrompt {
                            region: res.captcha_region,
                            scene_id: res.captcha_scene_id,
                            prefix: res.captcha_prefix,
                            captcha_url: res.captcha_url,
                            app_id: res.captcha_app_id,
                            message: res.message.unwrap_or_else(|| {
                                "服务端风控触发阿里云 Captcha 2.0 人工安全校验，请按官方流程完成验证，或直接使用免验证码的「众合 App 扫码登录」。".to_string()
                            }),
                        }));
                    } else if res.success {
                        let _ = risk_prompt.try_set(None);
                        let _ =
                            sms_info
                                .try_set(Some(res.message.unwrap_or_else(|| {
                                    "短信验证码已发送，请注意查收".to_string()
                                })));
                        let _ = sms_cooldown.try_set(60);
                        spawn_local(async move {
                            while sms_cooldown.try_get_untracked().is_some_and(|cd| cd > 0) {
                                TimeoutFuture::new(1000).await;
                                if sms_cooldown
                                    .try_update(|c| *c = c.saturating_sub(1))
                                    .is_none()
                                {
                                    break;
                                }
                            }
                        });
                    } else {
                        let _ = sms_error.try_set(Some(
                            res.message
                                .unwrap_or_else(|| "发送验证码失败，请稍后重试".to_string()),
                        ));
                    }
                }
                Err(err) => {
                    if err.risk_control_required {
                        let _ = risk_prompt.try_set(Some(RiskControlPrompt {
                            region: err.captcha_region,
                            scene_id: err.captcha_scene_id,
                            prefix: err.captcha_prefix,
                            captcha_url: err.captcha_url,
                            app_id: None,
                            message: err.message,
                        }));
                    } else {
                        let _ = sms_error.try_set(Some(format!("发送失败：{}", err.message)));
                    }
                }
            }
            let _ = sms_sending.try_set(false);
        });
    };

    let nav_sms = navigate.clone();
    let on_submit_sms = Callback::new(move |ev: leptos::ev::SubmitEvent| {
        ev.prevent_default();
        let phone = mobile.get_untracked().trim().to_string();
        let code = sms_code.get_untracked().trim().to_string();
        if phone.len() < 11 || code.len() < 4 {
            sms_error.set(Some("请填写完整的手机号与短信验证码".to_string()));
            return;
        }
        sms_error.set(None);
        sms_submitting.set(true);
        let nav = nav_sms.clone();
        spawn_local(async move {
            match ipc::auth_login_sms(phone, code).await {
                Ok(res) if res.success => {
                    if let Some(session) = res.session {
                        let _ = ctx.business_type.try_set(session.business_type);
                        let _ = ctx.auth.try_set(Some(session));
                    } else if let Ok(status) = ipc::auth_status().await {
                        let _ = ctx.business_type.try_set(status.business_type);
                        let _ = ctx.auth.try_set(Some(status));
                    }
                    ctx.notify("短信验证码登录成功");
                    nav("/", Default::default());
                }
                Ok(res) => {
                    let _ = sms_error.try_set(Some(
                        res.message
                            .unwrap_or_else(|| "验证码无效或已过期".to_string()),
                    ));
                }
                Err(err) => {
                    let _ = sms_error.try_set(Some(format!("登录失败：{}", err.message)));
                }
            }
            let _ = sms_submitting.try_set(false);
        });
    });

    view! {
        <div class="qingmei-login-shell">
            <div class="qingmei-login-card qingmei-stack">
                <div class="qingmei-login-header">
                    <div class="qingmei-login-brand">
                        <span class="qingmei-brand-mark">"梅"</span>
                        <div class="qingmei-login-brand-text">
                            <div class="qingmei-login-title">"QingMei 青梅"</div>
                            <div class="qingmei-login-subtitle">
                                "竹马纯净学习端 · 法考/法硕零商城备考工作台"
                            </div>
                        </div>
                    </div>
                    <A href="/" attr:class="qingmei-btn qingmei-btn--sm qingmei-btn--ghost qingmei-login-skip">"暂不登录"</A>
                </div>

                <div class="qingmei-tabs qingmei-login-tabs" role="tablist">
                    <button
                        type="button"
                        role="tab"
                        class=move || if active_tab.get() == LoginTab::Qr { "qingmei-tab qingmei-tab--active" } else { "qingmei-tab" }
                        on:click=move |_| {
                            active_tab.set(LoginTab::Qr);
                            if qr_expired.get_untracked()
                                || qr_content.get_untracked().is_empty()
                                || qr_key_sig.get_untracked().is_none()
                            {
                                start_qr_flow.run(());
                            } else {
                                start_qr_poll.run(());
                            }
                        }
                    >
                        "众合 App 扫码登录（推荐）"
                    </button>
                    <button
                        type="button"
                        role="tab"
                        class=move || if active_tab.get() == LoginTab::Sms { "qingmei-tab qingmei-tab--active" } else { "qingmei-tab" }
                        on:click=move |_| active_tab.set(LoginTab::Sms)
                    >
                        "手机号短信登录"
                    </button>
                </div>

                <Show when=move || active_tab.get() == LoginTab::Qr>
                    <div class="qingmei-stack">
                        <QrDisplay
                            content=qr_content
                            countdown_secs=qr_countdown
                            status_text=qr_status
                        />
                        <div class="qingmei-row-between">
                            <span style="font-size:12.5px;color:var(--text-secondary);">
                                "扫码免图形验证码，自动加密持久化本地会话。"
                            </span>
                            <button
                                type="button"
                                class="qingmei-btn qingmei-btn--sm qingmei-btn--soft"
                                disabled=move || qr_loading.get()
                                on:click=move |_| start_qr_flow.run(())
                            >
                                {move || if qr_loading.get() { "刷新中..." } else { "刷新二维码" }}
                            </button>
                        </div>
                    </div>
                </Show>

                <Show when=move || active_tab.get() == LoginTab::Sms>
                    <form class="qingmei-stack" on:submit=move |ev| on_submit_sms.run(ev)>
                        <div class="qingmei-field">
                            <label class="qingmei-field-label" for="login-mobile">"手机号"</label>
                            <input
                                id="login-mobile"
                                type="tel"
                                class="qingmei-input"
                                maxlength="11"
                                placeholder="请输入 11 位手机号"
                                prop:value=move || mobile.get()
                                on:input=move |ev| mobile.set(event_target_value(&ev))
                            />
                        </div>

                        <div class="qingmei-field">
                            <label class="qingmei-field-label" for="login-sms">"短信验证码"</label>
                            <div class="qingmei-row" style="flex-wrap:nowrap;">
                                <input
                                    id="login-sms"
                                    type="text"
                                    class="qingmei-input"
                                    maxlength="8"
                                    placeholder="请输入验证码"
                                    prop:value=move || sms_code.get()
                                    on:input=move |ev| sms_code.set(event_target_value(&ev))
                                />
                                <button
                                    type="button"
                                    class="qingmei-btn qingmei-btn--soft"
                                    style="white-space:nowrap;"
                                    disabled=move || { sms_sending.get() || sms_cooldown.get() > 0 }
                                    on:click=on_send_sms
                                >
                                    {move || {
                                        let cd = sms_cooldown.get();
                                        if sms_sending.get() {
                                            "发送中...".to_string()
                                        } else if cd > 0 {
                                            format!("{cd}s 后重发")
                                        } else {
                                            "获取验证码".to_string()
                                        }
                                    }}
                                </button>
                            </div>
                        </div>

                        // Official Aliyun Captcha 2.0 manual verification notice (zero CAPTCHA bypass)
                        <Show when=move || risk_prompt.get().is_some()>
                            {move || {
                                let p = risk_prompt.get().unwrap_or_default();
                                view! {
                                    <div class="qingmei-alert qingmei-alert--warning qingmei-stack" style="gap:8px;">
                                        <strong>"需要官方安全人机校验（Aliyun Captcha 2.0）"</strong>
                                        <p style="margin:0;">{p.message}</p>
                                        <div style="font-size:12px;color:var(--text-secondary);">
                                            {p.region.map(|r| view! { <div>"校验区域 (Region)：" {r}</div> })}
                                            {p.scene_id.map(|s| view! { <div>"场景标识 (SceneId)：" {s}</div> })}
                                            {p.prefix.map(|x| view! { <div>"接入前缀 (Prefix)：" {x}</div> })}
                                            {p.app_id.map(|a| view! { <div>"应用 ID：" {a}</div> })}
                                        </div>
                                        {p.captcha_url.filter(|u| crate::utils::is_safe_https_url(u)).map(|url| {
                                            view! {
                                                <a
                                                    href=url.clone()
                                                    target="_blank"
                                                    rel="noopener noreferrer"
                                                    class="qingmei-btn qingmei-btn--sm"
                                                >
                                                    "在浏览器打开官方验证页"
                                                </a>
                                            }
                                        })}
                                        <div class="qingmei-field">
                                            <label class="qingmei-field-label">"官方人工验证回执参数（可选）"</label>
                                            <input
                                                type="text"
                                                class="qingmei-input"
                                                placeholder="完成官方人工验证后粘贴 captchaVerifyParam 并重新点击获取验证码"
                                                prop:value=move || captcha_ticket.get()
                                                on:input=move |ev| captcha_ticket.set(event_target_value(&ev))
                                            />
                                        </div>
                                        <div class="qingmei-row">
                                            <button
                                                type="button"
                                                class="qingmei-btn qingmei-btn--sm qingmei-btn--primary"
                                                on:click=move |_| {
                                                    active_tab.set(LoginTab::Qr);
                                                    start_qr_flow.run(());
                                                }
                                            >
                                                "改用众合 App 扫码登录（免校验）"
                                            </button>
                                        </div>
                                    </div>
                                }
                            }}
                        </Show>

                        <Show when=move || sms_info.get().is_some()>
                            <div class="qingmei-alert qingmei-alert--success">
                                {move || sms_info.get().unwrap_or_default()}
                            </div>
                        </Show>

                        <Show when=move || sms_error.get().is_some()>
                            <div class="qingmei-alert qingmei-alert--danger">
                                {move || sms_error.get().unwrap_or_default()}
                            </div>
                        </Show>

                        <button
                            type="submit"
                            class="qingmei-btn qingmei-btn--primary"
                            disabled=move || sms_submitting.get()
                        >
                            {move || if sms_submitting.get() { "正在登录..." } else { "登录 QingMei 青梅" }}
                        </button>
                    </form>
                </Show>
            </div>
        </div>
    }
}

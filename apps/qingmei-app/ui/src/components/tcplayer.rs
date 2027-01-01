//! Official Tencent Cloud TCPlayer Leptos host component (owned by Worker D).
//!
//! Bridges purely to `window.QingMeiTcPlayer` in `public/tcplayer-bridge.js` using
//! `wasm-bindgen` so official Tencent VOD DRM, `v_cube.license`, audio-only (`yinpin`),
//! and `waterMarkDto` overlays stay completely intact.

use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;

use leptos::prelude::*;
use qingmei_shared::LessonPlayInfo;
use serde::Serialize;

use crate::state::AppContext;

const PLAYBACK_RATES: [f64; 5] = [0.75, 1.0, 1.25, 1.5, 2.0];

/// Returns the deterministic DOM container ID used by a lesson's TCPlayer instance.
pub fn tcplayer_container_id(lesson_id: &str) -> String {
    let clean: String = lesson_id
        .chars()
        .map(|c| if c.is_ascii_alphanumeric() { c } else { '_' })
        .collect();
    if clean.is_empty() {
        "qingmei-tcplayer-default".to_string()
    } else {
        format!("qingmei-tcplayer-{clean}")
    }
}

/// Seeks an active TCPlayer instance to an absolute timestamp in seconds.
pub fn seek_lesson_player(lesson_id: &str, abs_secs: f64) {
    let container_id = tcplayer_container_id(lesson_id);
    js_bridge::seek_to(&container_id, abs_secs);
}

#[derive(Clone, Serialize)]
#[serde(rename_all = "camelCase")]
struct TcPlayerMountConfig {
    #[serde(rename = "fileID")]
    file_id: String,
    #[serde(rename = "appID")]
    app_id: String,
    t: Option<String>,
    us: Option<String>,
    sign: Option<String>,
    psign: Option<String>,
    audio_psign: Option<String>,
    license_url: Option<String>,
    audio_only: bool,
    last_play_position: u64,
    playback_rate: f64,
    water_self_mark: bool,
    water_third_mark: bool,
    water_mark_text: Option<String>,
    water_mark_color: Option<String>,
    water_mark_opacity: Option<f32>,
    water_mark_font_size: Option<u32>,
}

fn format_clock(secs: f64) -> String {
    let total = secs.max(0.0).floor() as u64;
    let h = total / 3600;
    let m = (total % 3600) / 60;
    let s = total % 60;
    if h > 0 {
        format!("{h:02}:{m:02}:{s:02}")
    } else {
        format!("{m:02}:{s:02}")
    }
}

fn resolve_watermark_text(play_info: &LessonPlayInfo, ctx: Option<AppContext>) -> Option<String> {
    let wm = play_info.water_mark_dto.as_ref()?;
    if !wm.water_self_mark && !wm.water_third_mark {
        return None;
    }
    if let Some(t) = wm.text.as_deref().filter(|s| !s.trim().is_empty()) {
        return Some(t.to_string());
    }
    if let Some(phone) = wm.phone.as_deref().filter(|s| !s.trim().is_empty()) {
        return Some(format!("用户{phone}"));
    }
    if let Some(app_ctx) = ctx {
        if let Some(auth) = app_ctx.auth.get_untracked() {
            if let Some(phone) = auth.masked_phone.filter(|s| !s.trim().is_empty()) {
                return Some(format!("用户{phone}"));
            }
            if let Some(uid) = auth.user_id.filter(|s| !s.trim().is_empty()) {
                return Some(format!("用户{uid}"));
            }
        }
    }
    wm.user_id.as_ref().map(|u| format!("用户{u}"))
}

#[cfg(target_arch = "wasm32")]
mod js_bridge {
    use serde::Serialize;
    use wasm_bindgen::closure::Closure;
    use wasm_bindgen::prelude::*;

    #[wasm_bindgen]
    extern "C" {
        #[wasm_bindgen(js_namespace = ["window", "QingMeiTcPlayer"], js_name = mount)]
        fn js_mount(
            container_id: &str,
            config_val: &JsValue,
            on_progress: &js_sys::Function,
            on_status: &js_sys::Function,
        );

        #[wasm_bindgen(js_namespace = ["window", "QingMeiTcPlayer"], js_name = dispose)]
        fn js_dispose(container_id: &str);

        #[wasm_bindgen(js_namespace = ["window", "QingMeiTcPlayer"], js_name = seekBy)]
        fn js_seek_by(container_id: &str, delta_secs: f64);

        #[wasm_bindgen(js_namespace = ["window", "QingMeiTcPlayer"], js_name = seekTo)]
        fn js_seek_to(container_id: &str, abs_secs: f64);

        #[wasm_bindgen(js_namespace = ["window", "QingMeiTcPlayer"], js_name = setRate)]
        fn js_set_rate(container_id: &str, rate: f64);

        #[wasm_bindgen(js_namespace = ["window", "QingMeiTcPlayer"], js_name = setAudioOnly)]
        fn js_set_audio_only(container_id: &str, audio_only: bool);

        #[wasm_bindgen(js_namespace = ["window", "QingMeiTcPlayer"], js_name = togglePlay)]
        fn js_toggle_play(container_id: &str) -> bool;

        #[wasm_bindgen(js_namespace = ["window", "QingMeiTcPlayer"], js_name = requestFullscreen)]
        fn js_request_fullscreen(container_id: &str);
    }

    pub struct CallbackGuard {
        _on_progress: Closure<dyn FnMut(f64, f64, bool)>,
        _on_status: Closure<dyn FnMut(String, String)>,
    }

    fn has_bridge() -> bool {
        let Some(window) = web_sys::window() else {
            return false;
        };
        js_sys::Reflect::get(&window, &JsValue::from_str("QingMeiTcPlayer"))
            .map(|v| v.is_object())
            .unwrap_or(false)
    }

    pub fn mount<T: Serialize>(
        container_id: &str,
        config: &T,
        on_progress: impl FnMut(f64, f64, bool) + 'static,
        mut on_status: impl FnMut(String, String) + 'static,
    ) -> Option<CallbackGuard> {
        if !has_bridge() {
            on_status(
                "offline".to_string(),
                "播放器桥接脚本 tcplayer-bridge.js 未就绪".to_string(),
            );
            return None;
        }
        let config_val = match serde_wasm_bindgen::to_value(config) {
            Ok(v) => v,
            Err(err) => {
                on_status("error".to_string(), format!("播放参数序列化失败: {err}"));
                return None;
            }
        };
        let prog_cb = Closure::wrap(Box::new(on_progress) as Box<dyn FnMut(f64, f64, bool)>);
        let status_cb = Closure::wrap(Box::new(on_status) as Box<dyn FnMut(String, String)>);
        js_mount(
            container_id,
            &config_val,
            prog_cb.as_ref().unchecked_ref(),
            status_cb.as_ref().unchecked_ref(),
        );
        Some(CallbackGuard {
            _on_progress: prog_cb,
            _on_status: status_cb,
        })
    }

    pub fn dispose(container_id: &str) {
        if has_bridge() {
            js_dispose(container_id);
        }
    }

    pub fn seek_by(container_id: &str, delta_secs: f64) {
        if has_bridge() {
            js_seek_by(container_id, delta_secs);
        }
    }

    pub fn seek_to(container_id: &str, abs_secs: f64) {
        if has_bridge() {
            js_seek_to(container_id, abs_secs);
        }
    }

    pub fn set_rate(container_id: &str, rate: f64) {
        if has_bridge() {
            js_set_rate(container_id, rate);
        }
    }

    pub fn set_audio_only(container_id: &str, audio_only: bool) {
        if has_bridge() {
            js_set_audio_only(container_id, audio_only);
        }
    }

    pub fn toggle_play(container_id: &str) -> bool {
        if has_bridge() {
            js_toggle_play(container_id)
        } else {
            false
        }
    }

    pub fn request_fullscreen(container_id: &str) {
        if has_bridge() {
            js_request_fullscreen(container_id);
        }
    }
}

#[cfg(not(target_arch = "wasm32"))]
mod js_bridge {
    use serde::Serialize;

    pub struct CallbackGuard;

    pub fn mount<T: Serialize>(
        _container_id: &str,
        _config: &T,
        _on_progress: impl FnMut(f64, f64, bool) + 'static,
        _on_status: impl FnMut(String, String) + 'static,
    ) -> Option<CallbackGuard> {
        None
    }

    pub fn dispose(_container_id: &str) {}
    pub fn seek_by(_container_id: &str, _delta_secs: f64) {}
    pub fn seek_to(_container_id: &str, _abs_secs: f64) {}
    pub fn set_rate(_container_id: &str, _rate: f64) {}
    pub fn set_audio_only(_container_id: &str, _audio_only: bool) {}
    pub fn toggle_play(_container_id: &str) -> bool {
        false
    }
    pub fn request_fullscreen(_container_id: &str) {}
}

#[component]
pub fn TcPlayerView(
    play_info: LessonPlayInfo,
    audio_only: RwSignal<bool>,
    on_progress: Callback<f64>,
    #[prop(optional)] on_ended: Option<Callback<()>>,
) -> impl IntoView {
    let ctx = use_context::<AppContext>();
    let container_id = tcplayer_container_id(&play_info.lesson_id);
    let watermark_text = resolve_watermark_text(&play_info, ctx);
    let has_audio_mode = play_info.supports_audio_only
        || play_info
            .audio_psign
            .as_deref()
            .is_some_and(|s| !s.is_empty())
        || play_info
            .audio_url
            .as_deref()
            .is_some_and(|s| !s.is_empty());

    let playable = play_info.has_buy
        || play_info.audition
        || play_info.file_id.as_deref().is_some_and(|s| !s.is_empty());

    let is_playing = RwSignal::new(false);
    let current_secs = RwSignal::new(play_info.last_play_position as f64);
    let duration_secs = RwSignal::new(play_info.duration_secs as f64);
    let playback_rate = RwSignal::new(1.0_f64);
    let continuous_play = RwSignal::new(true);
    let status_kind = RwSignal::new(String::from("loading"));
    let status_msg = RwSignal::new(String::new());
    let resume_banner_visible = RwSignal::new(play_info.last_play_position > 5);
    let guard_store = StoredValue::new_local(Option::<js_bridge::CallbackGuard>::None);
    let alive = Arc::new(AtomicBool::new(true));

    let mount_config = {
        let app_id = play_info
            .app_id
            .clone()
            .or_else(|| play_info.video_sign.as_ref().map(|v| v.app_id.clone()))
            .unwrap_or_default();
        let file_id = play_info.file_id.clone().unwrap_or_default();
        let wm = play_info.water_mark_dto.clone().unwrap_or_default();
        TcPlayerMountConfig {
            file_id,
            app_id,
            t: play_info.video_sign.as_ref().map(|v| v.t.clone()),
            us: play_info.video_sign.as_ref().map(|v| v.us.clone()),
            sign: play_info.video_sign.as_ref().map(|v| v.sign.clone()),
            psign: play_info.psign.clone(),
            audio_psign: play_info.audio_psign.clone(),
            license_url: play_info.license_url.clone(),
            audio_only: audio_only.get_untracked(),
            last_play_position: play_info.last_play_position,
            playback_rate: 1.0,
            water_self_mark: wm.water_self_mark && play_info.sale_model != 0,
            water_third_mark: wm.water_third_mark && play_info.sale_model != 0,
            water_mark_text: watermark_text.clone(),
            water_mark_color: wm.color,
            water_mark_opacity: wm.opacity,
            water_mark_font_size: wm.font_size,
        }
    };

    // Mount official TCPlayer once the DOM node is attached, guarding against unmount during delay.
    {
        let cid = container_id.clone();
        let cfg = mount_config.clone();
        let alive_eff = Arc::clone(&alive);
        Effect::new(move |_| {
            let cid_mount = cid.clone();
            let cfg_mount = cfg.clone();
            let alive_task = Arc::clone(&alive_eff);
            leptos::task::spawn_local(async move {
                gloo_timers::future::TimeoutFuture::new(30).await;
                if !alive_task.load(Ordering::Acquire) {
                    return;
                }
                let alive_prog = Arc::clone(&alive_task);
                let alive_status = Arc::clone(&alive_task);
                let guard = js_bridge::mount(
                    &cid_mount,
                    &cfg_mount,
                    move |pos, dur, paused| {
                        if !alive_prog.load(Ordering::Acquire) {
                            return;
                        }
                        let _ = current_secs.try_set(pos);
                        if dur > 0.0 {
                            let _ = duration_secs.try_set(dur);
                        }
                        let _ = is_playing.try_set(!paused);
                        on_progress.run(pos);
                    },
                    move |kind, msg| {
                        if !alive_status.load(Ordering::Acquire) {
                            return;
                        }
                        if kind == "playing" {
                            let _ = is_playing.try_set(true);
                        } else if kind == "paused" || kind == "ended" {
                            let _ = is_playing.try_set(false);
                        }
                        let ended = kind == "ended";
                        let _ = status_kind.try_set(kind);
                        let _ = status_msg.try_set(msg);
                        if ended && continuous_play.try_get_untracked() == Some(true) {
                            if let Some(cb) = on_ended {
                                cb.run(());
                            }
                        }
                    },
                );
                if !alive_task.load(Ordering::Acquire) || guard_store.try_set_value(guard).is_none()
                {
                    js_bridge::dispose(&cid_mount);
                }
            });
        });
    }

    // React to audio_only toggles cleanly.
    {
        let cid = container_id.clone();
        let initialized = RwSignal::new(false);
        Effect::new(move |_| {
            let want_audio = audio_only.get();
            if initialized.get_untracked() {
                js_bridge::set_audio_only(&cid, want_audio);
            } else {
                initialized.set(true);
            }
        });
    }

    // Dispose player & release JS callbacks cleanly on unmount.
    {
        let cid = container_id.clone();
        let alive_cleanup = Arc::clone(&alive);
        on_cleanup(move || {
            alive_cleanup.store(false, Ordering::Release);
            js_bridge::dispose(&cid);
            let _ = guard_store.try_set_value(None);
        });
    }

    let cid_play = container_id.clone();
    let cid_back = container_id.clone();
    let cid_fwd = container_id.clone();
    let cid_rate = container_id.clone();
    let cid_fs = container_id.clone();
    let cid_resume = container_id.clone();
    let last_pos = play_info.last_play_position;
    let title = play_info.title.clone();
    let lesson_id_attr = play_info.lesson_id.clone();

    view! {
        <div
            class="qingmei-tcplayer-wrapper"
            data-lesson-id=lesson_id_attr
        >
            <div class="qingmei-tcplayer-stage">
                <div id=container_id.clone() class="qingmei-tcplayer-host"></div>

                {move || {
                    audio_only.get().then(|| {
                        let audio_title = title.clone();
                        view! {
                            <div class="qingmei-tcplayer-audio-overlay">
                                <div class="qingmei-tcplayer-audio-wave" aria-hidden="true">
                                    <span></span><span></span><span></span><span></span><span></span>
                                </div>
                                <div class="qingmei-tcplayer-audio-title">{audio_title}</div>
                                <div class="qingmei-tcplayer-audio-sub">
                                    "纯音频省流模式 · "
                                    {move || format_clock(current_secs.get())}
                                    " / "
                                    {move || format_clock(duration_secs.get())}
                                </div>
                            </div>
                        }
                    })
                }}

                {watermark_text.map(|wm| {
                    view! {
                        <div class="qingmei-tcplayer-watermark" aria-hidden="true">
                            {wm}
                        </div>
                    }
                })}

                {move || {
                    let kind = status_kind.get();
                    let msg = status_msg.get();
                    if kind == "offline" || kind == "error" || kind == "unavailable" {
                        Some(
                            view! {
                                <div class="qingmei-tcplayer-fallback">
                                    <div class="qingmei-tcplayer-fallback-title">
                                        {if kind == "offline" {
                                            "离线 / 网络不可达模式"
                                        } else if kind == "unavailable" {
                                            "课时播放参数暂不可用"
                                        } else {
                                            "播放器提示"
                                        }}
                                    </div>
                                    <p class="qingmei-tcplayer-fallback-desc">
                                        {if msg.is_empty() {
                                            "官方腾讯云 TCPlayer SDK 需联网加载并校验正版授权，可先阅读右侧讲义、AI总结与随堂笔记。".to_string()
                                        } else {
                                            msg
                                        }}
                                    </p>
                                </div>
                            }
                            .into_any(),
                        )
                    } else if !playable {
                        Some(
                            view! {
                                <div class="qingmei-tcplayer-fallback">
                                    <div class="qingmei-tcplayer-fallback-title">"当前课时未获得播放授权"</div>
                                    <p class="qingmei-tcplayer-fallback-desc">
                                        "请确认账号已登录且具备该课时的学习权限。"
                                    </p>
                                </div>
                            }
                            .into_any(),
                        )
                    } else {
                        None
                    }
                }}

                {move || {
                    resume_banner_visible.get().then(|| {
                        let cid_r = cid_resume.clone();
                        view! {
                            <div class="qingmei-tcplayer-resume-toast">
                                <span>{format!("上次观看至 {}", format_clock(last_pos as f64))}</span>
                                <button
                                    type="button"
                                    class="qingmei-course-btn-xs"
                                    on:click=move |_| {
                                        js_bridge::seek_to(&cid_r, last_pos as f64);
                                        current_secs.set(last_pos as f64);
                                        resume_banner_visible.set(false);
                                    }
                                >
                                    "跳转续播"
                                </button>
                                <button
                                    type="button"
                                    class="qingmei-course-btn-ghost-xs"
                                    on:click=move |_| resume_banner_visible.set(false)
                                >
                                    "×"
                                </button>
                            </div>
                        }
                    })
                }}
            </div>

            <div class="qingmei-tcplayer-toolbar">
                <div class="qingmei-tcplayer-toolbar-group">
                    <button
                        type="button"
                        class="qingmei-tc-btn qingmei-tc-btn-primary"
                        on:click=move |_| {
                            let playing = js_bridge::toggle_play(&cid_play);
                            is_playing.set(playing);
                        }
                    >
                        {move || if is_playing.get() { "暂停" } else { "播放" }}
                    </button>
                    <button
                        type="button"
                        class="qingmei-tc-btn"
                        title="后退 15 秒"
                        on:click=move |_| {
                            js_bridge::seek_by(&cid_back, -15.0);
                            current_secs.update(|v| *v = (*v - 15.0).max(0.0));
                        }
                    >
                        "-15s"
                    </button>
                    <button
                        type="button"
                        class="qingmei-tc-btn"
                        title="前进 15 秒"
                        on:click=move |_| {
                            js_bridge::seek_by(&cid_fwd, 15.0);
                            let dur = duration_secs.get_untracked();
                            current_secs.update(|v| {
                                let next = *v + 15.0;
                                *v = if dur > 0.0 { next.min(dur) } else { next };
                            });
                        }
                    >
                        "+15s"
                    </button>
                    <span class="qingmei-tc-clock">
                        {move || format_clock(current_secs.get())}
                        " / "
                        {move || format_clock(duration_secs.get())}
                    </span>
                </div>

                <div class="qingmei-tcplayer-toolbar-group">
                    <div class="qingmei-tc-rates" role="group" aria-label="播放倍速">
                        {PLAYBACK_RATES
                            .into_iter()
                            .map(|rate| {
                                let cid_r = cid_rate.clone();
                                let label = format!("{rate}x");
                                view! {
                                    <button
                                        type="button"
                                        class=move || {
                                            if (playback_rate.get() - rate).abs() < 0.01 {
                                                "qingmei-tc-rate active"
                                            } else {
                                                "qingmei-tc-rate"
                                            }
                                        }
                                        on:click=move |_| {
                                            playback_rate.set(rate);
                                            js_bridge::set_rate(&cid_r, rate);
                                        }
                                    >
                                        {label}
                                    </button>
                                }
                            })
                            .collect_view()}
                    </div>

                    <button
                        type="button"
                        class=move || {
                            if continuous_play.get() {
                                "qingmei-tc-btn active"
                            } else {
                                "qingmei-tc-btn"
                            }
                        }
                        title="自动连续播放下一节"
                        on:click=move |_| continuous_play.update(|v| *v = !*v)
                    >
                        {move || if continuous_play.get() { "连播:开" } else { "连播:关" }}
                    </button>

                    <button
                        type="button"
                        class=move || {
                            if audio_only.get() {
                                "qingmei-tc-btn active"
                            } else {
                                "qingmei-tc-btn"
                            }
                        }
                        disabled=!has_audio_mode
                        title=if has_audio_mode {
                            "切换视频 / 纯音频模式"
                        } else {
                            "当前课时仅支持视频播放"
                        }
                        on:click=move |_| audio_only.update(|v| *v = !*v)
                    >
                        {move || if audio_only.get() { "视频模式" } else { "纯音频" }}
                    </button>

                    <button
                        type="button"
                        class="qingmei-tc-btn"
                        title="全屏播放（移动端自动横屏）"
                        on:click=move |_| js_bridge::request_fullscreen(&cid_fs)
                    >
                        "全屏"
                    </button>
                </div>
            </div>
        </div>
    }
}

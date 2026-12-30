//! Official Tencent Cloud TCPlayer host component (owned by Worker D).

use leptos::prelude::*;
use zhuma_shared::LessonPlayInfo;

#[component]
pub fn TcPlayerView(
    play_info: LessonPlayInfo,
    audio_only: RwSignal<bool>,
    on_progress: Callback<f64>,
) -> impl IntoView {
    let _ = (audio_only, on_progress);
    view! {
        <div class="zhuma-tcplayer-host" data-lesson-id=play_info.lesson_id>
            <p>{play_info.title}</p>
        </div>
    }
}

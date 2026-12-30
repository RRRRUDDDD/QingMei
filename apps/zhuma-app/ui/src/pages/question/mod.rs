//! Login, Home Workbench, Question Bank, CBT Simulator, Laws, Recite, Personal Bank & Settings (owned by Worker C).

use leptos::prelude::*;

use crate::state::AppContext;

#[component]
pub fn QuestionHomePlaceholder() -> impl IntoView {
    let ctx = use_context::<AppContext>();
    let biz_label = move || {
        ctx.map(|c| c.business_type.get().display_name())
            .unwrap_or("法考")
    };
    view! {
        <section class="zhuma-home-placeholder">
            <h1>"竹马纯净客户端"</h1>
            <p>"当前考种：" {biz_label}</p>
        </section>
    }
}

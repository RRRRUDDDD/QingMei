//! Accessible modal dialog component with `aria-labelledby` and automatic focus for Escape handling.

use std::sync::atomic::{AtomicU64, Ordering};

use leptos::ev;
use leptos::html;
use leptos::prelude::*;

static NEXT_MODAL_ID: AtomicU64 = AtomicU64::new(1);

#[component]
pub fn Modal(
    open: RwSignal<bool>,
    #[prop(into)] title: String,
    #[prop(optional)] wide: bool,
    children: ChildrenFn,
) -> impl IntoView {
    let title = StoredValue::new(title);
    let children = StoredValue::new(children);
    let title_id = StoredValue::new(format!(
        "qingmei-modal-title-{}",
        NEXT_MODAL_ID.fetch_add(1, Ordering::Relaxed)
    ));
    let backdrop_ref = NodeRef::<html::Div>::new();

    // Auto-focus modal container whenever it opens so keyboard Escape works immediately.
    Effect::new(move |_| {
        if open.get() {
            if let Some(el) = backdrop_ref.get() {
                let _ = el.focus();
            }
        }
    });

    let on_keydown = move |ev: ev::KeyboardEvent| {
        if ev.key() == "Escape" {
            ev.stop_propagation();
            open.set(false);
        }
    };

    view! {
        <Show when=move || open.get()>
            <div
                node_ref=backdrop_ref
                class="qingmei-modal-backdrop"
                role="dialog"
                aria-modal="true"
                aria-labelledby=title_id.get_value()
                tabindex="-1"
                on:keydown=on_keydown
                on:click=move |_| open.set(false)
            >
                <div
                    class=if wide { "qingmei-modal qingmei-modal--wide" } else { "qingmei-modal" }
                    on:click=move |ev| ev.stop_propagation()
                >
                    <div class="qingmei-modal-header">
                        <h3 id=title_id.get_value() class="qingmei-modal-title">{title.get_value()}</h3>
                        <button
                            type="button"
                            class="qingmei-btn qingmei-btn--sm qingmei-btn--ghost"
                            aria-label="关闭弹窗"
                            on:click=move |_| open.set(false)
                        >
                            "✕"
                        </button>
                    </div>
                    <div class="qingmei-modal-body">
                        {children.with_value(|c| c())}
                    </div>
                </div>
            </div>
        </Show>
    }
}

//! Accessible modal dialog component.

use leptos::ev;
use leptos::prelude::*;

#[component]
pub fn Modal(
    open: RwSignal<bool>,
    #[prop(into)] title: String,
    #[prop(optional)] wide: bool,
    children: ChildrenFn,
) -> impl IntoView {
    let title = StoredValue::new(title);
    let children = StoredValue::new(children);

    let on_keydown = move |ev: ev::KeyboardEvent| {
        if ev.key() == "Escape" {
            open.set(false);
        }
    };

    view! {
        <Show when=move || open.get()>
            <div
                class="zhuma-modal-backdrop"
                role="dialog"
                aria-modal="true"
                tabindex="-1"
                on:keydown=on_keydown
                on:click=move |_| open.set(false)
            >
                <div
                    class=if wide { "zhuma-modal zhuma-modal--wide" } else { "zhuma-modal" }
                    on:click=move |ev| ev.stop_propagation()
                >
                    <div class="zhuma-modal-header">
                        <h3 class="zhuma-modal-title">{title.get_value()}</h3>
                        <button
                            type="button"
                            class="zhuma-btn zhuma-btn--sm zhuma-btn--ghost"
                            aria-label="关闭弹窗"
                            on:click=move |_| open.set(false)
                        >
                            "✕"
                        </button>
                    </div>
                    <div class="zhuma-modal-body">
                        {children.with_value(|c| c())}
                    </div>
                </div>
            </div>
        </Show>
    }
}

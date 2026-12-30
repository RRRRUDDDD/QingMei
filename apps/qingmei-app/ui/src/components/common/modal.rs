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
                class="qingmei-modal-backdrop"
                role="dialog"
                aria-modal="true"
                tabindex="-1"
                on:keydown=on_keydown
                on:click=move |_| open.set(false)
            >
                <div
                    class=if wide { "qingmei-modal qingmei-modal--wide" } else { "qingmei-modal" }
                    on:click=move |ev| ev.stop_propagation()
                >
                    <div class="qingmei-modal-header">
                        <h3 class="qingmei-modal-title">{title.get_value()}</h3>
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

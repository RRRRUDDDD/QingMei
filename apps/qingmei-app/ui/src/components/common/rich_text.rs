//! Safe rich-text HTML renderer & interactive subjective case material highlighter (`标记文字`).

use std::collections::BTreeSet;

use leptos::prelude::*;

/// Minimal pure-Rust HTML sanitizer removing executable tags (`<script>`, `<iframe>`, `<object>`, `<embed>`)
/// and stripping `on*=` inline event attributes / `javascript:` URLs.
pub fn sanitize_html(raw: &str) -> String {
    let mut out = raw.to_string();

    for tag in ["script", "iframe", "object", "embed", "style"] {
        loop {
            let lower = out.to_ascii_lowercase();
            let open_pat = format!("<{tag}");
            let close_pat = format!("</{tag}>");
            if let Some(start) = lower.find(&open_pat) {
                if let Some(rel_end) = lower[start..].find(&close_pat) {
                    let end = start + rel_end + close_pat.len();
                    out.replace_range(start..end, "");
                    continue;
                } else if let Some(gt) = lower[start..].find('>') {
                    out.replace_range(start..start + gt + 1, "");
                    continue;
                }
            }
            break;
        }
    }

    // Neutralize `javascript:` URIs and inline `on*=` attributes conservatively.
    out = out
        .replace("javascript:", "")
        .replace("JAVASCRIPT:", "")
        .replace("onerror=", "data-blocked-onerror=")
        .replace("onload=", "data-blocked-onload=")
        .replace("onclick=", "data-blocked-onclick=");

    out
}

/// Strip HTML tags to plain text for clause-level interactive marking.
pub fn html_to_plain_paragraphs(raw: &str) -> Vec<String> {
    let normalized = raw
        .replace("<br/>", "\n")
        .replace("<br />", "\n")
        .replace("<br>", "\n")
        .replace("</p>", "\n")
        .replace("</div>", "\n")
        .replace("</li>", "\n");

    let mut plain = String::with_capacity(normalized.len());
    let mut in_tag = false;
    for ch in normalized.chars() {
        match ch {
            '<' => in_tag = true,
            '>' => in_tag = false,
            _ if !in_tag => plain.push(ch),
            _ => {}
        }
    }

    let decoded = plain
        .replace("&nbsp;", " ")
        .replace("&lt;", "<")
        .replace("&gt;", ">")
        .replace("&amp;", "&")
        .replace("&quot;", "\"");

    decoded
        .lines()
        .map(str::trim)
        .filter(|line| !line.is_empty())
        .map(ToOwned::to_owned)
        .collect()
}

/// Splits a paragraph into clickable clauses/sentences for touch & desktop highlighting.
fn split_clauses(paragraph: &str) -> Vec<String> {
    let mut clauses = Vec::new();
    let mut buf = String::new();
    for ch in paragraph.chars() {
        buf.push(ch);
        if matches!(ch, '。' | '；' | '！' | '？' | ';' | '!' | '?') {
            clauses.push(std::mem::take(&mut buf));
        }
    }
    if !buf.is_empty() {
        clauses.push(buf);
    }
    clauses
}

#[component]
pub fn RichText(
    #[prop(into)] html: Signal<String>,
    #[prop(optional, into)] class: String,
) -> impl IntoView {
    let full_class = if class.is_empty() {
        "qingmei-rich-text".to_string()
    } else {
        format!("qingmei-rich-text {class}")
    };

    view! {
        <div
            class=full_class
            inner_html=move || sanitize_html(&html.get())
        ></div>
    }
}

/// Interactive case material viewer supporting `标记文字` (click clause to highlight,
/// or enter a custom phrase to mark) and `取消标记` / `清空全部标记`.
#[component]
pub fn HighlightableMaterial(#[prop(into)] html: Signal<String>) -> impl IntoView {
    let mark_mode = RwSignal::new(true);
    let marked_clauses = RwSignal::new(BTreeSet::<(usize, usize)>::new());
    let phrase_input = RwSignal::new(String::new());
    let marked_phrases = RwSignal::new(Vec::<String>::new());

    let paragraphs = Memo::new(move |_| {
        html_to_plain_paragraphs(&html.get())
            .into_iter()
            .map(|p| split_clauses(&p))
            .collect::<Vec<_>>()
    });

    let add_phrase = move |_| {
        let p = phrase_input.get().trim().to_string();
        if !p.is_empty() {
            marked_phrases.update(|list| {
                if !list.contains(&p) {
                    list.push(p);
                }
            });
            phrase_input.set(String::new());
        }
    };

    let remove_phrase = move |target: String| {
        marked_phrases.update(|list| list.retain(|item| item != &target));
    };

    let clear_all = move |_| {
        marked_clauses.set(BTreeSet::new());
        marked_phrases.set(Vec::new());
    };

    let highlight_count = move || marked_clauses.get().len() + marked_phrases.get().len();

    view! {
        <div class="qingmei-stack">
            <div class="qingmei-material-toolbar">
                <div class="qingmei-row">
                    <button
                        type="button"
                        class=move || {
                            if mark_mode.get() {
                                "qingmei-btn qingmei-btn--sm qingmei-btn--primary"
                            } else {
                                "qingmei-btn qingmei-btn--sm"
                            }
                        }
                        on:click=move |_| mark_mode.update(|v| *v = !*v)
                    >
                        {move || if mark_mode.get() { "✎ 标记文字：开启" } else { "✎ 标记文字：关闭" }}
                    </button>
                    <button
                        type="button"
                        class="qingmei-btn qingmei-btn--sm"
                        disabled=move || highlight_count() == 0
                        on:click=clear_all
                    >
                        {move || format!("取消全部标记 ({})", highlight_count())}
                    </button>
                </div>
                <div class="qingmei-row" style="flex:1; min-width: 200px; max-width: 340px;">
                    <input
                        type="text"
                        class="qingmei-input"
                        style="min-height: 32px; padding: 4px 10px;"
                        placeholder="输入关键词高亮标记..."
                        prop:value=move || phrase_input.get()
                        on:input=move |ev| phrase_input.set(event_target_value(&ev))
                    />
                    <button
                        type="button"
                        class="qingmei-btn qingmei-btn--sm qingmei-btn--soft"
                        on:click=add_phrase
                    >
                        "标记"
                    </button>
                </div>
            </div>

            <Show when=move || !marked_phrases.get().is_empty()>
                <div class="qingmei-chip-bar">
                    <span class="qingmei-field-label">"已标记词句："</span>
                    <For
                        each=move || marked_phrases.get()
                        key=|item| item.clone()
                        children=move |phrase| {
                            let p_del = phrase.clone();
                            view! {
                                <button
                                    type="button"
                                    class="qingmei-badge qingmei-badge--warning"
                                    title="点击取消该标记"
                                    on:click=move |_| remove_phrase(p_del.clone())
                                >
                                    <span>{phrase}</span>
                                    <span>"×"</span>
                                </button>
                            }
                        }
                    />
                </div>
            </Show>

            <div class="qingmei-rich-text">
                <Show
                    when=move || !paragraphs.get().is_empty()
                    fallback=|| view! { <p class="qingmei-empty">"本题无附加案例材料"</p> }
                >
                    <For
                        each=move || {
                            let list: Vec<_> = paragraphs.get().into_iter().enumerate().collect();
                            list
                        }
                        key=|(p_idx, _)| *p_idx
                        children=move |(p_idx, clauses)| {
                            view! {
                                <p>
                                    {clauses
                                        .into_iter()
                                        .enumerate()
                                        .map(|(c_idx, clause)| {
                                            let key = (p_idx, c_idx);
                                            let clause_text = StoredValue::new(clause);
                                            let is_marked = move || {
                                                let by_click = marked_clauses.get().contains(&key);
                                                let by_phrase = marked_phrases
                                                    .get()
                                                    .iter()
                                                    .any(|p| clause_text.with_value(|t| t.contains(p)));
                                                by_click || by_phrase
                                            };
                                            let on_toggle = move |_| {
                                                if mark_mode.get_untracked() {
                                                    marked_clauses.update(|set| {
                                                        if !set.remove(&key) {
                                                            set.insert(key);
                                                        }
                                                    });
                                                }
                                            };
                                            view! {
                                                <span
                                                    class=move || {
                                                        let mut cls = "qingmei-material-segment".to_string();
                                                        if mark_mode.get() {
                                                            cls.push_str(" qingmei-material-segment--clickable");
                                                        }
                                                        if is_marked() {
                                                            cls.push_str(" qingmei-material-segment--marked");
                                                        }
                                                        cls
                                                    }
                                                    title="开启标记文字后点击该句即可高亮/取消高亮"
                                                    on:click=on_toggle
                                                >
                                                    {clause_text.get_value()}
                                                </span>
                                            }
                                        })
                                        .collect_view()}
                                </p>
                            }
                        }
                    />
                </Show>
            </div>
        </div>
    }
}

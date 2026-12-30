//! CBT Answer Sheet Grid showing single/multi/indefinite/subjective grouping,
//! answered state, unanswered `*`, flagged `?`, and post-submit correctness.

use leptos::prelude::*;
use zhuma_shared::QuestionKind;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct AnswerSheetItem {
    pub index: usize,
    pub question_id: String,
    pub kind: QuestionKind,
    pub answered: bool,
    pub flagged: bool,
    pub is_correct: Option<bool>,
}

fn kind_group_label(kind: QuestionKind) -> &'static str {
    match kind {
        QuestionKind::SingleChoice => "单项选择题",
        QuestionKind::MultiChoice => "多项选择题",
        QuestionKind::IndefiniteChoice => "不定项选择题",
        QuestionKind::Subjective => "主观题",
        QuestionKind::CaseAnalysis => "案例分析题",
        QuestionKind::Unknown => "其他题型",
    }
}

#[component]
pub fn AnswerSheet(
    #[prop(into)] items: Signal<Vec<AnswerSheetItem>>,
    #[prop(into)] current_index: Signal<usize>,
    on_select: Callback<usize>,
) -> impl IntoView {
    let grouped = Memo::new(move |_| {
        let mut groups: Vec<(QuestionKind, Vec<AnswerSheetItem>)> = Vec::new();
        for item in items.get() {
            if let Some((_, list)) = groups.iter_mut().find(|(k, _)| *k == item.kind) {
                list.push(item);
            } else {
                groups.push((item.kind, vec![item]));
            }
        }
        groups
    });

    let stats = Memo::new(move |_| {
        let list = items.get();
        let total = list.len();
        let answered = list.iter().filter(|i| i.answered).count();
        let flagged = list.iter().filter(|i| i.flagged).count();
        (total, answered, total.saturating_sub(answered), flagged)
    });

    view! {
        <div class="zhuma-stack">
            <div class="zhuma-row-between">
                <strong style="font-size:14px;">"答题卡"</strong>
                <span class="zhuma-badge">
                    {move || {
                        let (total, answered, _, _) = stats.get();
                        format!("{answered}/{total}")
                    }}
                </span>
            </div>

            <div class="zhuma-row" style="font-size:12px; gap:8px;">
                <span class="zhuma-badge zhuma-badge--accent">"已答"</span>
                <span class="zhuma-badge">"* 未答"</span>
                <span class="zhuma-badge zhuma-badge--warning">
                    {move || format!("? 标记 ({})", stats.get().3)}
                </span>
            </div>

            <For
                each=move || grouped.get()
                key=|(kind, _)| format!("{kind:?}")
                children=move |(kind, list)| {
                    view! {
                        <div class="zhuma-sheet-group">
                            <div class="zhuma-sheet-group-title">
                                {format!("{}（{} 题）", kind_group_label(kind), list.len())}
                            </div>
                            <div class="zhuma-sheet-grid">
                                {list
                                    .into_iter()
                                    .map(|item| {
                                        let idx = item.index;
                                        let is_active = move || current_index.get() == idx;
                                        let cls = move || {
                                            let mut c = "zhuma-sheet-cell".to_string();
                                            match item.is_correct {
                                                Some(true) => c.push_str(" zhuma-sheet-cell--correct"),
                                                Some(false) => c.push_str(" zhuma-sheet-cell--wrong"),
                                                None if item.answered => {
                                                    c.push_str(" zhuma-sheet-cell--answered");
                                                }
                                                None => {}
                                            }
                                            if is_active() {
                                                c.push_str(" zhuma-sheet-cell--active");
                                            }
                                            c
                                        };
                                        view! {
                                            <button
                                                type="button"
                                                class=cls
                                                on:click=move |_| on_select.run(idx)
                                            >
                                                <span>{idx + 1}</span>
                                                {if item.flagged {
                                                    view! { <span class="zhuma-sheet-mark zhuma-sheet-mark--flag">"?"</span> }.into_any()
                                                } else if !item.answered {
                                                    view! { <span class="zhuma-sheet-mark zhuma-sheet-mark--unanswered">"*"</span> }.into_any()
                                                } else {
                                                    ().into_any()
                                                }}
                                            </button>
                                        }
                                    })
                                    .collect_view()}
                            </div>
                        </div>
                    }
                }
            />
        </div>
    }
}

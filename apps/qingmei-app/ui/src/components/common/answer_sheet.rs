//! CBT Answer Sheet Grid showing single/multi/indefinite/subjective grouping,
//! answered state, unanswered `*`, flagged `?`, and post-submit correctness.

use leptos::prelude::*;
use qingmei_shared::QuestionKind;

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
        <div class="qingmei-stack">
            <div class="qingmei-row-between">
                <strong style="font-size:14px;">"答题卡"</strong>
                <span class="qingmei-badge">
                    {move || {
                        let (total, answered, _, _) = stats.get();
                        format!("{answered}/{total}")
                    }}
                </span>
            </div>

            <div class="qingmei-row" style="font-size:12px; gap:8px;">
                <span class="qingmei-badge qingmei-badge--accent">"已答"</span>
                <span class="qingmei-badge">"* 未答"</span>
                <span class="qingmei-badge qingmei-badge--warning">
                    {move || format!("? 标记 ({})", stats.get().3)}
                </span>
            </div>

            <For
                each=move || grouped.get()
                key=|(kind, _)| format!("{kind:?}")
                children=move |(kind, list)| {
                    view! {
                        <div class="qingmei-sheet-group">
                            <div class="qingmei-sheet-group-title">
                                {format!("{}（{} 题）", kind_group_label(kind), list.len())}
                            </div>
                            <div class="qingmei-sheet-grid">
                                {list
                                    .into_iter()
                                    .map(|item| {
                                        let idx = item.index;
                                        let is_active = move || current_index.get() == idx;
                                        let cls = move || {
                                            let mut c = "qingmei-sheet-cell".to_string();
                                            match item.is_correct {
                                                Some(true) => c.push_str(" qingmei-sheet-cell--correct"),
                                                Some(false) => c.push_str(" qingmei-sheet-cell--wrong"),
                                                None if item.answered => {
                                                    c.push_str(" qingmei-sheet-cell--answered");
                                                }
                                                None => {}
                                            }
                                            if is_active() {
                                                c.push_str(" qingmei-sheet-cell--active");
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
                                                    view! { <span class="qingmei-sheet-mark qingmei-sheet-mark--flag">"?"</span> }.into_any()
                                                } else if !item.answered {
                                                    view! { <span class="qingmei-sheet-mark qingmei-sheet-mark--unanswered">"*"</span> }.into_any()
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

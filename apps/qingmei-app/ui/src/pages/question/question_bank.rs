//! Question Bank Lobby (`/question-bank`):
//! - Fakao Obj1 / Obj2 / Subj & Fashuo Obj / Subj tabs
//! - Knowledge-Net / Chapter expandable tree with mastery progress bars
//! - Practice Settings Modal (count / year / difficulty / exclude_done / only_wrong / dedup)
//! - Clear Records Modal (reset per knowledge point via `ipc::qb_clear_records`)
//! - Past Exams by year (`ipc::qb_past_exams`)
//! - Smart Group Volume Wizard (`ipc::qb_smart_volume_filters`, `qb_smart_volumes`, `qb_generate_smart_volume`)
//! - Suji Recite Entry

use std::collections::{BTreeSet, HashMap};

use leptos::prelude::*;
use leptos::task::spawn_local;
use leptos_router::components::A;
use leptos_router::hooks::use_navigate;
use qingmei_shared::{
    BusinessType, CatalogMode, CatalogNode, ClearRecordRequest, ClearRecordScope,
    PastExamYearGroup, PracticeSettings, QuestionBankLobby, QuestionBankTab,
    SmartVolumeCatalogItem, SmartVolumeFilterOptions, SmartVolumeRequest,
};

use crate::components::common::Modal;
use crate::ipc;
use crate::state::AppContext;

#[derive(Clone, Copy, PartialEq, Eq)]
enum BankSection {
    Catalog,
    PastExams,
    SmartVolume,
    Suji,
}

fn tab_label(tab: QuestionBankTab) -> &'static str {
    match tab {
        QuestionBankTab::FakaoObjective1 => "法考客观一",
        QuestionBankTab::FakaoObjective2 => "法考客观二",
        QuestionBankTab::FakaoSubjective => "法考主观题",
        QuestionBankTab::FashuoObjective => "法硕客观题",
        QuestionBankTab::FashuoSubjective => "法硕主观题",
    }
}

fn default_tabs_for(biz: BusinessType) -> Vec<QuestionBankTab> {
    match biz {
        BusinessType::Fakao => vec![
            QuestionBankTab::FakaoObjective1,
            QuestionBankTab::FakaoObjective2,
            QuestionBankTab::FakaoSubjective,
        ],
        BusinessType::Fashuo => vec![
            QuestionBankTab::FashuoObjective,
            QuestionBankTab::FashuoSubjective,
        ],
    }
}

fn build_exercise_url(paper_or_catalog_id: &str, settings: &PracticeSettings) -> String {
    let mut params = vec![format!("count={}", settings.question_count)];
    if settings.exclude_done {
        params.push("exclude_done=1".to_string());
    }
    if settings.only_wrong {
        params.push("only_wrong=1".to_string());
    }
    if settings.deduplicate_knowledge {
        params.push("dedup=1".to_string());
    }
    if let Some(sy) = settings.start_year {
        params.push(format!("start_year={sy}"));
    }
    if let Some(ey) = settings.end_year {
        params.push(format!("end_year={ey}"));
    }
    if let Some(ref diff) = settings.difficulty {
        if !diff.is_empty() {
            params.push(format!("difficulty={diff}"));
        }
    }
    format!("/exercise/{paper_or_catalog_id}?{}", params.join("&"))
}

fn collect_flat_nodes(
    nodes: &[CatalogNode],
    children_map: &HashMap<String, Vec<CatalogNode>>,
    out: &mut Vec<(String, String)>,
) {
    for n in nodes {
        out.push((n.id.clone(), n.name.clone()));
        if let Some(loaded) = children_map.get(&n.id) {
            collect_flat_nodes(loaded, children_map, out);
        } else {
            collect_flat_nodes(&n.children, children_map, out);
        }
    }
}

fn seed_children_map(nodes: &[CatalogNode], map: &mut HashMap<String, Vec<CatalogNode>>) {
    for n in nodes {
        if !n.children.is_empty() {
            map.insert(n.id.clone(), n.children.clone());
            seed_children_map(&n.children, map);
        }
    }
}

#[component]
fn CatalogNodeView(
    node: CatalogNode,
    settings: RwSignal<PracticeSettings>,
    expanded: RwSignal<BTreeSet<String>>,
    children_map: RwSignal<HashMap<String, Vec<CatalogNode>>>,
    loading_children: RwSignal<BTreeSet<String>>,
    on_load_children: Callback<String>,
) -> AnyView {
    let node_id = node.id.clone();
    let node_id_toggle = node.id.clone();
    let node_id_check = node.id.clone();
    let node_id_children = node.id.clone();
    let node_id_loading = StoredValue::new(node.id.clone());
    let has_children = node.has_children || !node.children.is_empty();
    let pct = if node.total_count > 0 {
        ((node.done_count as f32 / node.total_count as f32) * 100.0).min(100.0)
    } else {
        node.mastery_rate.clamp(0.0, 100.0)
    };

    let exercise_href = move || build_exercise_url(&node_id, &settings.get());

    let node_children = Memo::new(move |_| {
        children_map
            .get()
            .get(&node_id_children)
            .cloned()
            .unwrap_or_default()
    });

    view! {
        <div class="qingmei-tree-node">
            <div class="qingmei-tree-row">
                <div class="qingmei-stack" style="gap:5px;flex:1;min-width:0;">
                    <div class="qingmei-row">
                        {if has_children {
                            let id_t = node_id_toggle.clone();
                            let id_c = node_id_check.clone();
                            view! {
                                <button
                                    type="button"
                                    class="qingmei-btn qingmei-btn--sm qingmei-btn--ghost"
                                    on:click=move |_| {
                                        let mut should_load = false;
                                        expanded.update(|set| {
                                            if !set.remove(&id_t) {
                                                set.insert(id_t.clone());
                                                if !children_map.get_untracked().contains_key(&id_t) {
                                                    should_load = true;
                                                }
                                            }
                                        });
                                        if should_load {
                                            on_load_children.run(id_t.clone());
                                        }
                                    }
                                >
                                    {move || if expanded.get().contains(&id_c) { "▾" } else { "▸" }}
                                </button>
                            }.into_any()
                        } else {
                            view! { <span style="width:24px;display:inline-block;text-align:center;color:var(--text-muted);">"·"</span> }.into_any()
                        }}
                        <span style="font-weight:600;">{node.name}</span>
                        <span class="qingmei-badge">
                            {format!("{}/{} 题", node.done_count, node.total_count)}
                        </span>
                        <span class="qingmei-badge qingmei-badge--accent">
                            {format!("熟练度 {:.0}%", node.mastery_rate.clamp(0.0, 100.0))}
                        </span>
                    </div>
                    <div class="qingmei-progress" style="max-width:340px;">
                        <div class="qingmei-progress-fill" style=format!("width:{pct:.1}%;")></div>
                    </div>
                </div>

                <A href=exercise_href attr:class="qingmei-btn qingmei-btn--sm qingmei-btn--primary">
                    "开始刷题"
                </A>
            </div>

            <Show when=move || has_children && expanded.get().contains(&node_id_check)>
                <div class="qingmei-tree-children">
                    <Show
                        when=move || !node_children.get().is_empty()
                        fallback=move || {
                            view! {
                                <div style="font-size:12.5px;color:var(--text-muted);padding:6px;">
                                    {move || {
                                        if node_id_loading.with_value(|id| loading_children.get().contains(id)) {
                                            "正在加载子节点..."
                                        } else {
                                            "暂无子节点"
                                        }
                                    }}
                                </div>
                            }
                        }
                    >
                        <For
                            each=move || node_children.get()
                            key=|child| (
                                child.id.clone(),
                                child.done_count,
                                child.total_count,
                                child.mastery_rate.to_bits(),
                            )
                            children=move |child| {
                                view! {
                                    <CatalogNodeView
                                        node=child
                                        settings=settings
                                        expanded=expanded
                                        children_map=children_map
                                        loading_children=loading_children
                                        on_load_children=on_load_children
                                    />
                                }
                            }
                        />
                    </Show>
                </div>
            </Show>
        </div>
    }
    .into_any()
}

#[component]
pub fn QuestionBankPage() -> impl IntoView {
    let ctx = expect_context::<AppContext>();
    let navigate = use_navigate();

    let section = RwSignal::new(BankSection::Catalog);
    let active_tab = RwSignal::new(QuestionBankTab::FakaoObjective1);
    let catalog_mode = RwSignal::new(CatalogMode::KnowledgeNetwork);

    let lobby = RwSignal::new(Option::<QuestionBankLobby>::None);
    let selected_subject_id = RwSignal::new(String::new());
    let catalog_nodes = RwSignal::new(Vec::<CatalogNode>::new());
    let catalog_children = RwSignal::new(HashMap::<String, Vec<CatalogNode>>::new());
    let loading_children = RwSignal::new(BTreeSet::<String>::new());
    let expanded_nodes = RwSignal::new(BTreeSet::<String>::new());
    let loading_catalog = RwSignal::new(false);
    let reload_tick = RwSignal::new(0u64);

    // Past exams state
    let past_exams = RwSignal::new(Vec::<PastExamYearGroup>::new());
    let past_exams_ver = RwSignal::new(0u64);
    let loading_past = RwSignal::new(false);

    // Request generation counters
    let lobby_seq = RwSignal::new(0u64);
    let catalog_seq = RwSignal::new(0u64);
    let past_seq = RwSignal::new(0u64);
    let smart_seq = RwSignal::new(0u64);

    // Smart group volume state
    let smart_filters = RwSignal::new(SmartVolumeFilterOptions::default());
    let smart_volumes = RwSignal::new(Vec::<SmartVolumeCatalogItem>::new());
    let smart_sel_subjects = RwSignal::new(BTreeSet::<String>::new());
    let smart_sel_years = RwSignal::new(BTreeSet::<String>::new());
    let smart_sel_types = RwSignal::new(BTreeSet::<String>::new());
    let smart_difficulty = RwSignal::new(String::new());
    let smart_count = RwSignal::new(20u32);
    let smart_exclude_done = RwSignal::new(true);
    let generating_smart = RwSignal::new(false);

    // Practice Settings Modal
    let settings_modal_open = RwSignal::new(false);
    let practice_settings = RwSignal::new(PracticeSettings {
        question_count: ctx.prefs.get_untracked().default_question_count.max(5),
        ..PracticeSettings::default()
    });

    // Clear Records Modal
    let clear_modal_open = RwSignal::new(false);
    let clear_scope = RwSignal::new(ClearRecordScope::Objective1);
    let clear_selected_ids = RwSignal::new(BTreeSet::<String>::new());
    let clear_all_flag = RwSignal::new(false);
    let clearing = RwSignal::new(false);

    let error_msg = RwSignal::new(Option::<String>::None);

    // Load lobby when exam type or reload_tick changes.
    Effect::new(move |_| {
        let biz = ctx.business_type.get();
        let _tick = reload_tick.get();
        let default_tab = match biz {
            BusinessType::Fakao => QuestionBankTab::FakaoObjective1,
            BusinessType::Fashuo => QuestionBankTab::FashuoObjective,
        };
        active_tab.set(default_tab);
        error_msg.set(None);
        let seq = crate::utils::next_req_seq(lobby_seq);
        spawn_local(async move {
            match ipc::qb_lobby(biz).await {
                Ok(data) => {
                    if !crate::utils::is_current_req(lobby_seq, seq) {
                        return;
                    }
                    let cur_sub = selected_subject_id.try_get_untracked().unwrap_or_default();
                    let still_exists = !cur_sub.is_empty()
                        && data
                            .subjects
                            .iter()
                            .any(|s| s.subject_id.as_deref().unwrap_or(&s.id) == cur_sub);
                    if !still_exists {
                        if let Some(first_sub) = data.subjects.first() {
                            let _ = selected_subject_id.try_set(
                                first_sub
                                    .subject_id
                                    .clone()
                                    .unwrap_or_else(|| first_sub.id.clone()),
                            );
                        } else {
                            let _ = selected_subject_id.try_set(String::new());
                        }
                    }
                    let _ = lobby.try_set(Some(data));
                }
                Err(err) => {
                    if crate::utils::is_current_req(lobby_seq, seq) {
                        let _ =
                            error_msg.try_set(Some(format!("加载题库大厅失败：{}", err.message)));
                    }
                }
            }
        });
    });

    // Load catalog tree when subject, mode, or reload_tick changes.
    Effect::new(move |_| {
        let biz = ctx.business_type.get();
        let subj = selected_subject_id.get();
        let mode = catalog_mode.get();
        let sec = section.get();
        let _tick = reload_tick.get();
        if sec != BankSection::Catalog || subj.is_empty() {
            return;
        }
        let seq = crate::utils::next_req_seq(catalog_seq);
        loading_catalog.set(true);
        expanded_nodes.set(BTreeSet::new());
        catalog_children.set(HashMap::new());
        loading_children.set(BTreeSet::new());
        spawn_local(async move {
            match ipc::qb_catalog_tree(biz, subj, None, mode).await {
                Ok(tree) => {
                    if !crate::utils::is_current_req(catalog_seq, seq) {
                        return;
                    }
                    let mut seeded = HashMap::new();
                    seed_children_map(&tree, &mut seeded);
                    let _ = catalog_children.try_set(seeded);
                    let _ = catalog_nodes.try_set(tree);
                }
                Err(err) => {
                    if crate::utils::is_current_req(catalog_seq, seq) {
                        let _ = error_msg.try_set(Some(format!("加载目录树失败：{}", err.message)));
                    }
                }
            }
            if crate::utils::is_current_req(catalog_seq, seq) {
                let _ = loading_catalog.try_set(false);
            }
        });
    });

    // Load past exams when PastExams section is active.
    Effect::new(move |_| {
        let biz = ctx.business_type.get();
        let tab = active_tab.get();
        let _tick = reload_tick.get();
        if section.get() != BankSection::PastExams {
            return;
        }
        let is_subj = matches!(
            tab,
            QuestionBankTab::FakaoSubjective | QuestionBankTab::FashuoSubjective
        );
        let seq = crate::utils::next_req_seq(past_seq);
        loading_past.set(true);
        spawn_local(async move {
            match ipc::qb_past_exams(biz, is_subj).await {
                Ok(groups) => {
                    if !crate::utils::is_current_req(past_seq, seq) {
                        return;
                    }
                    let _ = past_exams_ver.try_update(|v| *v = v.wrapping_add(1));
                    let _ = past_exams.try_set(groups);
                }
                Err(err) => {
                    if crate::utils::is_current_req(past_seq, seq) {
                        let _ =
                            error_msg.try_set(Some(format!("加载历年真题失败：{}", err.message)));
                    }
                }
            }
            if crate::utils::is_current_req(past_seq, seq) {
                let _ = loading_past.try_set(false);
            }
        });
    });

    // Load smart volume filters & existing volumes concurrently when SmartVolume section is active.
    Effect::new(move |_| {
        let biz = ctx.business_type.get();
        if section.get() != BankSection::SmartVolume {
            return;
        }
        let seq = crate::utils::next_req_seq(smart_seq);
        spawn_local(async move {
            let (filters_res, vols_res) = crate::utils::join2(
                ipc::qb_smart_volume_filters(biz),
                ipc::qb_smart_volumes(biz),
            )
            .await;
            if !crate::utils::is_current_req(smart_seq, seq) {
                return;
            }
            if let Ok(filters) = filters_res {
                let _ = smart_filters.try_set(filters);
            }
            if let Ok(vols) = vols_res {
                let _ = smart_volumes.try_set(vols);
            }
        });
    });

    let on_load_children = Callback::new(move |parent_id: String| {
        let biz = ctx.business_type.get_untracked();
        let subj = selected_subject_id.get_untracked();
        let mode = catalog_mode.get_untracked();
        let seq = catalog_seq.get_untracked();
        loading_children.update(|s| {
            s.insert(parent_id.clone());
        });
        spawn_local(async move {
            let res = ipc::qb_catalog_tree(biz, subj, Some(parent_id.clone()), mode).await;
            if !crate::utils::is_current_req(catalog_seq, seq) {
                return;
            }
            match res {
                Ok(children) => {
                    let _ = catalog_children.try_update(|map| {
                        seed_children_map(&children, map);
                        map.insert(parent_id.clone(), children);
                    });
                }
                Err(err) => {
                    ctx.notify(format!("加载子节点失败：{}", err.message));
                }
            }
            let _ = loading_children.try_update(|s| {
                s.remove(&parent_id);
            });
        });
    });

    let on_save_practice_settings = move |_| {
        let count = practice_settings.get_untracked().question_count;
        ctx.prefs.update(|p| p.default_question_count = count);
        let prefs = ctx.prefs.get_untracked();
        spawn_local(async move {
            let _ = ipc::prefs_save(prefs).await;
        });
        settings_modal_open.set(false);
        ctx.notify(format!("练习配置已更新（单次 {count} 题）"));
    };

    let on_confirm_clear_records = move |_| {
        let biz = ctx.business_type.get_untracked();
        let scope = clear_scope.get_untracked();
        let all = clear_all_flag.get_untracked();
        let ids: Vec<String> = clear_selected_ids.get_untracked().into_iter().collect();
        if !all && ids.is_empty() {
            ctx.notify("请至少选择一个知识点，或勾选清空全部记录");
            return;
        }
        clearing.set(true);
        spawn_local(async move {
            let req = ClearRecordRequest {
                business_type: biz,
                scope,
                catalog_ids: ids,
                clear_all: all,
            };
            match ipc::qb_clear_records(req).await {
                Ok(()) => {
                    ctx.notify("刷题记录已按所选范围清除");
                    let _ = clear_modal_open.try_set(false);
                    let _ = clear_selected_ids.try_set(BTreeSet::new());
                    let _ = clear_all_flag.try_set(false);
                    let _ = reload_tick.try_update(|t| *t = t.wrapping_add(1));
                }
                Err(err) => ctx.notify(format!("清除记录失败：{}", err.message)),
            }
            let _ = clearing.try_set(false);
        });
    };

    let nav_smart = navigate.clone();
    let on_generate_smart_volume = Callback::new(move |_: leptos::ev::MouseEvent| {
        let biz = ctx.business_type.get_untracked();
        generating_smart.set(true);
        let nav = nav_smart.clone();
        let req = SmartVolumeRequest {
            business_type: biz,
            subject_ids: smart_sel_subjects.get_untracked().into_iter().collect(),
            years: smart_sel_years.get_untracked().into_iter().collect(),
            question_type_ids: smart_sel_types.get_untracked().into_iter().collect(),
            difficulty: {
                let d = smart_difficulty.get_untracked();
                if d.is_empty() {
                    None
                } else {
                    Some(d)
                }
            },
            question_count: smart_count.get_untracked(),
            exclude_done: smart_exclude_done.get_untracked(),
        };
        spawn_local(async move {
            match ipc::qb_generate_smart_volume(req).await {
                Ok(vol) => {
                    let vid = vol.id.clone();
                    smart_volumes.update(|list| list.insert(0, vol));
                    ctx.notify("智能组卷已生成，正在进入练习");
                    nav(&format!("/exercise/{vid}"), Default::default());
                }
                Err(err) => ctx.notify(format!("智能组卷失败：{}", err.message)),
            }
            generating_smart.set(false);
        });
    });

    let flat_nodes_for_clear = Memo::new(move |_| {
        let mut out = Vec::new();
        let cmap = catalog_children.get();
        collect_flat_nodes(&catalog_nodes.get(), &cmap, &mut out);
        out
    });

    view! {
        <section class="qingmei-page">
            <div class="qingmei-page-header">
                <div>
                    <h1 class="qingmei-page-title">
                        {move || format!("{}题库大厅", ctx.business_type.get().display_name())}
                    </h1>
                    <p class="qingmei-page-subtitle">
                        "知识网 / 章节刷题、历年真题、智能组卷、速记刷题与按知识点清除记录。"
                    </p>
                </div>
                <div class="qingmei-row">
                    <A href="/search-question" attr:class="qingmei-btn qingmei-btn--sm">"⌕ 搜题"</A>
                    <Show when=move || ctx.business_type.get() == BusinessType::Fakao>
                        <A href="/selected-case" attr:class="qingmei-btn qingmei-btn--sm">"⚖ 精选案例"</A>
                    </Show>
                    <button
                        type="button"
                        class="qingmei-btn qingmei-btn--sm qingmei-btn--soft"
                        on:click=move |_| settings_modal_open.set(true)
                    >
                        {move || format!("⚙ 练习设置 ({}题)", practice_settings.get().question_count)}
                    </button>
                    <button
                        type="button"
                        class="qingmei-btn qingmei-btn--sm qingmei-btn--danger"
                        on:click=move |_| clear_modal_open.set(true)
                    >
                        "↺ 清除记录"
                    </button>
                </div>
            </div>

            // Exam-Specific Tabs (Fakao Obj1/Obj2/Subj or Fashuo Obj/Subj)
            <div class="qingmei-tabs">
                {move || {
                    let tabs = lobby
                        .get()
                        .map(|l| l.tabs)
                        .filter(|t| !t.is_empty())
                        .unwrap_or_else(|| default_tabs_for(ctx.business_type.get()));
                    tabs.into_iter()
                        .map(|tab| {
                            view! {
                                <button
                                    type="button"
                                    class=move || if active_tab.get() == tab { "qingmei-tab qingmei-tab--active" } else { "qingmei-tab" }
                                    on:click=move |_| active_tab.set(tab)
                                >
                                    {tab_label(tab)}
                                </button>
                            }
                        })
                        .collect_view()
                }}
            </div>

            // Section Switcher (Catalog / Past Exams / Smart Volume / Suji)
            <div class="qingmei-chip-bar">
                <button
                    type="button"
                    class=move || if section.get() == BankSection::Catalog { "qingmei-chip qingmei-chip--active" } else { "qingmei-chip" }
                    on:click=move |_| section.set(BankSection::Catalog)
                >
                    "知识网 / 章节刷题"
                </button>
                <button
                    type="button"
                    class=move || if section.get() == BankSection::PastExams { "qingmei-chip qingmei-chip--active" } else { "qingmei-chip" }
                    on:click=move |_| section.set(BankSection::PastExams)
                >
                    "历年真题"
                </button>
                <button
                    type="button"
                    class=move || if section.get() == BankSection::SmartVolume { "qingmei-chip qingmei-chip--active" } else { "qingmei-chip" }
                    on:click=move |_| section.set(BankSection::SmartVolume)
                >
                    "智能组卷"
                </button>
                <button
                    type="button"
                    class=move || if section.get() == BankSection::Suji { "qingmei-chip qingmei-chip--active" } else { "qingmei-chip" }
                    on:click=move |_| section.set(BankSection::Suji)
                >
                    "速记刷题"
                </button>
            </div>

            <Show when=move || error_msg.get().is_some()>
                <div class="qingmei-alert qingmei-alert--danger">
                    {move || error_msg.get().unwrap_or_default()}
                </div>
            </Show>

            // Section 1: Knowledge-Net / Chapter Tree
            <Show when=move || section.get() == BankSection::Catalog>
                <div class="qingmei-card qingmei-stack">
                    <div class="qingmei-row-between">
                        <div class="qingmei-chip-bar">
                            <For
                                each=move || lobby.get().map(|l| l.subjects).unwrap_or_default()
                                key=|s| (s.id.clone(), s.done_count, s.total_count)
                                children=move |subj| {
                                    let sid = subj.subject_id.clone().unwrap_or_else(|| subj.id.clone());
                                    let sid_check = sid.clone();
                                    let sid_set = sid.clone();
                                    view! {
                                        <button
                                            type="button"
                                            class=move || {
                                                if selected_subject_id.get() == sid_check {
                                                    "qingmei-chip qingmei-chip--active"
                                                } else {
                                                    "qingmei-chip"
                                                }
                                            }
                                            on:click=move |_| selected_subject_id.set(sid_set.clone())
                                        >
                                            {format!("{} ({}/{})", subj.name, subj.done_count, subj.total_count)}
                                        </button>
                                    }
                                }
                            />
                        </div>

                        <div class="qingmei-row">
                            <button
                                type="button"
                                class=move || if catalog_mode.get() == CatalogMode::KnowledgeNetwork { "qingmei-btn qingmei-btn--sm qingmei-btn--primary" } else { "qingmei-btn qingmei-btn--sm" }
                                on:click=move |_| catalog_mode.set(CatalogMode::KnowledgeNetwork)
                            >
                                "知识网"
                            </button>
                            <button
                                type="button"
                                class=move || if catalog_mode.get() == CatalogMode::Chapter { "qingmei-btn qingmei-btn--sm qingmei-btn--primary" } else { "qingmei-btn qingmei-btn--sm" }
                                on:click=move |_| catalog_mode.set(CatalogMode::Chapter)
                            >
                                "章节树"
                            </button>
                        </div>
                    </div>

                    <Show
                        when=move || !loading_catalog.get()
                        fallback=|| view! { <div class="qingmei-empty">"正在加载知识点目录树..."</div> }
                    >
                        <Show
                            when=move || !catalog_nodes.get().is_empty()
                            fallback=|| view! {
                                <div class="qingmei-empty">"暂无目录数据，请选择学科或登录后刷新。"</div>
                            }
                        >
                            <div>
                                <For
                                    each=move || catalog_nodes.get()
                                    key=|n| (
                                        n.id.clone(),
                                        n.done_count,
                                        n.total_count,
                                        n.mastery_rate.to_bits(),
                                    )
                                    children=move |node| {
                                        view! {
                                            <CatalogNodeView
                                                node=node
                                                settings=practice_settings
                                                expanded=expanded_nodes
                                                children_map=catalog_children
                                                loading_children=loading_children
                                                on_load_children=on_load_children
                                            />
                                        }
                                    }
                                />
                            </div>
                        </Show>
                    </Show>
                </div>
            </Show>

            // Section 2: Past Exams by Year
            <Show when=move || section.get() == BankSection::PastExams>
                <div class="qingmei-card qingmei-stack">
                    <div class="qingmei-card-header" style="margin-bottom:0;">
                        <h2 class="qingmei-card-title">"历年真题（按年份分组）"</h2>
                        <span class="qingmei-badge qingmei-badge--accent">
                            {move || tab_label(active_tab.get())}
                        </span>
                    </div>
                    <Show
                        when=move || !loading_past.get()
                        fallback=|| view! { <div class="qingmei-empty">"正在加载历年真题试卷..."</div> }
                    >
                        <Show
                            when=move || !past_exams.get().is_empty()
                            fallback=|| view! { <div class="qingmei-empty">"暂无历年真题记录"</div> }
                        >
                            <For
                                each=move || {
                                    let ver = past_exams_ver.get();
                                    past_exams
                                        .get()
                                        .into_iter()
                                        .map(move |g| (ver, g))
                                        .collect::<Vec<_>>()
                                }
                                key=|(ver, g)| (*ver, g.year.clone())
                                children=move |(_, group)| {
                                    view! {
                                        <div class="qingmei-stack" style="gap:8px;">
                                            <h3 style="margin:6px 0 0;font-size:15px;color:var(--accent);">
                                                {format!("{} 年真题", group.year)}
                                            </h3>
                                            <div class="qingmei-grid-2">
                                                {group
                                                    .papers
                                                    .into_iter()
                                                    .map(|paper| {
                                                        let href = format!("/exercise/{}", paper.paper_id);
                                                        view! {
                                                            <div class="qingmei-stat-card">
                                                                <div class="qingmei-row-between">
                                                                    <strong>{paper.title}</strong>
                                                                    {if paper.is_subjective {
                                                                        view! { <span class="qingmei-badge qingmei-badge--warning">"主观"</span> }.into_any()
                                                                    } else {
                                                                        view! { <span class="qingmei-badge qingmei-badge--info">"客观"</span> }.into_any()
                                                                    }}
                                                                </div>
                                                                <div class="qingmei-row-between" style="font-size:12.5px;color:var(--text-muted);">
                                                                    <span>{format!("进度 {}/{} 题", paper.done_count, paper.total_count)}</span>
                                                                    {paper.score.map(|s| view! { <span>{format!("得分 {:.1}", s)}</span> })}
                                                                </div>
                                                                <div>
                                                                    <A href=href attr:class="qingmei-btn qingmei-btn--sm qingmei-btn--primary">
                                                                        "进入真题模拟"
                                                                    </A>
                                                                </div>
                                                            </div>
                                                        }
                                                    })
                                                    .collect_view()}
                                            </div>
                                        </div>
                                    }
                                }
                            />
                        </Show>
                    </Show>
                </div>
            </Show>

            // Section 3: Smart Group Volume Wizard
            <Show when=move || section.get() == BankSection::SmartVolume>
                <div class="qingmei-grid-2">
                    <div class="qingmei-card qingmei-stack">
                        <h2 class="qingmei-card-title">"智能组卷向导"</h2>

                        <div class="qingmei-field">
                            <span class="qingmei-field-label">"1. 选择考查学科（可多选，不选则全部）"</span>
                            <div class="qingmei-chip-bar">
                                <For
                                    each=move || smart_filters.get().subjects
                                    key=|o| o.id.clone()
                                    children=move |opt| {
                                        let id_c = opt.id.clone();
                                        let id_t = opt.id.clone();
                                        view! {
                                            <button
                                                type="button"
                                                class=move || if smart_sel_subjects.get().contains(&id_c) { "qingmei-chip qingmei-chip--active" } else { "qingmei-chip" }
                                                on:click=move |_| {
                                                    smart_sel_subjects.update(|s| {
                                                        if !s.remove(&id_t) {
                                                            s.insert(id_t.clone());
                                                        }
                                                    });
                                                }
                                            >
                                                {opt.label}
                                            </button>
                                        }
                                    }
                                />
                            </div>
                        </div>

                        <div class="qingmei-field">
                            <span class="qingmei-field-label">"2. 选择年份范围"</span>
                            <div class="qingmei-chip-bar">
                                <For
                                    each=move || smart_filters.get().years
                                    key=|o| o.id.clone()
                                    children=move |opt| {
                                        let id_c = opt.id.clone();
                                        let id_t = opt.id.clone();
                                        view! {
                                            <button
                                                type="button"
                                                class=move || if smart_sel_years.get().contains(&id_c) { "qingmei-chip qingmei-chip--active" } else { "qingmei-chip" }
                                                on:click=move |_| {
                                                    smart_sel_years.update(|s| {
                                                        if !s.remove(&id_t) {
                                                            s.insert(id_t.clone());
                                                        }
                                                    });
                                                }
                                            >
                                                {opt.label}
                                            </button>
                                        }
                                    }
                                />
                            </div>
                        </div>

                        <div class="qingmei-field">
                            <span class="qingmei-field-label">"3. 题型与难度"</span>
                            <div class="qingmei-chip-bar">
                                <For
                                    each=move || smart_filters.get().question_types
                                    key=|o| o.id.clone()
                                    children=move |opt| {
                                        let id_c = opt.id.clone();
                                        let id_t = opt.id.clone();
                                        view! {
                                            <button
                                                type="button"
                                                class=move || if smart_sel_types.get().contains(&id_c) { "qingmei-chip qingmei-chip--active" } else { "qingmei-chip" }
                                                on:click=move |_| {
                                                    smart_sel_types.update(|s| {
                                                        if !s.remove(&id_t) {
                                                            s.insert(id_t.clone());
                                                        }
                                                    });
                                                }
                                            >
                                                {opt.label}
                                            </button>
                                        }
                                    }
                                />
                            </div>
                            <select
                                class="qingmei-select"
                                on:change=move |ev| smart_difficulty.set(event_target_value(&ev))
                            >
                                <option value="">"全部难度"</option>
                                <For
                                    each=move || smart_filters.get().difficulties
                                    key=|o| o.id.clone()
                                    children=move |opt| {
                                        view! { <option value=opt.id>{opt.label}</option> }
                                    }
                                />
                            </select>
                        </div>

                        <div class="qingmei-row-between">
                            <div class="qingmei-row">
                                <span class="qingmei-field-label">"题量："</span>
                                {[10u32, 20, 30, 50]
                                    .into_iter()
                                    .map(|c| {
                                        view! {
                                            <button
                                                type="button"
                                                class=move || if smart_count.get() == c { "qingmei-chip qingmei-chip--active" } else { "qingmei-chip" }
                                                on:click=move |_| smart_count.set(c)
                                            >
                                                {format!("{c}题")}
                                            </button>
                                        }
                                    })
                                    .collect_view()}
                            </div>
                            <label class="qingmei-row" style="cursor:pointer;font-size:13.5px;">
                                <input
                                    type="checkbox"
                                    prop:checked=move || smart_exclude_done.get()
                                    on:change=move |ev| smart_exclude_done.set(event_target_checked(&ev))
                                />
                                <span>"排除已做题目"</span>
                            </label>
                        </div>

                        <button
                            type="button"
                            class="qingmei-btn qingmei-btn--primary"
                            disabled=move || generating_smart.get()
                            on:click=move |ev| on_generate_smart_volume.run(ev)
                        >
                            {move || if generating_smart.get() { "正在智能组卷..." } else { "一键生成专属试卷并作答" }}
                        </button>
                    </div>

                    <div class="qingmei-card qingmei-stack">
                        <h2 class="qingmei-card-title">"已生成的智能组卷"</h2>
                        <Show
                            when=move || !smart_volumes.get().is_empty()
                            fallback=|| view! { <div class="qingmei-empty">"暂无已保存的智能组卷"</div> }
                        >
                            <For
                                each=move || smart_volumes.get()
                                key=|v| (v.id.clone(), v.done_count, v.total_count)
                                children=move |vol| {
                                    let href = format!("/exercise/{}", vol.id);
                                    view! {
                                        <div class="qingmei-tree-row" style="border:1px solid var(--border);border-radius:var(--radius-sm);">
                                            <div>
                                                <div style="font-weight:600;">{vol.title}</div>
                                                <div style="font-size:12px;color:var(--text-muted);">
                                                    {format!("进度 {}/{} 题", vol.done_count, vol.total_count)}
                                                    {vol.accuracy.map(|a| format!(" · 正确率 {:.1}%", a)).unwrap_or_default()}
                                                </div>
                                            </div>
                                            <A href=href attr:class="qingmei-btn qingmei-btn--sm qingmei-btn--soft">"继续练习"</A>
                                        </div>
                                    }
                                }
                            />
                        </Show>
                    </div>
                </div>
            </Show>

            // Section 4: Suji Recite Entry
            <Show when=move || section.get() == BankSection::Suji>
                <div class="qingmei-card qingmei-stack">
                    <h2 class="qingmei-card-title">"速记刷题与高频考点快背"</h2>
                    <p style="margin:0;color:var(--text-secondary);">
                        "适合碎片时间巩固核心法条、罪名构成要件与高频易混考点。可直接启动速记训练或配合 985 背诵卡片与离线法条汇编复习。"
                    </p>
                    <div class="qingmei-row">
                        <A href="/exercise/suji-default?count=15" attr:class="qingmei-btn qingmei-btn--primary">
                            "开始速记刷题（15 题）"
                        </A>
                        <A href="/laws-recite" attr:class="qingmei-btn qingmei-btn--soft">
                            "前往 985 背诵卡片 & 电子法条"
                        </A>
                    </div>
                </div>
            </Show>

            // Practice Settings Modal
            <Modal open=settings_modal_open title="刷题练习设置">
                <div class="qingmei-stack">
                    <div class="qingmei-field">
                        <span class="qingmei-field-label">"每次出题数量"</span>
                        <div class="qingmei-chip-bar">
                            {[5u32, 10, 15, 20, 30, 50]
                                .into_iter()
                                .map(|n| {
                                    view! {
                                        <button
                                            type="button"
                                            class=move || if practice_settings.get().question_count == n { "qingmei-chip qingmei-chip--active" } else { "qingmei-chip" }
                                            on:click=move |_| practice_settings.update(|s| s.question_count = n)
                                        >
                                            {format!("{n} 题")}
                                        </button>
                                    }
                                })
                                .collect_view()}
                        </div>
                    </div>

                    <div class="qingmei-grid-2">
                        <div class="qingmei-field">
                            <label class="qingmei-field-label">"起始年份（可选）"</label>
                            <input
                                type="number"
                                class="qingmei-input"
                                placeholder="例如 2018"
                                prop:value=move || practice_settings.get().start_year.map(|y| y.to_string()).unwrap_or_default()
                                on:input=move |ev| {
                                    let v = event_target_value(&ev).parse::<u32>().ok();
                                    practice_settings.update(|s| s.start_year = v);
                                }
                            />
                        </div>
                        <div class="qingmei-field">
                            <label class="qingmei-field-label">"结束年份（可选）"</label>
                            <input
                                type="number"
                                class="qingmei-input"
                                placeholder="例如 2025"
                                prop:value=move || practice_settings.get().end_year.map(|y| y.to_string()).unwrap_or_default()
                                on:input=move |ev| {
                                    let v = event_target_value(&ev).parse::<u32>().ok();
                                    practice_settings.update(|s| s.end_year = v);
                                }
                            />
                        </div>
                    </div>

                    <div class="qingmei-field">
                        <label class="qingmei-field-label">"题目难度筛选"</label>
                        <select
                            class="qingmei-select"
                            prop:value=move || practice_settings.get().difficulty.unwrap_or_default()
                            on:change=move |ev| {
                                let v = event_target_value(&ev);
                                practice_settings.update(|s| s.difficulty = if v.is_empty() { None } else { Some(v) });
                            }
                        >
                            <option value="">"不限难度"</option>
                            <option value="easy">"基础 / 易"</option>
                            <option value="medium">"进阶 / 中"</option>
                            <option value="hard">"难题 / 高频易错"</option>
                        </select>
                    </div>

                    <label class="qingmei-row" style="cursor:pointer;">
                        <input
                            type="checkbox"
                            prop:checked=move || practice_settings.get().exclude_done
                            on:change=move |ev| practice_settings.update(|s| s.exclude_done = event_target_checked(&ev))
                        />
                        <span>"仅刷未做题目（排除已做）"</span>
                    </label>
                    <label class="qingmei-row" style="cursor:pointer;">
                        <input
                            type="checkbox"
                            prop:checked=move || practice_settings.get().only_wrong
                            on:change=move |ev| practice_settings.update(|s| s.only_wrong = event_target_checked(&ev))
                        />
                        <span>"仅抽取错题强化重练"</span>
                    </label>
                    <label class="qingmei-row" style="cursor:pointer;">
                        <input
                            type="checkbox"
                            prop:checked=move || practice_settings.get().deduplicate_knowledge
                            on:change=move |ev| practice_settings.update(|s| s.deduplicate_knowledge = event_target_checked(&ev))
                        />
                        <span>"开启知识点排重（避免同考点连续重复出题）"</span>
                    </label>

                    <div class="qingmei-row" style="justify-content:flex-end;">
                        <button type="button" class="qingmei-btn" on:click=move |_| settings_modal_open.set(false)>"取消"</button>
                        <button type="button" class="qingmei-btn qingmei-btn--primary" on:click=on_save_practice_settings>"应用设置"</button>
                    </div>
                </div>
            </Modal>

            // Clear Records Modal (按知识点重置刷题记录)
            <Modal open=clear_modal_open title="清除刷题记录（按知识点重置）">
                <div class="qingmei-stack">
                    <div class="qingmei-alert qingmei-alert--warning">
                        "清除记录将重置所选知识点或范围内的做题进度，请谨慎操作。"
                    </div>

                    <div class="qingmei-field">
                        <span class="qingmei-field-label">"清除范围"</span>
                        <div class="qingmei-chip-bar">
                            {[
                                (ClearRecordScope::Objective1, "客观一"),
                                (ClearRecordScope::Objective2, "客观二"),
                                (ClearRecordScope::Subjective, "主观题"),
                                (ClearRecordScope::Suji, "速记刷题"),
                            ]
                                .into_iter()
                                .map(|(sc, lbl)| {
                                    view! {
                                        <button
                                            type="button"
                                            class=move || if clear_scope.get() == sc { "qingmei-chip qingmei-chip--active" } else { "qingmei-chip" }
                                            on:click=move |_| clear_scope.set(sc)
                                        >
                                            {lbl}
                                        </button>
                                    }
                                })
                                .collect_view()}
                        </div>
                    </div>

                    <label class="qingmei-row" style="cursor:pointer;">
                        <input
                            type="checkbox"
                            prop:checked=move || clear_all_flag.get()
                            on:change=move |ev| clear_all_flag.set(event_target_checked(&ev))
                        />
                        <strong>"清空当前范围下的全部做题记录"</strong>
                    </label>

                    <Show when=move || !clear_all_flag.get()>
                        <div class="qingmei-field">
                            <span class="qingmei-field-label">"按知识点勾选需要重置的目录节点："</span>
                            <div style="max-height:220px;overflow-y:auto;border:1px solid var(--border);border-radius:var(--radius-sm);padding:10px;">
                                <Show
                                    when=move || !flat_nodes_for_clear.get().is_empty()
                                    fallback=|| view! { <span style="font-size:13px;color:var(--text-muted);">"当前目录为空，可勾选上方清空全部。"</span> }
                                >
                                    <For
                                        each=move || flat_nodes_for_clear.get()
                                        key=|(id, _)| id.clone()
                                        children=move |(id, name)| {
                                            let id_c = id.clone();
                                            let id_t = id.clone();
                                            view! {
                                                <label class="qingmei-row" style="padding:4px 0;cursor:pointer;">
                                                    <input
                                                        type="checkbox"
                                                        prop:checked=move || clear_selected_ids.get().contains(&id_c)
                                                        on:change=move |_| {
                                                            clear_selected_ids.update(|s| {
                                                                if !s.remove(&id_t) {
                                                                    s.insert(id_t.clone());
                                                                }
                                                            });
                                                        }
                                                    />
                                                    <span style="font-size:13.5px;">{name}</span>
                                                </label>
                                            }
                                        }
                                    />
                                </Show>
                            </div>
                        </div>
                    </Show>

                    <div class="qingmei-row" style="justify-content:flex-end;">
                        <button type="button" class="qingmei-btn" on:click=move |_| clear_modal_open.set(false)>"取消"</button>
                        <button
                            type="button"
                            class="qingmei-btn qingmei-btn--danger"
                            disabled=move || clearing.get()
                            on:click=on_confirm_clear_records
                        >
                            {move || if clearing.get() { "清除中..." } else { "确认清除记录" }}
                        </button>
                    </div>
                </div>
            </Modal>
        </section>
    }
}

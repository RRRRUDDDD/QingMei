//! Shared formatting, calendar date math, HTML sanitization, and small UI helpers
//! for the Course, Study Center, Quiz, Experience & News pages.

use leptos::prelude::*;
use zhuma_shared::ScheduleStatus;

/// Formats a duration in seconds as `HH:MM:SS` or `MM:SS`.
pub fn format_duration(secs: u64) -> String {
    let h = secs / 3600;
    let m = (secs % 3600) / 60;
    let s = secs % 60;
    if h > 0 {
        format!("{h:02}:{m:02}:{s:02}")
    } else {
        format!("{m:02}:{s:02}")
    }
}

/// Formats study duration nicely for leaderboards (e.g. `2小时15分` or `18分钟`).
pub fn format_study_duration(secs: u64) -> String {
    let h = secs / 3600;
    let m = (secs % 3600) / 60;
    if h > 0 {
        format!("{h}小时{m}分")
    } else if m > 0 {
        format!("{m}分钟")
    } else {
        format!("{secs}秒")
    }
}

/// Formats bytes into human-readable KB / MB.
pub fn format_file_size(bytes: u64) -> String {
    if bytes >= 1024 * 1024 {
        format!("{:.1} MB", bytes as f64 / (1024.0 * 1024.0))
    } else if bytes >= 1024 {
        format!("{:.0} KB", bytes as f64 / 1024.0)
    } else {
        format!("{bytes} B")
    }
}

/// Returns human label and CSS dot class for a `ScheduleStatus`.
pub fn schedule_status_meta(status: ScheduleStatus) -> (&'static str, &'static str, &'static str) {
    match status {
        ScheduleStatus::Learned => ("已学习", "zhuma-dot-learned", "zhuma-c-badge-emerald"),
        ScheduleStatus::Unlearned => ("未学习", "zhuma-dot-unlearned", "zhuma-c-badge-red"),
        ScheduleStatus::Pending => ("待学习", "zhuma-dot-pending", "zhuma-c-badge-amber"),
        ScheduleStatus::LiveUpcoming => ("直播/其他", "zhuma-dot-live", "zhuma-c-badge"),
    }
}

/// Simple pure-Rust civil date (`YYYY-MM-DD`) without external date crates.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct SimpleDate {
    pub year: i32,
    pub month: u32,
    pub day: u32,
}

impl SimpleDate {
    pub fn today() -> Self {
        #[cfg(target_arch = "wasm32")]
        {
            let d = js_sys::Date::new_0();
            Self {
                year: d.get_full_year() as i32,
                month: d.get_month() + 1,
                day: d.get_date(),
            }
        }
        #[cfg(not(target_arch = "wasm32"))]
        {
            Self {
                year: 2026,
                month: 5,
                day: 1,
            }
        }
    }

    pub fn format_ymd(self) -> String {
        format!("{:04}-{:02}-{:02}", self.year, self.month, self.day)
    }

    pub fn format_ym(self) -> String {
        format!("{:04}-{:02}", self.year, self.month)
    }

    pub fn is_leap(year: i32) -> bool {
        (year % 4 == 0 && year % 100 != 0) || (year % 400 == 0)
    }

    pub fn days_in_month(year: i32, month: u32) -> u32 {
        match month {
            1 | 3 | 5 | 7 | 8 | 10 | 12 => 31,
            4 | 6 | 9 | 11 => 30,
            2 => {
                if Self::is_leap(year) {
                    29
                } else {
                    28
                }
            }
            _ => 30,
        }
    }

    /// Returns weekday where Monday = 0 .. Sunday = 6 (Sakamoto's algorithm).
    pub fn weekday_mon0(self) -> u32 {
        const T: [i32; 12] = [0, 3, 2, 5, 0, 3, 5, 1, 4, 6, 2, 4];
        let mut y = self.year;
        if self.month < 3 {
            y -= 1;
        }
        let sun0 = (y + y / 4 - y / 100 + y / 400 + T[(self.month - 1) as usize] + self.day as i32)
            .rem_euclid(7) as u32;
        (sun0 + 6) % 7
    }

    pub fn add_days(self, delta: i32) -> Self {
        let mut y = self.year;
        let mut m = self.month;
        let mut d = self.day as i32 + delta;
        while d > Self::days_in_month(y, m) as i32 {
            d -= Self::days_in_month(y, m) as i32;
            m += 1;
            if m > 12 {
                m = 1;
                y += 1;
            }
        }
        while d < 1 {
            if m == 1 {
                m = 12;
                y -= 1;
            } else {
                m -= 1;
            }
            d += Self::days_in_month(y, m) as i32;
        }
        Self {
            year: y,
            month: m,
            day: d as u32,
        }
    }

    pub fn shift_month(self, delta_months: i32) -> Self {
        let total = self.year * 12 + (self.month as i32 - 1) + delta_months;
        let y = total.div_euclid(12);
        let m = (total.rem_euclid(12) + 1) as u32;
        let max_d = Self::days_in_month(y, m);
        Self {
            year: y,
            month: m,
            day: self.day.min(max_d),
        }
    }
}

/// Sanitizes Feishu/Lark and course rich-text HTML:
/// - Strips `<script>`, `<iframe>`, `<object>`, `<embed>` blocks.
/// - Neutralizes `javascript:` URLs and commercial/mall/tracking URLs.
pub fn sanitize_rich_html(raw: &str) -> String {
    let mut out = strip_tag_block(raw, "script");
    out = strip_tag_block(&out, "iframe");
    out = strip_tag_block(&out, "object");
    out = strip_tag_block(&out, "embed");
    out = out.replace("javascript:", "#");
    out = out.replace("JAVASCRIPT:", "#");

    // Neutralize any commercial/mall/marketing paths so zero mall navigation leaks in.
    for blocked in [
        "/fakao/recommend",
        "/fakao/book",
        "/fakao/points",
        "/fakao/my/orders",
        "/fakao/my/orderBind",
        "/fakao/my/coupon",
        "/fakao/my/levelinfo",
        "static.meiqia.com",
        "hm.baidu.com",
        "sentry.zhongheschool.com",
    ] {
        if out.contains(blocked) {
            out = out.replace(blocked, "#blocked-commercial-link");
        }
    }
    out
}

fn strip_tag_block(input: &str, tag: &str) -> String {
    let lower = input.to_ascii_lowercase();
    let open_pat = format!("<{tag}");
    let close_pat = format!("</{tag}>");
    let mut result = String::with_capacity(input.len());
    let mut cursor = 0;

    while let Some(rel_start) = lower[cursor..].find(&open_pat) {
        let start = cursor + rel_start;
        result.push_str(&input[cursor..start]);
        if let Some(rel_end) = lower[start..].find(&close_pat) {
            cursor = start + rel_end + close_pat.len();
        } else {
            cursor = input.len();
            break;
        }
    }
    if cursor < input.len() {
        result.push_str(&input[cursor..]);
    }
    result
}

/// Reusable pagination bar for course/study/quiz/experience/news lists.
#[component]
pub fn PaginationBar(
    page: RwSignal<u32>,
    has_more: Signal<bool>,
    total: Signal<u64>,
) -> impl IntoView {
    view! {
        <div class="zhuma-c-pagination">
            <button
                type="button"
                class="zhuma-c-btn"
                disabled=move || page.get() <= 1
                on:click=move |_| {
                    page.update(|p| {
                        if *p > 1 {
                            *p -= 1;
                        }
                    })
                }
            >
                "上一页"
            </button>
            <span class="zhuma-course-meta">
                {move || format!("第 {} 页 · 共 {} 条", page.get(), total.get())}
            </span>
            <button
                type="button"
                class="zhuma-c-btn"
                disabled=move || !has_more.get()
                on:click=move |_| page.update(|p| *p += 1)
            >
                "下一页"
            </button>
        </div>
    }
}

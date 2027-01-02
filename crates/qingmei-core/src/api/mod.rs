//! Pure-Rust domain API modules for Zhuma (non-mall learning modules only).
//!
//! Each domain module exposes a lightweight borrowed handle (`<'a>`) constructed
//! from [`crate::client::QingMeiClient`].

use qingmei_shared::BusinessType;
use reqwest::Method;
use serde::de::DeserializeOwned;
use serde_json::Value;

use crate::client::{ApiEnvelope, ApiHost, QingMeiClient};
use crate::error::{QingMeiError, QingMeiResult};

pub mod courses;
pub mod exercise;
pub mod laws_recite;
pub mod personal_bank;
pub mod question_bank;
pub mod quiz_news;
pub mod session;
pub mod study_center;

/// Sends a `POST` request to `MAIN` where `data` may legitimately be `null` or `{}`.
pub(crate) async fn post_main_unit(
    client: &QingMeiClient,
    api_path: &str,
    body: &Value,
) -> QingMeiResult<()> {
    let envelope: ApiEnvelope<Value> = client
        .request_envelope(ApiHost::Main, Method::POST, api_path, &[], Some(body), &[])
        .await?;
    unwrap_envelope_opt(client, envelope).await?;
    Ok(())
}

/// Sends a `POST` request to `MAIN` and returns `Ok(Option<T>)` (accepting `data: null`).
pub(crate) async fn post_main_opt<T: DeserializeOwned>(
    client: &QingMeiClient,
    api_path: &str,
    body: &Value,
) -> QingMeiResult<Option<T>> {
    let envelope: ApiEnvelope<T> = client
        .request_envelope(ApiHost::Main, Method::POST, api_path, &[], Some(body), &[])
        .await?;
    unwrap_envelope_opt(client, envelope).await
}

/// Sends a `GET` request to `MAIN` and returns `Ok(Option<T>)` (accepting `data: null`).
pub(crate) async fn get_main_opt<T: DeserializeOwned>(
    client: &QingMeiClient,
    api_path: &str,
    query: &[(&str, String)],
) -> QingMeiResult<Option<T>> {
    let envelope: ApiEnvelope<T> = client
        .request_envelope(ApiHost::Main, Method::GET, api_path, query, None, &[])
        .await?;
    unwrap_envelope_opt(client, envelope).await
}

/// Sends a `GET` request to `CDN` and returns `Ok(Option<T>)` (accepting `data: null`).
pub(crate) async fn get_cdn_opt<T: DeserializeOwned>(
    client: &QingMeiClient,
    api_path: &str,
    query: &[(&str, String)],
) -> QingMeiResult<Option<T>> {
    let envelope: ApiEnvelope<T> = client
        .request_envelope(ApiHost::Cdn, Method::GET, api_path, query, None, &[])
        .await?;
    unwrap_envelope_opt(client, envelope).await
}

async fn unwrap_envelope_opt<T>(
    _client: &QingMeiClient,
    envelope: ApiEnvelope<T>,
) -> QingMeiResult<Option<T>> {
    if !envelope.is_ok() {
        return Err(QingMeiError::Api {
            status: envelope.status,
            code: envelope.code_string(),
            message: envelope
                .msg
                .unwrap_or_else(|| "请求失败，请稍后重试".into()),
            trace_id: envelope.trace_id,
        });
    }

    Ok(envelope.data)
}

/// Runs a batch of futures with at most `max_concurrency` in flight at once,
/// preserving exact input order and remaining strictly `Send` whenever `Fut: Send`.
pub(crate) async fn run_bounded<T, Fut>(items: Vec<Fut>, max_concurrency: usize) -> Vec<T>
where
    Fut: std::future::Future<Output = T>,
{
    let limit = max_concurrency.max(1);
    let total = items.len();
    if total == 0 {
        return Vec::new();
    }
    let mut iter = items.into_iter().enumerate();
    let mut results: Vec<Option<T>> = (0..total).map(|_| None).collect();
    let mut active: Vec<(usize, std::pin::Pin<Box<Fut>>)> = Vec::with_capacity(limit);
    let mut exhausted = false;

    std::future::poll_fn(|cx| {
        let mut poll_from = 0usize;
        loop {
            while !exhausted && active.len() < limit {
                match iter.next() {
                    Some((idx, fut)) => {
                        active.push((idx, Box::pin(fut)));
                    }
                    None => {
                        exhausted = true;
                    }
                }
            }

            let mut completed_any = false;
            let mut i = poll_from;
            while i < active.len() {
                match active[i].1.as_mut().poll(cx) {
                    std::task::Poll::Ready(val) => {
                        let (idx, _) = active.swap_remove(i);
                        results[idx] = Some(val);
                        completed_any = true;
                    }
                    std::task::Poll::Pending => {
                        i += 1;
                    }
                }
            }

            if active.is_empty() && exhausted {
                return std::task::Poll::Ready(());
            }
            if !completed_any || exhausted {
                return std::task::Poll::Pending;
            }
            poll_from = active.len();
        }
    })
    .await;

    results.into_iter().flatten().collect()
}

/// Returns the stored user ID if currently signed in.
pub(crate) fn current_user_id(client: &QingMeiClient) -> Option<String> {
    client
        .session_store()
        .load()
        .ok()
        .flatten()
        .and_then(|c| c.user_id)
        .filter(|s| !s.is_empty())
}

/// Returns `true` if a non-empty auth token is currently stored.
pub(crate) fn is_authenticated(client: &QingMeiClient) -> bool {
    client
        .session_store()
        .load()
        .ok()
        .flatten()
        .is_some_and(|c| !c.mtoken.is_empty())
}

/// Returns the active business type from the client's in-memory cache (avoids repeated disk reads).
pub(crate) fn current_business_type(client: &QingMeiClient) -> BusinessType {
    client.current_business_type()
}

/// Converts a string ID into a JSON integer when numeric without leading zeros (fitting `i64`),
/// else preserves it as a JSON string (e.g. `"01"` stays `"01"`).
pub(crate) fn json_id_value(id: &str) -> Value {
    let trimmed = id.trim();
    let digits = trimmed.strip_prefix('-').unwrap_or(trimmed);
    let has_leading_zero = digits.len() > 1 && digits.starts_with('0');
    if !has_leading_zero {
        if let Ok(n) = trimmed.parse::<i64>() {
            return Value::Number(n.into());
        }
    }
    Value::String(id.to_owned())
}

/// Extracts a string from the first matching key in a JSON object (flexibly handling numbers).
pub(crate) fn val_str(obj: &Value, keys: &[&str]) -> Option<String> {
    for &k in keys {
        match obj.get(k) {
            Some(Value::String(s)) if !s.is_empty() => return Some(s.clone()),
            Some(Value::Number(n)) => return Some(n.to_string()),
            _ => {}
        }
    }
    None
}

/// Extracts a `u64` from the first matching key in a JSON object (handling numeric strings).
pub(crate) fn val_u64(obj: &Value, keys: &[&str]) -> Option<u64> {
    for &k in keys {
        match obj.get(k) {
            Some(Value::Number(n)) => {
                if let Some(u) = n.as_u64() {
                    return Some(u);
                }
                if let Some(f) = n.as_f64() {
                    if f >= 0.0 {
                        return Some(f as u64);
                    }
                }
            }
            Some(Value::String(s)) => {
                if let Ok(u) = s.trim_end_matches('+').parse::<u64>() {
                    return Some(u);
                }
            }
            _ => {}
        }
    }
    None
}

/// Extracts an `f32` from the first matching key in a JSON object.
pub(crate) fn val_f32(obj: &Value, keys: &[&str]) -> Option<f32> {
    for &k in keys {
        match obj.get(k) {
            Some(Value::Number(n)) => {
                if let Some(f) = n.as_f64() {
                    return Some(f as f32);
                }
            }
            Some(Value::String(s)) => {
                if let Ok(f) = s.trim_end_matches('%').parse::<f32>() {
                    return Some(f);
                }
            }
            _ => {}
        }
    }
    None
}

/// Extracts a `bool` from the first matching key in a JSON object (`true`, `1`, `"1"`, `"true"`).
pub(crate) fn val_bool(obj: &Value, keys: &[&str]) -> Option<bool> {
    for &k in keys {
        match obj.get(k) {
            Some(Value::Bool(b)) => return Some(*b),
            Some(Value::Number(n)) => return Some(n.as_i64().unwrap_or(0) != 0),
            Some(Value::String(s)) => match s.as_str() {
                "1" | "true" | "TRUE" | "yes" => return Some(true),
                "0" | "false" | "FALSE" | "no" => return Some(false),
                _ => {}
            },
            _ => {}
        }
    }
    None
}

/// Strips basic HTML tags and decodes common entities into clean plain text (for Markdown export).
pub(crate) fn strip_html_to_text(html: &str) -> String {
    let mut out = String::with_capacity(html.len());
    let mut in_tag = false;
    let mut tag_buf = String::new();
    for ch in html.chars() {
        if ch == '<' {
            in_tag = true;
            tag_buf.clear();
        } else if ch == '>' && in_tag {
            in_tag = false;
            let lower = tag_buf.trim().to_ascii_lowercase();
            if lower == "br"
                || lower == "br/"
                || lower == "br /"
                || lower == "/p"
                || lower == "/div"
                || lower == "/li"
            {
                out.push('\n');
            }
        } else if in_tag {
            tag_buf.push(ch);
        } else {
            out.push(ch);
        }
    }
    out.replace("&nbsp;", " ")
        .replace("&lt;", "<")
        .replace("&gt;", ">")
        .replace("&amp;", "&")
        .replace("&quot;", "\"")
        .replace("&#39;", "'")
        .trim()
        .to_owned()
}

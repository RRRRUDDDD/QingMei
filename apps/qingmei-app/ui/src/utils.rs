//! Shared zero-dependency async combinators and request-generation helpers for `qingmei-ui`.

use std::future::{poll_fn, Future};
use std::pin::pin;
use std::task::Poll;

use leptos::prelude::*;

/// Polls 2 futures concurrently on the current single-threaded WASM/native executor.
pub async fn join2<F1, F2>(f1: F1, f2: F2) -> (F1::Output, F2::Output)
where
    F1: Future,
    F2: Future,
{
    let mut f1 = pin!(f1);
    let mut f2 = pin!(f2);
    let mut out1 = None;
    let mut out2 = None;

    poll_fn(|cx| {
        if out1.is_none() {
            if let Poll::Ready(v) = f1.as_mut().poll(cx) {
                out1 = Some(v);
            }
        }
        if out2.is_none() {
            if let Poll::Ready(v) = f2.as_mut().poll(cx) {
                out2 = Some(v);
            }
        }
        if out1.is_some() && out2.is_some() {
            Poll::Ready((out1.take().unwrap(), out2.take().unwrap()))
        } else {
            Poll::Pending
        }
    })
    .await
}

/// Polls 3 futures concurrently.
pub async fn join3<F1, F2, F3>(f1: F1, f2: F2, f3: F3) -> (F1::Output, F2::Output, F3::Output)
where
    F1: Future,
    F2: Future,
    F3: Future,
{
    let ((o1, o2), o3) = join2(join2(f1, f2), f3).await;
    (o1, o2, o3)
}

/// Polls 4 futures concurrently.
pub async fn join4<F1, F2, F3, F4>(
    f1: F1,
    f2: F2,
    f3: F3,
    f4: F4,
) -> (F1::Output, F2::Output, F3::Output, F4::Output)
where
    F1: Future,
    F2: Future,
    F3: Future,
    F4: Future,
{
    let ((o1, o2), (o3, o4)) = join2(join2(f1, f2), join2(f3, f4)).await;
    (o1, o2, o3, o4)
}

/// Polls 5 futures concurrently.
pub async fn join5<F1, F2, F3, F4, F5>(
    f1: F1,
    f2: F2,
    f3: F3,
    f4: F4,
    f5: F5,
) -> (F1::Output, F2::Output, F3::Output, F4::Output, F5::Output)
where
    F1: Future,
    F2: Future,
    F3: Future,
    F4: Future,
    F5: Future,
{
    let ((o1, o2, o3), (o4, o5)) = join2(join3(f1, f2, f3), join2(f4, f5)).await;
    (o1, o2, o3, o4, o5)
}

/// Increments a request-generation signal and returns the newly issued token.
pub fn next_req_seq(seq: RwSignal<u64>) -> u64 {
    let next = seq.try_get_untracked().unwrap_or(0).wrapping_add(1);
    let _ = seq.try_set(next);
    next
}

/// Returns `true` iff the signal is still alive and holds `expected`.
pub fn is_current_req(seq: RwSignal<u64>, expected: u64) -> bool {
    seq.try_get_untracked() == Some(expected)
}

/// Returns `true` if the URL uses an explicit `https://` scheme without control characters.
pub fn is_safe_https_url(raw: &str) -> bool {
    let trimmed = raw.trim();
    if trimmed.is_empty() || trimmed.bytes().any(|b| b < 0x20 || b == 0x7f) {
        return false;
    }
    trimmed.len() > 8 && trimmed[..8].eq_ignore_ascii_case("https://")
}

#[cfg(test)]
mod tests {
    use super::is_safe_https_url;

    #[test]
    fn validates_https_urls_strictly() {
        assert!(is_safe_https_url("https://captcha.aliyun.com/verify"));
        assert!(is_safe_https_url("  HTTPS://example.com/a?b=1  "));
        assert!(!is_safe_https_url("http://example.com"));
        assert!(!is_safe_https_url("javascript:alert(1)"));
        assert!(!is_safe_https_url("https://example.com/\nfoo"));
        assert!(!is_safe_https_url("https://"));
    }
}

//! Exact Zhuma `accept-s` / `x-sld` / `x-sn` / `x-ts` request signer.
//!
//! Implemented verbatim from `docs/protocol-spec.md` §2 (webpack module `15866`).

use base64::engine::general_purpose::STANDARD as BASE64_STANDARD;
use base64::Engine;
use hmac::{Hmac, Mac};
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};

use crate::error::{QingMeiError, QingMeiResult};

type HmacSha256 = Hmac<Sha256>;

/// Exact unsigned endpoint exclusion set `U` from module `15866` (plus logout post-revoke passthrough).
pub const UNSIGNED_PATHS: &[&str] = &[
    "/api/x/sgn/issue",
    "/api/office/userLogin/sendSmsLoginCode",
    "/api/office/userLogin/userLogin",
    "/api/office/userLogin/logout",
    "/api/userLogin/userLogin",
    "/api/zmweb/v1/user/login",
    "/api/zmweb/v1/user/qrLoginImage",
    "/api/zmweb/v1/user/smsLoginCode",
    "/api/h5/twolevelSale/loginByMobileTwoLevel",
    "/api/x/sgn/revoke",
    "/api/x/sgn/revokeAll",
];

/// Returns `true` if `api_path` (starting with `/api/...`) should be signed when authenticated.
pub fn should_sign_path(api_path: &str) -> bool {
    api_path.starts_with("/api/") && !UNSIGNED_PATHS.contains(&api_path)
}

/// Dynamic signing session issued by `POST /java-api/api/x/sgn/issue`.
#[derive(Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct SigningSession {
    pub s_id: String,
    pub s_key: String,
    pub a_id: String,
    #[serde(default)]
    pub expire_at: i64,
    #[serde(default)]
    pub expire_seconds: i64,
    #[serde(default)]
    pub date_time: i64,
    #[serde(skip)]
    pub clock_offset_ms: i64,
    #[serde(skip)]
    pub local_renew_at_ms: i64,
}

impl std::fmt::Debug for SigningSession {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("SigningSession")
            .field("s_id", &self.s_id)
            .field("s_key", &"[REDACTED]")
            .field("a_id", &self.a_id)
            .field("expire_at", &self.expire_at)
            .field("expire_seconds", &self.expire_seconds)
            .field("date_time", &self.date_time)
            .field("clock_offset_ms", &self.clock_offset_ms)
            .field("local_renew_at_ms", &self.local_renew_at_ms)
            .finish()
    }
}

impl SigningSession {
    /// Initializes clock offset and proactive 80% TTL renewal deadline from the current epoch ms.
    pub fn with_local_timing(mut self, now_ms: i64) -> Self {
        self.clock_offset_ms = if self.date_time > 0 {
            self.date_time - now_ms
        } else {
            0
        };
        let ttl_ms = if self.expire_seconds > 0 {
            ((self.expire_seconds as f64) * 0.8 * 1000.0) as i64
        } else if self.expire_at > now_ms {
            ((self.expire_at - now_ms) as f64 * 0.8) as i64
        } else {
            2400 * 1000
        };
        self.local_renew_at_ms = now_ms + ttl_ms;
        self
    }

    pub fn needs_renewal(&self, now_ms: i64) -> bool {
        now_ms >= self.local_renew_at_ms
    }

    pub fn adjusted_timestamp_ms(&self, now_ms: i64) -> i64 {
        now_ms + self.clock_offset_ms
    }
}

/// Computed signature headers and diagnostic intermediates for a single outgoing request.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct RequestMeta {
    pub x_sld: String,
    pub x_sn: String,
    pub x_ts: String,
    pub accept_s: String,
    pub canonical_query: String,
    pub body_sha256_hex: String,
    pub canonical_string: String,
}

/// Generates a 32-character lowercase hex device identifier.
pub fn generate_device_id() -> String {
    uuid::Uuid::new_v4().simple().to_string()
}

/// Generates a 32-character lowercase hex RFC 4122 UUIDv4 per-request nonce (`x-sn`).
pub fn generate_nonce() -> String {
    uuid::Uuid::new_v4().simple().to_string()
}

/// Generates a 21-character URL-safe NanoID (`[0-9a-zA-Z_-]`) for QR scan login.
///
/// Filters out RFC 4122 UUIDv4 fixed version/variant bytes (indices 6 and 8) so
/// every mapped character receives 6 unbiased random bits.
pub fn generate_qr_nanoid() -> String {
    const ALPHABET: &[u8; 64] = b"useandom-26T198340PX75pxJACKVERYMINDBUSHWOLF_GQZbfghjklqvwyzrict";
    let mut out = String::with_capacity(21);
    while out.len() < 21 {
        let uuid = uuid::Uuid::new_v4();
        for (idx, &byte) in uuid.as_bytes().iter().enumerate() {
            if idx == 6 || idx == 8 {
                continue;
            }
            out.push(ALPHABET[(byte & 63) as usize] as char);
            if out.len() == 21 {
                break;
            }
        }
    }
    out
}

/// Computes lowercase 64-char SHA-256 hex digest of raw request body bytes.
pub fn sha256_hex(body_bytes: &[u8]) -> String {
    let digest = Sha256::digest(body_bytes);
    hex::encode(digest)
}

/// Decodes a single `application/x-www-form-urlencoded` component (`+` -> space, `%XX` -> byte).
fn decode_form_component(raw: &str) -> String {
    let bytes = raw.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        match bytes[i] {
            b'+' => {
                out.push(b' ');
                i += 1;
            }
            b'%' if i + 2 < bytes.len() => {
                if let (Some(hi), Some(lo)) = (hex_nibble(bytes[i + 1]), hex_nibble(bytes[i + 2])) {
                    out.push((hi << 4) | lo);
                    i += 3;
                } else {
                    out.push(b'%');
                    i += 1;
                }
            }
            b => {
                out.push(b);
                i += 1;
            }
        }
    }
    String::from_utf8_lossy(&out).into_owned()
}

fn hex_nibble(b: u8) -> Option<u8> {
    match b {
        b'0'..=b'9' => Some(b - b'0'),
        b'a'..=b'f' => Some(b - b'a' + 10),
        b'A'..=b'F' => Some(b - b'A' + 10),
        _ => None,
    }
}

/// Encodes a query key or value using Zhuma's canonical component encoding:
/// - Unreserved literal bytes: `A-Z`, `a-z`, `0-9`, `-`, `_`, `.`, `*`
/// - Space (`0x20`) -> `+`
/// - All other bytes (including `!`, `'`, `(`, `)`, `~`) -> `%XX` UPPERCASE hex
pub fn encode_component_qingmei(input: &str) -> String {
    const HEX: &[u8; 16] = b"0123456789ABCDEF";
    let mut out = String::with_capacity(input.len() * 2);
    for &b in input.as_bytes() {
        match b {
            b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'_' | b'.' | b'*' => {
                out.push(b as char);
            }
            b' ' => out.push('+'),
            other => {
                out.push('%');
                out.push(HEX[(other >> 4) as usize] as char);
                out.push(HEX[(other & 0x0f) as usize] as char);
            }
        }
    }
    out
}

/// Encodes a URL path segment using RFC 3986 percent-encoding (`%20` for spaces, never `+`).
pub fn encode_path_segment(input: &str) -> String {
    const HEX: &[u8; 16] = b"0123456789ABCDEF";
    let mut out = String::with_capacity(input.len() * 2);
    for &b in input.as_bytes() {
        match b {
            b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'_' | b'.' | b'~' => {
                out.push(b as char);
            }
            other => {
                out.push('%');
                out.push(HEX[(other >> 4) as usize] as char);
                out.push(HEX[(other & 0x0f) as usize] as char);
            }
        }
    }
    out
}

/// Canonicalizes a raw query string (with or without leading `?`) per `docs/protocol-spec.md` §2.3.
pub fn canonicalize_query(raw_query: &str) -> String {
    let trimmed = raw_query.strip_prefix('?').unwrap_or(raw_query);
    if trimmed.is_empty() {
        return String::new();
    }

    let mut pairs: Vec<(String, String)> = Vec::new();
    for segment in trimmed.split('&') {
        if segment.is_empty() {
            continue;
        }
        let (raw_k, raw_v) = match segment.split_once('=') {
            Some((k, v)) => (k, v),
            None => (segment, ""),
        };
        pairs.push((decode_form_component(raw_k), decode_form_component(raw_v)));
    }

    pairs.sort_by(|(k1, v1), (k2, v2)| {
        k1.encode_utf16()
            .cmp(k2.encode_utf16())
            .then_with(|| v1.encode_utf16().cmp(v2.encode_utf16()))
    });

    pairs
        .into_iter()
        .map(|(k, v)| {
            format!(
                "{}={}",
                encode_component_qingmei(&k),
                encode_component_qingmei(&v)
            )
        })
        .collect::<Vec<_>>()
        .join("&")
}

/// Canonicalizes already-decoded `(key, value)` query pairs.
pub fn canonicalize_query_pairs(pairs: &[(&str, String)]) -> String {
    if pairs.is_empty() {
        return String::new();
    }
    let mut owned: Vec<(&str, &str)> = pairs.iter().map(|(k, v)| (*k, v.as_str())).collect();
    owned.sort_by(|(k1, v1), (k2, v2)| {
        k1.encode_utf16()
            .cmp(k2.encode_utf16())
            .then_with(|| v1.encode_utf16().cmp(v2.encode_utf16()))
    });
    owned
        .into_iter()
        .map(|(k, v)| {
            format!(
                "{}={}",
                encode_component_qingmei(k),
                encode_component_qingmei(v)
            )
        })
        .collect::<Vec<_>>()
        .join("&")
}

/// Computes `accept-s` and signing headers using explicit inputs (deterministic for testing).
#[allow(clippy::too_many_arguments)]
pub fn sign_request_deterministic(
    a_id: &str,
    s_id: &str,
    s_key_base64: &str,
    method: &str,
    api_path: &str,
    raw_query: &str,
    body_bytes: &[u8],
    x_ts: &str,
    x_sn: &str,
) -> QingMeiResult<RequestMeta> {
    let canonical_query = canonicalize_query(raw_query);
    sign_request_deterministic_with_canonical_query(
        a_id,
        s_id,
        s_key_base64,
        method,
        api_path,
        canonical_query,
        body_bytes,
        x_ts,
        x_sn,
    )
}

/// Computes `accept-s` and signing headers when the caller has already canonicalized the query string.
#[allow(clippy::too_many_arguments)]
pub(crate) fn sign_request_deterministic_with_canonical_query(
    a_id: &str,
    s_id: &str,
    s_key_base64: &str,
    method: &str,
    api_path: &str,
    canonical_query: String,
    body_bytes: &[u8],
    x_ts: &str,
    x_sn: &str,
) -> QingMeiResult<RequestMeta> {
    let method_upper = method.to_ascii_uppercase();
    let body_sha256_hex = if matches!(method_upper.as_str(), "GET" | "HEAD") {
        sha256_hex(&[])
    } else {
        sha256_hex(body_bytes)
    };

    let canonical_string = [
        method_upper.as_str(),
        api_path,
        canonical_query.as_str(),
        a_id,
        s_id,
        x_ts,
        x_sn,
        body_sha256_hex.as_str(),
    ]
    .join("\n");

    let key_bytes = BASE64_STANDARD
        .decode(s_key_base64.trim())
        .map_err(|e| QingMeiError::Sign(format!("invalid base64 sKey: {e}")))?;
    if key_bytes.is_empty() {
        return Err(QingMeiError::Sign("empty signing sKey".into()));
    }

    let mut mac = HmacSha256::new_from_slice(&key_bytes)
        .map_err(|e| QingMeiError::Sign(format!("hmac key error: {e}")))?;
    mac.update(canonical_string.as_bytes());
    let signature_bytes = mac.finalize().into_bytes();
    let accept_s = BASE64_STANDARD.encode(signature_bytes);

    Ok(RequestMeta {
        x_sld: s_id.to_owned(),
        x_sn: x_sn.to_owned(),
        x_ts: x_ts.to_owned(),
        accept_s,
        canonical_query,
        body_sha256_hex,
        canonical_string,
    })
}

/// Computes live signing headers for a request given a [`SigningSession`] and current epoch ms.
pub fn sign_request(
    session: &SigningSession,
    method: &str,
    api_path: &str,
    raw_query: &str,
    body_bytes: &[u8],
    now_ms: i64,
) -> QingMeiResult<RequestMeta> {
    let x_ts = session.adjusted_timestamp_ms(now_ms).to_string();
    let x_sn = generate_nonce();
    sign_request_deterministic(
        &session.a_id,
        &session.s_id,
        &session.s_key,
        method,
        api_path,
        raw_query,
        body_bytes,
        &x_ts,
        &x_sn,
    )
}

/// Computes live signing headers for an already-canonicalized query string (avoids double canonicalization).
pub fn sign_request_with_canonical_query(
    session: &SigningSession,
    method: &str,
    api_path: &str,
    canonical_query: &str,
    body_bytes: &[u8],
    now_ms: i64,
) -> QingMeiResult<RequestMeta> {
    let x_ts = session.adjusted_timestamp_ms(now_ms).to_string();
    let x_sn = generate_nonce();
    sign_request_deterministic_with_canonical_query(
        &session.a_id,
        &session.s_id,
        &session.s_key,
        method,
        api_path,
        canonical_query.to_owned(),
        body_bytes,
        &x_ts,
        &x_sn,
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    #[derive(Debug, Deserialize)]
    #[serde(rename_all = "camelCase")]
    struct TestVectorFile {
        vectors: Vec<SignTestVector>,
    }

    #[derive(Debug, Deserialize)]
    #[serde(rename_all = "camelCase")]
    struct SignTestVector {
        name: String,
        method: String,
        api_path: String,
        raw_query: String,
        body_utf8: String,
        a_id: String,
        s_id: String,
        s_key_base64: String,
        x_ts: String,
        x_sn: String,
        expected_body_sha256_hex: String,
        expected_canonical_query: String,
        expected_canonical_string: String,
        expected_accept_s: String,
    }

    #[test]
    fn verifies_all_protocol_spec_test_vectors_byte_for_byte() {
        let raw = include_str!("../../../docs/fixtures/synthetic_sign_test_vectors.json");
        let parsed: TestVectorFile =
            serde_json::from_str(raw).expect("valid sign test vectors JSON");
        assert_eq!(parsed.vectors.len(), 4);

        for v in parsed.vectors {
            let meta = sign_request_deterministic(
                &v.a_id,
                &v.s_id,
                &v.s_key_base64,
                &v.method,
                &v.api_path,
                &v.raw_query,
                v.body_utf8.as_bytes(),
                &v.x_ts,
                &v.x_sn,
            )
            .expect("signing should succeed");

            assert_eq!(
                meta.body_sha256_hex, v.expected_body_sha256_hex,
                "body sha256 mismatch for {}",
                v.name
            );
            assert_eq!(
                meta.canonical_query, v.expected_canonical_query,
                "canonical query mismatch for {}",
                v.name
            );
            assert_eq!(
                meta.canonical_string, v.expected_canonical_string,
                "canonical string mismatch for {}",
                v.name
            );
            assert_eq!(
                meta.accept_s, v.expected_accept_s,
                "accept-s mismatch for {}",
                v.name
            );
            assert_eq!(meta.x_sld, v.s_id);
            assert_eq!(meta.x_ts, v.x_ts);
            assert_eq!(meta.x_sn, v.x_sn);
        }
    }

    #[test]
    fn exclusion_set_and_nonce_format() {
        assert!(!should_sign_path("/api/x/sgn/issue"));
        assert!(!should_sign_path("/api/userLogin/userLogin"));
        assert!(!should_sign_path("/api/office/userLogin/sendSmsLoginCode"));
        assert!(!should_sign_path("/api/office/userLogin/logout"));
        assert!(!should_sign_path("/api/x/sgn/revoke"));
        assert!(should_sign_path("/api/office/user/getSimpleUserByTokenV2"));
        assert!(should_sign_path(
            "/api/office/student/businessType/selectBusinessV2"
        ));

        let nonce = generate_nonce();
        assert_eq!(nonce.len(), 32);
        assert!(nonce
            .chars()
            .all(|c| c.is_ascii_digit() || ('a'..='f').contains(&c)));
        assert_eq!(nonce.as_bytes()[12], b'4');

        let qr = generate_qr_nanoid();
        assert_eq!(qr.len(), 21);
        assert!(qr
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || c == '_' || c == '-'));
    }

    #[test]
    fn signing_session_debug_redacts_s_key_and_rejects_empty_hmac_key() {
        let sess = SigningSession {
            s_id: "sid-123".into(),
            s_key: "SUPER_SECRET_BASE64_KEY".into(),
            a_id: "aid-1".into(),
            expire_at: 0,
            expire_seconds: 3600,
            date_time: 0,
            clock_offset_ms: 0,
            local_renew_at_ms: 0,
        };
        let dbg = format!("{sess:?}");
        assert!(dbg.contains("sid-123"));
        assert!(dbg.contains("[REDACTED]"));
        assert!(!dbg.contains("SUPER_SECRET_BASE64_KEY"));

        let err = sign_request_deterministic(
            "aid",
            "sid",
            "",
            "GET",
            "/api/test",
            "",
            &[],
            "1700000000000",
            "nonce",
        )
        .unwrap_err();
        assert!(matches!(err, QingMeiError::Sign(_)));

        assert_eq!(
            encode_path_segment("张 三/a+b"),
            "%E5%BC%A0%20%E4%B8%89%2Fa%2Bb"
        );
    }
}

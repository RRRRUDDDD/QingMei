//! Pure-Rust RSA-2048 PKCS#1 v1.5 Type 1 public-key unpacking for Zhuma lesson video parameters
//! (`vidCipher`, `vsCipher`, `pgCipher`).
//!
//! Strictly follows `docs/protocol-spec.md` §4.1: unpacks official signed playback parameters
//! returned by `getLessonsInfoV3` / `getSubLessonsInfoV2` so they can be passed unmodified to
//! the official Tencent Cloud TCPlayer SDK (`v_cube.license`). No DRM bypass is performed.

use std::sync::OnceLock;

use base64::engine::general_purpose::STANDARD as BASE64_STANDARD;
use base64::Engine;
use qingmei_shared::TencentVodSign;
use serde::Deserialize;
use serde_json::Value;

use crate::error::{QingMeiError, QingMeiResult};

/// Default official Tencent Cloud VOD `v_cube` license URL.
pub const DEFAULT_LICENSE_URL: &str =
    "https://license.vod2.myqcloud.com/license/v2/1256142582_1/v_cube.license";

/// Embedded official Zhuma RSA-2048 SPKI public key used to unpack `vidCipher`/`vsCipher`/`pgCipher`.
pub const QINGMEI_VIDEO_PUBLIC_KEY_PEM: &str = "\
-----BEGIN PUBLIC KEY-----
MIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEAhMbPab/AcnehqUiaqLYI
pC/wJL50A9dHBfREAB98UetcdNC/N8xic0jHBvUiAjHzkYMyHodu3DCN6zQ30/UZ
ZcSWxYCU9zzZ5O4OneUlGiPKC/Fm/bAN06vnsnI/E4rIV+jJzWfRiuHjW8Yvtx0Z
Lthar9retBQk/h/UzOKb201ZkYskKbr/0UaWThZ7Ded9aHROlIP6NhHYcePO7FQZ
l8w9CYBEaniL5Mv4nNgjDG74lB3L6kwtS24cykR4YJ59EcAA186ew7Qq4RnDRyPA
bjrkRcGgubpB5wFXzxlLFPTidGguWU3oYXv5Q9vLKOMDT/t3RRLKvR0b3kpPiDzM
OwIDAQAB
-----END PUBLIC KEY-----";

/// Parsed RSA public key `(n, e)` in big-endian bytes.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct RsaPublicKey {
    pub modulus: BigUint,
    pub exponent: BigUint,
    pub block_size: usize,
}

impl RsaPublicKey {
    /// Parses a PEM-encoded X.509 SubjectPublicKeyInfo (`BEGIN PUBLIC KEY`) RSA key.
    pub fn from_spki_pem(pem: &str) -> QingMeiResult<Self> {
        let b64: String = pem
            .lines()
            .map(str::trim)
            .filter(|line| !line.is_empty() && !line.starts_with("-----"))
            .collect();
        let der = BASE64_STANDARD
            .decode(b64)
            .map_err(|e| QingMeiError::Sign(format!("invalid RSA SPKI PEM base64: {e}")))?;
        Self::from_spki_der(&der)
    }

    /// Parses DER-encoded X.509 SubjectPublicKeyInfo for an RSA public key.
    pub fn from_spki_der(der: &[u8]) -> QingMeiResult<Self> {
        let (spki_seq, rem) = read_der_tlv(der, 0x30)?;
        if !rem.is_empty() {
            return Err(QingMeiError::Sign("trailing bytes in RSA SPKI DER".into()));
        }
        // AlgorithmIdentifier SEQUENCE (skip)
        let (_alg_seq, after_alg) = read_der_tlv(spki_seq, 0x30)?;
        // SubjectPublicKey BIT STRING
        let (bit_string, after_bits) = read_der_tlv(after_alg, 0x03)?;
        if !after_bits.is_empty() || bit_string.is_empty() || bit_string[0] != 0x00 {
            return Err(QingMeiError::Sign(
                "invalid BIT STRING in RSA SPKI DER".into(),
            ));
        }
        let pkcs1_der = &bit_string[1..];
        let (rsa_seq, rem2) = read_der_tlv(pkcs1_der, 0x30)?;
        if !rem2.is_empty() {
            return Err(QingMeiError::Sign(
                "trailing bytes in RSA PKCS#1 key".into(),
            ));
        }
        let (n_bytes, after_n) = read_der_tlv(rsa_seq, 0x02)?;
        let (e_bytes, after_e) = read_der_tlv(after_n, 0x02)?;
        if !after_e.is_empty() {
            return Err(QingMeiError::Sign(
                "trailing bytes after RSA public exponent".into(),
            ));
        }

        let n_trimmed = strip_leading_zeros(n_bytes);
        let e_trimmed = strip_leading_zeros(e_bytes);
        if n_trimmed.is_empty() || e_trimmed.is_empty() {
            return Err(QingMeiError::Sign("empty RSA modulus or exponent".into()));
        }

        let modulus = BigUint::from_be_bytes(n_trimmed);
        let exponent = BigUint::from_be_bytes(e_trimmed);
        let block_size = n_trimmed.len();

        Ok(Self {
            modulus,
            exponent,
            block_size,
        })
    }

    /// Unpacks a Base64-encoded RSA PKCS#1 v1.5 Type 1 cipher string (`Ae(cipher)`).
    pub fn unpack_cipher(&self, b64_cipher: &str) -> QingMeiResult<String> {
        let raw = BASE64_STANDARD
            .decode(b64_cipher.trim())
            .map_err(|e| QingMeiError::Sign(format!("invalid video cipher base64: {e}")))?;

        if raw.is_empty() || raw.len() % self.block_size != 0 {
            return Err(QingMeiError::Sign(format!(
                "video cipher byte length {} is not a positive multiple of block size {}",
                raw.len(),
                self.block_size
            )));
        }

        let mut output = Vec::new();
        for (block_idx, chunk) in raw.chunks_exact(self.block_size).enumerate() {
            let c = BigUint::from_be_bytes(chunk);
            if c >= self.modulus {
                return Err(QingMeiError::Sign(format!(
                    "video cipher block {block_idx} exceeds RSA modulus"
                )));
            }
            let m = mod_pow(&c, &self.exponent, &self.modulus);
            let m_bytes = m.to_be_bytes_padded(self.block_size);
            let unpadded = unpad_pkcs1_v15_type1(&m_bytes, self.block_size).map_err(|reason| {
                QingMeiError::Sign(format!("video cipher block {block_idx} {reason}"))
            })?;
            output.extend_from_slice(unpadded);
        }

        String::from_utf8(output).map_err(|e| {
            QingMeiError::Sign(format!("unpacked video cipher is not valid UTF-8: {e}"))
        })
    }
}

/// Returns the cached parsed built-in Zhuma RSA-2048 public key.
fn official_public_key() -> QingMeiResult<&'static RsaPublicKey> {
    static KEY: OnceLock<Result<RsaPublicKey, String>> = OnceLock::new();
    match KEY.get_or_init(|| {
        RsaPublicKey::from_spki_pem(QINGMEI_VIDEO_PUBLIC_KEY_PEM).map_err(|e| e.to_string())
    }) {
        Ok(key) => Ok(key),
        Err(msg) => Err(QingMeiError::Sign(msg.clone())),
    }
}

/// Unpacks a Zhuma `vidCipher` / `vsCipher` / `pgCipher` Base64 string using the official public key.
pub fn unpack_cipher(b64_cipher: &str) -> QingMeiResult<String> {
    official_public_key()?.unpack_cipher(b64_cipher)
}

/// Unpacks a Base64 cipher string using a custom SPKI PEM public key.
pub fn unpack_cipher_with_pem(b64_cipher: &str, spki_pem: &str) -> QingMeiResult<String> {
    let key = RsaPublicKey::from_spki_pem(spki_pem)?;
    key.unpack_cipher(b64_cipher)
}

/// Unpacks `vsCipher` into [`TencentVodSign`].
pub fn unpack_video_sign(vs_cipher: &str) -> QingMeiResult<TencentVodSign> {
    let json_text = unpack_cipher(vs_cipher)?;
    let sign: TencentVodSign = serde_json::from_str(&json_text)?;
    Ok(sign)
}

#[derive(Debug, Deserialize)]
struct RawPsignPayload {
    psign: Option<String>,
    yinpin: Option<String>,
}

/// Unpacks `pgCipher` into `(video_psign, audio_psign)`.
pub fn unpack_psign(pg_cipher: &str) -> QingMeiResult<(Option<String>, Option<String>)> {
    let json_text = unpack_cipher(pg_cipher)?;
    let parsed: RawPsignPayload = serde_json::from_str(&json_text)?;
    Ok((parsed.psign, parsed.yinpin))
}

/// Applies `Pe(resp)` recursively on a raw `getLessonsInfoV3` / `getSubLessonsInfoV2` JSON object.
///
/// Unpacks `vidCipher` -> `videoId`, `vsCipher` -> `videoSign`, `pgCipher` -> `psign`,
/// and recursively unpacks `nextNode.vidCipher`.
pub fn unpack_lesson_value(raw: &mut Value) -> QingMeiResult<()> {
    let key = official_public_key()?;
    unpack_lesson_value_with_key(raw, key)
}

/// Same as [`unpack_lesson_value`] with a caller-provided [`RsaPublicKey`].
pub fn unpack_lesson_value_with_key(raw: &mut Value, key: &RsaPublicKey) -> QingMeiResult<()> {
    let Some(obj) = raw.as_object_mut() else {
        return Ok(());
    };

    if let Some(vid_cipher) = obj
        .get("vidCipher")
        .and_then(Value::as_str)
        .filter(|s| !s.is_empty())
        .map(str::to_owned)
    {
        let video_id = key.unpack_cipher(&vid_cipher)?;
        obj.insert("videoId".into(), Value::String(video_id));
    }

    if let Some(vs_cipher) = obj
        .get("vsCipher")
        .and_then(Value::as_str)
        .filter(|s| !s.is_empty())
        .map(str::to_owned)
    {
        let vs_json = key.unpack_cipher(&vs_cipher)?;
        let vs_val: Value = serde_json::from_str(&vs_json)?;
        obj.insert("videoSign".into(), vs_val);
    }

    if let Some(pg_cipher) = obj
        .get("pgCipher")
        .and_then(Value::as_str)
        .filter(|s| !s.is_empty())
        .map(str::to_owned)
    {
        let pg_json = key.unpack_cipher(&pg_cipher)?;
        let pg_val: Value = serde_json::from_str(&pg_json)?;
        obj.insert("psign".into(), pg_val);
    }

    if let Some(next_node) = obj.get_mut("nextNode") {
        if next_node.is_object() {
            unpack_lesson_value_with_key(next_node, key)?;
        }
    }

    Ok(())
}

fn unpad_pkcs1_v15_type1(bytes: &[u8], expected_block_size: usize) -> Result<&[u8], &'static str> {
    if bytes.len() != expected_block_size || expected_block_size < 11 {
        return Err("invalid PKCS#1 v1.5 Type 1 block length");
    }
    if bytes[0] != 0x00 || bytes[1] != 0x01 {
        return Err("missing PKCS#1 v1.5 Type 1 header bytes (0x00 0x01)");
    }
    let mut i = 2;
    while i < bytes.len() && bytes[i] == 0xff {
        i += 1;
    }
    let ps_len = i - 2;
    if ps_len < 8 || i >= bytes.len() || bytes[i] != 0x00 {
        return Err("invalid PKCS#1 v1.5 Type 1 0xFF (>=8)/0x00 padding separator");
    }
    Ok(&bytes[i + 1..])
}

fn strip_leading_zeros(bytes: &[u8]) -> &[u8] {
    let first_nz = bytes.iter().position(|&b| b != 0).unwrap_or(bytes.len());
    &bytes[first_nz..]
}

fn read_der_tlv(input: &[u8], expected_tag: u8) -> QingMeiResult<(&[u8], &[u8])> {
    if input.len() < 2 {
        return Err(QingMeiError::Sign("truncated ASN.1 DER TLV".into()));
    }
    if input[0] != expected_tag {
        return Err(QingMeiError::Sign(format!(
            "unexpected ASN.1 DER tag 0x{:02x}, expected 0x{:02x}",
            input[0], expected_tag
        )));
    }
    let (len, hdr_len) = if input[1] & 0x80 == 0 {
        (input[1] as usize, 2usize)
    } else {
        let count = (input[1] & 0x7f) as usize;
        if count == 0 || count > 4 || input.len() < 2 + count {
            return Err(QingMeiError::Sign("invalid ASN.1 DER length".into()));
        }
        let mut len = 0usize;
        for &b in &input[2..2 + count] {
            len = (len << 8) | (b as usize);
        }
        (len, 2 + count)
    };
    let end = hdr_len
        .checked_add(len)
        .ok_or_else(|| QingMeiError::Sign("ASN.1 DER length overflow".into()))?;
    if input.len() < end {
        return Err(QingMeiError::Sign("ASN.1 DER value exceeds buffer".into()));
    }
    Ok((&input[hdr_len..end], &input[end..]))
}

// ---------------------------------------------------------------------------
// Minimal pure-Rust arbitrary-precision unsigned integer for RSA mod_pow
// ---------------------------------------------------------------------------

/// Little-endian base-`2^32` unsigned big integer (zero external dependencies,
/// compiles identically on Windows, Android `aarch64-linux-android`, and wasm32).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct BigUint {
    limbs: Vec<u32>,
}

impl BigUint {
    pub fn zero() -> Self {
        Self { limbs: Vec::new() }
    }

    pub fn one() -> Self {
        Self { limbs: vec![1] }
    }

    pub fn from_u64(v: u64) -> Self {
        let lo = v as u32;
        let hi = (v >> 32) as u32;
        let mut limbs = Vec::new();
        if hi != 0 {
            limbs.push(lo);
            limbs.push(hi);
        } else if lo != 0 {
            limbs.push(lo);
        }
        Self { limbs }
    }

    pub fn from_be_bytes(bytes: &[u8]) -> Self {
        let trimmed = strip_leading_zeros(bytes);
        if trimmed.is_empty() {
            return Self::zero();
        }
        let mut limbs = Vec::with_capacity(trimmed.len().div_ceil(4));
        let mut i = trimmed.len();
        while i > 0 {
            let start = i.saturating_sub(4);
            let mut word = 0u32;
            for &b in &trimmed[start..i] {
                word = (word << 8) | u32::from(b);
            }
            limbs.push(word);
            i = start;
        }
        let mut out = Self { limbs };
        out.normalize();
        out
    }

    pub fn to_be_bytes(&self) -> Vec<u8> {
        if self.limbs.is_empty() {
            return vec![0];
        }
        let mut out = Vec::with_capacity(self.limbs.len() * 4);
        for (idx, &limb) in self.limbs.iter().rev().enumerate() {
            let be = limb.to_be_bytes();
            if idx == 0 {
                let first_nz = be.iter().position(|&b| b != 0).unwrap_or(3);
                out.extend_from_slice(&be[first_nz..]);
            } else {
                out.extend_from_slice(&be);
            }
        }
        out
    }

    pub fn to_be_bytes_padded(&self, len: usize) -> Vec<u8> {
        let raw = self.to_be_bytes();
        if raw.len() >= len {
            return raw;
        }
        let mut out = vec![0u8; len - raw.len()];
        out.extend_from_slice(&raw);
        out
    }

    pub fn is_zero(&self) -> bool {
        self.limbs.is_empty()
    }

    pub fn bit_len(&self) -> usize {
        let Some(&top) = self.limbs.last() else {
            return 0;
        };
        (self.limbs.len() - 1) * 32 + (32 - top.leading_zeros() as usize)
    }

    pub fn bit(&self, idx: usize) -> bool {
        let limb_idx = idx / 32;
        let bit_idx = idx % 32;
        self.limbs
            .get(limb_idx)
            .is_some_and(|&w| ((w >> bit_idx) & 1) != 0)
    }

    fn normalize(&mut self) {
        while self.limbs.last() == Some(&0) {
            self.limbs.pop();
        }
    }

    fn shl1_add_bit(&mut self, bit: bool) {
        let mut carry = u32::from(bit);
        for limb in &mut self.limbs {
            let next_carry = *limb >> 31;
            *limb = (*limb << 1) | carry;
            carry = next_carry;
        }
        if carry != 0 {
            self.limbs.push(carry);
        }
    }

    fn sub_assign(&mut self, rhs: &Self) {
        let mut borrow = 0u64;
        for i in 0..self.limbs.len() {
            let a = u64::from(self.limbs[i]);
            let b = u64::from(*rhs.limbs.get(i).unwrap_or(&0)) + borrow;
            if a >= b {
                self.limbs[i] = (a - b) as u32;
                borrow = 0;
            } else {
                self.limbs[i] = ((1u64 << 32) + a - b) as u32;
                borrow = 1;
            }
        }
        self.normalize();
    }

    fn mul(&self, rhs: &Self) -> Self {
        if self.is_zero() || rhs.is_zero() {
            return Self::zero();
        }
        let mut out = vec![0u32; self.limbs.len() + rhs.limbs.len()];
        for (i, &a) in self.limbs.iter().enumerate() {
            let mut carry = 0u64;
            let a64 = u64::from(a);
            for (j, &b) in rhs.limbs.iter().enumerate() {
                let prod = a64 * u64::from(b) + u64::from(out[i + j]) + carry;
                out[i + j] = prod as u32;
                carry = prod >> 32;
            }
            if carry != 0 {
                out[i + rhs.limbs.len()] = out[i + rhs.limbs.len()].wrapping_add(carry as u32);
            }
        }
        let mut res = Self { limbs: out };
        res.normalize();
        res
    }

    fn rem(&self, modulus: &Self) -> Self {
        if modulus.is_zero() {
            return Self::zero();
        }
        if self < modulus {
            return self.clone();
        }
        let mut r = Self::zero();
        let bits = self.bit_len();
        for bit_idx in (0..bits).rev() {
            r.shl1_add_bit(self.bit(bit_idx));
            if &r >= modulus {
                r.sub_assign(modulus);
            }
        }
        r
    }
}

impl Ord for BigUint {
    fn cmp(&self, other: &Self) -> std::cmp::Ordering {
        self.limbs
            .len()
            .cmp(&other.limbs.len())
            .then_with(|| self.limbs.iter().rev().cmp(other.limbs.iter().rev()))
    }
}

impl PartialOrd for BigUint {
    fn partial_cmp(&self, other: &Self) -> Option<std::cmp::Ordering> {
        Some(self.cmp(other))
    }
}

/// Computes `base^exp mod modulus` using binary square-and-multiply.
pub fn mod_pow(base: &BigUint, exp: &BigUint, modulus: &BigUint) -> BigUint {
    if modulus.is_zero() || modulus == &BigUint::one() {
        return BigUint::zero();
    }
    let mut result = BigUint::one();
    let mut b = base.rem(modulus);
    let bits = exp.bit_len();
    for i in 0..bits {
        if exp.bit(i) {
            result = result.mul(&b).rem(modulus);
        }
        if i + 1 < bits {
            b = b.mul(&b).rem(modulus);
        }
    }
    result
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Helper: builds a PKCS#1 v1.5 Type 1 padded block `0x00 0x01 0xFF..0xFF 0x00 <payload>`.
    fn pad_pkcs1_v15_type1(payload: &[u8], block_size: usize) -> Vec<u8> {
        assert!(payload.len() + 11 <= block_size);
        let pad_len = block_size - payload.len() - 3;
        let mut block = Vec::with_capacity(block_size);
        block.push(0x00);
        block.push(0x01);
        block.extend(std::iter::repeat_n(0xffu8, pad_len));
        block.push(0x00);
        block.extend_from_slice(payload);
        block
    }

    /// Computes modular inverse `a^-1 mod m` via binary/Euclidean extended GCD on `BigUint`.
    fn mod_inverse(a: &BigUint, m: &BigUint) -> BigUint {
        // Signed big-int representation `(val, is_neg)` for Bezout coefficients.
        fn div_rem(a: &BigUint, b: &BigUint) -> (BigUint, BigUint) {
            assert!(!b.is_zero());
            if a < b {
                return (BigUint::zero(), a.clone());
            }
            let mut q = BigUint::zero();
            let mut r = BigUint::zero();
            for bit_idx in (0..a.bit_len()).rev() {
                r.shl1_add_bit(a.bit(bit_idx));
                q.shl1_add_bit(false);
                if &r >= b {
                    r.sub_assign(b);
                    if q.limbs.is_empty() {
                        q.limbs.push(1);
                    } else {
                        q.limbs[0] |= 1;
                    }
                }
            }
            q.normalize();
            (q, r)
        }

        fn add(a: &BigUint, b: &BigUint) -> BigUint {
            let len = a.limbs.len().max(b.limbs.len());
            let mut out = Vec::with_capacity(len + 1);
            let mut carry = 0u64;
            for i in 0..len {
                let sum = u64::from(*a.limbs.get(i).unwrap_or(&0))
                    + u64::from(*b.limbs.get(i).unwrap_or(&0))
                    + carry;
                out.push(sum as u32);
                carry = sum >> 32;
            }
            if carry != 0 {
                out.push(carry as u32);
            }
            let mut res = BigUint { limbs: out };
            res.normalize();
            res
        }

        fn signed_sub((av, an): &(BigUint, bool), (bv, bn): &(BigUint, bool)) -> (BigUint, bool) {
            // a - b = a + (-b)
            let b_neg = !*bn;
            if *an == b_neg {
                (add(av, bv), *an)
            } else if av >= bv {
                let mut diff = av.clone();
                diff.sub_assign(bv);
                let neg = !diff.is_zero() && *an;
                (diff, neg)
            } else {
                let mut diff = bv.clone();
                diff.sub_assign(av);
                let neg = !diff.is_zero() && b_neg;
                (diff, neg)
            }
        }

        let mut old_r = m.clone();
        let mut r = a.rem(m);
        let mut old_s = (BigUint::zero(), false);
        let mut s = (BigUint::one(), false);

        while !r.is_zero() {
            let (q, rem) = div_rem(&old_r, &r);
            old_r = r;
            r = rem;

            let q_s = (q.mul(&s.0), s.1);
            let next_s = signed_sub(&old_s, &q_s);
            old_s = s;
            s = next_s;
        }
        assert_eq!(old_r, BigUint::one(), "a and m must be coprime");
        if old_s.1 {
            let mut res = m.clone();
            res.sub_assign(&old_s.0.rem(m));
            res
        } else {
            old_s.0.rem(m)
        }
    }

    /// Generates a deterministic 256-bit RSA keypair `(n, e, d)` for fast self-contained roundtrip tests.
    fn synthetic_rsa_keypair() -> (RsaPublicKey, BigUint) {
        // Two verified prime numbers:
        // p = 2^128 - 159 (largest 128-bit prime)
        // q = 2^127 - 1   (Mersenne prime M127)
        let p = BigUint::from_be_bytes(&hex::decode("ffffffffffffffffffffffffffffff61").unwrap());
        let q = BigUint::from_be_bytes(&hex::decode("7fffffffffffffffffffffffffffffff").unwrap());
        let n = p.mul(&q);

        let mut p_minus_1 = p.clone();
        p_minus_1.sub_assign(&BigUint::one());
        let mut q_minus_1 = q.clone();
        q_minus_1.sub_assign(&BigUint::one());
        let phi = p_minus_1.mul(&q_minus_1);

        let e = BigUint::from_u64(65537);
        let d = mod_inverse(&e, &phi);

        // Verify e * d mod phi(n) == 1 via a quick test message roundtrip
        let test_m = BigUint::from_u64(42);
        let c = mod_pow(&test_m, &d, &n);
        assert_eq!(mod_pow(&c, &e, &n), test_m);

        let block_size = n.to_be_bytes().len();
        (
            RsaPublicKey {
                modulus: n,
                exponent: e,
                block_size,
            },
            d,
        )
    }

    fn encrypt_with_private_key(plaintext: &[u8], pub_key: &RsaPublicKey, d: &BigUint) -> String {
        let max_chunk = pub_key.block_size - 11;
        let mut cipher_bytes = Vec::new();
        for chunk in plaintext.chunks(max_chunk) {
            let padded = pad_pkcs1_v15_type1(chunk, pub_key.block_size);
            let m = BigUint::from_be_bytes(&padded);
            let c = mod_pow(&m, d, &pub_key.modulus);
            cipher_bytes.extend_from_slice(&c.to_be_bytes_padded(pub_key.block_size));
        }
        BASE64_STANDARD.encode(cipher_bytes)
    }

    #[test]
    fn parses_official_qingmei_rsa_2048_public_key() {
        let key = RsaPublicKey::from_spki_pem(QINGMEI_VIDEO_PUBLIC_KEY_PEM)
            .expect("official Zhuma PEM must parse cleanly");
        assert_eq!(key.block_size, 256);
        assert_eq!(key.modulus.bit_len(), 2048);
        assert_eq!(key.exponent, BigUint::from_u64(65537));
        let n_bytes = key.modulus.to_be_bytes();
        assert_eq!(n_bytes.len(), 256);
        assert_eq!(n_bytes[0], 0x84);
        assert_eq!(n_bytes[255], 0x3b);
    }

    #[test]
    fn unpacks_single_and_multi_block_pkcs1_type1_ciphers() {
        let (pub_key, d) = synthetic_rsa_keypair();

        // Single-block videoId
        let vid_plain = "387702300000000999";
        let vid_cipher = encrypt_with_private_key(vid_plain.as_bytes(), &pub_key, &d);
        assert_eq!(pub_key.unpack_cipher(&vid_cipher).unwrap(), vid_plain);

        // Multi-block JSON (vsCipher / pgCipher with UTF-8)
        let vs_plain =
            r#"{"appId":1256142582,"t":"6953a100","us":"nonce_abc","sign":"sig_xyz_1234567890"}"#;
        let vs_cipher = encrypt_with_private_key(vs_plain.as_bytes(), &pub_key, &d);
        let unpacked = pub_key.unpack_cipher(&vs_cipher).unwrap();
        assert_eq!(unpacked, vs_plain);

        // Recursive lesson JSON unpacking including nextNode
        let pg_plain = r#"{"psign":"video.jwt.token","yinpin":"audio.jwt.token"}"#;
        let pg_cipher = encrypt_with_private_key(pg_plain.as_bytes(), &pub_key, &d);
        let next_vid_cipher = encrypt_with_private_key(b"387702300000001000", &pub_key, &d);

        let mut lesson = serde_json::json!({
            "lessonId": "1001",
            "vidCipher": vid_cipher,
            "vsCipher": vs_cipher,
            "pgCipher": pg_cipher,
            "nextNode": {
                "lessonId": "1002",
                "vidCipher": next_vid_cipher
            }
        });
        unpack_lesson_value_with_key(&mut lesson, &pub_key).unwrap();
        assert_eq!(lesson["videoId"], "387702300000000999");
        assert_eq!(lesson["videoSign"]["appId"], 1256142582);
        assert_eq!(lesson["psign"]["psign"], "video.jwt.token");
        assert_eq!(lesson["psign"]["yinpin"], "audio.jwt.token");
        assert_eq!(lesson["nextNode"]["videoId"], "387702300000001000");
    }

    #[test]
    fn rejects_invalid_cipher_length_and_padding() {
        let key = RsaPublicKey::from_spki_pem(QINGMEI_VIDEO_PUBLIC_KEY_PEM).unwrap();
        assert!(key.unpack_cipher("").is_err());
        assert!(key.unpack_cipher("not-valid-base64!!!").is_err());
        assert!(key
            .unpack_cipher(&BASE64_STANDARD.encode([0u8; 16]))
            .is_err());
        // 256 zero bytes -> m = 0 -> fails PKCS#1 Type 1 0x01 check
        assert!(key
            .unpack_cipher(&BASE64_STANDARD.encode([0u8; 256]))
            .is_err());
    }

    #[test]
    fn enforces_strict_pkcs1_padding_and_checked_der_length() {
        // DER TLV with max 4-byte length must error cleanly, never panic/wrap.
        let bad_der = [0x30u8, 0x84, 0xff, 0xff, 0xff, 0xff, 0x00];
        assert!(read_der_tlv(&bad_der, 0x30).is_err());

        // Block with only 7 0xFF padding bytes (RFC 8017 requires >= 8) must be rejected.
        let mut short_ps = vec![0x00u8, 0x01];
        short_ps.extend(std::iter::repeat_n(0xffu8, 7));
        short_ps.push(0x00);
        short_ps.extend_from_slice(b"abc");
        assert!(unpad_pkcs1_v15_type1(&short_ps, short_ps.len()).is_err());

        // Missing leading 0x00 (nonzero first byte) must be rejected.
        let mut bad_hdr = vec![0x01u8];
        bad_hdr.extend(std::iter::repeat_n(0xffu8, 10));
        bad_hdr.push(0x00);
        bad_hdr.extend_from_slice(b"abc");
        assert!(unpad_pkcs1_v15_type1(&bad_hdr, bad_hdr.len()).is_err());

        // Valid block with 8 0xFF bytes succeeds.
        let mut valid = vec![0x00u8, 0x01];
        valid.extend(std::iter::repeat_n(0xffu8, 8));
        valid.push(0x00);
        valid.extend_from_slice(b"ok");
        assert_eq!(unpad_pkcs1_v15_type1(&valid, valid.len()).unwrap(), b"ok");

        // Cached official key returns identical pointer across calls.
        let k1 = official_public_key().unwrap() as *const RsaPublicKey;
        let k2 = official_public_key().unwrap() as *const RsaPublicKey;
        assert_eq!(k1, k2);
    }
}

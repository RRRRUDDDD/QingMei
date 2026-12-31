# QingMei（青梅）— Zhuma (`zhumavip.com`) Client Protocol Specification

> **Project**: **QingMei（青梅）** — 竹马第三方真原生多端（Flutter + Rust 核心）去商城纯净学习客户端（[`https://github.com/RRRRUDDDD/QingMei`](https://github.com/RRRRUDDDD/QingMei)）
>
> **Source**: Extracted strictly read-only from live publicly accessible frontend bundles (`https://www.zhumavip.com/`, build `2026_12_29_14_22_45`: `app.6f683a84.js`, `vendor.f3ec2a2c.js`, and 60+ route/shared chunks) and verified via strictly read-only HTTP probes against public endpoints.
>
> **Compliance & Scope**: Read-only analysis only; zero CAPTCHA bypasses; zero DRM bypasses; zero credentials/PII; **all mall, store, points, cart, orders, orderBind, coupons, VIP, Meiqia, Baidu, and Sentry endpoints are strictly excluded**.

---

## 1. Base URLs, Common Headers & Response Envelope

### 1.1 Base URLs

| Logical Host | Base URL | Usage |
|---|---|---|
| **Main API (`java-api`)** | `https://www.zhumavip.com/java-api` | All authenticated & dynamic business APIs (paths start with `/api/...`) |
| **Public CDN (`online-web-api-cdn`)** | `https://online-web-api-cdn.zhumavip.com` | Public/cached GET endpoints (`getNavbarExpressV2`, `laws/listV2`, `laws/infoV2`, `selectCatalogByParentIdV2`, `listCatalogCommonInfoByParentId`) |

### 1.2 Default Request Headers

Every request sent by the Zhuma web client includes these platform headers (HTTP header names are case-insensitive; lowercase forms are canonical):

| Header | Value | Notes |
|---|---|---|
| `appname` | `zhuma` | Set from `appName: "zhuma"` |
| `channel` | `zhumaWeb` | Web client channel |
| `clienttype` | `web` | Set from `clientType: "web"` |
| `os` | `web` | Injected by signer if absent |
| `Content-Type` | `application/json;charset=UTF-8` | For JSON `POST` requests |
| `token` / `mtoken` / `stoken` | `<hex_token>` | Authenticated requests send the **same** opaque token returned by `userLogin` in `mtoken` (and `token`/`stoken`) |
| `x-sld` | `<sId>` | Dynamic signing session ID from `/api/x/sgn/issue` (authenticated requests only) |
| `x-ts` | `<13-digit epoch ms>` | Client timestamp adjusted by server `clockOffset` (authenticated requests only) |
| `x-sn` | `<32-char lowercase hex>` | Per-request UUIDv4 without hyphens (authenticated requests only) |
| `accept-s` | `<44-char standard Base64>` | HMAC-SHA256 request signature (authenticated requests only) |

### 1.3 Unified JSON Response Envelope (`ApiEnvelope<T>`)

All JSON endpoints return:

```json
{
  "status": 0,
  "code": 200,
  "msg": "成功",
  "traceId": "00000000-0000-4000-8000-000000000001",
  "data": {},
  "notifyInfo": null
}
```

> **CRITICAL (`status` vs `code`)**:
> On **success**, live responses return `"status": 0, "code": 200` (occasionally `code: 0` or `code: "000000"`).
> On **error**, both `status` and `code` carry the error code (e.g. `status: 30007, code: 30007`, `status: 30028, code: 30028`, `status: 1, code: 1`).
> Therefore, `ApiEnvelope<T>::is_ok()` **MUST check `code` (`200` | `0` | `"000000"`)**, NOT `status == 200`!

| `code` | Meaning | Client Action |
|---|---|---|
| `200` / `0` / `"000000"` | Success | Unwrap `data` |
| `30007` | Not logged in / token expired (`登录信息错误，请重新登录`) | Clear credentials & emit `SessionExpired` |
| `30008` | Session kicked by login in another terminal (`您的账号已在其他浏览器登录`) | Clear credentials & emit `SessionExpired` |
| `30028` | QR scan login pending (`扫码登录未登录！`) | Keep polling every 1000 ms until 120 s TTL |
| `408` | Signature timeout or session expired (`SESSION_EXPIRED` vs `SIGN_ERROR`) | Clear cached signing session; if `SESSION_EXPIRED` (and not `SIGN_ERROR`), re-issue via `/api/x/sgn/issue` and retry once |
| `410` | Signing session gone/expired | Clear cached signing session, re-issue via `/api/x/sgn/issue`, retry once |
| `429` | Signing session issue rate-limited | Honor `Retry-After` header (default 30 s cooldown) |

### 1.4 64-Bit Snowflake ID Warning (`>= 15` Digits)

The official frontend (`initInterceptors` in module `15866`) applies a regex `transformResponse` (`/"(\w+)":(\d{15,})/g -> "$1":"$2"`) to 35+ question/catalog/history/video APIs because the Java backend serializes 64-bit Snowflake IDs as **JSON numbers** (exceeding JS IEEE-754 safe integer precision).
In Rust (`qingmei-shared` / `qingmei-core`), IDs such as `id`, `answerId`, `questionId`, `lessonId`, `userId`, `catalogId`, `errorAnswerId` **SHOULD deserialize flexibly from either a JSON number (`i64`/`u64`) or a JSON string** into `String` (or a dedicated `FlexId` helper) so both raw live responses and stringified fixtures deserialize losslessly.

---

## 2. `accept-s` Request Signing Algorithm

Extracted verbatim from webpack module `15866` (`app.6f683a84.js`) with crypto primitives resolved from `vendor.f3ec2a2c.js` (`78249` = `crypto-js/core`, `52153` = `crypto-js/sha256`, `88010` = `crypto-js/hmac-sha256`, `98269` = `crypto-js/enc-base64`).

### 2.1 When Signing Applies

The request adapter checks in order:
1. Request URL must match a configured base origin+path prefix (`/api/` under `https://www.zhumavip.com/java-api` or `https://online-web-api-cdn.zhumavip.com`).
2. Extract `api_path`: `url.pathname` with the matched base path prefix stripped (so `/java-api/api/foo/bar` -> `/api/foo/bar`, and CDN `/api/laws/listV2` -> `/api/laws/listV2`).
3. **Skip signing** if `api_path == "/api/x/sgn/issue"` OR `api_path` is in the unsigned exclusion set `U`:
   - `/api/office/userLogin/sendSmsLoginCode`
   - `/api/office/userLogin/userLogin`
   - `/api/userLogin/userLogin`
   - `/api/zmweb/v1/user/login`
   - `/api/zmweb/v1/user/qrLoginImage`
   - `/api/zmweb/v1/user/smsLoginCode`
   - `/api/h5/twolevelSale/loginByMobileTwoLevel`
   - `/api/office/userLogin/logout`
   - `/api/x/sgn/revoke`
   - `/api/x/sgn/revokeAll`
4. **Skip signing** if `x-dld` or `x-sign-device-id` header is already present.
5. **Skip signing** if **no user token** (`token` or `mtoken`) is present! Public/unauthenticated endpoints (such as `isGrey`, `lawVersion`, `laws/listV2`, `pcNews/*`, `experience/*`, `questionTypeV2`, `getNavbarExpressV2`) work without signing headers.
6. **Special case for logout**: When `api_path == "/api/office/userLogin/logout"`, the client first revokes any cached signing session via `POST /java-api/api/x/sgn/revoke` with `{"sessionId": sId}` (5 s timeout, best-effort), removes it from cache, and forwards the logout request unsigned.

### 2.2 Dynamic Signing Session Handshake

Before signing an authenticated request, obtain (or reuse from cache) a signing session keyed by `[token_or_mtoken, appname, channel, os]`:

- **Issue Session**:
  - `POST https://www.zhumavip.com/java-api/api/x/sgn/issue` (unsigned)
  - Headers: `mtoken` (or `token`), `os: web`, `appname: zhuma`, `channel: zhumaWeb`
  - Body: `{"clientType": "web"}`
  - Response (`code == 200`):
    ```json
    {
      "sId": "<session id string>",
      "sKey": "<base64-encoded HMAC secret key bytes>",
      "aId": "<app/auth id string>",
      "expireAt": 1767092400000,
      "expireSeconds": 3600,
      "dateTime": 1767088800000
    }
    ```
  - Client computes:
    - `localRenewAt = now_ms + 0.8 * expireSeconds * 1000` (proactively renew at 80% TTL)
    - `clockOffset = Number(dateTime) - now_ms` (0 if non-finite)
- **Revoke Session**:
  - `POST https://www.zhumavip.com/java-api/api/x/sgn/revoke` (unsigned)
  - Body: `{"sessionId": "<sId>"}`

### 2.3 Canonical String & HMAC-SHA256 Computation

Given a signing session `(aId, sId, sKey, clockOffset)` and an outgoing HTTP request:

1. **`METHOD_UPPER`**: Uppercase HTTP verb (`"GET"`, `"POST"`, `"DELETE"`, etc.).
2. **`API_PATH`**: Path starting with `/api/...` (NO `/java-api` prefix, NO query string, NO trailing normalization beyond URL pathname).
3. **`CANONICAL_QUERY`**:
   - Parse the request's query string (after `?`) using standard `application/x-www-form-urlencoded` rules (`URLSearchParams`: `+` -> space, `%XX` -> UTF-8 bytes, duplicate keys preserved). If there are no query parameters, this field is `""`.
   - Sort `(key, value)` pairs by code-unit order: `cmp(k1, k2) != 0 ? cmp(k1, k2) : cmp(v1, v2)` (for BMP/ASCII/UTF-8 strings without unpaired surrogates, standard lexicographical `str::cmp` on Rust `&str` is identical to JS UTF-16 `<` / `>` for all ASCII and standard Chinese BMP characters; for non-BMP astral characters, sort by UTF-16 code units `s.encode_utf16()` to guarantee 100% parity with JS).
   - Encode every key and value with `encode_component_qingmei(s)`:
     - Percent-encode all UTF-8 bytes **except** unreserved set `A-Z`, `a-z`, `0-9`, `-`, `_`, `.`, and `*` (`*` stays literal `*`!).
     - Space (`0x20`) is encoded as `+` (NOT `%20`).
     - Note that `!`, `'`, `(`, `)`, `~` ARE percent-encoded as uppercase `%21`, `%27`, `%28`, `%29`, `%7E`.
     - All hex digits in `%XX` are **UPPERCASE**.
   - Join each encoded pair as `{enc_key}={enc_val}` and join all pairs with `&`.
4. **`x-ts`**: `String(now_ms + clockOffset)` (13-digit Unix timestamp in milliseconds).
5. **`x-sn`**: 16 random bytes with RFC 4122 UUIDv4 version/variant bits set (`b[6] = (b[6] & 0x0f) | 0x40`, `b[8] = (b[8] & 0x3f) | 0x80`), formatted as **32 lowercase hex characters** (no hyphens).
6. **`BODY_SHA256_HEX`**:
   - For `GET`, `HEAD`, or absent/null body: raw body bytes are empty (`&[]`), so SHA-256 hex is always `e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855`.
   - For `POST` with JSON body: exact UTF-8 bytes of the serialized JSON string sent on the wire (e.g. `{}` -> `44136fa355b3678a1146ad16f7e8649e94fb4fc21fe77e8310c060f61caaff8a`).
   - For `POST` with `multipart/form-data`: exact raw serialized multipart payload bytes (matching the wire `Content-Type` boundary).
   - Output is **64 lowercase hex characters**.
7. **Canonical String** (8 lines joined by `\n`, no trailing newline):
   ```text
   {METHOD_UPPER}
   {API_PATH}
   {CANONICAL_QUERY}
   {aId}
   {sId}
   {x-ts}
   {x-sn}
   {BODY_SHA256_HEX}
   ```
8. **`accept-s`**:
   ```text
   key_bytes = Base64Decode(sKey)
   mac_bytes = HMAC_SHA256(key = key_bytes, message = UTF8(canonical_string))
   accept-s  = Base64EncodeStandard(mac_bytes)
   ```
   Attach headers:
   - `x-sld`: `sId`
   - `x-ts`: `x-ts`
   - `x-sn`: `x-sn`
   - `accept-s`: `accept-s`
   - `os`: `"web"` (if not already set)

### 2.4 Concrete Verified Test Vectors

All 4 test vectors below were computed directly against the extracted module `15866` algorithm and are mirrored in [synthetic_sign_test_vectors.json](fixtures/synthetic_sign_test_vectors.json).

Shared synthetic session key across all 4 vectors:
- `aId`: `qingmei-web-app-01`
- `sId`: `a1b2c3d4e5f64789a0b1c2d3e4f56789`
- `sKey` (Base64): `MDEyMzQ1Njc4OWFiY2RlZjAxMjM0NTY3ODlhYmNkZWY=` (32 raw ASCII bytes `0123456789abcdef0123456789abcdef`)

#### Vector 1 — `GET` with empty query & empty body
- **Method**: `GET`
- **API Path**: `/api/office/userLogin/isGrey`
- **Raw Query**: `""`
- **Body UTF-8**: `""` (`SHA-256 = e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855`)
- **`x-ts`**: `1767088800000`
- **`x-sn`**: `0123456789ab4def89ab0123456789ab`
- **Expected `accept-s`**: `/nVBsCcX+qpKs7V1VifTyir+aJzSm+eUam+e5WcXN2U=`

#### Vector 2 — `GET` with unsorted, duplicate, UTF-8 & special-character query params
- **Method**: `GET`
- **API Path**: `/api/question/bank/selectQuestionByLike`
- **Raw Query**: `?z=1&a=hello%20world!&a=alpha~beta*(1)'&q=%E5%88%91%E6%B3%95`
- **Expected Canonical Query**: `a=alpha%7Ebeta*%281%29%27&a=hello+world%21&q=%E5%88%91%E6%B3%95&z=1`
- **Body UTF-8**: `""` (`SHA-256 = e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855`)
- **`x-ts`**: `1767088801234`
- **`x-sn`**: `fedcba98765443219876fedcba987654`
- **Expected `accept-s`**: `KmlmDotbYgVLTdfIl6mGzjsEK6thj+EC8X938hr50iA=`

#### Vector 3 — `POST` with JSON body & no query
- **Method**: `POST`
- **API Path**: `/api/office/businessType/selectBusinessV2`
- **Raw Query**: `""`
- **Body UTF-8**: `{"businessTypeId":"104"}` (`SHA-256 = e285bb83ed7c551b91775f720e296515eadafb142942bd1775c277dd8bcc3b68`)
- **`x-ts`**: `1767088802500`
- **`x-sn`**: `11223344556647778899aabbccddeeff`
- **Expected `accept-s`**: `YwfQH6vxzFsUS+irp6TfURQUPadcB0dWv98YLENz8Qw=`

#### Vector 4 — `POST` with empty JSON object `{}` body & query params
- **Method**: `POST`
- **API Path**: `/api/office/emall/product/getLessonsInfoV3`
- **Raw Query**: `?source=pc&lessonId=12345`
- **Expected Canonical Query**: `lessonId=12345&source=pc`
- **Body UTF-8**: `{}` (`SHA-256 = 44136fa355b3678a1146ad16f7e8649e94fb4fc21fe77e8310c060f61caaff8a`)
- **`x-ts`**: `1767088803999`
- **`x-sn`**: `abcdef01234546789abcde0123456789`
- **Expected `accept-s`**: `TgPykb0U47Q/W1eg3BUC4zQNLlEZGvApGo77QlfSHlc=`

---

## 3. Authentication & Login Flows

Extracted from `chunk.Login.3e5e9562.js` (module `43565`), `vendor.f3ec2a2c.js` (module `53416` NanoID), and `app.6f683a84.js` (module `15866` `User` class).

### 3.1 App QR Scan Login (Preferred — Zero CAPTCHA)

1. **Client-Side QR Payload Generation** (no server call required):
   - Generate a 21-character URL-safe NanoID (`[0-9a-zA-Z_-]`) as `qr_code`.
   - Render QR code encoding exact URL:
     ```text
     https://www.zhumavip.com/java-api/api/office/userLogin/scanQrCode?action=login&qrCode=<qr_code>
     ```
   - QR validity window: **120 seconds** (after 120 s, prompt user to regenerate a new `qr_code`).
2. **Polling Endpoint** (every 1000 ms, unsigned — in exclusion set `U`):
   - `POST https://www.zhumavip.com/java-api/api/userLogin/userLogin`
   - Body:
     ```json
     {
       "authType": "qrCode",
       "qrCode": "<21-char NanoID>",
       "latestUtmSource": ""
     }
     ```
   - Responses:
     - **Pending** (live verified, see [live_qr_login_pending.json](fixtures/live_qr_login_pending.json)):
       `{"status": 30028, "code": 30028, "msg": "扫码登录未登录！", "data": null}`
     - **Confirmed / Success**:
       `{"status": 0, "code": 200, "data": { "token": "<opaque_hex_token>" }}`
3. **Post-Login Token Binding**:
   - Store `token` and pass it identically as `token`, `mtoken`, and `stoken` headers.
   - Immediately hydrate user profile via `GET /java-api/api/office/user/getSimpleUserByTokenV2` (signed — triggers `/api/x/sgn/issue`), then best-effort hydrate the user's active exam business type via `GET /java-api/api/office/student/businessType/selectBusinessV2` (`104` Fakao / `90` Fashuo).
   - Non-`200` poll responses map `30028` to `Waiting`, and inspect server status messages for `Scanned` / `Expired` / `Cancelled` lifecycle transitions.

### 3.2 Phone + SMS Login (Official Aliyun Captcha 2.0)

1. **Official Human Verification (Aliyun Captcha 2.0 — NEVER bypass)**:
   - Official frontend sets `window.AliyunCaptchaConfig = { region: "cn", prefix: "tc2dox" }` before loading `https://o.alicdn.com/captcha-frontend/aliyunCaptcha/AliyunCaptcha.js`, then calls:
     ```js
     window.initAliyunCaptcha({
       region: "cn",
       language: "cn",
       SceneId: "134iaoa7",
       prefix: "tc2dox",
       mode: "embed",
       element: "#captcha-element",
       button: "#captcha-button",
       immediate: true,
       slideStyle: { width: 320, height: 44 }, // mobile narrow-screen fit (with dynamic viewport `rem` scaling on <460dp)
       success: (captchaVerifyParam) => { /* pass as header to sendSmsLoginCode */ },
       captchaVerifyCallback: (captchaVerifyParam) => ({ captchaResult: true, bizResult: true })
     });
     ```
   - When the client initiates SMS login without a `captchaVerifyParam`, `qingmei-core` returns `QingMeiError::RiskControlRequired { scene_id: "134iaoa7", prefix: "tc2dox", region: "cn" }`. The Flutter client (`apps/qingmei-flutter`) opens an isolated native WebView modal (`webview_windows` via local loopback origin / `webview_flutter` with `https://www.zhumavip.com/` baseUrl, tight horizontal padding, `EagerGestureRecognizer`, and viewport-based `rem` scaling for `360dp` mobile screens) hosting the official Aliyun Captcha 2.0 widget for manual user completion and automatically forwards the resulting `captchaVerifyParam` back to `sendSmsLoginCode`.
2. **Send SMS Verification Code** (unsigned — in `U`):
   - `POST https://www.zhumavip.com/java-api/api/office/userLogin/sendSmsLoginCode`
   - Extra Header: `captchaVerifyParam: <param from official Aliyun Captcha>`
   - Body: `{"mobile": "<11-digit Mainland China phone normalized from spaces/hyphens/+86>"}`
   - Cooldown: 60 seconds on `code == 200`. Rate-limit errors (`频繁` / `上限` / `稍后再试`) are returned as standard API errors rather than misclassified as Captcha challenges.
3. **Submit SMS Code** (unsigned — in `U`):
   - `POST https://www.zhumavip.com/java-api/api/office/userLogin/userLogin`
   - Body:
     ```json
     {
       "mobile": "<11-digit phone>",
       "code": "<4-6 digit SMS code>",
       "authType": "sms",
       "latestUtmSource": ""
     }
     ```
   - Success response: `code == 200`, `data.token`. Then call `getSimpleUserByTokenV2` and best-effort `selectBusinessV2`.

### 3.3 Profile Hydration & Logout

| Purpose | Method & Path | Params / Body | Response `data` |
|---|---|---|---|
| Fetch user profile | `GET /java-api/api/office/user/getSimpleUserByTokenV2` | (signed, empty query) | `{ userId, nickname, sex, headimgurl, mobile, needShowTour }` |
| Logout | `POST /java-api/api/office/userLogin/logout` | `{"userId": "<userId>"}` (revoke `/api/x/sgn/revoke` first!) | `null` / `{}` |

---

## 4. Course Video Playback & Teacher Explanation Video (Official TCPlayer)

Extracted from `chunk.LessonsVideo.80f07c2b.js`, `app.6f683a84.js` (`TCPlayer` wrapper), and `chunk.AnswerAnalysis.7d8f9011.js`. **No DRM bypass is performed** — the client strictly unpacks the official API's signed TCPlayer parameters and passes them unmodified to the official Tencent Cloud TCPlayer SDK + `v_cube.license`.

### 4.1 Course Lesson Playback (`selectLessonsInfo`, `getLessonsInfoV3` & `getSubLessonsInfoV2`)

- **Lesson Kind Probe (when `is_sub_video` is unknown)**:
  - `POST https://www.zhumavip.com/java-api/api/office/package/lesson/selectLessonsInfo`
  - Body: `{"lessonId": "<id>"}` -> returns `videoMark` (`0` = main video, `1` = sub-video).
- **Main Video Lesson (`videoMark == 0`)**:
  - `POST https://www.zhumavip.com/java-api/api/office/emall/product/getLessonsInfoV3`
  - Body: `{"productId": "<id>", "lessonId": "<id>", "skuId": "<id>"}`
- **Sub-Video Lesson (`videoMark == 1`)**:
  - `POST https://www.zhumavip.com/java-api/api/app/emall/product/getSubLessonsInfoV2`
  - Body: `{"productId": "<id>", "lessonId": "<id>", "skuId": "<id>"}`

#### Standard Client-Side Parameter Unpacking (`Pe(data)` / `Ae(cipher)`)

The backend returns `vidCipher`, `vsCipher`, and `pgCipher` (and `nextNode.vidCipher` recursively) signed/packed with its RSA-2048 private key using PKCS#1 v1.5 Type 1 block padding (`0x00 0x01 0xFF...0xFF 0x00 <utf8_chunk>`). The official frontend unpacks them using its embedded RSA-2048 public key:

```pem
-----BEGIN PUBLIC KEY-----
MIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEAhMbPab/AcnehqUiaqLYI
pC/wJL50A9dHBfREAB98UetcdNC/N8xic0jHBvUiAjHzkYMyHodu3DCN6zQ30/UZ
ZcSWxYCU9zzZ5O4OneUlGiPKC/Fm/bAN06vnsnI/E4rIV+jJzWfRiuHjW8Yvtx0Z
Lthar9retBQk/h/UzOKb201ZkYskKbr/0UaWThZ7Ded9aHROlIP6NhHYcePO7FQZ
l8w9CYBEaniL5Mv4nNgjDG74lB3L6kwtS24cykR4YJ59EcAA186ew7Qq4RnDRyPA
bjrkRcGgubpB5wFXzxlLFPTidGguWU3oYXv5Q9vLKOMDT/t3RRLKvR0b3kpPiDzM
OwIDAQAB
-----END PUBLIC KEY-----
```

Algorithm (`Ae(b64_cipher)`):
1. Base64-decode `b64_cipher` into raw bytes. Length must be a non-zero multiple of **256 bytes** (2048 bits).
2. For each 256-byte big-endian unsigned integer block `c`:
   - Compute `m = c^e mod n` (public exponent `e = 65537`, modulus `n` from the SPKI public key above).
   - Serialize `m` as big-endian bytes; strip optional leading `0x00`.
   - Assert first byte is `0x01`, skip all `0xFF` padding bytes, assert separator byte `0x00`, and append the remaining payload bytes.
3. UTF-8 decode the concatenated payload bytes.

Field mapping (`Pe(resp)`):
- `vidCipher` -> `videoId = Ae(vidCipher)` (string -> TCPlayer `fileID`)
- `vsCipher` -> `videoSign = JSON.parse(Ae(vsCipher))` (`{ appId, t, us, sign, ... }`)
- `pgCipher` -> `psign = JSON.parse(Ae(pgCipher))` (`{ psign: "<video_jwt>", yinpin: "<audio_jwt>" }`)
- `nextNode` linked list -> recursively unpack `nextNode.vidCipher -> nextNode.videoId`.

#### Official TCPlayer Initialization

- **Official TCPlayer SDK URL**: `https://osscdn2.zhongheschool.com/common/defaultType/202410/202410302021260428.js` (exposes `window.TCPlayer`), with fallback to Tencent Cloud CDN `https://web.sdk.qcloud.com/player/tcplayer/release/v5.1.0/tcplayer.v5.1.0.min.js` (+ `tcplayer.min.css`).
- **Default License URL**: `licenseUrl` from response, falling back to `https://license.vod2.myqcloud.com/license/v2/1256142582_1/v_cube.license`
- **Video vs Audio Mode**:
  - Video mode: `psign = data.psign.psign`
  - Pure Audio mode (`AUDIO`): `psign = data.psign.yinpin` (with `webrtcConfig.receiveVideo = false`)
- **TCPlayer Config Object**:
  ```js
  window.TCPlayer("player-container-id", {
    fileID: data.videoId,
    appID: data.videoSign.appId,
    t: data.videoSign.t,
    us: data.videoSign.us,
    psign: isAudio ? data.psign?.yinpin : data.psign?.psign, // fallback to sign if psign absent
    licenseUrl: data.licenseUrl || "https://license.vod2.myqcloud.com/license/v2/1256142582_1/v_cube.license",
    playbackRates: [0.75, 1, 1.25, 1.5, 2],
    autoplay: true,
    startTime: data.lastPlayPosition > 0 ? data.lastPlayPosition : undefined,
    webrtcConfig: { showLog: false, connectRetryCount: 3, connectRetryDelay: 1, receiveVideo: !isAudio },
    plugins: data.waterMarkDto?.waterThirdMark && data.saleModel !== 0 ? {
      DynamicWatermark: {
        type: "text",
        color: "rgba(0,0,0,0.26)",
        content: "用户" + user.mobile,
        speed: 0.15,
        opacity: 1,
        fontSize: "14px"
      }
    } : undefined
  });
  ```
- **Flutter Native Bridge**: In `apps/qingmei-flutter`, the embedded container runs inside `flutter_inappwebview` over a local loopback HTTP server on Windows/Android (`window.flutter_inappwebview.callHandler('qmPlayerEvent', ...)`), syncing `loadedmetadata` / `timeupdate` / `play` / `pause` / `ratechange` / `ended` / `error` events back to native Flutter controls and driving playback heartbeat reporting (`POST /api/heart/beat/jump`).
- **Self Watermark**: Render static overlay `"用户" + user.mobile` when `waterMarkDto.waterSelfMark && saleModel != 0`.
- **Playback Resume & Unit Normalization**: Upstream `getLessonsInfoV3` / `getSubLessonsInfoV2` returns `lastPlayPosition` in **milliseconds (ms)**. `qingmei-core` normalizes `LessonPlayInfo::last_play_position` to **seconds (s)** (`ms / 1000`) for uniform client usage, and converts seconds back to ms (`playPos`, `duration`) when reporting heartbeats to `POST /api/heart/beat/jump`.
- **Playback Gate**: Playable when `(hasBuy || audition) && (validityPeriod == 0 || validityPeriod > currentTime)`.

### 4.2 Teacher Video Explanation (`office/tencent/sign`)

Used in Question Analysis (`AnswerAnalysis`), Wrong Book (`MyWrongQuestion`), and Notes (`MyNoteList`) when a question has `qcloudFileId` (or `subList[i].qcloudFileId` for subjective `kind == "05"`):

- `POST https://www.zhumavip.com/java-api/api/office/tencent/sign`
- Body: `{"vid": "<qcloudFileId>"}`
- Response `data`: `{ "appId": 1256142582, "t": "<hex_ts>", "us": "<nonce>", "sign": "<signature>" }`
- Initialize `TCPlayer` with `{ fileID: vid, appID: data.appId, t: data.t, us: data.us, sign: data.sign, licenseUrl: "https://license.vod2.myqcloud.com/license/v2/1256142582_1/v_cube.license" }`.

---

## 5. Complete 8 Non-Mall Business Domain APIs

> **Notation**:
> - `MAIN` = `https://www.zhumavip.com/java-api`
> - `CDN` = `https://online-web-api-cdn.zhumavip.com`
> - `Auth` = `Public` (works without token/signing) or `Signed` (requires `mtoken` + `accept-s`)
> - `BusinessTypeId`: `104` = 法考 (`fakao`), `90` = 法硕 (`fashuo`)
> - `legalQuestionType` (Fakao only): `0` = Objective (客观题), `1` = Subjective (主观题); omit/empty `""` for Fashuo (`90`).

### Domain 1: Session & Global Config (`session.rs`)

| Endpoint | Host | Method | Auth | Request Query / Body | Response `data` Shape |
|---|---|---|---|---|---|
| `/api/office/userLogin/isGrey` | `MAIN` | `GET` | Public | _(none)_ | `0` or `1` (integer; live verified) |
| `/api/office/student/businessType/selectBusinessV2` | `MAIN` | `GET` | Signed | Query: `moduleId=02,03&type=0` | `Array<{ businessTypeId, name, code }>` |
| `/api/office/question/businesstype/list` | `MAIN` | `POST` | Signed | Body: `{"moudleId":"02,03","platform":"00"}` _(note server typo `moudleId`)_ | `Array<{ id, name, ... }>` |
| `/api/office/student/businessType/insert` | `MAIN` | `POST` | Signed | Body: `{"businessTypeIds":[104,90]}` (first element = active exam type) | `null` / `{}` |
| `/api/office/p3/module/show/getNavbarExpressV2` | `CDN` | `GET` | Public | Query: `platform=zhuma&businessTypeId=104\|90&adLocation=07\|08&legalQuestionType=0\|1\|""` | `{ express: { title, documents, frontColor, days }, navbar: [{ title, idx, coverUrl, linkUrl, openBy }] }` (live verified) |

### Domain 2: Question Bank (`question_bank.rs`)

| Endpoint | Host | Method | Auth | Request Query / Body | Response `data` Shape |
|---|---|---|---|---|---|
| `/api/p3/question/list/questionTypeV2` | `MAIN` | `GET` | Public | Query: `parentTypeId=0&businessType=104\|90&kindId=1\|3\|4\|6&legalQuestionType=0\|1\|""` _(optional `mineType`)_ | `Array<{ id, name, catalogId, catalogName, businessTypeId, businessTypeName, kindId, kindName, subStatus, subList, testPaperType }>` (live verified) |
| `/api/office/question/list/selectCatalogByParentIdV2` | `CDN` / `MAIN` | `GET` | Public | Query: `parentId=<id>&tmp=<ms>` (Fakao subjective / Selected Cases / Fashuo public tree) | `Array<{ id, content, count, answerType, difficulty, accuracy, createdAt, answerId, schedule, proficiency, correctNum, graspNum, notGraspNum, elapsedTime, isHistory, checkReport }>` (live verified) |
| `/api/office/question/list/selectCatalogByParentIdUserV2` | `MAIN` | `GET` | Signed | Query: `userId=<id>&parentId=<id>&questionTypeId=<id>&kindId=<k>&typeId=<biz>&tmp=<ms>` | Same array with populated user progress (`schedule`, `accuracy`, `proficiency`, `answerId`, `correctNum`) |
| `/api/office/question/catalog/listCatalogCommonInfoByParentId` | `CDN` / `MAIN` | `GET` | Public | Query: `parentId=<id>&tmp=<ms>&knowledgeGradeList=A,B,C,D,E` (Fakao objective `104,0`) | `Array<{ id, content, count, answerType, createdAt }>` (live verified) |
| `/api/office/question/catalog/listCatalogByParentIdWithUserInfo` | `MAIN` | `GET` | Signed | Query: `userId=<id>&parentId=<id>&questionTypeId=<id>&kindId=1&typeId=104&tmp=<ms>&isDrill=true&isKnowledgePointsRepeat=true&knowledgeGradeList=...` | Fakao objective catalog nodes with user mastery stats |
| `/api/office/question/list/questionType` | `MAIN` | `POST` | Signed | Body: `{"businessTypeId":104\|90,"kindId":2,"legalQuestionType":0\|1}` (Past-exam root tabs) | `Array<{ id, catalogId, name, ... }>` |
| `/api/p3/question/list/appCatalog` | `MAIN` | `POST` | Signed | Body: `{"typeId":104\|90,"parentId":<catalogId>,"questionTypeId":<id>,"kindId":"2","legalQuestionType":0\|1}` (Past exams / 历年真题; unpacks year `subList` into playable papers) | `Array<{ id, content, subList: Array<PastExamPaper> }>` |
| **Selected Cases (`kindId=6`)** | `MAIN` | `GET` | Public/Signed | Step 1: `questionTypeV2?businessType=104&kindId=6&legalQuestionType=1&parentTypeId=0` (returns `综合版` id=708/catalogId=273 & `拆解版` id=709/catalogId=274). Step 2: `selectCatalogByParentIdV2` + `selectCatalogByParentIdUserV2` with `kindId=6`. | Case catalog tree |
| `/api/intelligentTestPaper/getFilterCondition/{businessTypeId}` | `MAIN` | `GET` | Signed | Path param `104` or `90` | `{ typeDto: [{ testPaperType, typeName, volumeTypeDtoList: [{ volumeType, volumeName }] }] }` |
| `/api/question/catalog/listSmartGroupVolumesCatalog` | `MAIN` | `GET` | Signed | _(none)_ | `Array<{ subjectCode, catalogId, name, children: [...] }>` |
| `/api/intelligentTestPaper/getAiQuestionList` | `MAIN` | `POST` | Signed | Body: `{"businessTypeId":104\|90,"testPaperType":<int>,"volumeType":<int>}` (full-volume AI mock; free-drill uses `/api/question/v2/selectByCatalogId` with `code: 9`, `subjectCodeList`, `catalogList`, `questionNum`) | Paper object `{ id, catalogId, catalogName, businessTypeId, countdown, answerStatus, skip, questions: [...] }` |
| `/api/question/copywriting/select` | `MAIN` | `POST` | Signed | Body: `{"businessTypeId":104\|90,"platform":"zhuma"}` (search rule hint copywriting) | `{ content: "<string>" }` |
| `/api/question/bank/selectQuestionByLike` | `MAIN` | `POST` | Signed | Body: `{"businessTypeId":104\|90,"pageFlag":true,"pageSize":10,"pageNum":1,"word":"<keyword_or_id>"}` | `{ questions: [...], totality: <int> }` |
| `/api/question/bank/selectQuestionByIds` | `MAIN` | `POST` | Signed | Body: `{"ids":["<questionId>"]}` | `{ questions: [...] }` |
| `/api/p3/list/getTestPaper` | `MAIN` | `POST` | Signed | Body: `{"parentTypeId":0,"businessType":104\|90,"userId":"<id>","kindId":2}` (Clear records paper tabs) | `Array<TestPaperTab>` |
| `/api/p3/list/getTestPaperList` | `MAIN` | `POST` | Signed | Body: `{"questionTypeId":<id>,"userId":"<id>","parentId":<id>,"kindId":2,"legalQuestionType":0\|1,"businessTypeId":104\|90,"testPaperType":<t>,"includeSingleJudgeQuestions":true}` | `Array<TestPaperItem>` |
| `/api/question/history/afterClassPracticeHistoryListForClearPage` | `MAIN` | `POST` | Signed | Body: `{"questionTypeId":<id>,"userId":"<id>","businessTypeId":104\|90,"afterClassExercisesType":<t>,"pageNum":1,"pageSize":10}` | Paginated after-class items |
| `/api/question/answer/record/delete` | `MAIN` | `POST` | Signed | Body: `{"cleanUpType":"0"\|"1"\|"2","userId":"<uid>","questionTypeId":<id>,"businessTypeId":"104"\|"90","includeSingleJudgeQuestions":true,"parentIds":[...]}` (`"0"`=知识点, `"1"`=试卷, `"2"`=课后练) | `null` / `{}` |

### Domain 3: Exercise & CBT Simulation (`exercise.rs`)

| Endpoint | Host | Method | Auth | Request Query / Body | Response `data` Shape |
|---|---|---|---|---|---|
| `/api/question/v2/selectByCatalogId` | `MAIN` | `POST` | Signed | Body: `{"catalogId":<id>,"questionTypeId":<id>,"businessTypeId":104\|90,"kindId":1\|2\|3\|4\|6,"code":<int>,"isKnowledgePointsRepeat":true,...}` | `{ id (answerId), catalogId, catalogName, businessTypeId, answerStatus, answerType, skip, countdown, questionsIds: [{id, kind}], questions: [...] }` |
| `/api/question/v2/getQuestionList` | `MAIN` | `POST` | Signed | Body: `{"answerId":"<id>","questionIds":["<qid1>",...]}` (lazy-load next batch of questions) | `{ questions: [...] }` |
| `/api/question/answer/record/answerV2` | `MAIN` | `POST` | Signed | Body: `{"id":"<answerId>","catalogId":<id>,"answerStatus":"0"\|"1","answerType":"<t>","skip":<idx>,"aiSemanticScore":true,"questions":[...],"practiseEntry":"..."}` (`"0"` = auto-save draft, `"1"` = final submit) | `{ answerId, ... }` |
| `/api/question/answer/record/answerBatchV2` | `MAIN` | `POST` | Signed | Batch answer submission payload | `{ ... }` |
| `/api/question/answer/record/answerErrorQuestion` | `MAIN` | `POST` | Signed | Body: `{"id":"<errorAnswerId>","catalogId":<id>,"skip":<idx>,"question":{...},"answerStatus":"0"\|"1","answerType":"<t>","uniqueAnswerTerminal":"<id>"}` | `{ ... }` |
| `/api/question/answer/practice` | `MAIN` | `POST` | Signed | Body: `{"catalogId":<id>,"questionTypeId":<id>,"businessTypeId":<biz>,"kindId":4}` (Recite / general practice summary) | `{ entiretyPractice, lastPractice }` |
| `/api/office/question/answer/practice` | `MAIN` | `POST` | Signed | Body: `{"catalogId":<id>,"questionTypeId":<id>,"typeId":<t>,"businessTypeId":90,"kindId":1,"isKnowledgePointsRepeat":false}` (Fashuo objective) | `{ entiretyPractice, lastPractice, userOpenFullGradeAuth }` |
| `/api/office/question/catalog/getObjectiveQuestionPractice` | `MAIN` | `POST` | Signed | Body: `{"catalogId":<id>,"questionTypeId":<id>,"typeId":<t>,"businessTypeId":104,"kindId":1,"isKnowledgePointsRepeat":true}` (Fakao objective) | `{ entiretyPractice, lastPractice, userOpenFullGradeAuth }` |
| `/api/question/answer/getSubjectiveQuestionPractice` | `MAIN` | `POST` | Signed | Body: `{"catalogId":<id>,"questionTypeId":<id>,"typeId":<t>,"businessTypeId":104\|90,"kindId":1\|6}` (Subjective / Selected Case practice summary) | `{ entiretyPractice, lastPractice }` |
| `/api/question/v2/preSelectVerify` | `MAIN` | `POST` | Signed | Body: `{"businessTypeId":<biz>,"catalogId":<id>,"questionTypeId":<id>,"kindId":4}` | `{ canPop: 0\|1, ... }` |
| `/api/office/question/v2/canSelect` | `MAIN` | `GET` | Signed | Query: `businessTypeId, catalogId, kindId, questionId` | `{ canSelect: 0\|1, lastAnswerId }` |
| `/api/office/question/answer/aiSemanticScoreStatus` | `MAIN` | `POST` | Signed | Body: `{"answerId":"<id>","userId":"<uid>"}` (poll AI subjective grading status after submitting `answerV2` with `executeAiScore: 1, aiSemanticScore: true, answerStatus: "1"`) | `{ status: 1\|2\|3, pollInterval }` (`1`=SCORING, `2`=COMPLETED, `3`=FAILED; fetch scored rubric points via `answerResule`) |
| `/api/office/question/answer/aiSemanticScoreRetry` | `MAIN` | `POST` | Signed | Body: `{"answerId":"<id>","userId":"<uid>"}` | `{ status }` |
| `/api/office/aiScoreQuestionBankInfo/keyword/analyze` | `MAIN` | `POST` | Signed | Body: `{"answerId":"<id>","userId":"<uid>","subKeyWordId":"<kwId>"}` | `{ suggestionAnalysis: "<text>" }` |
| `/api/ai/comment/viewStudentAnswer` | `MAIN` | `POST` | Signed | Body: `{"answerId":"<id>","userId":"<uid>"}` (mark AI comment viewed) | `null` / `{}` |
| `/api/office/question/answer/entiretyReport` | `MAIN` | `POST` | Signed | Body: `{"questionTypeId":<id>,"catalogId":<id>,"kindId":<k>,"businessTypeId":<biz>,"knowledgePracticeVersion":true,"isKnowledgePointsRepeat":true}` (also `/api/office/objective/question/report/entiretyReport` for `practiceWay == 1`) | `{ answerResult, aiSemanticScoreStatus, smartPracticeConfig, ... }` |
| `/api/question/answer/answerResule` | `MAIN` | `POST` | Signed | Body: `{"id":"<answerId>","isKnowledgePointsRepeat":true}` _(note server spelling `answerResule`)_ | `{ answerResult: { totalPoints, fullMark, questionNum, faultNum, elapsedTime }, questions }` |
| `/api/office/question/v2/listQuestionAnalysis` | `MAIN` | `POST` | Signed | Body: `{"answerId":"<id>","isKnowledgePointsRepeat":true}` | Question analysis list (`answerRecordId`, per-question answers/correctness/scores) |
| `/api/office/question/v2/getQuestionAnalysisById` | `MAIN` | `POST` | Signed | Body: `{"answerId":"<id>","questionId":"<qid>","answerRecordId":"<rid>"}` | Single question detailed analysis & AI semantic rubric scoring points (`subKeyWordList`) |

### Domain 4: Personal Bank — Wrong, Favorites, Notes, History (`personal_bank.rs`)

> **Sub-type codes (`mineType`)**: `"01"` = Wrong Book (错题本), `"02"` = Favorites (收藏), `"03"` = Question Notes (我的笔记), `"04"` = Practice History (做题历史).
> **Note**: For Fakao Objective (`businessTypeId == 104 && legalQuestionType == 0`), V2 knowledge-point endpoints are used; for by-paper (`kindId=2`), Fakao Subjective, or Fashuo, `/api/office/question/list/selectCatalogByUserId` & `/api/question/bank/mineQuestionList` are used.

| Endpoint | Host | Method | Auth | Request Body | Response `data` Shape |
|---|---|---|---|---|---|
| `/api/common/question/bank/mineQuestionBankV2` | `MAIN` | `POST` | Signed | `{"channel":"zhumaWeb","isNew":1,"businessTypeId":104,"includeSingleJudgeQuestions":true,"legalQuestionType":0,"isHomeworkVersion":true}` (Fakao obj) | `{ faultNum, collectNum, noteNum, answerNum }` |
| `/api/p3/question/answer/mineQuestionBank` | `MAIN` | `POST` | Signed | Same body (Fakao subj `legalQuestionType: 1` / Fashuo) | `{ faultNum, collectNum, noteNum, answerNum }` |
| `/api/error/question/list/selectCatalogByUserIdV2` | `MAIN` | `POST` | Signed | Filter by `businessTypeId`, `legalQuestionType`, `mineType: "01"`, `includeSingleJudgeQuestions: true`, `isHomeworkVersion: true` | Knowledge tree with wrong counts |
| `/api/error/question/getQuestionSetFromKnowledgeListV2` | `MAIN` | `POST` | Signed | Query wrong questions in selected knowledge node (`mineType: "01"`, `catalogId`/`knowledgePointId`, `isHomeworkVersion: true`) | `{ questions: [...] }` |
| `/api/collection/question/listByKnowledgePoints` | `MAIN` | `POST` | Signed | Same with `mineType: "02"` | Knowledge tree with favorite counts |
| `/api/collection/question/detailByKnowledgePoints` | `MAIN` | `POST` | Signed | Query questions in selected knowledge node (`mineType: "02"`) | `{ questions: [...] }` |
| `/api/note/question/list/selectCatalogByUserIdV2` | `MAIN` | `POST` | Signed | Same with `mineType: "03"` | Knowledge tree with note counts |
| `/api/note/question/mineQuestionListV2` | `MAIN` | `POST` | Signed | Query note questions in selected knowledge node (`mineType: "03"`) | `{ questions: [...] }` |
| `/api/office/question/list/selectCatalogByUserId` | `MAIN` | `POST` | Signed | Filter by `businessTypeId`, `kindId`, `mineType: "01"\|"02"\|"03"`, `pageFlag: true` (by-paper / Fashuo tree) | Catalog tree with counts |
| `/api/question/bank/mineQuestionList` | `MAIN` | `POST` | Signed | Query questions in selected catalog node (`mineType: "01"\|"02"\|"03"`, Fashuo / non-V2) | `{ questions: [...] }` |
| `/api/remove/config/queryUserRemoveConfig` | `MAIN` | `POST` | Signed | `{"businessTypeId":104\|90,"userId":"<uid>"}` | `{ id, times: 0\|1\|2\|3 }` (`0`=不移除, `1`=连续做对1次, `2`=2次, `3`=3次) |
| `/api/remove/config/updateUserRemoveConfig` | `MAIN` | `POST` | Signed | `{"id":<configId>,"times":0\|1\|2\|3}` | `null` / `{}` |
| `/api/question/answer/record/deleteAnswerRcord` | `MAIN` | `POST` | Signed | `{"questionId":"<id>","questionType":"<t>"}` (non-V2 wrong delete; note spelling `Rcord`) | `null` / `{}` |
| `/api/office/question/answer/record/deleteErrorAnswerRecord` | `MAIN` | `POST` | Signed | `{"questionId":"<id>","questionType":"<t>","businessTypeId":104}` (Fakao objective V2 wrong delete) | `null` / `{}` |
| `/api/student/collect/delete` | `MAIN` | `POST` | Signed | `{"questionId":"<id>","questionType":"<t>"}` | `null` / `{}` |
| `/api/student/note/insertNotes` | `MAIN` | `POST` | Signed | `{"businessTypeId":104\|90,"questionId":"<id>","notesValue":"<max 1000 chars>","catalogId":<id>,"kindId":<k>,"answerId":...,"userOptions":...,"subList":[...]}` | `null` / `{}` |
| `/api/student/note/updateNotes` | `MAIN` | `POST` | Signed | `{"questionId":"<id>","notesValue":"<max 1000 chars>"}` | `null` / `{}` |
| `/api/question/history/allPracticeHistoryList` | `MAIN` | `POST` | Signed | `{"businessTypeId":104,"kindId":1,"legalQuestionType":0,"pageNum":1,"pageSize":10,...}` (Fakao obj chapter history) | Paginated history list (`questionNum`, `totalPoints`, `fullMark`) |
| `/api/office/p3/question/answer/selectHistoryAnswerByQuestionTypeId` | `MAIN` | `POST` | Signed | `{"businessTypeId":104\|90,"questionTypeId":<id>,"kindId":<k>,"pageNum":1,"pageSize":10}` (Paper / subjective / Fashuo history) | Paginated history list (`questionNum`, `totalPoints`, `fullMark`) |
| `/api/office/question/history/practiceHistoryList` | `MAIN` | `POST` | Signed | `{"kindId":1,"businessTypeId":104,"includeSingleJudgeQuestions":true}` (Home recent catalog history) | `Array<HistoryItem>` |
| `/api/office/question/answer/selectAnswerByKindId` | `MAIN` | `POST` | Signed | `{"kindId":<k>,"businessTypeId":<biz>,"includeSingleJudgeQuestions":true}` | `Array<HistoryItem>` |
| `/api/question/history/afterClassPracticeHistoryListByPage` | `MAIN` | `POST` | Signed | `{"businessTypeId":<biz>,"kindId":3,"pageNum":1,"pageSize":10,...}` | Paginated after-class history |
| `/api/office/tencent/sign` | `MAIN` | `POST` | Signed | `{"vid":"<qcloudFileId>"}` | `{ appId, t, us, sign }` (see §4.2) |

### Domain 5: Electronic Laws & Recite Cards (`laws_recite.rs`)

| Endpoint | Host | Method | Auth | Request Query / Body | Response `data` Shape |
|---|---|---|---|---|---|
| `/api/office/laws/lawVersion` | `MAIN` | `GET` | Public | _(none)_ | Version string e.g. `"20261023182425"` (live verified) |
| `/api/laws/listV2` | `CDN` | `GET` | Public | _(none)_ | Full nested tree `Array<{ id, type, title, parentId, position, topId, createdAt, children }>` (`type: 0`=subject, `1`=law, `4`=chapter/leaf; live verified) |
| `/api/laws/infoV2` | `CDN` | `GET` | Public | Query: `id=<lawId>` (when `type != 4`) OR `curId=<leafId>` (when `type == 4`) | `Array<{ id, parentId, topId, position, type, title, content, createdAt }>` (live verified) |
| `/api/student/grasp/selectIndexGraspStatistics` | `MAIN` | `POST` | Signed | `{"businessTypeId":90}` | Grasp summary (`reciteNum`, `graspNum`, ...) |
| `/api/office/student/grasp/emphasisGraspStatistics` | `MAIN` | `POST` | Signed | `{"businessTypeId":90,"kindId":4}` | Emphasis / important recite card statistics |
| `/api/office/student/grasp/weekGraspStatistics` | `MAIN` | `POST` | Signed | `{"businessTypeId":90}` | `Array<{ date, graspNum }>` (7-day chart) |
| `/api/student/grasp/save` | `MAIN` | `POST` | Signed | `{"questionId":"<id>","graspType":0\|1,"answerId":"<id>","businessTypeId":90\|104}` (`0`=未掌握, `1`=已掌握) | `null` / `{}` |
| `/api/question/answer/emphasis` | `MAIN` | `POST` | Signed | `{"questionId":"<id>","businessTypeId":90\|104,"kindId":4}` (Toggle important / 标重点 without mutating grasp status) | `null` / `{}` |
| `/api/question/answer/indexShorthandDataStatistics` | `MAIN` | `POST` | Signed | `{"businessTypeId":104\|90,"kindId":3}` (Suji / 速记 stats) | Suji progress stats |
| `/api/question/bank/shorthandQuestionList` | `MAIN` | `POST` | Signed | `{"catalogId":<id>,"questionTypeId":<id>,"businessTypeId":104,"kindId":3}` (Fakao quick-memory / recite flashcards) | Shorthand flashcard question list |
| `/api/question/answer/record/reciteStatistics` | `MAIN` | `POST` | Signed | `{"businessTypeId":90,...}` | Recite statistics |

### Domain 6: Courses & Playback (`courses.rs`)

| Endpoint | Host | Method | Auth | Request Query / Body | Response `data` Shape |
|---|---|---|---|---|---|
| `/api/course/page/myCourseProductTypeList` | `MAIN` | `POST` | Signed | `{"userId":"<uid>","businessTypeId":104\|90}` | `Array<{ typeId, typeTitle, ... }>` |
| `/api/course/page/mycourse` | `MAIN` | `POST` | Signed | `{"pageNum":1,"pageSize":10,"businessTypeId":104\|90,"productType":<typeId>}` | `{ total, detailPage: { records: [{ studyLessons, expireTimeLabel, whetherExpiration, ... }] } }` |
| `/api/office/zhuma/emall/getOpenClass` | `MAIN` | `POST` | Signed | `{"businessTypeId":104\|90}` | `{ id: <openClassProductTypeId> }` |
| `/api/office/zhuma/emall/listByTypeId` | `MAIN` | `POST` | Signed | `{"productTypeId":<id>}` (Open-course filter categories & teacher tags) | `Array<{ id, propertyValueInfoList: [...] }>` |
| `/api/office/zhuma/emall/getOpenClassList` | `MAIN` | `POST` | Signed | `{"propertyId":<id>,"secondPropertyId":<id\|null>,"productTypeId":<id>,"businessTypeId":104\|90,"pageFlag":true,"pageNum":1,"pageSize":12}` | `{ total, list: [...] }` |
| `/api/office/school/emall/listProductOpenClass` | `MAIN` | `POST` | Public | `{"businessTypeId":104\|90,"pageNum":1,"pageSize":10}` | `{ total, pages, size, productList: [{ id, productId, title, thumbnail, sellPoint, saleCountMsg, teachers: [{ id, name, zhProfessionalTitle, icon }] }] }` (live verified) |
| `/api/emall/product/detail/static` | `CDN` | `GET` | Public | Query: `productId=<id>&appname=zhuma&channel=zhumaWeb` (resolve `skuId` / `productSpecId` when omitted; falls back to `MAIN` if needed) | `{ product, productSku, skuList / productSpecList, ... }` |
| `/api/app/emall/product/coursePackage` | `MAIN` | `POST` | Signed | `{"productId":"<id>","skuId":"<id>","userId":"<uid>","level":0,"sortFlag":0\|1}` | `{ product, packageProgressDTOList: [...] }` |
| `/api/app/emall/product/queryCatalogLayer` | `MAIN` | `POST` | Signed | `{"packageId":<id>,"cataId":<id>,"productId":"<id>","skuId":"<id>","userId":"<uid>","catFlag":<bool>,"hasBuy":<bool>,"sortFlag":0\|1,"level":<n>,...}` | `Array<CourseCatalogNode>` |
| `/api/app/emall/product/queryMainVideo` | `MAIN` | `POST` | Signed | Same catalog node fields + `knowledgeLevel` | `Array<MainVideoLesson>` (`lessonId`, `lessonName`, `hasGradeSubVideo`, `duration`, `studyStatus`, ...) |
| `/api/app/emall/product/querySubVideo` | `MAIN` | `POST` | Signed | `{"lessonsId":"<lessonId>","packageId":<id>,"cataId":<id>,"productId":"<id>","skuId":"<id>","userId":"<uid>",...}` | `Array<SubVideoLesson>` |
| `/api/office/package/lesson/selectLessonsInfo` | `MAIN` | `POST` | Signed | `{"lessonId":"<id>"}` (probe `videoMark`: `0`=main / `1`=sub) | `{ videoMark, ... }` |
| `/api/office/emall/product/getLessonsInfoV3` | `MAIN` | `POST` | Signed | `{"productId":"<id>","lessonId":"<id>","skuId":"<id>"}` | Lesson play info (see §4.1) |
| `/api/app/emall/product/getSubLessonsInfoV2` | `MAIN` | `POST` | Signed | Same body when `videoMark == 1` | Sub-lesson play info (see §4.1) |
| `/api/heart/beat/jump` | `MAIN` | `POST` | Signed | `{"productId":"<id>","productSpecId":"<skuId>","lessonId":"<id>","videoId":"<vid>","playPos":<ms>,"duration":<ms>,"playStatus":1\|2\|3,"playRate":1.0,"isTerminus":0\|1,"moment":"YYYY-MM-DD HH:mm:ss"}` (Beijing UTC+8 playback heartbeat) | `null` / `{}` |
| `/api/office/live/tencent/entryParams` | `MAIN` | `POST` | Signed | `{"productId":"<id>","lessonId":"<id>","skuId":"<skuId>"}` (Live room join parameters/URL) | `{ liveUrl / entryUrl, roomId, token, ... }` |
| `/api/office/emall/product/getLessonWareListV2` | `MAIN` | `POST` | Signed | `{"lessonId":"<id>"}` | `Array<{ fileId/id, showName/wareName, fileUrl/wareUrl, fileType, ... }>` |
| `/api/office/app/emall/getWareWithWatermarkV2` | `MAIN` | `POST` | Signed | `{"userId":"<uid>","productId":"<id>","skuId":"<id>","fileId":"<wareId>","fileUrl":"<rawUrl>"}` | `{ fileUrl / wareUrl / url }` (signed watermarked PDF URL) |
| `/api/video/summery/node/{fileId}` | `MAIN` | `GET` | Signed | Path param `fileId` (`videoId`) _(note server spelling `summery`)_ | AI mind-map tree (`Array` or root object with `content`, `time`, `timeLong`, `children`) |
| `/api/crmKnowledgeVideo/queryVideoKnowledgeList` | `MAIN` | `POST` | Signed | `{"videoId":"<videoId>"}` | `{ knowledge: Array<{ videoTime, knowledgeContent: [...] }> }` |
| `/api/question/catalog/getAfterClassExercises` | `MAIN` | `POST` | Signed | `{"productId":"<id>","lessonId":"<id>","videoId":"<vid>","childFlag":<bool>}` | After-class exercise items |
| `/api/mynote/one` | `MAIN` | `POST` | Signed | `{"productId":"<id>","lessonId":"<id>","productSpecId":"<skuId>"}` | `{ id, noteContent, noteStatus, ... }` |
| `/api/mynote/add` | `MAIN` | `POST` | Signed | `{"noteContent":"<text>","productId":"<id>","productSpecId":"<skuId>","lessonId":"<id>","noteStatus":0\|1}` | `{ id }` |
| `/api/mynote/update` | `MAIN` | `POST` | Signed | `{"id":"<noteId>","noteContent":"<text>","noteStatus":0\|1}` | `null` / `{}` |
| `/api/mynote/delete/byId` | `MAIN` | `POST` | Signed | `{"id":"<noteId>"}` | `null` / `{}` |
| `/api/mynote/my/note/list/productspec` | `MAIN` | `POST` | Signed | `{"pageSize":10,"pageNum":1}` | Course-grouped note list |
| `/api/mynote/my/note/list/page` | `MAIN` | `POST` | Signed | `{"productId":"<id>","productSpecId":"<skuId>","pageSize":10,"pageNum":1}` | Paginated notes for a course spec |
| `/api/course/duration/rank` | `MAIN` | `POST` | Signed | `{"productId":"<id>","statisticsUnit":1\|2\|3\|0,"productSpecId":"<skuId>"}` (`1`=日榜, `2`=周榜, `3`=月榜, `0`=总榜) | `{ durationRankVos: [{ rankOrder, hourNum, minuteNum, ... }], myRank: {...} }` |

### Domain 7: Study Center (`study_center.rs`)

| Endpoint | Host | Method | Auth | Request Query / Body | Response `data` Shape |
|---|---|---|---|---|---|
| `/api/office/today/task/taskDetail` | `MAIN` | `POST` | Signed | `{"productId":"<id>","skuId":"<id>","taskDate":<ms_utc8_start_of_day>}` | `{ dailyTaskInfo: { courseTaskList, exerciseTaskList, ... } }` |
| `/api/today/task/taskCalendar` | `MAIN` | `POST` | Signed | `{"productId":"<id>","skuId":"<id>","taskDate":<ms_utc8>,"calendarType":2}` _(note: no `/office` prefix)_ | `{ calendarDataList: [{ taskDate, taskStatus, totalTasks, completedTasks }] }` |
| `/api/course/table/list/course/table` | `MAIN` | `POST` | Signed | `{"tableDate":"YYYY-MM-DD"}` (Monthly calendar view with 4 study status dots) | `Array<ScheduleDayCell>` |
| `/api/course/table/list/course/table/week` | `MAIN` | `POST` | Signed | `{"tableDate":"YYYY-MM-DD"}` (Weekly schedule view) | `Array<ScheduleWeekDay>` |
| `/api/course/table/list/course/table/card` | `MAIN` | `POST` | Signed | `{"tableDate":"YYYY-MM-DD"}` (Selected day's lesson cards) | Day card summary & lessons |
| `/api/studyDiagnostics/getDiagnosticsByUserId` | `MAIN` | `POST` | Signed | `{"userId":"<uid>"}` | Study plan (`stages` is a JSON-encoded string -> parse into stage array!) |
| `/api/studyDiagnostics/questionList` | `MAIN` | `GET` | Signed | _(none)_ | `Array<DiagnosticQuestion>` |
| `/api/studyDiagnostics/saveDiagnostics` | `MAIN` | `POST` | Signed | `{"userId":"<uid>","studyPlanAnswers":"1,2,3,...","selectDate":"YYYY-MM-DD"}` | Saved plan result |
| `/api/course/history/page` | `MAIN` | `POST` | Signed | `{"pageSize":20,"pageNum":1,"userId":"<uid>"}` | `Array<{ date, userCourseVos: [...] }>` |
| `/api/office/professionalQa/qaUserList` | `MAIN` | `POST` | Signed | `{"pageSize":10,"pageNum":1,"type":1\|2,"businessType":"<id>","productId":"<id>","subject":"<id>","word":"<q>","skuId":"<id>"}` (`1`=my questions, `2`=my answers) | `{ list: [...], total }` |
| `/api/app/professionalQa/qaCollectList` | `MAIN` | `POST` | Signed | `{"pageSize":10,"pageNum":1,"businessTypeId":"<id>"}` | `{ list: [...], total }` |
| `/api/app/professionalQa/qaCollectCheck` | `MAIN` | `POST` | Signed | `{"qaId":"<id>","userId":"<uid>"}` | Accessibility check before opening Q&A |
| `/api/office/professionalQa/qaAsk` | `MAIN` | `POST` | Signed | `{"businessTypeId":<biz>,"productId":"<id>","skuId":"<id>","subject":"<subj>","qaText":"<text>","iconList":[],"categoryId":2\|3,"lessonId":...}` | Created Q&A |
| `/api/office/professionalQa/qaAnswer` | `MAIN` | `POST` | Signed | `{"parentId":"<qaId>","qaText":"<text>","iconList":[],"skuId":"<skuId?>"}` | Created answer |
| `/api/app/professionalQa/getUnReadQaFlag` | `MAIN` | `POST` | Signed | `{"userId":"<uid>"}` | `boolean` (unread indicator) |
| `/api/emall/product/selectBusinessAndSubjectInfoV2` | `MAIN` | `POST` | Signed | `{}` | `Array<{ businessTypeId, businessTypeName, resultList, qaProductList }>` |
| `/api/crmMessageGroup/client/groupList` | `MAIN` | `POST` | Signed | `{"publishClient":"pc"}` | `Array<{ messageGroupId, groupName, unreadCount, ... }>` |
| `/api/crmUserPushMessage/client/list` | `MAIN` | `POST` | Signed | `{"pageNum":1,"pageSize":20,"messageGroupId":"<id>","removerRedDot":1,"publishClient":"pc"}` | `{ total, list: [...] }` |
| `/api/crmUserPushMessageUnread/updateRead` | `MAIN` | `POST` | Signed | `{"publishClient":"pc"}` (Mark all read) | `null` / `{}` |
| `/api/crmPushMessageStatistics/viewDetails` | `MAIN` | `POST` | Signed | `{"messageId":"<id>","publishClient":"pc"}` | `null` / `{}` |

### Domain 8: Learning Effect Quiz, Experience Posts & News (`quiz_news.rs`)

| Endpoint | Host | Method | Auth | Request Query / Body | Response `data` Shape |
|---|---|---|---|---|---|
| `/api/simulation/classroom/getTypeV2` | `MAIN` | `POST` | Signed | `{"businessTypeId":104\|90}` (Dynamic learning-effect quiz categories) | `Array<{ id / type, name / title }>` |
| `/api/classroom/listUserSkuFromClassroom` | `MAIN` | `POST` | Signed | `{"businessTypeId":104\|90,"testType":"<type>","skuId":"<id>"}` | `Array<{ skuId, productId, title, ... }>` |
| `/api/classroom/classroomStatistic` | `MAIN` | `POST` | Signed | `{"userId":"<uid>","productId":"<id>","businessTypeId":104\|90,"skuId":"<id>","type":"topic"}` | Quiz completion & score statistics |
| `/api/simulation/classroom/pcClassroomList` | `MAIN` | `POST` | Signed | `{"businessTypeId":104\|90,"subject":<s?>,"exerciseStatus":<e?>,"completedStatus":<c?>,"type":"<t>","pageSize":10,"pageNum":1,"skuId":"<id>","keyword":"<k>"}` | Paginated classroom/subject/mock quiz list |
| `/api/simulation/classroom/getTaskList` | `MAIN` | `POST` | Signed | Same body with `type: "daily"`, `taskStatus` (Daily check-in tasks) | Paginated daily check-in list |
| `/api/simulation/classroom/getRankList` | `MAIN` | `POST` | Signed | `{"skuId":"<id>","classroomPracticeId":"<id>"}` | `Array<QuizRankEntry>` |
| `/api/simulation/classroom/getTaskExport` | `MAIN` | `POST` | Signed | `{"practiceIdList":[...],"businessTypeId":104\|90}` | `{ url: "<export_url>" }` |
| `/api/office/simulation/classroom/getCoursePracticeList` | `MAIN` | `POST` | Signed | `{"lessonId":"<id>","skuId":"<id>"}` | `{ classroomPracticeIds: [...] }` |
| `/api/experience/category/getCategoryTab` | `MAIN` | `GET` | Public | Query: `businessTypeId=104\|90` | `Array<{ id, categoryName, businessTypeId, csort, frontEndSort }>` (17+ categories; live verified) |
| `/api/experience/sharing/queryPageList` | `MAIN` | `POST` | Public | `{"pageSize":12,"pageNum":1,"businessType":104\|90,"categoryId":0}` _(note `businessType`, not `businessTypeId`)_ | `{ total, current, pages, size, records: [{ id, postTitle, userNickname, userAvatarUrl, objectiveScore, subjectiveScore, categoryNameList, actualLikes, actualViews, clickLike, thumbnail, firstImageUrl, articleContent, articleContentNoHtml, createdAt }] }` (live verified) |
| `/api/experience/group/pcDetail` | `MAIN` | `POST` | Public | `{"userId":"<uid_or_empty>","deviceId":"<device_id>","businessTypeId":104\|90,"experienceId":0}` | `Array<ExperiencePost>` (recommended stream; live verified) |
| `/api/experience/sharing/getExperienceSharingDetails` | `MAIN` | `POST` | Public | `{"id":<postId>,"isActualViews":2,"userId":"<uid_or_empty>"}` | Full `ExperiencePost` with Feishu/Lark HTML `articleContent` (live verified) |
| `/api/experience/sharing/update` | `MAIN` | `POST` | Signed | `{"id":<postId>,"updateType":1\|3,"userId":"<uid>"}` (`1`=like, `3`=unlike) | `null` / `{}` |
| `/api/pcNews/getPcCategoryList` | `MAIN` | `POST` | Public | `{"businessTypeId":104\|90}` | `Array<{ categoryId, title }>` (live verified) |
| `/api/pcNews/list` | `MAIN` | `POST` | Public | `{"businessTypeId":104\|90,"categoryId":0,"pageNum":1,"pageSize":10}` | `{ ext, total, list: [{ id, title, summary, poster, viewCount, createdAt }] }` (live verified) |
| `/api/pcNews/getTagsNewsList` | `MAIN` | `POST` | Public | `{"businessTypeId":104\|90,"tagId":<int>,"pageNum":1,"pageSize":10}` (News filtered by hot tag ID) | `{ total, list: [...] }` |
| `/api/pcNews/getNewsDetail` | `MAIN` | `POST` | Public | `{"id":<newsId>}` | `{ id, title, summary, author, categoryId, categoryTitle, content, tags, viewCount, poster, createdAt, businessTypeId }` (live verified) |
| `/api/pcNews/getHotNews` | `MAIN` | `POST` | Public | `{"businessTypeId":104\|90}` | `Array<{ id, title }>` (live verified) |
| `/api/pcNews/getNewestNews` | `MAIN` | `POST` | Public | `{"businessTypeId":104\|90}` | `Array<{ id, title }>` |
| `/api/pcNews/getHotTags` | `MAIN` | `POST` | Public | `{"businessTypeId":104\|90}` | `Array<{ id, title, newsCount }>` (live verified) |

---

## 6. Strictly Excluded Domains (Zero Mall / Zero Tracking)

Clients and `qingmei-core` **MUST NOT** implement or invoke any endpoint belonging to:
- Mall / Store / Books / Face-to-face sales (`/api/newYear/*`, `/api/office/doubleTwelve/*`, `/api/office/school/emall/product/hotList`, `/api/product/listV3/*`, `/api/sem/*`)
- Shopping Cart & Orders (`/api/office/shopping/car/*`, `/api/orderSearch/*`, `/api/app/order/*`, `/api/third/*`, `/api/userAddress/*`)
- Coupons, Points & VIP Membership (`/api/office/userCoupon/*`, `/api/pointTask/*`, `/api/user/member/*`, `/api/activityNewUser/*`, `/api/office/lottery/*`)
- Analytics, Customer Service & Telemetry (`bi.zhongheschool.com`, `hm.baidu.com`, `sentry.zhongheschool.com`, `static.meiqia.com`, `/api/user/burialPoint/*`, `/api/question/bank/getQuestionInfoForSensor`)

---

## 7. Sanitized Fixture Inventory (`docs/fixtures/*.json`)

All 30 fixtures are sanitized (deterministic placeholder `traceId`, zero PII/tokens) and directly deserializable by `serde_json`:

### Live-Captured Public Fixtures (21)
- [live_is_grey.json](fixtures/live_is_grey.json)
- [live_law_version.json](fixtures/live_law_version.json)
- [live_navbar_express_fakao.json](fixtures/live_navbar_express_fakao.json)
- [live_navbar_express_fashuo.json](fixtures/live_navbar_express_fashuo.json)
- [live_question_type_fakao_obj.json](fixtures/live_question_type_fakao_obj.json)
- [live_question_type_fashuo.json](fixtures/live_question_type_fashuo.json)
- [live_question_type_selected_case.json](fixtures/live_question_type_selected_case.json)
- [live_catalog_fakao_obj.json](fixtures/live_catalog_fakao_obj.json)
- [live_laws_tree.json](fixtures/live_laws_tree.json)
- [live_laws_detail.json](fixtures/live_laws_detail.json)
- [live_open_class_list.json](fixtures/live_open_class_list.json)
- [live_experience_tabs.json](fixtures/live_experience_tabs.json)
- [live_experience_list.json](fixtures/live_experience_list.json)
- [live_experience_detail.json](fixtures/live_experience_detail.json)
- [live_news_categories.json](fixtures/live_news_categories.json)
- [live_news_list.json](fixtures/live_news_list.json)
- [live_news_detail.json](fixtures/live_news_detail.json)
- [live_news_hot_news.json](fixtures/live_news_hot_news.json)
- [live_news_hot_tags.json](fixtures/live_news_hot_tags.json)
- [live_qr_login_pending.json](fixtures/live_qr_login_pending.json)
- [live_session_expired.json](fixtures/live_session_expired.json)

### Synthetic Schema-Accurate Auth-Only Fixtures & Test Vectors (9)
- [synthetic_sign_test_vectors.json](fixtures/synthetic_sign_test_vectors.json)
- [synthetic_sgn_issue_ok.json](fixtures/synthetic_sgn_issue_ok.json)
- [synthetic_user_info_v2.json](fixtures/synthetic_user_info_v2.json)
- [synthetic_business_select_v2.json](fixtures/synthetic_business_select_v2.json)
- [synthetic_question_paper.json](fixtures/synthetic_question_paper.json)
- [synthetic_mine_question_bank.json](fixtures/synthetic_mine_question_bank.json)
- [synthetic_lesson_info_v3.json](fixtures/synthetic_lesson_info_v3.json)
- [synthetic_tencent_sign.json](fixtures/synthetic_tencent_sign.json)
- [synthetic_study_schedule_month.json](fixtures/synthetic_study_schedule_month.json)

//! Safe rich-text HTML renderer (strict whitelist sanitizer) & interactive subjective
//! case material highlighter (`标记文字`).

use std::collections::BTreeSet;

use leptos::prelude::*;

/// Commercial, mall, order, and third-party tracking URL fragments blocked across all rich text.
const BLOCKED_COMMERCIAL_FRAGMENTS: &[&str] = &[
    "/fakao/recommend",
    "/fakao/book",
    "/fakao/points",
    "/fakao/my/orders",
    "/fakao/my/orderbind",
    "/fakao/my/coupon",
    "/fakao/my/levelinfo",
    "static.meiqia.com",
    "hm.baidu.com",
    "sentry.zhongheschool.com",
];

fn is_allowed_tag(tag: &str) -> bool {
    matches!(
        tag,
        "p" | "div"
            | "span"
            | "br"
            | "hr"
            | "blockquote"
            | "pre"
            | "code"
            | "h1"
            | "h2"
            | "h3"
            | "h4"
            | "h5"
            | "h6"
            | "ul"
            | "ol"
            | "li"
            | "dl"
            | "dt"
            | "dd"
            | "section"
            | "article"
            | "header"
            | "footer"
            | "figure"
            | "figcaption"
            | "details"
            | "summary"
            | "b"
            | "strong"
            | "i"
            | "em"
            | "u"
            | "s"
            | "del"
            | "ins"
            | "sub"
            | "sup"
            | "mark"
            | "small"
            | "abbr"
            | "cite"
            | "q"
            | "ruby"
            | "rt"
            | "rp"
            | "wbr"
            | "table"
            | "thead"
            | "tbody"
            | "tfoot"
            | "tr"
            | "th"
            | "td"
            | "caption"
            | "colgroup"
            | "col"
            | "a"
            | "img"
    )
}

fn is_void_tag(tag: &str) -> bool {
    matches!(tag, "br" | "hr" | "img" | "col" | "wbr")
}

/// Dangerous container tags whose entire inner content must be stripped.
fn is_drop_content_tag(tag: &str) -> bool {
    matches!(
        tag,
        "script"
            | "style"
            | "iframe"
            | "object"
            | "svg"
            | "math"
            | "form"
            | "noscript"
            | "template"
            | "textarea"
            | "title"
            | "xmp"
            | "applet"
            | "frameset"
            | "audio"
            | "video"
            | "canvas"
            | "portal"
            | "select"
            | "button"
            | "option"
    )
}

/// Raw-text / HTML5 non-self-closing dangerous tags where `<tag/>` does not self-close in HTML.
fn ignores_self_close_in_html(tag: &str) -> bool {
    matches!(
        tag,
        "script" | "style" | "iframe" | "textarea" | "title" | "xmp" | "noscript"
    )
}

/// Decodes HTML named and numeric character references used in attribute values
/// so encoded schemes like `&#x6a;avascript:` or `java&colon;` cannot bypass URL validation.
fn decode_html_entities(input: &str) -> String {
    let bytes = input.as_bytes();
    let len = bytes.len();
    let mut out = String::with_capacity(len);
    let mut i = 0;

    while i < len {
        if bytes[i] == b'&' {
            if let Some((decoded, consumed)) = parse_entity(&input[i..]) {
                out.push(decoded);
                i += consumed;
                continue;
            }
        }
        let ch = input[i..].chars().next().unwrap();
        out.push(ch);
        i += ch.len_utf8();
    }
    out
}

fn parse_entity(s: &str) -> Option<(char, usize)> {
    debug_assert!(s.starts_with('&'));
    let rest = &s[1..];
    // Numeric entity: &#123; or &#x1a; (also handle missing semicolon for security hardening)
    if let Some(num_part) = rest.strip_prefix('#') {
        let (is_hex, digits_start) = if let Some(h) = num_part.strip_prefix(['x', 'X']) {
            (true, h)
        } else {
            (false, num_part)
        };
        let mut digit_len = 0;
        for b in digits_start.bytes() {
            let ok = if is_hex {
                b.is_ascii_hexdigit()
            } else {
                b.is_ascii_digit()
            };
            if ok && digit_len < 8 {
                digit_len += 1;
            } else {
                break;
            }
        }
        if digit_len > 0 {
            let digits = &digits_start[..digit_len];
            let radix = if is_hex { 16 } else { 10 };
            if let Ok(code) = u32::from_str_radix(digits, radix) {
                let has_semi = digits_start.as_bytes().get(digit_len) == Some(&b';');
                let prefix_len = 1 + 1 + usize::from(is_hex); // & + # + optional x
                let total = prefix_len + digit_len + usize::from(has_semi);
                let ch = char::from_u32(code).unwrap_or('\u{FFFD}');
                return Some((ch, total));
            }
        }
        return None;
    }

    // Named entity up to `;` (max 16 ASCII letters)
    let semi = rest.find(';')?;
    if semi == 0 || semi > 16 {
        return None;
    }
    let name = &rest[..semi];
    if !name.bytes().all(|b| b.is_ascii_alphanumeric()) {
        return None;
    }
    let ch = match name {
        "amp" | "AMP" => '&',
        "lt" | "LT" => '<',
        "gt" | "GT" => '>',
        "quot" | "QUOT" => '"',
        "apos" => '\'',
        "nbsp" => '\u{00A0}',
        "colon" => ':',
        "tab" => '\t',
        "newline" => '\n',
        "sol" => '/',
        _ => return None,
    };
    Some((ch, semi + 2))
}

enum UrlKind {
    Href,
    Src,
}

/// Validates `href`, `src`, or `cite` URLs strictly:
/// - Decodes HTML entities and strips ASCII control/whitespace characters before scheme inspection.
/// - Rejects `javascript:`, `vbscript:`, `data:`, `blob:`, `file:`, protocol-relative `//`, etc.
/// - For `Href`: allows `http://`, `https://`, `mailto:`, `#fragment`, or safe relative paths.
/// - For `Src`: allows `http://`, `https://`, or safe relative paths (disallows `mailto:` and `#`).
/// - Blocks commercial/mall/tracking URLs.
fn sanitize_url(raw: &str, kind: UrlKind) -> Option<String> {
    let decoded = decode_html_entities(raw);
    let trimmed = decoded.trim();
    if trimmed.is_empty() {
        return None;
    }

    // Strip ASCII control chars & whitespace to defeat `java\tscript:` / `&#x0a;javascript:` bypasses.
    let compact: String = trimmed
        .chars()
        .filter(|c| !c.is_ascii_control() && !c.is_ascii_whitespace())
        .collect();
    if compact.is_empty() {
        return None;
    }

    let lower = compact.to_ascii_lowercase();

    // Block commercial / mall / tracking URLs
    if BLOCKED_COMMERCIAL_FRAGMENTS
        .iter()
        .any(|frag| lower.contains(frag))
    {
        return match kind {
            UrlKind::Href => Some("#blocked-commercial-link".to_string()),
            UrlKind::Src => None,
        };
    }

    // Disallow protocol-relative URLs (`//evil.com`) and backslash tricks (`\/` / `\\`)
    if lower.starts_with("//") || lower.starts_with('\\') {
        return None;
    }

    // Reject control characters anywhere in the output URL
    if trimmed.bytes().any(|b| b < 0x20 || b == 0x7f) {
        return None;
    }

    // Explicit allowed schemes
    if lower.starts_with("https://") || lower.starts_with("http://") {
        return Some(trimmed.to_string());
    }
    if matches!(kind, UrlKind::Href) && lower.starts_with("mailto:") {
        return Some(trimmed.to_string());
    }
    if matches!(kind, UrlKind::Href) && lower.starts_with('#') {
        return Some(trimmed.to_string());
    }

    // Relative path check: must NOT have a `:` before the first `/`, `?`, or `#`
    // (otherwise it's an unknown/dangerous scheme like `javascript:`, `data:`, `vbscript:`, `tauri:`).
    let first_delim = lower.find(['/', '?', '#']).unwrap_or(lower.len());
    if lower[..first_delim].contains(':') {
        return None;
    }

    // Relative path starting with `/`, `./`, `../`, or plain relative path segment
    Some(trimmed.to_string())
}

fn escape_attr_value(val: &str, out: &mut String) {
    for ch in val.chars() {
        match ch {
            '&' => out.push_str("&amp;"),
            '"' => out.push_str("&quot;"),
            '<' => out.push_str("&lt;"),
            '>' => out.push_str("&gt;"),
            _ => out.push(ch),
        }
    }
}

/// Escapes plain text while preserving well-formed HTML entities (such as `&nbsp;`, `&lt;`, `&#123;`).
fn push_escaped_text(text: &str, out: &mut String) {
    let bytes = text.as_bytes();
    let len = bytes.len();
    let mut i = 0;

    while i < len {
        match bytes[i] {
            b'<' => {
                out.push_str("&lt;");
                i += 1;
            }
            b'>' => {
                out.push_str("&gt;");
                i += 1;
            }
            b'&' => {
                if let Some(entity_len) = valid_entity_span(&text[i..]) {
                    out.push_str(&text[i..i + entity_len]);
                    i += entity_len;
                } else {
                    out.push_str("&amp;");
                    i += 1;
                }
            }
            _ => {
                let ch = text[i..].chars().next().unwrap();
                out.push(ch);
                i += ch.len_utf8();
            }
        }
    }
}

fn valid_entity_span(s: &str) -> Option<usize> {
    let rest = s.strip_prefix('&')?;
    let semi = rest.find(';')?;
    if semi == 0 || semi > 16 {
        return None;
    }
    let body = &rest[..semi];
    if let Some(num) = body.strip_prefix('#') {
        let valid = if let Some(hex) = num.strip_prefix(['x', 'X']) {
            !hex.is_empty() && hex.bytes().all(|b| b.is_ascii_hexdigit())
        } else {
            !num.is_empty() && num.bytes().all(|b| b.is_ascii_digit())
        };
        if valid {
            return Some(semi + 2);
        }
        return None;
    }
    if body.bytes().all(|b| b.is_ascii_alphanumeric()) {
        Some(semi + 2)
    } else {
        None
    }
}

fn is_ascii_digits(s: &str) -> bool {
    !s.is_empty() && s.bytes().all(|b| b.is_ascii_digit())
}

fn is_safe_dimension(s: &str) -> bool {
    let t = s.trim();
    if is_ascii_digits(t) {
        return true;
    }
    if let Some(num) = t.strip_suffix('%') {
        return is_ascii_digits(num);
    }
    if let Some(num) = t.strip_suffix("px") {
        return is_ascii_digits(num);
    }
    false
}

/// Parses tag attributes from `attr_slice` into `(lowercase_name, raw_value)` pairs.
fn parse_attributes(attr_slice: &str) -> Vec<(String, String)> {
    let bytes = attr_slice.as_bytes();
    let len = bytes.len();
    let mut i = 0;
    let mut attrs = Vec::new();

    while i < len {
        // Skip whitespace and stray `/`
        while i < len && (bytes[i].is_ascii_whitespace() || bytes[i] == b'/') {
            i += 1;
        }
        if i >= len {
            break;
        }

        // Read attribute name
        let name_start = i;
        while i < len
            && !bytes[i].is_ascii_whitespace()
            && bytes[i] != b'='
            && bytes[i] != b'/'
            && bytes[i] != b'>'
        {
            i += 1;
        }
        if i == name_start {
            i += 1;
            continue;
        }
        let name = attr_slice[name_start..i].to_ascii_lowercase();

        // Skip whitespace before optional `=`
        while i < len && bytes[i].is_ascii_whitespace() {
            i += 1;
        }

        let value = if i < len && bytes[i] == b'=' {
            i += 1; // skip '='
            while i < len && bytes[i].is_ascii_whitespace() {
                i += 1;
            }
            if i < len && (bytes[i] == b'"' || bytes[i] == b'\'') {
                let quote = bytes[i];
                i += 1;
                let val_start = i;
                while i < len && bytes[i] != quote {
                    i += 1;
                }
                let val = attr_slice[val_start..i].to_string();
                if i < len && bytes[i] == quote {
                    i += 1;
                }
                val
            } else {
                let val_start = i;
                while i < len && !bytes[i].is_ascii_whitespace() && bytes[i] != b'>' {
                    i += 1;
                }
                attr_slice[val_start..i].to_string()
            }
        } else {
            String::new()
        };

        attrs.push((name, value));
    }

    attrs
}

/// Scans an HTML tag starting at `input[start..]` where `input.as_bytes()[start] == b'<'`.
/// Returns `(tag_end_exclusive, was_malformed_hit_lt)` where `tag_end_exclusive` points
/// right after `>` (or right at an unquoted nested `<` so the inner tag is parsed safely).
fn scan_tag_end(input: &str, start: usize) -> (usize, bool) {
    let bytes = input.as_bytes();
    let len = bytes.len();
    let mut i = start + 1;
    let mut quote: Option<u8> = None;

    while i < len {
        let b = bytes[i];
        match quote {
            Some(q) => {
                if b == q {
                    quote = None;
                }
            }
            None => match b {
                b'"' | b'\'' => quote = Some(b),
                b'>' => return (i + 1, false),
                b'<' => return (i, true),
                _ => {}
            },
        }
        i += 1;
    }
    (len, true)
}

/// Strict pure-Rust whitelist HTML sanitizer shared across the entire Tauri WebView UI.
///
/// Security guarantees:
/// - Full tokenizer + tag-stack emitter; never emits raw `<`/`>` in text nodes, defeating
///   nested-tag reconstruction bypasses such as `<scr<script></script>ipt>`.
/// - Strips `<script>`, `<style>`, `<iframe>`, `<object>`, `<embed>`, `<svg>`, `<math>`,
///   `<form>`, and all other dangerous elements along with their contents.
/// - Strips HTML comments (`<!-- ... -->`), DOCTYPE, and processing instructions.
/// - Drops all `on*` event attributes and any attribute outside the strict per-tag whitelist.
/// - Strictly validates `href`/`src`/`cite` after HTML entity decoding and control-char
///   stripping, allowing only `http://`, `https://`, `mailto:` (for `href`), `#fragment`
///   (for `href`), or safe relative paths, and neutralizes commercial/tracking URLs.
pub fn sanitize_html(raw: &str) -> String {
    let bytes = raw.as_bytes();
    let len = bytes.len();
    let mut out = String::with_capacity(len);
    let mut open_stack: Vec<String> = Vec::new();
    let mut skip_tag: Option<(String, usize)> = None;
    let mut i = 0;

    while i < len {
        if bytes[i] != b'<' {
            let next_lt = raw[i..].find('<').map(|off| i + off).unwrap_or(len);
            if skip_tag.is_none() {
                push_escaped_text(&raw[i..next_lt], &mut out);
            }
            i = next_lt;
            continue;
        }

        // Handle HTML comments `<!-- ... -->`
        if raw[i..].starts_with("<!--") {
            if let Some(end_rel) = raw[i + 4..].find("-->") {
                i = i + 4 + end_rel + 3;
            } else {
                break;
            }
            continue;
        }

        // Handle `<!...>` (DOCTYPE, CDATA) and `<?...>` (processing instructions)
        if i + 1 < len && (bytes[i + 1] == b'!' || bytes[i + 1] == b'?') {
            if let Some(gt_rel) = raw[i + 2..].find('>') {
                i = i + 2 + gt_rel + 1;
            } else {
                break;
            }
            continue;
        }

        // Handle stray `<` not starting a tag (e.g. `a < b` or `< 5`)
        if i + 1 >= len || (!bytes[i + 1].is_ascii_alphabetic() && bytes[i + 1] != b'/') {
            if skip_tag.is_none() {
                out.push_str("&lt;");
            }
            i += 1;
            continue;
        }

        let (tag_end, malformed) = scan_tag_end(raw, i);
        if malformed {
            // Drop malformed `<scr` prefix right before an inner `<script>` (or unclosed `<...` at EOF)
            i = tag_end;
            continue;
        }

        let inner = &raw[i + 1..tag_end - 1];
        i = tag_end;

        let trimmed_inner = inner.trim();
        if trimmed_inner.is_empty() {
            continue;
        }

        // Closing tag `</tag>`
        if let Some(rest) = trimmed_inner.strip_prefix('/') {
            let name_end = rest
                .find(|c: char| c.is_ascii_whitespace() || c == '/')
                .unwrap_or(rest.len());
            let tag_name = rest[..name_end].to_ascii_lowercase();

            if let Some((ref skip_name, ref mut depth)) = skip_tag {
                if &tag_name == skip_name {
                    *depth = depth.saturating_sub(1);
                    if *depth == 0 {
                        skip_tag = None;
                    }
                }
                continue;
            }

            if is_allowed_tag(&tag_name) && !is_void_tag(&tag_name) {
                if let Some(pos) = open_stack.iter().rposition(|t| t == &tag_name) {
                    while open_stack.len() > pos {
                        if let Some(popped) = open_stack.pop() {
                            out.push_str("</");
                            out.push_str(&popped);
                            out.push('>');
                        }
                    }
                }
            }
            continue;
        }

        // Opening tag `<tag ...>` or `<tag .../>`
        let name_end = trimmed_inner
            .find(|c: char| c.is_ascii_whitespace() || c == '/')
            .unwrap_or(trimmed_inner.len());
        let tag_name = trimmed_inner[..name_end].to_ascii_lowercase();
        let attr_part = &trimmed_inner[name_end..];
        let self_closing = trimmed_inner.ends_with('/');

        // Currently inside a dropped dangerous block (e.g. `<script>`, `<svg>`)
        if let Some((ref skip_name, ref mut depth)) = skip_tag {
            if &tag_name == skip_name
                && (!self_closing || ignores_self_close_in_html(&tag_name))
            {
                *depth += 1;
            }
            continue;
        }

        // Enter skip mode for dangerous content-bearing tags
        if is_drop_content_tag(&tag_name) {
            if !self_closing || ignores_self_close_in_html(&tag_name) {
                skip_tag = Some((tag_name, 1));
            }
            continue;
        }

        // Drop non-whitelisted tags (e.g. `<embed>`, `<base>`, `<meta>`, `<link>`, `<input>`, unknown tags)
        if !is_allowed_tag(&tag_name) {
            continue;
        }

        // Emit allowed tag with strictly whitelisted attributes
        let attrs = parse_attributes(attr_part);
        out.push('<');
        out.push_str(&tag_name);

        let mut has_href = false;
        for (attr_name, attr_val) in attrs {
            // Defense-in-depth: never allow event handlers
            if attr_name.starts_with("on") {
                continue;
            }
            let decoded_val = decode_html_entities(&attr_val);
            match (tag_name.as_str(), attr_name.as_str()) {
                (_, "title" | "lang") => {
                    out.push(' ');
                    out.push_str(&attr_name);
                    out.push_str("=\"");
                    escape_attr_value(&decoded_val, &mut out);
                    out.push('"');
                }
                (_, "dir") => {
                    let v = decoded_val.trim().to_ascii_lowercase();
                    if matches!(v.as_str(), "ltr" | "rtl" | "auto") {
                        out.push_str(" dir=\"");
                        out.push_str(&v);
                        out.push('"');
                    }
                }
                ("mark", "class") => {
                    if decoded_val.trim() == "qingmei-hl-mark" {
                        out.push_str(" class=\"qingmei-hl-mark\"");
                    }
                }
                ("a", "href") => {
                    if let Some(safe) = sanitize_url(&attr_val, UrlKind::Href) {
                        has_href = true;
                        out.push_str(" href=\"");
                        escape_attr_value(&safe, &mut out);
                        out.push('"');
                    }
                }
                ("a", "target") => {
                    if decoded_val.trim().eq_ignore_ascii_case("_blank") {
                        out.push_str(" target=\"_blank\"");
                    }
                }
                ("img", "src") => {
                    if let Some(safe) = sanitize_url(&attr_val, UrlKind::Src) {
                        out.push_str(" src=\"");
                        escape_attr_value(&safe, &mut out);
                        out.push('"');
                    }
                }
                ("img", "alt") => {
                    out.push_str(" alt=\"");
                    escape_attr_value(&decoded_val, &mut out);
                    out.push('"');
                }
                ("img", "width" | "height") => {
                    if is_safe_dimension(&decoded_val) {
                        out.push(' ');
                        out.push_str(&attr_name);
                        out.push_str("=\"");
                        escape_attr_value(decoded_val.trim(), &mut out);
                        out.push('"');
                    }
                }
                ("img", "loading") => {
                    let v = decoded_val.trim().to_ascii_lowercase();
                    if matches!(v.as_str(), "lazy" | "eager") {
                        out.push_str(" loading=\"");
                        out.push_str(&v);
                        out.push('"');
                    }
                }
                ("th" | "td", "colspan" | "rowspan") | ("col" | "colgroup", "span") | ("ol", "start") => {
                    let v = decoded_val.trim();
                    if is_ascii_digits(v) {
                        out.push(' ');
                        out.push_str(&attr_name);
                        out.push_str("=\"");
                        out.push_str(v);
                        out.push('"');
                    }
                }
                ("th" | "td", "align") => {
                    let v = decoded_val.trim().to_ascii_lowercase();
                    if matches!(v.as_str(), "left" | "center" | "right") {
                        out.push_str(" align=\"");
                        out.push_str(&v);
                        out.push('"');
                    }
                }
                ("blockquote" | "q", "cite") => {
                    if let Some(safe) = sanitize_url(&attr_val, UrlKind::Href) {
                        out.push_str(" cite=\"");
                        escape_attr_value(&safe, &mut out);
                        out.push('"');
                    }
                }
                _ => {}
            }
        }

        if tag_name == "a" && has_href {
            out.push_str(" rel=\"noopener noreferrer\"");
        }
        out.push('>');

        if !is_void_tag(&tag_name) && !self_closing {
            open_stack.push(tag_name);
        }
    }

    // Balance any remaining unclosed whitelisted tags
    while let Some(popped) = open_stack.pop() {
        out.push_str("</");
        out.push_str(&popped);
        out.push('>');
    }

    out
}

/// Strip HTML tags to plain text for clause-level interactive marking.
pub fn html_to_plain_paragraphs(raw: &str) -> Vec<String> {
    let sanitized = sanitize_html(raw);
    let normalized = sanitized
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

    let decoded = decode_html_entities(&plain).replace('\u{00A0}', " ");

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
    let last_html = RwSignal::new(String::new());

    // Reset clause marks only when the underlying material HTML actually changes
    Effect::new(move |_| {
        let cur = html.get();
        if last_html.get_untracked() != cur {
            last_html.set(cur);
            marked_clauses.set(BTreeSet::new());
        }
    });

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
                        key=|(p_idx, clauses)| (*p_idx, clauses.clone())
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

#[cfg(test)]
mod tests {
    use super::sanitize_html;

    #[test]
    fn strips_dangerous_tags_and_contents() {
        assert_eq!(
            sanitize_html("<p>Hello</p><script>window.__TAURI__.core.invoke('x')</script><p>World</p>"),
            "<p>Hello</p><p>World</p>"
        );
        assert_eq!(
            sanitize_html("<style>body{display:none}</style><div>Ok</div>"),
            "<div>Ok</div>"
        );
        assert_eq!(
            sanitize_html("<iframe src=\"https://evil.example\">fallback</iframe><span>Safe</span>"),
            "<span>Safe</span>"
        );
        assert_eq!(
            sanitize_html("<svg onload=alert(1)><script>alert(2)</script></svg><b>Bold</b>"),
            "<b>Bold</b>"
        );
        assert_eq!(
            sanitize_html("<math><mtext><img src=x onerror=alert(1)></mtext></math>"),
            ""
        );
        assert_eq!(
            sanitize_html("<form action=\"https://evil.example\"><input name=a></form>ok"),
            "ok"
        );
        assert_eq!(
            sanitize_html("<object data=\"evil.swf\">bad</object><embed src=\"evil.swf\">ok"),
            "ok"
        );
    }

    #[test]
    fn defeats_nested_tag_and_unclosed_tag_bypasses() {
        let nested = sanitize_html("<scr<script></script>ipt>alert(1)</script>");
        assert!(!nested.to_ascii_lowercase().contains("<script"));
        assert!(!nested.contains("alert(1)</script>"));

        let nested_svg = sanitize_html("<svg><svg></svg><script>alert(1)</script></svg>safe");
        assert_eq!(nested_svg, "safe");

        let unclosed = sanitize_html("before<script>alert(1)");
        assert_eq!(unclosed, "before");

        let self_closed_script = sanitize_html("<script/>alert(1)</script>after");
        assert_eq!(self_closed_script, "after");
    }

    #[test]
    fn strips_all_inline_event_handlers_and_style_attributes() {
        let html = r#"<img src="https://cdn.example.com/a.png" alt="pic" onerror="alert(1)" OnLoad='alert(2)' onmouseover=alert(3) style="background:url(javascript:alert(4))">"#;
        let out = sanitize_html(html);
        assert_eq!(
            out,
            r#"<img src="https://cdn.example.com/a.png" alt="pic">"#
        );
        assert!(!out.to_ascii_lowercase().contains("onerror"));
        assert!(!out.to_ascii_lowercase().contains("onload"));
        assert!(!out.to_ascii_lowercase().contains("onmouseover"));
        assert!(!out.to_ascii_lowercase().contains("style="));
    }

    #[test]
    fn blocks_javascript_data_vbscript_and_entity_encoded_urls() {
        for bad in [
            r#"<a href="javascript:alert(1)">x</a>"#,
            r#"<a href="  JaVaScRiPt:alert(1)">x</a>"#,
            "<a href=\"java\tscript:alert(1)\">x</a>",
            r#"<a href="java&#x09;script:alert(1)">x</a>"#,
            r#"<a href="&#106;&#97;&#118;&#97;&#115;&#99;&#114;&#105;&#112;&#116;&#58;alert(1)">x</a>"#,
            r#"<a href="data:text/html,<script>alert(1)</script>">x</a>"#,
            r#"<a href="vbscript:msgbox(1)">x</a>"#,
            r#"<a href="//evil.example.com/phish">x</a>"#,
        ] {
            let out = sanitize_html(bad);
            assert_eq!(out, "<a>x</a>", "failed to neutralize: {bad}");
        }

        let bad_img = sanitize_html(r#"<img src="data:image/svg+xml,<svg onload=alert(1)>">"#);
        assert_eq!(bad_img, "<img>");

        let mailto_img = sanitize_html(r#"<img src="mailto:test@example.com">"#);
        assert_eq!(mailto_img, "<img>");
    }

    #[test]
    fn preserves_safe_rich_text_and_valid_urls() {
        let input = r#"<p>请参考 <a href="https://example.com/law?a=1&b=2" target="_blank">法条</a> 或 <a href="mailto:help@example.com">邮箱</a> 或 <a href="/courses/1">课程</a>。</p><mark class="qingmei-hl-mark">重点</mark>"#;
        let out = sanitize_html(input);
        assert_eq!(
            out,
            r#"<p>请参考 <a href="https://example.com/law?a=1&amp;b=2" target="_blank" rel="noopener noreferrer">法条</a> 或 <a href="mailto:help@example.com" rel="noopener noreferrer">邮箱</a> 或 <a href="/courses/1" rel="noopener noreferrer">课程</a>。</p><mark class="qingmei-hl-mark">重点</mark>"#
        );
    }

    #[test]
    fn neutralizes_commercial_and_tracking_links() {
        let link = sanitize_html(r#"<a href="https://zhumalaw.com/fakao/book?id=1">买书</a>"#);
        assert!(link.contains(r##"href="#blocked-commercial-link""##));

        let tracker = sanitize_html(r#"<img src="https://hm.baidu.com/hm.gif" alt="t">"#);
        assert_eq!(tracker, r#"<img alt="t">"#);
    }

    #[test]
    fn strips_comments_and_balances_unclosed_tags() {
        assert_eq!(
            sanitize_html("<!-- <script>alert(1)</script> --><div><b>hello"),
            "<div><b>hello</b></div>"
        );
    }
}

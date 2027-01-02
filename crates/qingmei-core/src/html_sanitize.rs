//! Pure-Rust whitelist HTML sanitizer for untrusted rich-text exam questions,
//! analyses, and printable HTML exports.
//!
//! Uses a single-pass tokenizer (never regex / naive string replacement) so
//! nested-tag obfuscation (`<scr<script>ipt>`), mixed-case attributes, entity-encoded
//! `javascript:` URLs, and unquoted event handlers (`onload=...`) cannot bypass filtering.

/// Sanitizes untrusted HTML using a strict tag, attribute, and URL-protocol allowlist.
pub fn sanitize_html(input: &str) -> String {
    let bytes = input.as_bytes();
    let len = bytes.len();
    let mut out = String::with_capacity(input.len());
    let mut i = 0usize;
    // Stack of forbidden container tags whose entire inner subtree is discarded.
    // Raw-text elements (`script`, `style`, `textarea`, `title`, `noscript`) are closed on
    // the first matching closing tag; nested container elements track nesting depth.
    let mut skip_stack: Vec<(&'static str, usize)> = Vec::new();

    while i < len {
        let b = bytes[i];
        if b != b'<' {
            let next_lt = bytes[i..]
                .iter()
                .position(|&c| c == b'<')
                .map_or(len, |p| i + p);
            if skip_stack.is_empty() {
                append_escaped_text(&input[i..next_lt], &mut out);
            }
            i = next_lt;
            continue;
        }

        // Comments: `<!-- ... -->`
        if input[i..].starts_with("<!--") {
            i = match input[i + 4..].find("-->") {
                Some(pos) => i + 4 + pos + 3,
                None => len,
            };
            continue;
        }

        // Doctype / CDATA / declarations `<!...>` or processing instructions `<?...>`
        if i + 1 < len && (bytes[i + 1] == b'!' || bytes[i + 1] == b'?') {
            i = match input[i + 2..].find('>') {
                Some(pos) => i + 2 + pos + 1,
                None => len,
            };
            continue;
        }

        // Closing tag `</name ...>`
        if i + 1 < len && bytes[i + 1] == b'/' {
            let name_start = i + 2;
            let mut j = name_start;
            while j < len && (bytes[j].is_ascii_alphanumeric() || bytes[j] == b'-') {
                j += 1;
            }
            if j == name_start {
                if skip_stack.is_empty() {
                    out.push_str("&lt;/");
                }
                i += 2;
                continue;
            }
            let tag_name = input[name_start..j].to_ascii_lowercase();
            // Advance to closing `>` (stop early if another `<` appears)
            let mut k = j;
            let mut closed = false;
            while k < len {
                if bytes[k] == b'>' {
                    k += 1;
                    closed = true;
                    break;
                }
                if bytes[k] == b'<' {
                    break;
                }
                k += 1;
            }
            i = k;
            if !closed {
                continue;
            }

            if let Some((top_tag, depth)) = skip_stack.last_mut() {
                if *top_tag == tag_name {
                    if *depth <= 1 {
                        skip_stack.pop();
                    } else {
                        *depth -= 1;
                    }
                }
                continue;
            }

            if is_allowed_tag(&tag_name) && !is_void_tag(&tag_name) {
                out.push_str("</");
                out.push_str(&tag_name);
                out.push('>');
            }
            continue;
        }

        // Opening tag `<name ...>`
        let name_start = i + 1;
        if name_start >= len || !bytes[name_start].is_ascii_alphabetic() {
            if skip_stack.is_empty() {
                out.push_str("&lt;");
            }
            i += 1;
            continue;
        }

        let mut j = name_start;
        while j < len && (bytes[j].is_ascii_alphanumeric() || bytes[j] == b'-') {
            j += 1;
        }

        // Malformed nested `<` directly inside tag name (e.g. `<scr<script>ipt>`):
        // Escape the broken prefix as text and immediately restart parsing at the inner `<`.
        if j < len && bytes[j] == b'<' {
            if skip_stack.is_empty() {
                out.push_str("&lt;");
                append_escaped_text(&input[name_start..j], &mut out);
            }
            i = j;
            continue;
        }

        // Tag name must be followed by whitespace, `/`, `>`, or EOF.
        if j < len && !bytes[j].is_ascii_whitespace() && bytes[j] != b'/' && bytes[j] != b'>' {
            if skip_stack.is_empty() {
                out.push_str("&lt;");
            }
            i += 1;
            continue;
        }

        let tag_name = input[name_start..j].to_ascii_lowercase();

        // Parse attributes until `>` (respecting quoted attribute values).
        let (attrs, self_closing, next_idx, closed) = parse_tag_attributes(input, j);
        i = next_idx;
        if !closed {
            // Unclosed tag at EOF: drop completely.
            continue;
        }

        // If currently skipping a forbidden container, check nested open tags.
        if let Some((top_tag, depth)) = skip_stack.last_mut() {
            if !self_closing && !is_raw_text_forbidden_tag(top_tag) && *top_tag == tag_name {
                *depth += 1;
            }
            continue;
        }

        // Forbidden void tags (`input`, `meta`, `link`, `base`, `embed`): drop tag only.
        if is_forbidden_void_tag(&tag_name) {
            continue;
        }

        // Forbidden container tags (`script`, `style`, `iframe`, `object`, `svg`, `math`, `form`, ...):
        // discard the tag and its entire inner content until the matching closing tag.
        if let Some(canonical) = forbidden_container_tag(&tag_name) {
            if !self_closing {
                skip_stack.push((canonical, 1));
            }
            continue;
        }

        if !is_allowed_tag(&tag_name) {
            // Unknown non-forbidden tag: strip the wrapper tag, keep inner text/safe children.
            continue;
        }

        // Emit whitelisted opening tag with strictly sanitized attributes.
        out.push('<');
        out.push_str(&tag_name);

        let mut has_target_blank = false;
        let mut has_rel = false;
        for (raw_name, raw_val) in attrs {
            let attr_name = raw_name.to_ascii_lowercase();
            if attr_name.starts_with("on") {
                continue;
            }
            if let Some(clean_val) = sanitize_attribute(&tag_name, &attr_name, &raw_val) {
                if tag_name == "a" && attr_name == "target" && clean_val == "_blank" {
                    has_target_blank = true;
                }
                if tag_name == "a" && attr_name == "rel" {
                    has_rel = true;
                }
                out.push(' ');
                out.push_str(&attr_name);
                out.push_str("=\"");
                append_escaped_attr_value(&clean_val, &mut out);
                out.push('"');
            }
        }
        if tag_name == "a" && has_target_blank && !has_rel {
            out.push_str(" rel=\"noopener noreferrer\"");
        }

        if is_void_tag(&tag_name) {
            out.push_str(" />");
        } else {
            out.push('>');
        }
    }

    out
}

fn parse_tag_attributes(input: &str, start: usize) -> (Vec<(String, String)>, bool, usize, bool) {
    let bytes = input.as_bytes();
    let len = bytes.len();
    let mut i = start;
    let mut attrs = Vec::new();
    let mut self_closing = false;

    while i < len {
        while i < len && bytes[i].is_ascii_whitespace() {
            i += 1;
        }
        if i >= len {
            return (attrs, self_closing, len, false);
        }
        if bytes[i] == b'>' {
            return (attrs, self_closing, i + 1, true);
        }
        if bytes[i] == b'/' {
            if i + 1 < len && bytes[i + 1] == b'>' {
                self_closing = true;
                return (attrs, self_closing, i + 2, true);
            }
            i += 1;
            continue;
        }

        // Parse attribute name
        let name_start = i;
        while i < len && !bytes[i].is_ascii_whitespace() && !matches!(bytes[i], b'=' | b'>' | b'/')
        {
            i += 1;
        }
        if i == name_start {
            i += 1;
            continue;
        }
        let name = input[name_start..i].to_owned();

        while i < len && bytes[i].is_ascii_whitespace() {
            i += 1;
        }

        let value = if i < len && bytes[i] == b'=' {
            i += 1;
            while i < len && bytes[i].is_ascii_whitespace() {
                i += 1;
            }
            if i >= len {
                return (attrs, self_closing, len, false);
            }
            if bytes[i] == b'"' || bytes[i] == b'\'' {
                let quote = bytes[i];
                i += 1;
                let val_start = i;
                while i < len && bytes[i] != quote {
                    i += 1;
                }
                let val = input[val_start..i].to_owned();
                if i < len && bytes[i] == quote {
                    i += 1;
                }
                val
            } else {
                let val_start = i;
                while i < len && !bytes[i].is_ascii_whitespace() && bytes[i] != b'>' {
                    i += 1;
                }
                input[val_start..i].to_owned()
            }
        } else {
            String::new()
        };

        attrs.push((name, value));
    }

    (attrs, self_closing, len, false)
}

fn is_allowed_tag(tag: &str) -> bool {
    matches!(
        tag,
        "p" | "br"
            | "div"
            | "span"
            | "strong"
            | "b"
            | "em"
            | "i"
            | "u"
            | "s"
            | "del"
            | "ins"
            | "sub"
            | "sup"
            | "small"
            | "mark"
            | "code"
            | "pre"
            | "blockquote"
            | "ul"
            | "ol"
            | "li"
            | "h1"
            | "h2"
            | "h3"
            | "h4"
            | "h5"
            | "h6"
            | "hr"
            | "table"
            | "thead"
            | "tbody"
            | "tfoot"
            | "tr"
            | "th"
            | "td"
            | "caption"
            | "a"
            | "img"
            | "figure"
            | "figcaption"
            | "dl"
            | "dt"
            | "dd"
            | "ruby"
            | "rt"
            | "rp"
            | "wbr"
    )
}

fn is_void_tag(tag: &str) -> bool {
    matches!(tag, "br" | "hr" | "img" | "wbr")
}

fn is_forbidden_void_tag(tag: &str) -> bool {
    matches!(tag, "embed" | "input" | "meta" | "link" | "base")
}

fn is_raw_text_forbidden_tag(tag: &str) -> bool {
    matches!(tag, "script" | "style" | "textarea" | "title" | "noscript")
}

fn forbidden_container_tag(tag: &str) -> Option<&'static str> {
    match tag {
        "script" => Some("script"),
        "style" => Some("style"),
        "iframe" => Some("iframe"),
        "object" => Some("object"),
        "applet" => Some("applet"),
        "svg" => Some("svg"),
        "math" => Some("math"),
        "form" => Some("form"),
        "button" => Some("button"),
        "textarea" => Some("textarea"),
        "select" => Some("select"),
        "option" => Some("option"),
        "noscript" => Some("noscript"),
        "template" => Some("template"),
        "head" => Some("head"),
        "title" => Some("title"),
        _ => None,
    }
}

fn sanitize_attribute(tag: &str, attr: &str, raw_val: &str) -> Option<String> {
    let decoded = decode_html_entities(raw_val);
    let trimmed = decoded.trim();

    match attr {
        "class" => {
            let clean: String = trimmed
                .chars()
                .filter(|c| c.is_ascii_alphanumeric() || matches!(c, ' ' | '-' | '_'))
                .collect();
            let collapsed = clean.trim();
            (!collapsed.is_empty()).then(|| collapsed.to_owned())
        }
        "title" | "lang" => (!trimmed.is_empty()).then(|| trimmed.to_owned()),
        "dir" => matches!(
            trimmed.to_ascii_lowercase().as_str(),
            "ltr" | "rtl" | "auto"
        )
        .then(|| trimmed.to_ascii_lowercase()),
        "href" if tag == "a" => is_safe_url(trimmed, true).then(|| trimmed.to_owned()),
        "target" if tag == "a" => {
            let lower = trimmed.to_ascii_lowercase();
            matches!(lower.as_str(), "_blank" | "_self" | "_parent" | "_top").then_some(lower)
        }
        "rel" if tag == "a" => Some("noopener noreferrer".to_owned()),
        "src" if tag == "img" => is_safe_url(trimmed, false).then(|| trimmed.to_owned()),
        "alt" if tag == "img" => Some(trimmed.to_owned()),
        "width" | "height" if tag == "img" => {
            let is_valid = !trimmed.is_empty()
                && trimmed.len() <= 8
                && (trimmed.bytes().all(|b| b.is_ascii_digit())
                    || trimmed
                        .strip_suffix('%')
                        .is_some_and(|p| !p.is_empty() && p.bytes().all(|b| b.is_ascii_digit())));
            is_valid.then(|| trimmed.to_owned())
        }
        "colspan" | "rowspan" if matches!(tag, "td" | "th") => {
            let valid = !trimmed.is_empty()
                && trimmed.len() <= 3
                && trimmed.bytes().all(|b| b.is_ascii_digit());
            valid.then(|| trimmed.to_owned())
        }
        "align" if matches!(tag, "td" | "th" | "p" | "div") => {
            let lower = trimmed.to_ascii_lowercase();
            matches!(lower.as_str(), "left" | "center" | "right" | "justify").then_some(lower)
        }
        "start" if tag == "ol" => {
            let valid = !trimmed.is_empty()
                && trimmed.len() <= 6
                && trimmed.bytes().all(|b| b.is_ascii_digit());
            valid.then(|| trimmed.to_owned())
        }
        "type" if tag == "ol" => {
            matches!(trimmed, "1" | "a" | "A" | "i" | "I").then(|| trimmed.to_owned())
        }
        _ => None,
    }
}

/// Validates URLs after decoding entities and stripping ASCII control/whitespace characters.
fn is_safe_url(url: &str, allow_mailto: bool) -> bool {
    if url.is_empty() {
        return false;
    }
    // Strip all ASCII control characters & whitespace (browsers ignore embedded `\t`, `\n`, `\r`, `\0` in schemes).
    let normalized: String = url
        .chars()
        .filter(|&c| !(c as u32 <= 0x20 || c as u32 == 0x7f))
        .collect();
    if normalized.is_empty() {
        return false;
    }
    let lower = normalized.to_ascii_lowercase();
    if lower.starts_with("https://") || lower.starts_with("http://") {
        return true;
    }
    if allow_mailto && lower.starts_with("mailto:") {
        return true;
    }
    // Reject protocol-relative URLs (`//evil.com`)
    if lower.starts_with("//") {
        return false;
    }
    // Allow relative URLs only if no scheme separator (`:`) appears before `/`, `?`, or `#`.
    let scheme_boundary = lower.find(['/', '?', '#']).unwrap_or(lower.len());
    !lower[..scheme_boundary].contains(':')
}

/// Decodes common named and numeric HTML entities (for URL protocol inspection and clean re-escaping).
fn decode_html_entities(input: &str) -> String {
    let bytes = input.as_bytes();
    let len = bytes.len();
    let mut out = String::with_capacity(input.len());
    let mut i = 0;

    while i < len {
        if bytes[i] != b'&' {
            let ch = input[i..].chars().next().unwrap();
            out.push(ch);
            i += ch.len_utf8();
            continue;
        }

        if let Some((decoded_char, consumed)) = try_decode_entity(&input[i..]) {
            out.push(decoded_char);
            i += consumed;
        } else {
            out.push('&');
            i += 1;
        }
    }
    out
}

fn try_decode_entity(s: &str) -> Option<(char, usize)> {
    let rest = s.strip_prefix('&')?;
    if let Some(hex_part) = rest.strip_prefix("#x").or_else(|| rest.strip_prefix("#X")) {
        let mut digits = 0usize;
        while digits < hex_part.len()
            && digits < 8
            && hex_part.as_bytes()[digits].is_ascii_hexdigit()
        {
            digits += 1;
        }
        if digits == 0 {
            return None;
        }
        let code = u32::from_str_radix(&hex_part[..digits], 16).ok()?;
        let ch = char::from_u32(code)?;
        let semi = usize::from(hex_part.as_bytes().get(digits) == Some(&b';'));
        return Some((ch, 3 + digits + semi));
    }
    if let Some(dec_part) = rest.strip_prefix('#') {
        let mut digits = 0usize;
        while digits < dec_part.len() && digits < 8 && dec_part.as_bytes()[digits].is_ascii_digit()
        {
            digits += 1;
        }
        if digits == 0 {
            return None;
        }
        let code = dec_part[..digits].parse::<u32>().ok()?;
        let ch = char::from_u32(code)?;
        let semi = usize::from(dec_part.as_bytes().get(digits) == Some(&b';'));
        return Some((ch, 2 + digits + semi));
    }

    let semi_pos = rest.find(';')?;
    if semi_pos == 0 || semi_pos > 12 {
        return None;
    }
    let name = &rest[..semi_pos];
    let ch = match name.to_ascii_lowercase().as_str() {
        "amp" => '&',
        "lt" => '<',
        "gt" => '>',
        "quot" => '"',
        "apos" => '\'',
        "nbsp" => '\u{00a0}',
        "colon" => ':',
        "tab" => '\t',
        "newline" => '\n',
        _ => return None,
    };
    Some((ch, 1 + semi_pos + 1))
}

fn append_escaped_text(text: &str, out: &mut String) {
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
                // Preserve already-valid HTML entities in rich text (e.g. `&nbsp;`, `&amp;`)
                // while escaping bare `&` characters.
                if let Some(ent_len) = valid_entity_len(&text[i..]) {
                    out.push_str(&text[i..i + ent_len]);
                    i += ent_len;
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

fn valid_entity_len(s: &str) -> Option<usize> {
    let rest = s.strip_prefix('&')?;
    let semi = rest.find(';')?;
    if semi == 0 || semi > 12 {
        return None;
    }
    let body = &rest[..semi];
    let valid = if let Some(hex) = body.strip_prefix("#x").or_else(|| body.strip_prefix("#X")) {
        !hex.is_empty() && hex.bytes().all(|b| b.is_ascii_hexdigit())
    } else if let Some(dec) = body.strip_prefix('#') {
        !dec.is_empty() && dec.bytes().all(|b| b.is_ascii_digit())
    } else {
        body.bytes().all(|b| b.is_ascii_alphanumeric())
    };
    valid.then_some(1 + semi + 1)
}

fn append_escaped_attr_value(val: &str, out: &mut String) {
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

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn preserves_safe_rich_text_formatting() {
        let input = r#"<p class="stem">关于<strong>民法典</strong>第<em>502</em>条：<br><img src="https://cdn.zhumavip.com/a.png" alt="图示" width="320" /><a href="https://www.zhumavip.com/law" target="_blank">查看法条</a></p>"#;
        let out = sanitize_html(input);
        assert!(out.contains(r#"<p class="stem">"#));
        assert!(out.contains("<strong>民法典</strong>"));
        assert!(out.contains("<em>502</em>"));
        assert!(out.contains("<br />"));
        assert!(
            out.contains(r#"<img src="https://cdn.zhumavip.com/a.png" alt="图示" width="320" />"#)
        );
        assert!(out.contains(r#"<a href="https://www.zhumavip.com/law" target="_blank" rel="noopener noreferrer">查看法条</a>"#));
    }

    #[test]
    fn strips_dangerous_tags_and_entire_bodies() {
        let input = r#"<p>安全文本</p><script>alert("xss")</script><style>body{display:none}</style><iframe src="https://evil.test">bad</iframe><object data="x">obj</object><svg onload="alert(1)"><script>1</script></svg><math><mtext>m</mtext></math><form action="/steal"><input name="pw" /><button>go</button></form>"#;
        let out = sanitize_html(input);
        assert_eq!(out, "<p>安全文本</p>");
    }

    #[test]
    fn defeats_nested_tag_and_event_handler_bypasses() {
        let nested =
            "<scr<script>ipt>alert(1)</script><p onClick=\"alert(1)\" ONMOUSEOVER=alert(2)>ok</p>";
        let out = sanitize_html(nested);
        assert!(!out.to_ascii_lowercase().contains("<script"));
        assert!(!out.to_ascii_lowercase().contains("onclick"));
        assert!(!out.to_ascii_lowercase().contains("onmouseover"));
        assert!(out.contains("<p>ok</p>"));
    }

    #[test]
    fn strips_unsafe_url_protocols_including_obfuscated_entities() {
        let payloads = [
            r#"<a href="javascript:alert(1)">x</a>"#,
            r#"<a href="  JaVaScRiPt:alert(1)">x</a>"#,
            r#"<a href="java&#x09;script:alert(1)">x</a>"#,
            r#"<a href="&#106;&#97;&#118;&#97;&#115;&#99;&#114;&#105;&#112;&#116;&colon;alert(1)">x</a>"#,
            r#"<a href="vbscript:msgbox(1)">x</a>"#,
            r#"<img src="data:text/html,<script>alert(1)</script>" onerror="alert(1)" />"#,
            r#"<img src="javascript:alert(1)" />"#,
            r#"<a href="//evil.example/phish">x</a>"#,
        ];
        for payload in payloads {
            let out = sanitize_html(payload);
            assert!(
                !out.contains("href="),
                "unsafe href leaked for: {payload} -> {out}"
            );
            assert!(
                !out.contains("src="),
                "unsafe src leaked for: {payload} -> {out}"
            );
            assert!(
                !out.contains("onerror"),
                "onerror leaked for: {payload} -> {out}"
            );
        }
    }
}

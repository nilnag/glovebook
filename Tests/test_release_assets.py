import ast
from html.parser import HTMLParser
import json
from pathlib import Path
import plistlib
import re
import shutil
import struct
import subprocess
import tempfile
import unittest
from urllib.parse import unquote
import xml.etree.ElementTree as ET
import zlib

ROOT = Path(__file__).resolve().parent.parent
SITE_DIR = ROOT / "site"
PAGES_WORKFLOW = ROOT / ".github" / "workflows" / "pages.yml"
README_PATH = ROOT / "README.md"
APP_STORE_DOC = ROOT / "docs" / "APP-STORE.md"
PRIVACY_MANIFEST = ROOT / "PrivacyInfo.xcprivacy"
ART_SCRIPT = ROOT / "scripts" / "generate_art.py"
ICON_SET = ROOT / "Assets.xcassets" / "AppIcon.appiconset"
MAC_ICON_SIZES = (16, 32, 64, 128, 256, 512, 1024)
SITE_ORIGIN = "https://nilnag.github.io/"

SCREENSHOT_SLUGS = ("01-pump", "02-binder", "03-trust", "04-trends", "05-glovebox")
FORBIDDEN_HTML_TAGS = frozenset({"script", "iframe", "object", "embed", "style"})
URL_ATTRS = frozenset({
    "src", "href", "srcset", "imagesrcset", "poster", "action",
    "formaction", "ping", "xlink:href", "background", "data",
})
PNG_SIGNATURE = b"\x89PNG\r\n\x1a\n"
FORBIDDEN_PNG_CHUNKS = frozenset({b"tRNS", b"tEXt", b"zTXt", b"iTXt", b"eXIf", b"tIME"})
FORBIDDEN_SVG_TAGS = frozenset({
    "script", "style", "image", "feimage", "foreignobject", "iframe", "object", "embed", "a",
})
FORBIDDEN_SVG_TOKENS = ("http://", "https://", "//", "javascript:", "data:", "@import")

KEYWORD_LOCALES = ("en-US", "es-MX", "en-GB")
# The approved keyword sets repeat these Title words. Any other repeat fails.
APPROVED_TITLE_REPEATS = {"en-US": set(), "es-MX": {"car", "fuel", "log"}, "en-GB": {"car", "fuel"}}
FORBIDDEN_TRADEMARKS = (
    "mac", "macbook", "macos", "ios", "ipados", "iphone", "ipad", "icloud", "apple", "voiceover", "github", "app store",
    "fuelly", "road trip", "lubelogger", "drivvo", "carfax", "simply auto", "keepauto", "wrenchtime",
    "subaru", "outback", "hyundai", "ioniq",
)
_TRADEMARK_RE = re.compile(
    r"\b(" + "|".join(name.replace(" ", r"[\s-]*") for name in FORBIDDEN_TRADEMARKS) + r")s?\b", re.IGNORECASE
)
_PRICE_RE = re.compile(
    r"[$€£¥¢]|\b(?:usd|eur|gbp|cad|aud|cents?)\b|\b\d+[.,]99\b"
    r"|\b\d+[.,]\d{2}\s*(?:/\s*|(?:per|a)\s+)?(?:once|mo|yr|month|year)\b",
    re.IGNORECASE,
)


def _listing_violations(label: str, text: str) -> list[str]:
    hits = [f"{label}: forbidden price text '{m.group(0)}'" for m in _PRICE_RE.finditer(text)]
    return hits + [f"{label}: forbidden trademark '{m.group(0)}'" for m in _TRADEMARK_RE.finditer(text)]


def _keyword_violations(label: str, keywords: str, title_words: set[str], approved_repeats: set[str]) -> list[str]:
    hits: list[str] = []
    if len(keywords.encode("utf-8")) > 100:
        hits.append(f"{label}: keywords exceed 100 UTF-8 bytes")
    tokens = keywords.split(",")
    if any(token != token.strip() for token in tokens):
        hits.append(f"{label}: spaces around a comma")
    if len({token.lower() for token in tokens}) != len(tokens):
        hits.append(f"{label}: duplicate keyword")
    hits.extend(f"{label}: '{t}' has a word under 3 characters" for t in tokens if any(len(w) < 3 for w in t.split(" ")))
    repeats = set(re.findall(r"\w+", keywords.lower())) & title_words
    if repeats != approved_repeats:
        hits.append(f"{label}: Title/Subtitle repeats {sorted(repeats)}, approved {sorted(approved_repeats)}")
    return hits


def _storyboard_rows(doc: str) -> list[str]:
    section = re.search(r"^### 5-Frame Storyboard\n(.*?)(?=^#|\Z)", doc, re.MULTILINE | re.DOTALL)
    return [] if section is None else re.findall(r"^\| \*\*\d+\*\* \|.*\|$", section[1], re.MULTILINE)


def _screenshot_slides(source: str) -> list[tuple[str, ...]]:
    """Read SCREENSHOT_SLIDES without running the art script."""
    for node in ast.parse(source).body:
        if isinstance(node, ast.Assign) and any(getattr(t, "id", None) == "SCREENSHOT_SLIDES" for t in node.targets):
            return ast.literal_eval(node.value)
    return []


def _normalize_url(raw: str) -> str:
    return re.sub(r"[\x00-\x1f\x7f]+", "", raw).strip().replace("\\", "/")


def _has_forbidden_css(css: str) -> list[str]:
    low = css.lower()
    hits: list[str] = []
    if "\\" in css:
        hits.append("forbidden CSS backslash escape")
    for token in ("@import", "@font-face", "url(", "image-set(", "image(", "src("):
        if token in low:
            hits.append(f"forbidden CSS construct '{token}'")
    return hits


class _StrictSiteHTMLParser(HTMLParser):
    def __init__(self, page_name: str) -> None:
        super().__init__(convert_charrefs=True)
        self.page_name = page_name
        self.violations: list[str] = []
        self.local_targets: list[tuple[str, str]] = []
        self.ids: set[str] = set()
        self.og_image_count = 0
        self.has_canonical = False
        self.has_og_image = False
        self.has_twitter_card = False
        self.has_icon = False
        self.has_apple_touch_icon = False

    def handle_starttag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        t = tag.lower()
        if t in FORBIDDEN_HTML_TAGS:
            self.violations.append(f"{self.page_name}: forbidden tag <{t}>")

        attr_map: dict[str, str] = {}
        for raw_k, raw_v in attrs:
            k = raw_k.lower()
            v = raw_v or ""
            attr_map.setdefault(k, v)
            if k.startswith("on"):
                self.violations.append(f"{self.page_name}: inline handler '{k}' on <{t}>")
            if k == "style":
                self.violations.append(f"{self.page_name}: inline style attribute on <{t}>")
            if t == "meta" and k == "http-equiv" and v.strip().lower() in {"refresh", "set-cookie"}:
                self.violations.append(f"{self.page_name}: forbidden <meta http-equiv='{v}'>")
            if k == "id":
                self.ids.add(v)
            if k in URL_ATTRS and v:
                if k in {"srcset", "imagesrcset"}:
                    candidates = [p.strip().split()[0] for p in v.split(",") if p.strip()]
                elif k == "ping":
                    candidates = v.split()
                else:
                    candidates = [v]
                for raw_url in candidates:
                    norm = _normalize_url(raw_url)
                    low = norm.lower()
                    if not norm:
                        continue
                    if low.startswith("//") or re.match(r"^[a-z][a-z0-9+.-]*:/[^/]", low):
                        self.violations.append(
                            f"{self.page_name}: unsafe/malformed URL '{raw_url}' in <{t} {k}=...>"
                        )
                        continue
                    is_nav_link = t in {"a", "area"} and k == "href"
                    if ":" in norm.split("/", 1)[0]:
                        scheme = norm.split(":", 1)[0].lower()
                        if is_nav_link and scheme in {"https", "mailto"}:
                            if scheme == "https" and not low.startswith("https://"):
                                self.violations.append(
                                    f"{self.page_name}: malformed https URL '{raw_url}'"
                                )
                            continue
                        # Another rel beside "canonical", such as "stylesheet", would load the file.
                        rel = next((value or "" for name, value in attrs if name.lower() == "rel"), "")
                        is_canonical = t == "link" and k == "href" and rel.lower().split() == ["canonical"]
                        if is_canonical and low.startswith(SITE_ORIGIN):
                            continue
                        self.violations.append(
                            f"{self.page_name}: unsafe/external URL '{raw_url}' in <{t} {k}=...>"
                        )
                    elif k in {"href", "src", "srcset", "imagesrcset", "poster", "background", "data"}:
                        self.local_targets.append((f"<{t} {k}>", norm))

        if t == "link":
            rel_tokens = set(attr_map.get("rel", "").lower().split())
            href = attr_map.get("href", "")
            if "canonical" in rel_tokens and href.startswith("https://nilnag.github.io/glovebook/"):
                self.has_canonical = True
            if "icon" in rel_tokens and href == "icon.png":
                self.has_icon = True
            if "apple-touch-icon" in rel_tokens and href == "icon.png":
                self.has_apple_touch_icon = True
        elif t == "meta":
            prop, name = attr_map.get("property", "").lower(), attr_map.get("name", "").lower()
            content = _normalize_url(attr_map.get("content", "")).lower()
            is_social = prop.startswith("og:") or name.startswith("twitter:")
            if re.search(r"//|javascript:|data:", content) and not (is_social and content.startswith(SITE_ORIGIN)):
                self.violations.append(f"{self.page_name}: external URL '{content}' in <meta>")
            if prop in {"og:image", "og:image:url", "og:image:secure_url"}:
                self.og_image_count += 1
                if self.og_image_count > 1:
                    self.violations.append(f"{self.page_name}: more than one og:image")
            if (
                attr_map.get("property", "").lower() == "og:image"
                and attr_map.get("content", "") == "https://nilnag.github.io/glovebook/og-image.png"
            ):
                self.has_og_image = True
            if (
                attr_map.get("name", "").lower() == "twitter:card"
                and attr_map.get("content", "") == "summary_large_image"
            ):
                self.has_twitter_card = True


def _parse_page(name: str, markup: str) -> _StrictSiteHTMLParser:
    parser = _StrictSiteHTMLParser(name)
    parser.feed(markup)
    parser.close()
    return parser


def _local_target_violations(pages: dict[str, _StrictSiteHTMLParser]) -> list[str]:
    """Every local file must exist inside the site, and every #anchor must match an id on its page."""
    hits: list[str] = []
    site_root = SITE_DIR.resolve()
    for name, page in pages.items():
        for ctx, target in page.local_targets:
            path, _, fragment = target.partition("#")
            path = unquote(path.split("?", 1)[0])
            resolved = (SITE_DIR / path).resolve() if path else site_root / name
            if path and not (resolved.is_relative_to(site_root) and resolved.is_file()):
                hits.append(f"{name}: unresolved local target '{target}' in {ctx}")
            elif "#" in target:
                linked = pages.get(resolved.name) if resolved.parent == site_root else None
                if linked is None or unquote(fragment) not in linked.ids:
                    hits.append(f"{name}: unresolved anchor '{target}' in {ctx}")
    return hits


def _svg_csp_violations(label: str, svg_text: str) -> list[str]:
    """Audit the parsed tree as well as the raw text, so prefixes and character references cannot hide anything."""
    hits: list[str] = []

    def check_tokens(where: str, text: str) -> None:
        low = re.sub(r"[\x00-\x1f]+", "", text).lower()
        hits.extend(f"{label}: forbidden CSP token '{tok}' in {where}" for tok in FORBIDDEN_SVG_TOKENS if tok in low)

    if re.search(r"<!(?:doctype|entity)|<\?(?!xml\s)", svg_text, re.IGNORECASE):
        hits.append(f"{label}: forbidden DOCTYPE, entity, or processing instruction")
    namespace = r"""xmlns(?::[\w.-]+)?\s*=\s*(["'])http://www\.w3\.org/2000/svg\1"""
    check_tokens("raw text", re.sub(namespace, "", svg_text))
    try:
        root = ET.fromstring(svg_text)
    except ET.ParseError as exc:
        return hits + [f"{label}: invalid XML ({exc})"]
    for el in root.iter():
        tag = el.tag.rsplit("}", 1)[-1].lower()
        if tag in FORBIDDEN_SVG_TAGS:
            hits.append(f"{label}: forbidden tag <{tag}>")
        check_tokens(f"<{tag}> text", f"{el.text or ''}\n{el.tail or ''}")
        for raw_name, value in el.attrib.items():
            name, low = raw_name.rsplit("}", 1)[-1].lower(), value.lower()
            check_tokens(f"<{tag} {name}>", value)
            if name.startswith("on"):
                hits.append(f"{label}: inline handler '{name}' on <{tag}>")
            if name == "href" and not value.strip().startswith("#"):
                hits.append(f"{label}: non-fragment href '{value}' on <{tag}>")
            if name == "style" and ("url(" in low or "\\" in value):
                hits.append(f"{label}: url() or CSS escape in style on <{tag}>")
            if re.search(r"""url\(\s*["']?\s*(?!["'#\s])""", low):
                hits.append(f"{label}: non-fragment url() in '{name}' on <{tag}>")
    return hits


def _is_icc_profile_chunk(data: bytes) -> bool:
    """Check the iCCP layout: an sRGB name, a NUL, compression method 0, then a zlib-packed ICC profile."""
    name, nul, rest = data.partition(b"\x00")
    if not nul or b"srgb" not in name.lower() or rest[:1] != b"\x00":
        return False
    try:
        profile = zlib.decompress(rest[1:])
    except zlib.error:
        return False
    return len(profile) >= 128 and profile[36:40] == b"acsp"


def _parse_opaque_png_bytes(raw: bytes, label: str = "<bytes>") -> tuple[int, int, int]:
    """Validate an opaque sRGB PNG (color_type in {0, 2}, explicit sRGB/iCCP, zero metadata/tRNS)."""
    if not raw.startswith(PNG_SIGNATURE):
        raise ValueError(f"{label}: invalid PNG signature")
    pos = len(PNG_SIGNATURE)
    width = height = color_type = -1
    saw_ihdr = False
    saw_iend = False
    saw_idat = False
    has_srgb_tag = False

    while pos < len(raw):
        if pos + 12 > len(raw):
            raise ValueError(f"{label}: truncated PNG chunk header")
        length, chunk_type = struct.unpack(">I4s", raw[pos : pos + 8])
        pos += 8
        if pos + length + 4 > len(raw):
            raise ValueError(f"{label}: truncated PNG chunk '{chunk_type!r}'")
        data = raw[pos : pos + length]
        pos += length
        (stored_crc,) = struct.unpack(">I", raw[pos : pos + 4])
        pos += 4
        if (zlib.crc32(chunk_type + data) & 0xFFFFFFFF) != stored_crc:
            raise ValueError(f"{label}: CRC mismatch in chunk '{chunk_type!r}'")

        if not saw_ihdr:
            if chunk_type != b"IHDR" or length != 13:
                raise ValueError(f"{label}: first chunk must be 13-byte IHDR")
            width, height, _bd, color_type, _c, _f, _i = struct.unpack(">IIBBBBB", data)
            if color_type not in {0, 2}:
                raise ValueError(
                    f"{label}: non-opaque or palette PNG color_type={color_type} (expected 0 or 2)"
                )
            if width == 0 or height == 0:
                raise ValueError(f"{label}: zero width or height")
            saw_ihdr = True
        elif chunk_type in FORBIDDEN_PNG_CHUNKS:
            raise ValueError(f"{label}: forbidden PNG chunk '{chunk_type!r}'")
        elif chunk_type in {b"sRGB", b"iCCP"} and saw_idat:
            raise ValueError(f"{label}: '{chunk_type!r}' must come before IDAT")
        elif chunk_type == b"sRGB":
            if length != 1 or data[0] not in (0, 1, 2, 3):
                raise ValueError(f"{label}: invalid sRGB chunk payload")
            has_srgb_tag = True
        elif chunk_type == b"iCCP":
            if not _is_icc_profile_chunk(data):
                raise ValueError(f"{label}: invalid iCCP chunk payload")
            has_srgb_tag = True
        elif chunk_type == b"IDAT":
            saw_idat = saw_idat or length > 0
        elif chunk_type == b"IEND":
            saw_iend = True
            break

    if not saw_ihdr or not saw_iend:
        raise ValueError(f"{label}: missing IHDR or IEND chunk")
    if pos != len(raw):
        raise ValueError(f"{label}: {len(raw) - pos} trailing bytes after IEND")
    if not saw_idat:
        raise ValueError(f"{label}: missing image data (IDAT)")
    if not has_srgb_tag:
        raise ValueError(f"{label}: missing explicit sRGB color-space declaration")
    return width, height, color_type


def _png_chunk(ctype: bytes, data: bytes) -> bytes:
    return struct.pack(">I4s", len(data), ctype) + data + struct.pack(">I", zlib.crc32(ctype + data) & 0xFFFFFFFF)


def _make_synthetic_png(
    width: int,
    height: int,
    color_type: int,
    extra_chunks: tuple[tuple[bytes, bytes], ...] = (),
    include_srgb: bool = True,
    idat: bytes | None = None,
    after_idat: tuple[tuple[bytes, bytes], ...] = (),
) -> bytes:
    """Build a small PNG. `idat=b""` leaves the image data empty."""
    ihdr = struct.pack(">IIBBBBB", width, height, 8, color_type, 0, 0, 0)
    pixels = zlib.compress(b"\x00" * (width * 4 + 1)) if idat is None else idat
    chunks = [(b"IHDR", ihdr), *([(b"sRGB", b"\x00")] if include_srgb else []), *extra_chunks]
    chunks += [(b"IDAT", pixels), *after_idat, (b"IEND", b"")]
    return PNG_SIGNATURE + b"".join(_png_chunk(ctype, data) for ctype, data in chunks)


class ReleaseAssetsTests(unittest.TestCase):
    def test_site_html_css_rules_and_scanner_bypass_vectors(self) -> None:
        html_files = sorted(SITE_DIR.glob("*.html"))
        self.assertEqual(
            {p.name for p in html_files},
            {"index.html", "press.html", "privacy.html", "support.html"},
        )
        pages = {path.name: _parse_page(path.name, path.read_text(encoding="utf-8")) for path in html_files}
        violations = _local_target_violations(pages)
        for name, parser in pages.items():
            violations.extend(parser.violations)
            for flag, label in (
                (parser.has_canonical, 'rel="canonical"'),
                (parser.has_og_image, 'property="og:image"'),
                (parser.has_twitter_card, 'name="twitter:card"'),
                (parser.has_icon, 'rel="icon" href="icon.png"'),
                (parser.has_apple_touch_icon, 'rel="apple-touch-icon" href="icon.png"'),
            ):
                if not flag:
                    violations.append(f"{name}: missing required head tag {label}")

        css = (SITE_DIR / "styles.css").read_text(encoding="utf-8")
        violations.extend(_has_forbidden_css(css))
        self.assertEqual(violations, [], "\n".join(violations))

        bad_html = (
            '<p style="color:red">x</p>',
            '<img src="https://evil.example/x" src="icon.png">',
            '<script>alert(1)</script>',
            '<iframe src="https://evil.example"></iframe>',
            '<meta http-equiv="refresh" content="0;url=https://evil.example">',
            '<a href="java&#9;script:alert(1)">x</a>',
            '<a href="//evil.example/x">x</a>',
            '<a href="\\\\evil.example/x">x</a>',
            '<button onclick="x()">go</button>',
            '<link rel="stylesheet" href="https://nilnag.github.io/other.css">',
            '<link rel="canonical stylesheet" href="https://nilnag.github.io/other.css">',
            '<link rel="canonical" href="https://nilnag.github.io.evil.example/">',
            '<img src="https://nilnag.github.io/evil.png">',
            '<img srcset="icon.png 1x, https://nilnag.github.io/evil.png 2x">',
            '<meta http-equiv="Set-Cookie" content="a=b">',
            '<meta property="og:image" content="https://evil.example/x.png">',
            '<meta name="twitter:image" content="//evil.example/x.png">',
            '<meta name="description" content="https://nilnag.github.io/">',
            '<meta property="og:image" content="https://nilnag.github.io/a.png">' * 2,
        )
        for snip in bad_html:
            self.assertTrue(_parse_page("probe.html", snip).violations, f"HTML scanner failed to catch: {snip}")
        for good in (
            '<link rel="canonical" href="https://nilnag.github.io/glovebook/">',
            '<meta property="og:url" content="https://nilnag.github.io/glovebook/">',
            '<a href="https://nilnag.github.io/">Nil Nag</a>',
        ):
            self.assertEqual(_parse_page("probe.html", good).violations, [])
        for target, is_ok in (
            ('<img srcset="icon.png 1x, missing.png 2x">', False), ('<img srcset="icon.png 1x, og-image.png 2x">', True),
            ('<link imagesrcset="missing.png 1x">', False), ('<img src="../README.md">', False),
            ('<a href="#gone">x</a>', False), ('<p id="here"></p><a href="#here">x</a>', True),
            ('<a href="index.html#gone">x</a>', False), ('<a href="index.html#main">x</a>', True),
        ):
            hits = _local_target_violations({"index.html": pages["index.html"], "probe.html": _parse_page("probe.html", target)})
            self.assertEqual(not hits, is_ok, f"{target}: {hits}")
        for bad_css in (
            '@import "x.css";', "body { background: url(a.png); }", 'body { background: image-set("a.png" 1x); }',
            r"body { background: u\72l(a.png); }", "@font-face { font-family: x; }",
            'body { background: IMAGE("a.png"); }', 'body { background: src("a.png"); }',
        ):
            self.assertTrue(_has_forbidden_css(bad_css), f"CSS scanner failed to catch: {bad_css}")

    def test_pages_workflow_deploys_site(self) -> None:
        self.assertTrue(PAGES_WORKFLOW.is_file(), "Missing .github/workflows/pages.yml")
        wf = PAGES_WORKFLOW.read_text(encoding="utf-8")
        for needle in (
            "permissions: {}",
            "contents: read",
            "pages: write",
            "id-token: write",
            "cancel-in-progress: false",
            "mode: static",
        ):
            self.assertIn(needle, wf, f"pages.yml missing '{needle}'")
        self.assertRegex(
            wf,
            r"uses:\s*nilnag/\.github/\.github/workflows/pages-deploy\.yml@[0-9a-f]{40}\b",
            "pages.yml must call SHA-pinned reusable nilnag pages-deploy.yml",
        )

    def test_app_store_metadata_and_description_hygiene(self) -> None:
        doc = APP_STORE_DOC.read_text(encoding="utf-8")
        violations: list[str] = []
        fields: dict[str, str] = {}
        for name, limit in (("Title", 30), ("Subtitle", 30), ("Promotional Text", 170)):
            found = re.findall(rf"^- \*\*{name} \(≤{limit} chars\):\*\* `([^`]+)` \((\d+) chars\)$", doc, re.MULTILINE)
            self.assertEqual(len(found), 1, f"APP-STORE.md needs exactly one {name} line")
            fields[name], stated = found[0]
            if len(fields[name]) > limit or len(fields[name]) != int(stated):
                violations.append(f"{name}: {len(fields[name])} chars (stated {stated}, limit {limit})")

        title_words = set(re.findall(r"\w+", f"{fields['Title']} {fields['Subtitle']}".lower()))
        rows = re.findall(r"^\| `([\w-]+)`[^|]*\| `([^`]+)` \| (\d+) bytes \|", doc, re.MULTILINE)
        self.assertEqual(tuple(locale for locale, _, _ in rows), KEYWORD_LOCALES)
        for locale, keywords, stated in rows:
            fields[f"Keywords {locale}"] = keywords
            violations.extend(_keyword_violations(locale, keywords, title_words, APPROVED_TITLE_REPEATS[locale]))
            if len(keywords.encode("utf-8")) != int(stated):
                violations.append(f"{locale}: {len(keywords.encode('utf-8'))} bytes, stated {stated}")

        sections = re.findall(r"^## App Store Description\n(.*?)(?=^## |\Z)", doc, re.MULTILINE | re.DOTALL)
        self.assertEqual(len(sections), 1, "APP-STORE.md needs exactly one App Store Description section")
        self.assertTrue(200 < len(sections[0].strip()) <= 4000, "Description must be 200 to 4,000 characters")
        fields["Description"] = sections[0]
        storyboard, slides = _storyboard_rows(doc), _screenshot_slides(ART_SCRIPT.read_text(encoding="utf-8"))
        self.assertEqual((len(storyboard), len(slides)), (5, 5), "Expected five storyboard rows and five slides")
        for row, (number, _, _, headline, subhead) in zip(storyboard, slides):
            fields[f"Storyboard {number}"], fields[f"Slide {number}"] = row, f"{headline}\n{subhead}"
        for label, text in fields.items():
            violations.extend(_listing_violations(label, text))
        self.assertEqual(violations, [], "\n".join(violations))

        for name in FORBIDDEN_TRADEMARKS:
            self.assertTrue(_listing_violations("probe", f"Works with {name.title()}."), f"Missed trademark: {name}")
        for bad in ("Only $0.99", "€1 once", "0.99 once", "Two iPhones", "Road\nTrip files", "Only 1 usd", "Only 99¢",
                    "99 Cents", "1.49 once", "Only 1,49 / mo", "2.50 per month", "12.00 a year", "Syncs to your MacBook"):
            self.assertTrue(_listing_violations("probe", bad), f"Missed: {bad!r}")
        for good in ("Machine shops, pineapple, a trip by road, and your devices", "0W-20 oil, 7.5 L/100km, 100km, AGPL-3.0",
                     "Recent fill-ups, 12.50 gal, a year of service"):
            self.assertEqual(_listing_violations("probe", good), [])
        self.assertTrue(_listing_violations("probe", _storyboard_rows("### 5-Frame Storyboard\n| **1** | `x` | $1 |\n")[0]))
        self.assertTrue(_listing_violations("probe", _screenshot_slides('SCREENSHOT_SLIDES = [("01", "Fuelly")]')[0][1]))
        for bad in ("oil change, tires", "ev,tires", "tires,Tires", "car wash,tires", "x" * 101):
            self.assertTrue(_keyword_violations("probe", bad, title_words, set()), f"Missed keywords: {bad!r}")
        self.assertEqual(_keyword_violations("probe", "oil change,tires", title_words, set()), [])

    def test_privacy_copy_declares_exactly_the_manifest_reasons(self) -> None:
        with PRIVACY_MANIFEST.open("rb") as fh:
            entries = plistlib.load(fh)["NSPrivacyAccessedAPITypes"]
        declared = {reason for entry in entries for reason in entry["NSPrivacyAccessedAPITypeReasons"]}
        self.assertEqual(declared, {"CA92.1", "C617.1", "3B52.1"})
        for path in (APP_STORE_DOC, SITE_DIR / "privacy.html"):
            text = path.read_text(encoding="utf-8")
            self.assertEqual(set(re.findall(r"\b[0-9A-F]{4}\.\d\b", text)), declared, path.name)
            for entry in entries:
                self.assertIn(entry["NSPrivacyAccessedAPIType"], text, path.name)

    def test_svg_banners_and_licenses(self) -> None:
        violations: list[str] = []
        banner_rel_paths = ("docs/art/repo-banner-light.svg", "docs/art/repo-banner-dark.svg")
        for rel in banner_rel_paths:
            svg_path = ROOT / rel
            if not svg_path.is_file():
                violations.append(f"Missing SVG banner: {rel}")
                continue
            svg_text = svg_path.read_text(encoding="utf-8")
            violations.extend(_svg_csp_violations(rel, svg_text))
            root_el = ET.fromstring(svg_text)
            if root_el.attrib.get("role") != "img":
                violations.append(f"{rel}: missing role='img'")
            if not (root_el.attrib.get("aria-label") or "").strip():
                violations.append(f"{rel}: missing non-empty aria-label")
            if root_el.attrib.get("viewBox") != "0 0 1280 280":
                violations.append(f"{rel}: viewBox must be '0 0 1280 280'")

        readme = README_PATH.read_text(encoding="utf-8")
        pic_blocks = re.findall(r"<picture\b[^>]*>.*?</picture>", readme, flags=re.IGNORECASE | re.DOTALL)
        if not any(all(rel in blk for rel in banner_rel_paths) for blk in pic_blocks):
            violations.append("README.md: missing <picture> block referencing both repo-banner-light/dark.svg")

        license_paths = (
            ROOT / "Assets.xcassets" / "AppIcon.appiconset" / "LICENSE",
            ROOT / "docs" / "art" / "LICENSE",
            ROOT / "docs" / "screenshots" / "LICENSE",
            ROOT / "site" / "LICENSE",
        )
        ref_bytes = (ROOT / "site" / "LICENSE").read_bytes()
        if b"Attribution-NonCommercial-NoDerivatives 4.0" not in ref_bytes:
            violations.append("site/LICENSE is not CC BY-NC-ND 4.0")
        for lic_path in license_paths:
            if not lic_path.is_file():
                violations.append(f"Missing CC BY-NC-ND 4.0 LICENSE: {lic_path.relative_to(ROOT).as_posix()}")
            elif lic_path.read_bytes() != ref_bytes:
                violations.append(f"LICENSE byte mismatch vs site/LICENSE: {lic_path.relative_to(ROOT).as_posix()}")

        if (
            not PAGES_WORKFLOW.is_file()
            or "nilnag/.github/.github/workflows/pages-deploy.yml@" not in PAGES_WORKFLOW.read_text(encoding="utf-8")
            or "mode: static" not in PAGES_WORKFLOW.read_text(encoding="utf-8")
        ):
            violations.append(".github/workflows/pages.yml missing or does not call reusable workflow with 'mode: static'")

        self.assertEqual(violations, [], "\n".join(violations))

    def test_svg_csp_audit_catches_bypasses(self) -> None:
        svg = '<svg xmlns="http://www.w3.org/2000/svg" xmlns:svg="http://www.w3.org/2000/svg">%s</svg>'
        for good in ('<rect fill="url(#g)"/>', '<use href="#mark"/>', '<g clip-path="url( \'#c\' )"/>', "<text>$0.99 once</text>"):
            self.assertEqual(_svg_csp_violations("probe", svg % good), [], good)
        for bad in (
            "<svg:script>x()</svg:script>", "<style>g{}</style>", "<image/>", '<feImage href="#a"/>', "<foreignObject/>",
            "<iframe/>", "<object/>", "<embed/>", '<a href="#x"/>', '<use href="other.svg#x"/>', '<rect onclick="x()"/>',
            '<rect style="fill:url(#g)"/>', '<rect style="@import x"/>', r'<rect style="fill:u\72l(x)"/>',
            '<rect fill="url(other.svg#g)"/>', '<rect fill="url(//evil.example/x)"/>', '<use href="//evil.example/x"/>',
            '<text font-family="&#x68;ttps://evil.example"/>', "<text>&#x68;ttp://evil.example</text>",
            '<set to="java&#10;script:x()"/>', '<set to="&#100;ata:text/html,x"/>', "<!-- https://evil.example -->",
            '<use xmlns:xlink="http://www.w3.org/1999/xlink" xlink:href="#x"/>', "<?xml-stylesheet href='x.css'?>", "<g>",
        ):
            self.assertTrue(_svg_csp_violations("probe", svg % bad), f"SVG audit failed to catch: {bad}")
        doctype = '<!DOCTYPE svg [<!ENTITY u "x">]>' + svg % "&u;"
        self.assertTrue(_svg_csp_violations("probe", doctype))

    def test_png_parser_enforces_opacity_srgb_and_clean_metadata(self) -> None:
        self.assertEqual(_parse_opaque_png_bytes(_make_synthetic_png(16, 16, 2), "rgb_srgb"), (16, 16, 2))
        self.assertEqual(_parse_opaque_png_bytes(_make_synthetic_png(16, 16, 0), "gray_srgb"), (16, 16, 0))
        profile = zlib.compress(b"\x00" * 36 + b"acsp" + b"\x00" * 88)
        good = _make_synthetic_png(16, 16, 2)

        def tagged(payload: bytes) -> bytes:
            return _make_synthetic_png(16, 16, 2, extra_chunks=((b"iCCP", payload),), include_srgb=False)

        self.assertEqual(_parse_opaque_png_bytes(tagged(b"sRGB IEC61966-2.1\x00\x00" + profile), "icc"), (16, 16, 2))
        for bad_label, bad_bytes in (
            ("trailing_bytes", good + b"EXTRA_METADATA_HERE"),
            ("text_after_iend", good + _png_chunk(b"tEXt", b"Author\x00test")),
            ("srgb_after_idat", _make_synthetic_png(16, 16, 2, include_srgb=False, after_idat=((b"sRGB", b"\x00"),))),
            ("second_srgb_after_idat", _make_synthetic_png(16, 16, 2, after_idat=((b"sRGB", b"\x00"),))),
            ("icc_after_idat", _make_synthetic_png(16, 16, 2, after_idat=((b"iCCP", b"sRGB\x00\x00" + profile),))),
            ("missing_idat", good.replace(good[good.index(b"IDAT") - 4 : -12], b"")),
            ("empty_idat", _make_synthetic_png(16, 16, 2, idat=b"")),
            ("zero_width", _make_synthetic_png(0, 16, 2)),
            ("zero_height", _make_synthetic_png(16, 0, 2)),
            ("icc_garbage", tagged(b"fake_sRGB\x00\x00garbage")),
            ("icc_bad_method", tagged(b"sRGB\x00\x01" + profile)),
            ("icc_not_a_profile", tagged(b"sRGB\x00\x00" + zlib.compress(b"x" * 200))),
            ("icc_other_space", tagged(b"Display P3\x00\x00" + profile)),
            ("untagged_rgb", _make_synthetic_png(16, 16, 2, include_srgb=False)),
            ("rgba", _make_synthetic_png(16, 16, 6)),
            ("gray_alpha", _make_synthetic_png(16, 16, 4)),
            ("palette", _make_synthetic_png(16, 16, 3)),
            ("rgb_trns", _make_synthetic_png(16, 16, 2, extra_chunks=((b"tRNS", b"\x00\x00\x00\x00\x00\x00"),))),
            ("rgb_text", _make_synthetic_png(16, 16, 2, extra_chunks=((b"tEXt", b"Author\x00test"),))),
            ("rgb_bad_srgb", _make_synthetic_png(16, 16, 2, extra_chunks=((b"sRGB", b"\x09"),), include_srgb=False)),
        ):
            with self.assertRaises(ValueError, msg=f"PNG parser should reject {bad_label}"):
                _parse_opaque_png_bytes(bad_bytes, bad_label)

    def test_png_dimensions_and_opaque_srgb(self) -> None:
        expected_pngs: list[tuple[str, tuple[int, int]]] = [
            ("Assets.xcassets/AppIcon.appiconset/icon-light-1024.png", (1024, 1024)),
            ("Assets.xcassets/AppIcon.appiconset/icon-dark-1024.png", (1024, 1024)),
            ("Assets.xcassets/AppIcon.appiconset/icon-tinted-1024.png", (1024, 1024)),
            ("docs/art/social-preview-glovebook.png", (1280, 640)),
            ("site/og-image.png", (1280, 640)),
            ("site/icon.png", (512, 512)),
            ("docs/screenshots/universal-header-16x9.png", (5244, 2950)),
        ]
        for slug in SCREENSHOT_SLUGS:
            expected_pngs.append((f"docs/screenshots/iphone-medium-{slug}.png", (1206, 2622)))
            expected_pngs.append((f"docs/screenshots/ipad-13-{slug}.png", (2064, 2752)))
            expected_pngs.append((f"site/screenshots/{slug}.png", (603, 1311)))

        self.assertEqual(len(expected_pngs), 22)
        violations: list[str] = []
        for rel, (exp_w, exp_h) in expected_pngs:
            png_path = ROOT / rel
            if not png_path.is_file():
                violations.append(f"Missing PNG: {rel}")
                continue
            try:
                w, h, _ct = _parse_opaque_png_bytes(png_path.read_bytes(), rel)
                if (w, h) != (exp_w, exp_h):
                    violations.append(f"{rel}: expected {exp_w}x{exp_h}, got {w}x{h}")
            except ValueError as exc:
                violations.append(str(exc))

        images = json.loads((ICON_SET / "Contents.json").read_text(encoding="utf-8"))["images"]
        referenced = {image.get("filename") for image in images}
        for fn in ("icon-light-1024.png", "icon-dark-1024.png", "icon-tinted-1024.png"):
            if fn not in referenced:
                violations.append(f"Contents.json does not reference {fn}")
        social, og_image = ROOT / "docs/art/social-preview-glovebook.png", SITE_DIR / "og-image.png"
        if social.read_bytes() != og_image.read_bytes():
            violations.append("social-preview-glovebook.png and site/og-image.png differ")

        self.assertEqual(violations, [], "\n".join(violations))

    def test_mac_icons_are_opaque_and_fill_every_slot(self) -> None:
        for px in MAC_ICON_SIZES:
            name = f"icon-mac-{px}.png"
            self.assertTrue((ICON_SET / name).is_file(), f"Missing {name}")
            self.assertEqual(_parse_opaque_png_bytes((ICON_SET / name).read_bytes(), name)[:2], (px, px), name)
        images = json.loads((ICON_SET / "Contents.json").read_text(encoding="utf-8"))["images"]
        slots = [(i.get("size"), i.get("scale"), i.get("filename")) for i in images if i.get("idiom") == "mac"]
        expected = [
            (f"{points}x{points}", f"{scale}x", f"icon-mac-{points * scale}.png")
            for points in (16, 32, 128, 256, 512) for scale in (1, 2)
        ]
        self.assertCountEqual(slots, expected)

    def test_actool_compiles_the_mac_icon(self) -> None:
        if not shutil.which("xcrun") or subprocess.run(["xcrun", "--find", "actool"], capture_output=True).returncode:
            self.skipTest("actool is not available")
        with tempfile.TemporaryDirectory() as tmp:
            plist = Path(tmp) / "mac.plist"
            result = subprocess.run(
                ["xcrun", "actool", "--compile", tmp, "--platform", "macosx", "--minimum-deployment-target", "14.0",
                 "--app-icon", "AppIcon", "--output-partial-info-plist", str(plist), str(ROOT / "Assets.xcassets")],
                capture_output=True, text=True, timeout=120,
            )
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertTrue((Path(tmp) / "AppIcon.icns").is_file(), "actool made no AppIcon.icns")
            self.assertEqual(plistlib.loads(plist.read_bytes()).get("CFBundleIconName"), "AppIcon")


if __name__ == "__main__":
    unittest.main()

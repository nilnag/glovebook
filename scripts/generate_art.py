#!/usr/bin/env python3
"""
Deterministic brand artwork, app icons, banners, universal header, and
App Store screenshot framing generator for Glovebook (nilnag/glovebook).

Zero third-party Python dependencies. Uses Google Chrome headless + ImageMagick.
"""

from __future__ import annotations

import argparse
import base64
import html
import math
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET
import zlib
from pathlib import Path

SCRIPT_DIR = Path(__file__).resolve().parent
REPO_ROOT = SCRIPT_DIR.parent

SANS = "-apple-system, BlinkMacSystemFont, 'SF Pro Display', 'Segoe UI', Helvetica, Arial, sans-serif"
BODY = "-apple-system, BlinkMacSystemFont, 'SF Pro Text', 'Segoe UI', Helvetica, Arial, sans-serif"
SERIF = "Georgia, 'New York', 'Iowan Old Style', 'Times New Roman', serif"

# Garage navy-slate, odometer brass, alpine pine.
NAVY_A, NAVY_B = "#1b3448", "#132635"
NIGHT_A, NIGHT_B = "#10151a", "#18232d"
SLATE = "#78a9cc"
BRASS, BRASS_BRIGHT = "#8a5314", "#e3a857"
PINE, PINE_BRIGHT = "#205a42", "#7ac4a1"
PAPER = "#f6f4ef"

PALETTES = {
    "light": {
        "frame": "#ffffff",
        "bg_a": "#f1f5f7",
        "bg_b": "#e1e9ee",
        "border": "#c5d1d9",
        "ink": "#151d24",
        "muted": "#3f4f5c",
        "accent": NAVY_A,
        "brass": BRASS,
        "pine": PINE,
        "halo": BRASS_BRIGHT,
        "halo_opacity": "0.16",
        "dial_opacity": "0.42",
    },
    "dark": {
        "frame": "#0d1117",
        "bg_a": NIGHT_A,
        "bg_b": NIGHT_B,
        "border": "#2c3945",
        "ink": "#f1eee8",
        "muted": "#a8b3bd",
        "accent": SLATE,
        "brass": BRASS_BRIGHT,
        "pine": PINE_BRIGHT,
        "halo": BRASS_BRIGHT,
        "halo_opacity": "0.10",
        "dial_opacity": "0.50",
    },
}

# Colors of the logbook mark itself, shared by icons, tiles, and key art.
GLYPHS = {
    "light": {
        "page": PAPER,
        "spine": BRASS_BRIGHT,
        "arc": NAVY_A,
        "needle": BRASS,
        "check": PINE,
    },
    "dark": {
        "page": "#22394b",
        "spine": SLATE,
        "arc": SLATE,
        "needle": BRASS_BRIGHT,
        "check": PINE_BRIGHT,
    },
    "tinted": {
        "page": "#3a3a3a",
        "spine": "#bdbdbd",
        "arc": "#bdbdbd",
        "needle": "#ffffff",
        "check": "#f2f2f2",
    },
}

ICON_THEMES = {
    "light": {
        "bg_a": NAVY_A,
        "bg_b": NAVY_B,
        "glow_a": SLATE,
        "glow_a_op": "0.22",
        "glow_b": BRASS_BRIGHT,
        "glow_b_op": "0.10",
    },
    "dark": {
        "bg_a": NIGHT_A,
        "bg_b": NIGHT_B,
        "glow_a": SLATE,
        "glow_a_op": "0.12",
        "glow_b": PINE_BRIGHT,
        "glow_b_op": "0.08",
    },
    "tinted": {
        "bg_a": "#1a1a1a",
        "bg_b": "#262626",
        "glow_a": "#ffffff",
        "glow_a_op": "0.07",
        "glow_b": "#bdbdbd",
        "glow_b_op": "0.06",
    },
}

# Pixel sizes behind the ten "mac" slots in AppIcon.appiconset/Contents.json.
MAC_ICON_SIZES = (16, 32, 64, 128, 256, 512, 1024)

BANNER_SUBTITLE = "Offline car maintenance & fuel log. Zero ads. No GPS."
BANNER_META = "$0.99 once · Data Not Collected · AGPL-3.0 source · Zero lock-in"

# (index, raw capture name, output slug, headline, subhead)
# App Store rules: no prices and no platform or competitor trademarks in this copy.
SCREENSHOT_SLIDES = [
    (
        "01",
        "pump",
        "pump",
        "Log Fill-Ups at the Pump",
        "Quick odometer & fuel entry · Partial & missed-fill toggles · Offline",
    ),
    (
        "02",
        "binder",
        "binder",
        "1-Tap Resale Service Binder",
        "Multi-page PDF history · VIN & plate hidden by default",
    ),
    (
        "03",
        "trust",
        "trust",
        "No Ads. No GPS. Open Source.",
        "GNU AGPL-3.0 source · Data Not Collected · No developer servers",
    ),
    (
        "04",
        "trends",
        "trends",
        "US, Metric, UK & EV Ready",
        "Real MPG, L/100km, Imp MPG, mi/kWh & cost-per-distance trends",
    ),
    (
        "05",
        "glovebox",
        "glovebox",
        "Import Your Fuel-Log CSV",
        "Glovebox quick-specs card · RFC-4180 CSV & checksummed backup",
    ),
]


def find_browser() -> str:
    for candidate in (
        "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
        "/Applications/Chromium.app/Contents/MacOS/Chromium",
        shutil.which("google-chrome"),
        shutil.which("chromium"),
    ):
        if candidate and Path(candidate).exists():
            return candidate
    raise SystemExit("Chrome or Chromium is required to rasterize artwork.")


def find_magick() -> str:
    magick = shutil.which("magick") or "/run/current-system/sw/bin/magick"
    if not Path(magick).exists():
        raise SystemExit("ImageMagick (magick) is required to export opaque sRGB PNGs.")
    return magick


SVG_BLOCKED_TAGS = frozenset("script style image feimage foreignobject iframe object embed a".split())
SVG_BLOCKED_TEXT = ("http://", "https://", "//", "javascript:", "data:", "@import")


def verify_github_svg_csp(svg_text: str, label: str) -> None:
    """Allow only self-contained SVG: no scripts, styles, links, or references outside the file."""
    def reject(reason: str) -> None:
        raise ValueError(f"{label} violates GitHub SVG CSP (found {reason})")

    def check_text(text: str) -> None:
        # Browsers ignore whitespace and control characters inside URL schemes.
        squeezed = re.sub(r"[\x00-\x20]+", "", text).lower()
        if hits := [token for token in SVG_BLOCKED_TEXT if token in squeezed]:
            reject(repr(hits[0]))

    if re.search(r"<!(?:doctype|entity)|<\?(?!xml\s)", svg_text, re.IGNORECASE):
        reject("a DOCTYPE, entity, or processing instruction")
    check_text(svg_text.replace('xmlns="http://www.w3.org/2000/svg"', "", 1))
    try:
        root = ET.fromstring(svg_text)
    except ET.ParseError as exc:
        raise ValueError(f"{label} is not well-formed XML: {exc}") from exc
    for node in root.iter():
        tag = node.tag.rpartition("}")[2].lower()
        if tag in SVG_BLOCKED_TAGS:
            reject(f"<{tag}>")
        for text in filter(None, (node.text, node.tail)):
            check_text(text)
        for raw_name, value in node.attrib.items():
            name = raw_name.rpartition("}")[2].lower()
            if name.startswith("on") or (name == "href" and not value.strip().startswith("#")):
                reject(f"event handler or external link {name!r} on <{tag}>")
            # Gradients and clip paths need url(#id). Every other url() is blocked, as are CSS escapes.
            if "\\" in value or "url(" in re.sub(r"url\(#[\w-]+\)", "", value).lower():
                reject(f"unsafe value in {name!r}")
            check_text(value)
    if root.get("role") != "img" or not root.get("aria-label", "").strip():
        raise ValueError(f'{label} must declare role="img" and a non-empty aria-label')
    if root.get("viewBox") != "0 0 1280 280":
        raise ValueError(f'{label} must declare viewBox="0 0 1280 280"')


def glovebook_glyph(style: str) -> str:
    """Logbook with a brass spine, odometer gauge, and check, in 1024x1024 local space.

    Everything stays inside the central ~70% safe zone (154..870 on both axes).
    """
    g = GLYPHS[style]
    return f"""
    <path d="M 288 154 H 276 A 80 80 0 0 0 196 234 V 790 A 80 80 0 0 0 276 870 H 288 Z" fill="{g["spine"]}"/>
    <path d="M 316 154 H 748 A 80 80 0 0 1 828 234 V 790 A 80 80 0 0 1 748 870 H 316 Z" fill="{g["page"]}"/>
    <path d="M 402 462 A 170 170 0 0 1 742 462" fill="none" stroke="{g["arc"]}" stroke-width="58" stroke-linecap="round"/>
    <path d="M 548 438 L 662 372 L 596 486 Z" fill="{g["needle"]}" stroke="{g["needle"]}" stroke-width="16" stroke-linejoin="round"/>
    <circle cx="572" cy="462" r="42" fill="{g["needle"]}"/>
    <path d="M 466 676 L 544 754 L 684 604" fill="none" stroke="{g["check"]}" stroke-width="66" stroke-linecap="round" stroke-linejoin="round"/>"""


def glovebook_tile(x: float, y: float, size: float, grad_id: str) -> str:
    return (
        f'<rect x="{x:g}" y="{y:g}" width="{size:g}" height="{size:g}" '
        f'rx="{size * 0.24:.2f}" fill="url(#{grad_id})"/>'
        f'<g transform="translate({x:g} {y:g}) scale({size / 1024:.6f})">{glovebook_glyph("light")}</g>'
    )


def dial_ticks(cx: float, cy: float, radius: float, minor: float, major: float) -> str:
    """Odometer tick marks over the upper half circle: 41 ticks, every fifth one longer."""
    lines = []
    for i in range(41):
        angle = math.pi * (1 - i / 40)
        length = major if i % 5 == 0 else minor
        dx, dy = math.cos(angle), -math.sin(angle)
        lines.append(
            f'<line x1="{cx + dx * radius:.1f}" y1="{cy + dy * radius:.1f}" '
            f'x2="{cx + dx * (radius - length):.1f}" y2="{cy + dy * (radius - length):.1f}"/>'
        )
    return "".join(lines)


def dial_motif(p: dict[str, str], cx: float, cy: float, radius: float) -> str:
    """Background gauge: slate ticks, a brass sweep, and a brass needle."""
    sweep = radius * 1.14
    angle = math.radians(42)
    end_x, end_y = cx + sweep * math.cos(angle), cy - sweep * math.sin(angle)
    tip_x, tip_y = cx + radius * 0.74 * math.cos(angle), cy - radius * 0.74 * math.sin(angle)
    return f"""<g fill="none" stroke-linecap="round" opacity="{p["dial_opacity"]}">
      <g stroke="{p["accent"]}" stroke-width="{radius * 0.013:.2f}">{dial_ticks(cx, cy, radius, radius * 0.08, radius * 0.16)}</g>
      <path d="M {cx - sweep:.1f} {cy:.1f} A {sweep:.1f} {sweep:.1f} 0 0 1 {cx + sweep:.1f} {cy:.1f}" stroke="{p["border"]}" stroke-width="{radius * 0.03:.2f}"/>
      <path d="M {cx - sweep:.1f} {cy:.1f} A {sweep:.1f} {sweep:.1f} 0 0 1 {end_x:.1f} {end_y:.1f}" stroke="{p["brass"]}" stroke-width="{radius * 0.03:.2f}"/>
      <line x1="{cx:.1f}" y1="{cy:.1f}" x2="{tip_x:.1f}" y2="{tip_y:.1f}" stroke="{p["brass"]}" stroke-width="{radius * 0.04:.2f}"/>
      <circle cx="{cx:.1f}" cy="{cy:.1f}" r="{radius * 0.085:.1f}" fill="{p["brass"]}"/>
    </g>"""


def build_app_icon_svg(variant: str) -> str:
    t = ICON_THEMES[variant]
    return f"""<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024" width="1024" height="1024" role="img" aria-label="Glovebook app icon ({variant})">
  <defs>
    <linearGradient id="ic-bg" x1="0%" y1="0%" x2="100%" y2="100%">
      <stop offset="0%" stop-color="{t["bg_a"]}"/>
      <stop offset="100%" stop-color="{t["bg_b"]}"/>
    </linearGradient>
    <radialGradient id="ic-ga" cx="26%" cy="18%" r="68%">
      <stop offset="0%" stop-color="{t["glow_a"]}" stop-opacity="{t["glow_a_op"]}"/>
      <stop offset="100%" stop-color="{t["glow_a"]}" stop-opacity="0"/>
    </radialGradient>
    <radialGradient id="ic-gb" cx="80%" cy="86%" r="56%">
      <stop offset="0%" stop-color="{t["glow_b"]}" stop-opacity="{t["glow_b_op"]}"/>
      <stop offset="100%" stop-color="{t["glow_b"]}" stop-opacity="0"/>
    </radialGradient>
  </defs>
  <rect width="1024" height="1024" fill="url(#ic-bg)"/>
  <rect width="1024" height="1024" fill="url(#ic-ga)"/>
  <rect width="1024" height="1024" fill="url(#ic-gb)"/>
  {glovebook_glyph(variant)}
</svg>
"""


def card_defs(p: dict[str, str], prefix: str, clip: str) -> str:
    """Gradients and clip path shared by the banners and the social preview."""
    return f"""<defs>
    <clipPath id="{prefix}-clip">{clip}</clipPath>
    <linearGradient id="{prefix}-bg" x1="0%" y1="0%" x2="100%" y2="100%">
      <stop offset="0%" stop-color="{p["bg_a"]}"/>
      <stop offset="100%" stop-color="{p["bg_b"]}"/>
    </linearGradient>
    <linearGradient id="{prefix}-tile" x1="0%" y1="0%" x2="100%" y2="100%">
      <stop offset="0%" stop-color="{NAVY_A}"/>
      <stop offset="100%" stop-color="{NAVY_B}"/>
    </linearGradient>
    <radialGradient id="{prefix}-halo" cx="84%" cy="22%" r="46%">
      <stop offset="0%" stop-color="{p["halo"]}" stop-opacity="{p["halo_opacity"]}"/>
      <stop offset="100%" stop-color="{p["halo"]}" stop-opacity="0"/>
    </radialGradient>
    <radialGradient id="{prefix}-pine" cx="92%" cy="96%" r="44%">
      <stop offset="0%" stop-color="{p["pine"]}" stop-opacity="0.13"/>
      <stop offset="100%" stop-color="{p["pine"]}" stop-opacity="0"/>
    </radialGradient>
  </defs>"""


def build_repo_banner_svg(mode: str) -> str:
    p = PALETTES[mode]
    pre = f"rb-{mode}"
    subtitle = html.escape(BANNER_SUBTITLE)
    card = 'x="12" y="12" width="1256" height="256" rx="22"'
    return f"""<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1280 280" width="1280" height="280" role="img" aria-label="Glovebook — {subtitle}">
  {card_defs(p, pre, f"<rect {card}/>")}
  <rect width="1280" height="280" fill="{p["frame"]}"/>
  <g clip-path="url(#{pre}-clip)">
    <rect {card} fill="url(#{pre}-bg)"/>
    <rect {card} fill="url(#{pre}-halo)"/>
    <rect {card} fill="url(#{pre}-pine)"/>
    {dial_motif(p, 1064, 218, 142)}
  </g>
  <rect {card} fill="none" stroke="{p["border"]}" stroke-width="1.2"/>

  {glovebook_tile(64, 52, 92, f"{pre}-tile")}
  <text x="180" y="102" font-family="{SERIF}" font-size="56" font-weight="700" fill="{p["ink"]}" letter-spacing="-1.2">Glovebook</text>
  <text x="182" y="138" font-family="{BODY}" font-size="21" font-weight="500" fill="{p["accent"]}">{subtitle}</text>

  <line x1="64" y1="176" x2="820" y2="176" stroke="{p["border"]}" stroke-width="1"/>
  <text x="64" y="218" font-family="{BODY}" font-size="16" font-weight="600" fill="{p["ink"]}">{html.escape(BANNER_META)}</text>
</svg>
"""


def build_social_preview_svg() -> str:
    p = PALETTES["light"]
    card = 'x="64" y="64" width="1152" height="512" rx="28"'
    return f"""<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1280 640" width="1280" height="640" role="img" aria-label="Glovebook — Offline car maintenance and fuel log. $0.99 once, zero ads, no GPS, AGPL-3.0.">
  {card_defs(p, "sp", f"<rect {card}/>")}
  <rect width="1280" height="640" fill="url(#sp-bg)"/>
  <rect width="1280" height="640" fill="url(#sp-halo)"/>
  <rect width="1280" height="640" fill="url(#sp-pine)"/>
  <g clip-path="url(#sp-clip)">
    {dial_motif(p, 980, 430, 176)}
  </g>
  <rect {card} fill="none" stroke="{p["border"]}" stroke-width="1.5"/>

  {glovebook_tile(112, 118, 100, "sp-tile")}
  <text x="112" y="318" font-family="{SERIF}" font-size="92" font-weight="700" fill="{p["ink"]}" letter-spacing="-2.2">Glovebook</text>
  <text x="114" y="382" font-family="{BODY}" font-size="33" font-weight="500" fill="{p["accent"]}">Offline car maintenance &amp; fuel log.</text>
  <text x="114" y="432" font-family="{BODY}" font-size="25" fill="{p["muted"]}">$0.99 once · Zero ads · No GPS · AGPL-3.0</text>

  <line x1="114" y1="482" x2="740" y2="482" stroke="{p["border"]}" stroke-width="1.4"/>
  <text x="114" y="528" font-family="{SANS}" font-size="23" font-weight="600" fill="{p["pine"]}">nilnag.github.io/glovebook</text>
</svg>
"""


def build_universal_header_svg() -> str:
    """Full-bleed 16:9 editorial key art (5244x2950, zero text/UI/borders).

    A gauge rises like the sun behind alpine ridges, with the logbook in front.
    """
    return f"""<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 5244 2950" width="5244" height="2950" role="img" aria-label="Glovebook editorial key art">
  <defs>
    <linearGradient id="uh-sky" x1="0%" y1="0%" x2="0%" y2="100%">
      <stop offset="0%" stop-color="{NIGHT_A}"/>
      <stop offset="45%" stop-color="{NAVY_B}"/>
      <stop offset="100%" stop-color="#2a4d68"/>
    </linearGradient>
    <radialGradient id="uh-sun" gradientUnits="userSpaceOnUse" cx="2622" cy="2060" r="2100">
      <stop offset="0%" stop-color="{BRASS_BRIGHT}" stop-opacity="0.46"/>
      <stop offset="50%" stop-color="{BRASS_BRIGHT}" stop-opacity="0.13"/>
      <stop offset="100%" stop-color="{BRASS_BRIGHT}" stop-opacity="0"/>
    </radialGradient>
    <linearGradient id="uh-far" x1="0%" y1="0%" x2="0%" y2="100%">
      <stop offset="0%" stop-color="#2f5673"/>
      <stop offset="100%" stop-color="{NAVY_A}"/>
    </linearGradient>
    <linearGradient id="uh-mid" x1="0%" y1="0%" x2="0%" y2="100%">
      <stop offset="0%" stop-color="#23604a"/>
      <stop offset="100%" stop-color="#163d2f"/>
    </linearGradient>
    <linearGradient id="uh-near" x1="0%" y1="0%" x2="0%" y2="100%">
      <stop offset="0%" stop-color="#143328"/>
      <stop offset="100%" stop-color="{NIGHT_A}"/>
    </linearGradient>
    <radialGradient id="uh-shade" cx="50%" cy="50%" r="50%">
      <stop offset="0%" stop-color="#05090d" stop-opacity="0.62"/>
      <stop offset="62%" stop-color="#05090d" stop-opacity="0.34"/>
      <stop offset="100%" stop-color="#05090d" stop-opacity="0"/>
    </radialGradient>
  </defs>
  <rect width="5244" height="2950" fill="url(#uh-sky)"/>
  <rect width="5244" height="2950" fill="url(#uh-sun)"/>

  <g fill="none" stroke-linecap="round">
    <g stroke="{SLATE}" stroke-opacity="0.62" stroke-width="16">{dial_ticks(2622, 2060, 1560, 96, 190)}</g>
    <path d="M 852 2060 A 1770 1770 0 0 1 4392 2060" stroke="{SLATE}" stroke-opacity="0.22" stroke-width="44"/>
    <path d="M 852 2060 A 1770 1770 0 0 1 3937 876" stroke="{BRASS_BRIGHT}" stroke-opacity="0.92" stroke-width="44"/>
  </g>

  <path d="M 0 1960 L 420 1640 L 700 1850 L 1130 1430 L 1500 1790 L 1840 1600 L 2300 1930 L 2760 1680 L 3180 1900 L 3620 1500 L 3980 1810 L 4430 1390 L 4830 1760 L 5244 1540 V 2950 H 0 Z" fill="url(#uh-far)"/>
  <path d="M 0 2240 L 520 1990 L 960 2210 L 1480 1960 L 2010 2230 L 2622 2060 L 3260 2250 L 3800 1980 L 4290 2200 L 4760 1950 L 5244 2160 V 2950 H 0 Z" fill="url(#uh-mid)"/>
  <path d="M 0 2560 L 740 2360 L 1500 2540 L 2622 2400 L 3760 2550 L 4520 2350 L 5244 2520 V 2950 H 0 Z" fill="url(#uh-near)"/>

  <ellipse cx="2622" cy="2110" rx="820" ry="120" fill="url(#uh-shade)"/>
  <g transform="translate(1732 585) scale(1.738)">{glovebook_glyph("light")}</g>
</svg>
"""


def build_framed_screenshot_html(
    device: str,
    headline: str,
    subhead: str,
    b64_png: str,
    logical_w: int,
    logical_h: int,
) -> str:
    h_esc = html.escape(headline)
    # Break lines between "·" phrases, not inside them, whenever a phrase fits on one line.
    s_esc = " ".join(f"<span>{part}</span>" for part in html.escape(subhead).replace(" · ", " ·\n").split("\n"))
    if device == "iphone":
        pad_top, pad_x, pad_bot = 48, 36, 34
        h_size, s_size, gap = 42, 19, 10
        bezel_pad, bezel_r, screen_r = 12, 54, 44
        frame_w, frame_h = 440, 954
    else:
        pad_top, pad_x, pad_bot = 64, 60, 44
        h_size, s_size, gap = 54, 24, 14
        bezel_pad, bezel_r, screen_r = 16, 40, 26
        frame_w, frame_h = 816, 1088
    return f"""<!DOCTYPE html>
<html><head><meta charset="utf-8"><style>
*{{box-sizing:border-box;}}
html,body{{margin:0;padding:0;width:{logical_w}px;height:{logical_h}px;overflow:hidden;
  background:
    radial-gradient(ellipse 85% 45% at 20% 8%, rgba(120,169,204,0.22), transparent 70%),
    radial-gradient(ellipse 75% 45% at 84% 90%, rgba(227,168,87,0.16), transparent 70%),
    linear-gradient(155deg, {NAVY_B} 0%, {NAVY_A} 100%);
  font-family:{SANS};color:#ffffff;}}
.stage{{width:100%;height:100%;display:flex;flex-direction:column;align-items:center;
  justify-content:space-between;gap:24px;padding:{pad_top}px {pad_x}px {pad_bot}px;}}
.copy{{text-align:center;max-width:94%;}}
h1{{margin:0 0 {gap}px;font-size:{h_size}px;line-height:1.08;font-weight:750;
  letter-spacing:-0.025em;color:#ffffff;text-wrap:balance;}}
p{{margin:0;font-family:{BODY};font-size:{s_size}px;line-height:1.35;font-weight:500;
  color:#bcd5e6;text-wrap:balance;}}
p span{{display:inline-block;}}
.bezel{{flex:none;width:{frame_w + bezel_pad * 2}px;height:{frame_h + bezel_pad * 2}px;
  padding:{bezel_pad}px;border-radius:{bezel_r}px;
  background:linear-gradient(160deg, #27323c 0%, #0d1217 48%, #1c2630 100%);
  box-shadow:0 0 0 1px rgba(255,255,255,0.24), 0 28px 64px rgba(5,12,18,0.58),
             inset 0 0 0 1px rgba(255,255,255,0.08);}}
.screen{{width:{frame_w}px;height:{frame_h}px;border-radius:{screen_r}px;overflow:hidden;
  background:#0b1015;}}
.screen img{{width:100%;height:100%;object-fit:contain;display:block;}}
</style></head><body>
<div class="stage">
  <div class="copy"><h1>{h_esc}</h1><p>{s_esc}</p></div>
  <div class="bezel"><div class="screen"><img src="data:image/png;base64,{b64_png}" alt=""/></div></div>
</div>
</body></html>"""


PNG_SIG = b"\x89PNG\r\n\x1a\n"
FORBIDDEN_PNG_CHUNKS = frozenset({b"tRNS", b"tEXt", b"zTXt", b"iTXt", b"eXIf", b"tIME"})


def ensure_srgb_png_chunk(png_path: Path) -> None:
    """Validate opaque RGB/gray PNG with no metadata/alpha chunks and ensure an sRGB chunk."""
    raw = png_path.read_bytes()
    if not raw.startswith(PNG_SIG):
        raise SystemExit(f"Invalid PNG signature in {png_path}")
    pos = len(PNG_SIG)
    chunks: list[tuple[bytes, bytes, bytes]] = []
    has_srgb = False
    while pos < len(raw):
        if pos + 8 > len(raw):
            raise SystemExit(f"Truncated PNG chunk header in {png_path}")
        length, ctype = struct.unpack(">I4s", raw[pos : pos + 8])
        end = pos + 8 + length + 4
        if end > len(raw):
            raise SystemExit(f"Truncated PNG chunk {ctype!r} in {png_path}")
        data = raw[pos + 8 : pos + 8 + length]
        full = raw[pos:end]
        pos = end
        if ctype in FORBIDDEN_PNG_CHUNKS:
            raise SystemExit(f"Forbidden PNG chunk {ctype!r} present in {png_path}")
        if ctype == b"IHDR":
            if length != 13 or data[9] not in (0, 2):
                raise SystemExit(f"Non-opaque or invalid IHDR in {png_path}")
        elif ctype == b"sRGB":
            has_srgb = True
        chunks.append((ctype, data, full))
    if not chunks or chunks[0][0] != b"IHDR" or chunks[-1][0] != b"IEND":
        raise SystemExit(f"Invalid IHDR/IEND framing in {png_path}")
    if has_srgb:
        return
    srgb_payload = b"\x00"  # Perceptual rendering intent
    srgb_crc = zlib.crc32(b"sRGB" + srgb_payload) & 0xFFFFFFFF  # 0xAECE1CE9
    srgb_chunk = struct.pack(">I4s", 1, b"sRGB") + srgb_payload + struct.pack(">I", srgb_crc)
    rebuilt = PNG_SIG + chunks[0][2] + srgb_chunk + b"".join(c[2] for c in chunks[1:])
    png_path.write_bytes(rebuilt)


def export_opaque_png(
    magick: str, src: Path, out: Path, width: int, height: int, bg_hex: str, *extra: str
) -> None:
    """Flatten, resize, and write an opaque sRGB PNG with no metadata chunks."""
    subprocess.run(
        [
            magick,
            str(src),
            "-background",
            bg_hex,
            "-alpha",
            "remove",
            "-alpha",
            "off",
            "-colorspace",
            "sRGB",
            *extra,
            "-resize",
            f"{width}x{height}!",
            "-define",
            "png:exclude-chunk=date,time,tEXt,zTXt,iTXt,eXIf,pHYs,bKGD,tIME,gAMA,cHRM",
            "-define",
            "png:include-chunk=sRGB",
            f"PNG24:{out}",
        ],
        check=True,
    )
    ensure_srgb_png_chunk(out)


def render_html_to_opaque_png(
    browser: str,
    magick: str,
    html_content: str,
    png_out: Path,
    width: int,
    height: int,
    bg_hex: str,
    scale: int = 1,
) -> None:
    png_out.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as td:
        html_path = Path(td) / "render.html"
        raw_png = Path(td) / "raw.png"
        html_path.write_text(html_content, encoding="utf-8")
        subprocess.run(
            [
                browser,
                "--headless=new",
                "--disable-gpu",
                "--no-sandbox",
                "--hide-scrollbars",
                f"--force-device-scale-factor={scale}",
                f"--window-size={width // scale},{height // scale}",
                f"--screenshot={raw_png}",
                f"file://{html_path}",
            ],
            check=True,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
        if not raw_png.is_file():
            raise SystemExit(f"Browser produced no capture for {png_out}")
        export_opaque_png(magick, raw_png, png_out, width, height, bg_hex)


def render_svg_to_opaque_png(
    browser: str,
    magick: str,
    svg_content: str,
    png_out: Path,
    width: int,
    height: int,
    bg_hex: str,
    scale: int = 1,
) -> None:
    size = f"width:{width // scale}px;height:{height // scale}px;"
    doc = (
        f'<!DOCTYPE html><html><head><meta charset="utf-8"><style>'
        f"html,body{{margin:0;padding:0;{size}overflow:hidden;background:{bg_hex};}}"
        f"svg{{display:block;{size}}}"
        f"</style></head><body>{svg_content}</body></html>"
    )
    render_html_to_opaque_png(browser, magick, doc, png_out, width, height, bg_hex, scale=scale)


def generate_brand_art(browser: str, magick: str, root: Path) -> None:
    icon_dir = root / "Assets.xcassets" / "AppIcon.appiconset"
    art_dir = root / "docs" / "art"
    shots_dir = root / "docs" / "screenshots"
    site_dir = root / "site"
    preview_dir = root / ".previews"  # Gitignored
    for d in (icon_dir, art_dir, shots_dir, site_dir, preview_dir):
        d.mkdir(parents=True, exist_ok=True)

    for variant in ("light", "dark", "tinted"):
        out = icon_dir / f"icon-{variant}-1024.png"
        render_svg_to_opaque_png(
            browser, magick, build_app_icon_svg(variant), out, 1024, 1024, ICON_THEMES[variant]["bg_a"]
        )
        print(f"Generated {out.relative_to(root)} (1024x1024)")

    for size in MAC_ICON_SIZES:
        out = icon_dir / f"icon-mac-{size}.png"
        export_opaque_png(magick, icon_dir / "icon-light-1024.png", out, size, size, NAVY_A, "-filter", "Lanczos")
        print(f"Generated {out.relative_to(root)} ({size}x{size})")

    site_icon = site_dir / "icon.png"
    render_svg_to_opaque_png(
        browser, magick, build_app_icon_svg("light"), site_icon, 512, 512, NAVY_A
    )
    print(f"Generated {site_icon.relative_to(root)} (512x512)")

    for mode in ("light", "dark"):
        svg = build_repo_banner_svg(mode)
        svg_path = art_dir / f"repo-banner-{mode}.svg"
        verify_github_svg_csp(svg, svg_path.name)
        svg_path.write_text(svg, encoding="utf-8")
        prev_path = preview_dir / f"repo-banner-{mode}.png"
        render_svg_to_opaque_png(browser, magick, svg, prev_path, 1280, 280, PALETTES[mode]["frame"])
        print(f"Generated {svg_path.relative_to(root)} + {prev_path.relative_to(root)}")

    social_out = art_dir / "social-preview-glovebook.png"
    render_svg_to_opaque_png(
        browser, magick, build_social_preview_svg(), social_out, 1280, 640, PALETTES["light"]["bg_a"]
    )
    og_out = site_dir / "og-image.png"
    shutil.copyfile(social_out, og_out)
    print(f"Generated {social_out.relative_to(root)} + {og_out.relative_to(root)} (1280x640)")

    uh_out = shots_dir / "universal-header-16x9.png"
    render_svg_to_opaque_png(
        browser, magick, build_universal_header_svg(), uh_out, 5244, 2950, NAVY_B, scale=2
    )
    print(f"Generated {uh_out.relative_to(root)} (5244x2950)")


def load_raw_captures(raw_dir: Path, magick: str | None = None) -> dict[str, str]:
    """Read every required raw capture as base64, or exit before any output is written."""
    if not raw_dir.is_dir():
        raise SystemExit(f"Raw screenshot directory does not exist: {raw_dir}")
    names = [f"{device}-{slide[1]}.png" for slide in SCREENSHOT_SLIDES for device in ("iphone", "ipad")]
    missing = [name for name in names if not (raw_dir / name).is_file()]
    if missing:
        raise SystemExit(f"Missing required raw screenshot(s) in {raw_dir}: {', '.join(missing)}")
    magick = magick or find_magick()
    captures: dict[str, str] = {}
    for name in names:
        data = (raw_dir / name).read_bytes()
        if not data.startswith(PNG_SIG):
            raise SystemExit(f"Raw screenshot is not a PNG: {raw_dir / name}")
        # The png: prefix and -regard-warnings make ImageMagick decode the pixels and fail on damaged data.
        cmd = [magick, "identify", "-regard-warnings", "-format", "%w %h", f"png:{raw_dir / name}"]
        probe = subprocess.run(cmd, capture_output=True, text=True)
        if probe.returncode != 0 or not re.fullmatch(r"[1-9]\d* [1-9]\d*", probe.stdout.strip()):
            raise SystemExit(f"Raw screenshot does not decode: {raw_dir / name} {probe.stderr.strip()}")
        captures[name] = base64.b64encode(data).decode("ascii")
    return captures


def frame_screenshots(browser: str, magick: str, raw_dir: Path, root: Path) -> None:
    captures = load_raw_captures(raw_dir, magick)
    shots_dir = root / "docs" / "screenshots"
    web_dir = root / "site" / "screenshots"
    shots_dir.mkdir(parents=True, exist_ok=True)
    web_dir.mkdir(parents=True, exist_ok=True)

    for idx, raw_screen, slug, headline, subhead in SCREENSHOT_SLIDES:
        iphone_html = build_framed_screenshot_html(
            "iphone", headline, subhead, captures[f"iphone-{raw_screen}.png"], 603, 1311
        )
        iphone_out = shots_dir / f"iphone-medium-{idx}-{slug}.png"
        render_html_to_opaque_png(browser, magick, iphone_html, iphone_out, 1206, 2622, NAVY_B, scale=2)
        web_out = web_dir / f"{idx}-{slug}.png"
        export_opaque_png(magick, iphone_out, web_out, 603, 1311, NAVY_B, "-filter", "Lanczos")
        print(f"Framed {iphone_out.relative_to(root)} (1206x2622) + {web_out.relative_to(root)} (603x1311)")

        ipad_html = build_framed_screenshot_html(
            "ipad", headline, subhead, captures[f"ipad-{raw_screen}.png"], 1032, 1376
        )
        ipad_out = shots_dir / f"ipad-13-{idx}-{slug}.png"
        render_html_to_opaque_png(browser, magick, ipad_html, ipad_out, 2064, 2752, NAVY_B, scale=2)
        print(f"Framed {ipad_out.relative_to(root)} (2064x2752)")


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Generate deterministic Glovebook icons, banners, key art, and framed screenshots."
    )
    parser.add_argument(
        "--frame-screenshots",
        type=Path,
        default=None,
        metavar="RAW_DIR",
        help="Directory containing raw iphone-{pump,binder,trust,trends,glovebox}.png and ipad-*.png captures.",
    )
    parser.add_argument(
        "--out-root",
        type=Path,
        default=REPO_ROOT,
        help=argparse.SUPPRESS,
    )
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> None:
    args = parse_args(argv)
    browser = find_browser()
    magick = find_magick()
    root = args.out_root.resolve()

    if args.frame_screenshots is not None:
        frame_screenshots(browser, magick, args.frame_screenshots.resolve(), root)
    else:
        generate_brand_art(browser, magick, root)


if __name__ == "__main__":
    main(sys.argv[1:])

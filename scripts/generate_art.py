#!/usr/bin/env python3
"""
Deterministic brand artwork, app icons, banners, universal header, and
App Store screenshot framing generator for Glovebook (nilnag/glovebook).

Visual system: Nil Nag Take C — Dual-Firing Clay (Sun-Baked Buff Slip &
Smoke-Fired Blackware) paired with Glovebook's Deep Onyina Jade stitched-spine
logbook cover and recessed semicircular odometer dial emblem.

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

# Take C Dual-Firing Clay + Onyina Jade tokens.
BUFF_GROUND = "#F3EAE0"
BUFF_SLAB = "#E8DDD0"
BUFF_WELL = "#DDD0C0"
BUFF_BORDER = "#CBBBA8"
BUFF_TILE_A, BUFF_TILE_B = "#F5ECE1", "#E6D9C8"
CHARRED_INK = "#1B1512"
ROASTED_UMBER = "#544840"

BLACKWARE_GROUND = "#171412"
BLACKWARE_SLAB = "#221D19"
BLACKWARE_WELL = "#110E0D"
BLACKWARE_BORDER = "#2E2722"
BLACKWARE_TILE_A, BLACKWARE_TILE_B = "#211C18", "#14110F"
KAOLIN_CHALK = "#F4EFE8"
BURNISHED_ASH = "#B5AAA0"

JADE_LIGHT, JADE_DARK = "#0D5E43", "#53CFA0"
TERRACOTTA_LIGHT, TERRACOTTA_DARK = "#8C3B08", "#E89B54"
GOLD_LIGHT, GOLD_DARK = "#754300", "#F0BC54"

PALETTES = {
    "light": {
        "frame": BUFF_GROUND,
        "bg_a": BUFF_SLAB,
        "bg_b": "#E2D5C5",
        "well": BUFF_WELL,
        "border": BUFF_BORDER,
        "ink": CHARRED_INK,
        "muted": ROASTED_UMBER,
        "accent": JADE_LIGHT,
        "terracotta": TERRACOTTA_LIGHT,
        "gold": GOLD_LIGHT,
        "halo": TERRACOTTA_LIGHT,
        "halo_opacity": "0.08",
        "jade_opacity": "0.10",
        "dial_opacity": "0.46",
        "tile_a": BUFF_TILE_A,
        "tile_b": BUFF_TILE_B,
        "tile_border": BUFF_BORDER,
        "glyph_style": "light",
    },
    "dark": {
        "frame": BLACKWARE_GROUND,
        "bg_a": BLACKWARE_SLAB,
        "bg_b": "#1B1714",
        "well": BLACKWARE_WELL,
        "border": BLACKWARE_BORDER,
        "ink": KAOLIN_CHALK,
        "muted": BURNISHED_ASH,
        "accent": JADE_DARK,
        "terracotta": TERRACOTTA_DARK,
        "gold": GOLD_DARK,
        "halo": TERRACOTTA_DARK,
        "halo_opacity": "0.09",
        "jade_opacity": "0.11",
        "dial_opacity": "0.52",
        "tile_a": BLACKWARE_TILE_A,
        "tile_b": BLACKWARE_TILE_B,
        "tile_border": BLACKWARE_BORDER,
        "glyph_style": "dark",
    },
}

# Colors of the stitched-spine Onyina Jade logbook and recessed odometer dial emblem.
# Strictly a bound logbook and dial — never a wearable glove, cartoon car, or GPS pin.
GLYPHS = {
    "light": {
        "shadow": "#3A281A",
        "shadow_op": "0.18",
        "cover_a": "#147252",
        "cover_b": "#0A4E37",
        "cover_bevel": "#2B916D",
        "spine": "#084732",
        "groove_dark": "#052E20",
        "groove_light": "#248260",
        "stitch_slot": "#063626",
        "stitch_thread": "#EFE5D8",
        "dial_well": BUFF_WELL,
        "dial_rim_dark": "#B39E88",
        "dial_rim_light": "#FFFDF9",
        "arc_track": "#B7A693",
        "arc_active": JADE_LIGHT,
        "needle": TERRACOTTA_LIGHT,
        "drum_bg": CHARRED_INK,
        "drum_div": ROASTED_UMBER,
        "drum_bar": "#EFE5D8",
    },
    "dark": {
        "shadow": "#070504",
        "shadow_op": "0.58",
        "cover_a": "#1E7857",
        "cover_b": "#0F4D37",
        "cover_bevel": "#53CFA0",
        "spine": "#0C422F",
        "groove_dark": "#06261B",
        "groove_light": "#369E77",
        "stitch_slot": "#072B1F",
        "stitch_thread": "#E89B54",
        "dial_well": BLACKWARE_WELL,
        "dial_rim_dark": "#070504",
        "dial_rim_light": "#3A312B",
        "arc_track": "#2E2722",
        "arc_active": JADE_DARK,
        "needle": "#F09A4F",
        "drum_bg": "#221D19",
        "drum_div": "#3D342D",
        "drum_bar": KAOLIN_CHALK,
    },
    "tinted": {
        "shadow": "#000000",
        "shadow_op": "0.50",
        "cover_a": "#DEDEDE",
        "cover_b": "#B5B5B5",
        "cover_bevel": "#FFFFFF",
        "spine": "#949494",
        "groove_dark": "#5A5A5A",
        "groove_light": "#EFEFEF",
        "stitch_slot": "#4A4A4A",
        "stitch_thread": "#FFFFFF",
        "dial_well": "#222222",
        "dial_rim_dark": "#101010",
        "dial_rim_light": "#ECECEC",
        "arc_track": "#5C5C5C",
        "arc_active": "#CFCFCF",
        "needle": "#FFFFFF",
        "drum_bg": "#141414",
        "drum_div": "#4A4A4A",
        "drum_bar": "#FFFFFF",
    },
}

ICON_THEMES = {
    "light": {
        "bg_flat": "#EFE5D8",
        "bg_a": BUFF_TILE_A,
        "bg_b": BUFF_TILE_B,
        "glow_a": "#FFFDF9",
        "glow_a_op": "0.52",
        "glow_b": TERRACOTTA_LIGHT,
        "glow_b_op": "0.06",
    },
    "dark": {
        "bg_flat": BLACKWARE_GROUND,
        "bg_a": BLACKWARE_TILE_A,
        "bg_b": BLACKWARE_TILE_B,
        "glow_a": KAOLIN_CHALK,
        "glow_a_op": "0.07",
        "glow_b": JADE_DARK,
        "glow_b_op": "0.07",
    },
    "tinted": {
        "bg_flat": "#141414",
        "bg_a": "#1E1E1E",
        "bg_b": "#101010",
        "glow_a": "#FFFFFF",
        "glow_a_op": "0.06",
        "glow_b": "#BDBDBD",
        "glow_b_op": "0.04",
    },
}

# Pixel sizes behind the ten "mac" slots in AppIcon.appiconset/Contents.json.
MAC_ICON_SIZES = (16, 32, 64, 128, 256, 512, 1024)

BANNER_SUBTITLE = "Private iPhone & iPad car maintenance and fuel log. Zero ads. No GPS."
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


def _cover_path(x0: float, y0: float, x1: float, y1: float, rx_left: float, rx_right: float) -> str:
    """Rounded logbook cover silhouette with tighter spine corners on the left and broader fore-edge corners on the right."""
    return (
        f"M {x0 + rx_left:g} {y0:g} "
        f"H {x1 - rx_right:g} "
        f"A {rx_right:g} {rx_right:g} 0 0 1 {x1:g} {y0 + rx_right:g} "
        f"V {y1 - rx_right:g} "
        f"A {rx_right:g} {rx_right:g} 0 0 1 {x1 - rx_right:g} {y1:g} "
        f"H {x0 + rx_left:g} "
        f"A {rx_left:g} {rx_left:g} 0 0 1 {x0:g} {y1 - rx_left:g} "
        f"V {y0 + rx_left:g} "
        f"A {rx_left:g} {rx_left:g} 0 0 1 {x0 + rx_left:g} {y0:g} Z"
    )


def _spine_path(x0: float, y0: float, x_spine: float, y1: float, rx_left: float) -> str:
    """Left stitched spine band inside the logbook cover."""
    return (
        f"M {x0 + rx_left:g} {y0:g} "
        f"H {x_spine:g} "
        f"V {y1:g} "
        f"H {x0 + rx_left:g} "
        f"A {rx_left:g} {rx_left:g} 0 0 1 {x0:g} {y1 - rx_left:g} "
        f"V {y0 + rx_left:g} "
        f"A {rx_left:g} {rx_left:g} 0 0 1 {x0 + rx_left:g} {y0:g} Z"
    )


def glovebook_glyph_defs(style: str, prefix: str) -> str:
    g = GLYPHS[style]
    return f"""<linearGradient id="{prefix}-cov" x1="0%" y1="0%" x2="100%" y2="100%">
      <stop offset="0%" stop-color="{g["cover_a"]}"/>
      <stop offset="100%" stop-color="{g["cover_b"]}"/>
    </linearGradient>"""


def glovebook_glyph(style: str, prefix: str) -> str:
    """Deep Onyina Jade stitched-spine glovebox logbook cover + recessed semicircular odometer dial emblem.

    1024x1024 local space; all geometry stays inside the centered 736x736 safe zone (176..848).
    """
    g = GLYPHS[style]
    cover_d = _cover_path(244, 176, 796, 848, 44, 84)
    shadow_d = _cover_path(254, 192, 806, 864, 44, 84)
    spine_d = _spine_path(244, 176, 318, 848, 44)

    stitches = []
    for cy in (320, 512, 704):
        stitches.append(
            f'<rect x="256" y="{cy - 10}" width="48" height="20" rx="10" fill="{g["stitch_slot"]}"/>'
            f'<rect x="261" y="{cy - 5}" width="38" height="10" rx="5" fill="{g["stitch_thread"]}"/>'
        )
    stitches_svg = "".join(stitches)

    # Recessed odometer dial at (558, 496), radius 150.
    cx, cy = 558.0, 496.0
    arc_cy = 504.0
    arc_r = 98.0
    needle_deg = math.radians(48.0)
    sweep_x = cx + arc_r * math.cos(needle_deg)
    sweep_y = arc_cy - arc_r * math.sin(needle_deg)
    tip_x = cx + (arc_r - 12.0) * math.cos(needle_deg)
    tip_y = arc_cy - (arc_r - 12.0) * math.sin(needle_deg)

    return f"""
    <path d="{shadow_d}" fill="{g["shadow"]}" fill-opacity="{g["shadow_op"]}"/>
    <path d="{cover_d}" fill="url(#{prefix}-cov)"/>
    <path d="{spine_d}" fill="{g["spine"]}"/>
    <path d="{cover_d}" fill="none" stroke="{g["cover_bevel"]}" stroke-opacity="0.55" stroke-width="4"/>
    <line x1="318" y1="180" x2="318" y2="844" stroke="{g["groove_dark"]}" stroke-width="6"/>
    <line x1="323" y1="180" x2="323" y2="844" stroke="{g["groove_light"]}" stroke-opacity="0.55" stroke-width="2.5"/>
    {stitches_svg}

    <circle cx="{cx - 2:g}" cy="{cy - 2:g}" r="150" fill="{g["dial_rim_dark"]}"/>
    <circle cx="{cx + 2:g}" cy="{cy + 2:g}" r="150" fill="{g["dial_rim_light"]}" fill-opacity="0.48"/>
    <circle cx="{cx:g}" cy="{cy:g}" r="146" fill="{g["dial_well"]}"/>

    <path d="M {cx - arc_r:.1f} {arc_cy:.1f} A {arc_r:.1f} {arc_r:.1f} 0 0 1 {cx + arc_r:.1f} {arc_cy:.1f}"
          fill="none" stroke="{g["arc_track"]}" stroke-width="26" stroke-linecap="round"/>
    <path d="M {cx - arc_r:.1f} {arc_cy:.1f} A {arc_r:.1f} {arc_r:.1f} 0 0 1 {sweep_x:.1f} {sweep_y:.1f}"
          fill="none" stroke="{g["arc_active"]}" stroke-width="26" stroke-linecap="round"/>
    <line x1="{cx:.1f}" y1="{arc_cy:.1f}" x2="{tip_x:.1f}" y2="{tip_y:.1f}"
          stroke="{g["needle"]}" stroke-width="20" stroke-linecap="round"/>
    <circle cx="{cx:.1f}" cy="{arc_cy:.1f}" r="22" fill="{g["needle"]}"/>

    <rect x="464" y="546" width="188" height="54" rx="12" fill="{g["drum_bg"]}"/>
    <line x1="527" y1="550" x2="527" y2="596" stroke="{g["drum_div"]}" stroke-width="4"/>
    <line x1="589" y1="550" x2="589" y2="596" stroke="{g["drum_div"]}" stroke-width="4"/>
    <rect x="480" y="567" width="32" height="12" rx="5" fill="{g["drum_bar"]}"/>
    <rect x="542" y="567" width="32" height="12" rx="5" fill="{g["drum_bar"]}"/>
    <rect x="604" y="567" width="32" height="12" rx="5" fill="{g["needle"]}"/>"""


def glovebook_tile(x: float, y: float, size: float, tile_grad_id: str, border: str, style: str, glyph_prefix: str) -> str:
    return (
        f'<rect x="{x:g}" y="{y:g}" width="{size:g}" height="{size:g}" '
        f'rx="{size * 0.23:.2f}" fill="url(#{tile_grad_id})" stroke="{border}" stroke-width="1.4"/>'
        f'<g transform="translate({x:g} {y:g}) scale({size / 1024:.6f})">{glovebook_glyph(style, glyph_prefix)}</g>'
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
    """Blind-embossed Take C clay gauge motif: jade ticks, terracotta sweep, and terracotta needle."""
    sweep = radius * 1.14
    angle = math.radians(46)
    end_x, end_y = cx + sweep * math.cos(angle), cy - sweep * math.sin(angle)
    tip_x, tip_y = cx + radius * 0.74 * math.cos(angle), cy - radius * 0.74 * math.sin(angle)
    return f"""<g fill="none" stroke-linecap="round" opacity="{p["dial_opacity"]}">
      <g stroke="{p["accent"]}" stroke-width="{radius * 0.013:.2f}">{dial_ticks(cx, cy, radius, radius * 0.08, radius * 0.16)}</g>
      <path d="M {cx - sweep:.1f} {cy:.1f} A {sweep:.1f} {sweep:.1f} 0 0 1 {cx + sweep:.1f} {cy:.1f}" stroke="{p["border"]}" stroke-width="{radius * 0.03:.2f}"/>
      <path d="M {cx - sweep:.1f} {cy:.1f} A {sweep:.1f} {sweep:.1f} 0 0 1 {end_x:.1f} {end_y:.1f}" stroke="{p["terracotta"]}" stroke-width="{radius * 0.03:.2f}"/>
      <line x1="{cx:.1f}" y1="{cy:.1f}" x2="{tip_x:.1f}" y2="{tip_y:.1f}" stroke="{p["terracotta"]}" stroke-width="{radius * 0.04:.2f}"/>
      <circle cx="{cx:.1f}" cy="{cy:.1f}" r="{radius * 0.085:.1f}" fill="{p["terracotta"]}"/>
    </g>"""


def build_app_icon_svg(variant: str) -> str:
    t = ICON_THEMES[variant]
    prefix = f"ic-{variant}"
    return f"""<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024" width="1024" height="1024" role="img" aria-label="Glovebook app icon ({variant})">
  <defs>
    <linearGradient id="ic-bg" x1="0%" y1="0%" x2="100%" y2="100%">
      <stop offset="0%" stop-color="{t["bg_a"]}"/>
      <stop offset="100%" stop-color="{t["bg_b"]}"/>
    </linearGradient>
    <radialGradient id="ic-ga" cx="22%" cy="16%" r="68%">
      <stop offset="0%" stop-color="{t["glow_a"]}" stop-opacity="{t["glow_a_op"]}"/>
      <stop offset="100%" stop-color="{t["glow_a"]}" stop-opacity="0"/>
    </radialGradient>
    <radialGradient id="ic-gb" cx="82%" cy="88%" r="56%">
      <stop offset="0%" stop-color="{t["glow_b"]}" stop-opacity="{t["glow_b_op"]}"/>
      <stop offset="100%" stop-color="{t["glow_b"]}" stop-opacity="0"/>
    </radialGradient>
    {glovebook_glyph_defs(variant, prefix)}
  </defs>
  <rect width="1024" height="1024" fill="url(#ic-bg)"/>
  <rect width="1024" height="1024" fill="url(#ic-ga)"/>
  <rect width="1024" height="1024" fill="url(#ic-gb)"/>
  {glovebook_glyph(variant, prefix)}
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
      <stop offset="0%" stop-color="{p["tile_a"]}"/>
      <stop offset="100%" stop-color="{p["tile_b"]}"/>
    </linearGradient>
    <radialGradient id="{prefix}-halo" cx="84%" cy="22%" r="46%">
      <stop offset="0%" stop-color="{p["halo"]}" stop-opacity="{p["halo_opacity"]}"/>
      <stop offset="100%" stop-color="{p["halo"]}" stop-opacity="0"/>
    </radialGradient>
    <radialGradient id="{prefix}-jade" cx="92%" cy="96%" r="44%">
      <stop offset="0%" stop-color="{p["accent"]}" stop-opacity="{p["jade_opacity"]}"/>
      <stop offset="100%" stop-color="{p["accent"]}" stop-opacity="0"/>
    </radialGradient>
    {glovebook_glyph_defs(p["glyph_style"], f"{prefix}-gl")}
  </defs>"""


def build_repo_banner_svg(mode: str) -> str:
    p = PALETTES[mode]
    pre = f"rb-{mode}"
    subtitle = html.escape(BANNER_SUBTITLE)
    card = 'x="12" y="12" width="1256" height="256" rx="18"'
    return f"""<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1280 280" width="1280" height="280" role="img" aria-label="Glovebook — {subtitle}">
  {card_defs(p, pre, f"<rect {card}/>")}
  <rect width="1280" height="280" fill="{p["frame"]}"/>
  <g clip-path="url(#{pre}-clip)">
    <rect {card} fill="url(#{pre}-bg)"/>
    <rect {card} fill="url(#{pre}-halo)"/>
    <rect {card} fill="url(#{pre}-jade)"/>
    {dial_motif(p, 1068, 220, 142)}
  </g>
  <rect {card} fill="none" stroke="{p["border"]}" stroke-width="1.4"/>

  {glovebook_tile(64, 50, 96, f"{pre}-tile", p["tile_border"], p["glyph_style"], f"{pre}-gl")}
  <text x="184" y="102" font-family="{SANS}" font-size="54" font-weight="750" fill="{p["ink"]}" letter-spacing="-1.4">Glovebook</text>
  <text x="186" y="138" font-family="{BODY}" font-size="20" font-weight="600" fill="{p["accent"]}">{subtitle}</text>

  <line x1="64" y1="178" x2="848" y2="178" stroke="{p["border"]}" stroke-width="1.2"/>
  <rect x="64" y="194" width="600" height="40" rx="8" fill="{p["well"]}" stroke="{p["border"]}" stroke-width="1"/>
  <text x="80" y="220" font-family="{BODY}" font-size="16" font-weight="600" fill="{p["ink"]}">{html.escape(BANNER_META)}</text>
</svg>
"""


def build_social_preview_svg() -> str:
    p = PALETTES["light"]
    card = 'x="56" y="56" width="1168" height="528" rx="22"'
    return f"""<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1280 640" width="1280" height="640" role="img" aria-label="Glovebook — Private iPhone and iPad car maintenance and fuel log. $0.99 once, zero ads, no GPS, AGPL-3.0.">
  {card_defs(p, "sp", f"<rect {card}/>")}
  <rect width="1280" height="640" fill="{p["frame"]}"/>
  <g clip-path="url(#sp-clip)">
    <rect {card} fill="url(#sp-bg)"/>
    <rect {card} fill="url(#sp-halo)"/>
    <rect {card} fill="url(#sp-jade)"/>
    {dial_motif(p, 1024, 456, 152)}
  </g>
  <rect {card} fill="none" stroke="{p["border"]}" stroke-width="1.6"/>

  {glovebook_tile(112, 112, 108, "sp-tile", p["tile_border"], "light", "sp-gl")}
  <text x="112" y="314" font-family="{SANS}" font-size="88" font-weight="750" fill="{p["ink"]}" letter-spacing="-2.4">Glovebook</text>
  <text x="114" y="376" font-family="{BODY}" font-size="27" font-weight="600" fill="{p["accent"]}">Private car maintenance &amp; fuel log for iPhone and iPad.</text>
  <text x="114" y="426" font-family="{BODY}" font-size="23" fill="{p["muted"]}">$0.99 once · Zero ads · No GPS · Data Not Collected · AGPL-3.0</text>

  <line x1="114" y1="474" x2="784" y2="474" stroke="{p["border"]}" stroke-width="1.4"/>
  <text x="114" y="524" font-family="{SANS}" font-size="23" font-weight="650" fill="{p["terracotta"]}">nilnag.github.io/glovebook · Honest apps. $0.99. Open source.</text>
</svg>
"""


def build_universal_header_svg() -> str:
    """Full-bleed 16:9 editorial key art (5244x2950, zero text/UI/borders).

    A kiln-fired odometer arc rises over warm blackware & terracotta horizons behind the Onyina Jade logbook.
    """
    return f"""<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 5244 2950" width="5244" height="2950" role="img" aria-label="Glovebook editorial key art">
  <defs>
    <linearGradient id="uh-sky" x1="0%" y1="0%" x2="0%" y2="100%">
      <stop offset="0%" stop-color="#14110F"/>
      <stop offset="52%" stop-color="#221D19"/>
      <stop offset="100%" stop-color="#352920"/>
    </linearGradient>
    <radialGradient id="uh-kiln" gradientUnits="userSpaceOnUse" cx="2622" cy="2080" r="2150">
      <stop offset="0%" stop-color="{TERRACOTTA_DARK}" stop-opacity="0.38"/>
      <stop offset="48%" stop-color="{TERRACOTTA_DARK}" stop-opacity="0.11"/>
      <stop offset="100%" stop-color="{TERRACOTTA_DARK}" stop-opacity="0"/>
    </radialGradient>
    <linearGradient id="uh-far" x1="0%" y1="0%" x2="0%" y2="100%">
      <stop offset="0%" stop-color="#3C2F26"/>
      <stop offset="100%" stop-color="#241D18"/>
    </linearGradient>
    <linearGradient id="uh-mid" x1="0%" y1="0%" x2="0%" y2="100%">
      <stop offset="0%" stop-color="#165740"/>
      <stop offset="100%" stop-color="#0C3627"/>
    </linearGradient>
    <linearGradient id="uh-near" x1="0%" y1="0%" x2="0%" y2="100%">
      <stop offset="0%" stop-color="#1F1A17"/>
      <stop offset="100%" stop-color="#110E0D"/>
    </linearGradient>
    <radialGradient id="uh-shade" cx="50%" cy="50%" r="50%">
      <stop offset="0%" stop-color="#070504" stop-opacity="0.68"/>
      <stop offset="62%" stop-color="#070504" stop-opacity="0.32"/>
      <stop offset="100%" stop-color="#070504" stop-opacity="0"/>
    </radialGradient>
    {glovebook_glyph_defs("dark", "uh-gl")}
  </defs>
  <rect width="5244" height="2950" fill="url(#uh-sky)"/>
  <rect width="5244" height="2950" fill="url(#uh-kiln)"/>

  <g fill="none" stroke-linecap="round">
    <g stroke="{BURNISHED_ASH}" stroke-opacity="0.48" stroke-width="16">{dial_ticks(2622, 2060, 1560, 96, 190)}</g>
    <path d="M 852 2060 A 1770 1770 0 0 1 4392 2060" stroke="{BLACKWARE_BORDER}" stroke-width="44"/>
    <path d="M 852 2060 A 1770 1770 0 0 1 3937 876" stroke="{TERRACOTTA_DARK}" stroke-opacity="0.92" stroke-width="44"/>
  </g>

  <path d="M 0 1980 L 460 1740 L 920 1910 L 1460 1650 L 1980 1890 L 2622 1700 L 3240 1910 L 3780 1660 L 4340 1880 L 5244 1680 V 2950 H 0 Z" fill="url(#uh-far)"/>
  <path d="M 0 2260 L 560 2050 L 1120 2230 L 1760 2020 L 2622 2160 L 3420 2010 L 4160 2220 L 4740 2040 L 5244 2180 V 2950 H 0 Z" fill="url(#uh-mid)"/>
  <path d="M 0 2560 L 760 2390 L 1560 2540 L 2622 2410 L 3720 2550 L 4520 2380 L 5244 2520 V 2950 H 0 Z" fill="url(#uh-near)"/>

  <ellipse cx="2622" cy="2120" rx="820" ry="120" fill="url(#uh-shade)"/>
  <g transform="translate(1732 585) scale(1.738)">{glovebook_glyph("dark", "uh-gl")}</g>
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
    radial-gradient(ellipse 85% 45% at 20% 8%, rgba(83,207,160,0.16), transparent 70%),
    radial-gradient(ellipse 75% 45% at 84% 90%, rgba(232,155,84,0.14), transparent 70%),
    linear-gradient(155deg, {BLACKWARE_GROUND} 0%, {BLACKWARE_SLAB} 100%);
  font-family:{SANS};color:{KAOLIN_CHALK};}}
.stage{{width:100%;height:100%;display:flex;flex-direction:column;align-items:center;
  justify-content:space-between;gap:24px;padding:{pad_top}px {pad_x}px {pad_bot}px;}}
.copy{{text-align:center;max-width:94%;}}
h1{{margin:0 0 {gap}px;font-size:{h_size}px;line-height:1.08;font-weight:750;
  letter-spacing:-0.025em;color:{KAOLIN_CHALK};text-wrap:balance;}}
p{{margin:0;font-family:{BODY};font-size:{s_size}px;line-height:1.35;font-weight:500;
  color:{BURNISHED_ASH};text-wrap:balance;}}
p span{{display:inline-block;}}
.bezel{{flex:none;width:{frame_w + bezel_pad * 2}px;height:{frame_h + bezel_pad * 2}px;
  padding:{bezel_pad}px;border-radius:{bezel_r}px;
  background:linear-gradient(160deg, #322B25 0%, #110E0D 48%, #241F1B 100%);
  box-shadow:0 0 0 1px rgba(244,239,232,0.18), 0 28px 64px rgba(5,4,3,0.68),
             inset 0 0 0 1px rgba(244,239,232,0.08);}}
.screen{{width:{frame_w}px;height:{frame_h}px;border-radius:{screen_r}px;overflow:hidden;
  background:{BLACKWARE_WELL};}}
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
    if not chunks or chunks[0][0] != "IHDR".encode() or chunks[-1][0] != "IEND".encode():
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
            browser, magick, build_app_icon_svg(variant), out, 1024, 1024, ICON_THEMES[variant]["bg_flat"]
        )
        print(f"Generated {out.relative_to(root)} (1024x1024)")

    for size in MAC_ICON_SIZES:
        out = icon_dir / f"icon-mac-{size}.png"
        export_opaque_png(
            magick, icon_dir / "icon-light-1024.png", out, size, size, ICON_THEMES["light"]["bg_flat"], "-filter", "Lanczos"
        )
        print(f"Generated {out.relative_to(root)} ({size}x{size})")

    site_icon = site_dir / "icon.png"
    render_svg_to_opaque_png(
        browser, magick, build_app_icon_svg("light"), site_icon, 512, 512, ICON_THEMES["light"]["bg_flat"]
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
        browser, magick, build_social_preview_svg(), social_out, 1280, 640, PALETTES["light"]["frame"]
    )
    og_out = site_dir / "og-image.png"
    shutil.copyfile(social_out, og_out)
    print(f"Generated {social_out.relative_to(root)} + {og_out.relative_to(root)} (1280x640)")

    uh_out = shots_dir / "universal-header-16x9.png"
    render_svg_to_opaque_png(
        browser, magick, build_universal_header_svg(), uh_out, 5244, 2950, BLACKWARE_GROUND, scale=2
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
        render_html_to_opaque_png(browser, magick, iphone_html, iphone_out, 1206, 2622, BLACKWARE_GROUND, scale=2)
        web_out = web_dir / f"{idx}-{slug}.png"
        export_opaque_png(magick, iphone_out, web_out, 603, 1311, BLACKWARE_GROUND, "-filter", "Lanczos")
        print(f"Framed {iphone_out.relative_to(root)} (1206x2622) + {web_out.relative_to(root)} (603x1311)")

        ipad_html = build_framed_screenshot_html(
            "ipad", headline, subhead, captures[f"ipad-{raw_screen}.png"], 1032, 1376
        )
        ipad_out = shots_dir / f"ipad-13-{idx}-{slug}.png"
        render_html_to_opaque_png(browser, magick, ipad_html, ipad_out, 2064, 2752, BLACKWARE_GROUND, scale=2)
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

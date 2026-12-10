"""Kea character exports: one SVG per mood, from the approved brand silhouette.

  python3 scripts/render_kea_character.py   # writes brand/assets/kea-character/*.svg

The app draws the same moods live in App/KeaBird.swift; these are the static brand versions.

Design: docs/design/operations.md
"""
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent / "brand" / "assets" / "kea-character"
SILHOUETTE = ("M10 90 C25 72 41 53 57 38 C70 26 82 21 93 24 C103 27 109 34 109 44 C109 50 106 55 100 59 "
              "C101 54 98 48 94 46 C89 44 84 47 81 52 C75 66 66 74 51 80 L35 85 L55 69 Q57 67 54 68 "
              "C41 72 28 82 22 90 L14 94 C11 95 8 93 10 90 Z")
ICE, ULTRA, MIDNIGHT, EDGE = "#24C5FA", "#121F9B", "#040525", "#7C9EFF"
GREEN, AMBER, SLATE, RED, FAINT, BIRD = "#3DDC97", "#F0B357", "#A5ACBC", "#FF6B6B", "#565C69", "#F1F8FF"

# mood: (ring color, tilt degrees, vertical offset, eye open, accent)
MOODS = {
    "idle": (EDGE, 0, 0, True, None),
    "listening": (EDGE, -8, 0, True, "dots"),
    "thinking": (EDGE, 6, 0, True, "dots"),
    "working": (ICE, 3, 0, True, "ring"),
    "bullish": (GREEN, -4, -4, True, "up"),
    "cautious": (AMBER, 9, 2, True, "bang"),
    "celebrating": (GREEN, -6, -7, True, "spark"),
    "puzzled": (SLATE, 14, 0, True, "question"),
    "sleeping": (FAINT, 18, 3, False, "z"),
}


def accent(kind: str, color: str) -> str:
    """SVG fragment for a mood's corner badge glyph (or the outer ring for 'ring'); '' if none."""
    badge = f'<circle cx="204" cy="52" r="26" fill="{MIDNIGHT}"/>'
    glyph = {
        "up": f'<path d="M193 63 L215 41 M200 41 H215 V56" stroke="{color}" stroke-width="6" fill="none" stroke-linecap="round" stroke-linejoin="round"/>',
        "bang": f'<path d="M204 38 V56" stroke="{color}" stroke-width="7" stroke-linecap="round"/><circle cx="204" cy="67" r="4" fill="{color}"/>',
        "question": f'<path d="M195 45 Q196 36 205 36 Q214 37 213 46 Q212 52 205 55 V59" stroke="{color}" stroke-width="6" fill="none" stroke-linecap="round"/><circle cx="205" cy="68" r="3.6" fill="{color}"/>',
        "z": f'<path d="M194 42 H212 L194 62 H212" stroke="{SLATE}" stroke-width="5" fill="none" stroke-linejoin="round" stroke-linecap="round"/>',
        "dots": "".join(f'<circle cx="{x}" cy="52" r="4" fill="{SLATE}"/>' for x in (192, 204, 216)),
        "spark": f'<path d="M204 34 L208 48 L222 52 L208 56 L204 70 L200 56 L186 52 L200 48 Z" fill="{color}"/>',
    }.get(kind)
    if kind == "ring":
        return f'<circle cx="128" cy="128" r="122" fill="none" stroke="{ICE}" stroke-opacity="0.35" stroke-width="6"/>'
    return badge + glyph if glyph else ""


def svg(name: str) -> str:
    """Complete 256x256 SVG of the Kea character in the given mood."""
    ring, tilt, dy, eye, kind = MOODS[name]
    eye_mark = ('<circle cx="95.6" cy="35.1" r="3.6" fill="{0}"/>'.format(MIDNIGHT) if eye
                else f'<path d="M91.5 36 Q95.6 39.5 99.7 36" stroke="{MIDNIGHT}" stroke-width="2.2" fill="none" stroke-linecap="round"/>')
    bird_opacity = "0.7" if name == "sleeping" else "1"
    # Bird space (7..111 x 19..97) scaled into the 256 badge, centered, slightly left.
    return f'''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 256 256" width="256" height="256">
<defs><radialGradient id="f" cx="0.78" cy="0.86" r="0.85">
<stop offset="0" stop-color="{ICE}" stop-opacity="{0.35 if name == 'sleeping' else 0.95}"/><stop offset="0.5" stop-color="{ULTRA}"/><stop offset="1" stop-color="{MIDNIGHT}"/></radialGradient></defs>
<circle cx="128" cy="128" r="124" fill="url(#f)"/>
<circle cx="128" cy="128" r="121" fill="none" stroke="{ring}" stroke-width="6" stroke-opacity="0.8"/>
<g transform="translate(36 {54 + dy}) scale(1.62) rotate({tilt} 40 80)" opacity="{bird_opacity}">
<path fill="{BIRD}" d="{SILHOUETTE}"/>{eye_mark}</g>
{accent(kind, ring) if kind else ""}
</svg>
'''


PERSONAS = {
    "lead": (ICE, '<path d="M194 64 L212 46 L218 52 L200 70 L192 72 Z" fill="{c}"/>'),
    "forensic": ("#A5BAFF", '<circle cx="201" cy="49" r="9" fill="none" stroke="{c}" stroke-width="5"/><path d="M208 56 L216 64" stroke="{c}" stroke-width="6" stroke-linecap="round"/>'),
    "opposing": (AMBER, '<path d="M190 46 H216 M209 39 L216 46 L209 53 M218 60 H192 M199 53 L192 60 L199 67" stroke="{c}" stroke-width="4.5" fill="none" stroke-linecap="round" stroke-linejoin="round"/>'),
    "chair": (GREEN, '<circle cx="204" cy="52" r="15" fill="{c}"/><path d="M197 52 L202 57 L211 47" stroke="{m}" stroke-width="4.5" fill="none" stroke-linecap="round" stroke-linejoin="round"/>'),
}


def persona_svg(name: str) -> str:
    """Idle character SVG with a persona-coloured ring and corner badge."""
    ring, glyph = PERSONAS[name]
    base = svg("idle").replace(f'stroke="{EDGE}" stroke-width="6" stroke-opacity="0.8"', f'stroke="{ring}" stroke-width="7" stroke-opacity="0.95"')
    badge = f'<circle cx="204" cy="52" r="26" fill="{MIDNIGHT}"/>' + glyph.replace("{c}", ring).replace("{m}", MIDNIGHT)
    return base.replace("</svg>", badge + "\n</svg>")


if __name__ == "__main__":
    for persona in PERSONAS:
        ROOT.mkdir(parents=True, exist_ok=True)
        (ROOT / f"kea-team-{persona}.svg").write_text(persona_svg(persona))
    ROOT.mkdir(parents=True, exist_ok=True)
    for mood in MOODS:
        (ROOT / f"kea-{mood}.svg").write_text(svg(mood))
    print("wrote", len(MOODS), "moods to", ROOT)

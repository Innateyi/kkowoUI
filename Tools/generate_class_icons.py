#!/usr/bin/env python3
"""
Generate 10 crisp 256x256 minimalist monochrome-glow vector-rendered TGA class emblems
for kkowoUI_Media (4x supersampled 1024 -> 256 LANCZOS, 32-bit uncompressed BGRA TGA).
Pure white luminous glyphs on transparent alpha so WoW SetVertexColor() tints them
dynamically in class color with lossless scaling on both CoreHUD Orb and XPBar.
"""
import math
import pathlib
import struct
from PIL import Image, ImageDraw, ImageFilter, ImageChops

OUT_DIR = pathlib.Path(r"D:\code\wow\kkowoUI\Addon\kkowoUI_Media\Media\Icons\Classes")
S = 1024  # 4x supersampling canvas
OUT_SIZE = 256
CX, CY = S * 0.5, S * 0.5


def pt(x, y):
    """Map normalized [-1, 1] coordinates to canvas pixels (y up -> screen y down)."""
    return (CX + x * (S * 0.42), CY - y * (S * 0.42))


def poly(draw, pts, fill=255):
    draw.polygon([pt(x, y) for x, y in pts], fill=fill)


def line(draw, p1, p2, w, fill=255):
    draw.line([pt(*p1), pt(*p2)], fill=fill, width=int(w * S * 0.42))


def circle(draw, cx, cy, r, fill=255, outline=None, width=0):
    px, py = pt(cx, cy)
    pr = r * S * 0.42
    bbox = [px - pr, py - pr, px + pr, py + pr]
    if outline is not None:
        draw.ellipse(bbox, outline=outline, width=max(1, int(width * S * 0.42)))
    else:
        draw.ellipse(bbox, fill=fill)


def quad_bezier(p0, p1, p2, steps=40):
    pts = []
    for i in range(steps + 1):
        t = i / steps
        mt = 1 - t
        x = mt * mt * p0[0] + 2 * mt * t * p1[0] + t * t * p2[0]
        y = mt * mt * p0[1] + 2 * mt * t * p1[1] + t * t * p2[1]
        pts.append((x, y))
    return pts


def cubic_bezier(p0, p1, p2, p3, steps=48):
    pts = []
    for i in range(steps + 1):
        t = i / steps
        mt = 1 - t
        x = (mt**3)*p0[0] + 3*(mt**2)*t*p1[0] + 3*mt*(t**2)*p2[0] + (t**3)*p3[0]
        y = (mt**3)*p0[1] + 3*(mt**2)*t*p1[1] + 3*mt*(t**2)*p2[1] + (t**3)*p3[1]
        pts.append((x, y))
    return pts


def thick_curve(draw, pts, w, fill=255):
    rad = w * S * 0.21
    scr = [pt(x, y) for x, y in pts]
    if len(scr) >= 2:
        draw.line(scr, fill=fill, width=max(2, int(rad * 2)), joint="curve")
    for x, y in (scr[0], scr[-1]):
        draw.ellipse([x - rad, y - rad, x + rad, y + rad], fill=fill)


def mirror_x(pts):
    return [(-x, y) for x, y in pts]


def rot(pts, deg):
    a = math.radians(deg)
    ca, sa = math.cos(a), math.sin(a)
    return [(x * ca - y * sa, x * sa + y * ca) for x, y in pts]


def draw_warrior(draw):
    # Crossed greatsword + kite shield crest
    # Shield outer silhouette
    shield = [
        (0.0, 0.72), (0.58, 0.56), (0.50, -0.10), (0.0, -0.78),
        (-0.50, -0.10), (-0.58, 0.56),
    ]
    poly(draw, shield, 255)
    # Inner shield cutout for crisp crest frame
    inner = [
        (0.0, 0.54), (0.42, 0.42), (0.36, -0.06), (0.0, -0.58),
        (-0.36, -0.06), (-0.42, 0.42),
    ]
    poly(draw, inner, 0)
    # Diagonal greatsword blade cutting across shield
    blade = [
        (-0.10, 0.88), (0.10, 0.88), (0.08, -0.28), (-0.08, -0.28),
    ]
    blade_tip = [(-0.10, 0.88), (0.0, 1.02), (0.10, 0.88)]
    # Vertical bold blade in center + crossguard + pommel
    poly(draw, rot(blade + [(0.0, 0.98)], 0), 0)
    # Clean central vertical greatsword
    sword = [
        (0.0, 0.96), (0.11, 0.74), (0.085, -0.34), (-0.085, -0.34), (-0.11, 0.74),
    ]
    poly(draw, sword, 255)
    # Central fuller groove
    poly(draw, [(0.0, 0.72), (0.024, 0.58), (0.020, -0.26), (-0.020, -0.26), (-0.024, 0.58)], 0)
    # Angular crossguard
    guard = [(-0.34, -0.30), (-0.28, -0.44), (0.28, -0.44), (0.34, -0.30), (0.18, -0.36), (-0.18, -0.36)]
    poly(draw, guard, 255)
    # Grip + diamond pommel
    poly(draw, [(-0.048, -0.44), (0.048, -0.44), (0.042, -0.74), (-0.042, -0.74)], 255)
    poly(draw, [(0.0, -0.68), (0.11, -0.82), (0.0, -0.96), (-0.11, -0.82)], 255)


def draw_paladin(draw):
    # Radiant silver-hand warhammer + cathedral wings
    # Hammer head
    head = [
        (-0.46, 0.64), (-0.34, 0.76), (0.34, 0.76), (0.46, 0.64),
        (0.46, 0.24), (0.34, 0.14), (-0.34, 0.14), (-0.46, 0.24),
    ]
    poly(draw, head, 255)
    # Hammer central light cross cutout
    poly(draw, [(-0.045, 0.64), (0.045, 0.64), (0.045, 0.26), (-0.045, 0.26)], 0)
    poly(draw, [(-0.22, 0.50), (0.22, 0.50), (0.22, 0.40), (-0.22, 0.40)], 0)
    # Top finial diamond
    poly(draw, [(0.0, 0.96), (0.11, 0.80), (0.0, 0.74), (-0.11, 0.80)], 255)
    # Shaft
    poly(draw, [(-0.07, 0.14), (0.07, 0.14), (0.06, -0.86), (-0.06, -0.86)], 255)
    poly(draw, [(0.0, -0.80), (0.12, -0.92), (0.0, -1.00), (-0.12, -0.92)], 255)
    # Symmetrical holy wings flanking shaft
    for sign in (1, -1):
        w1 = [(sign * 0.18, 0.02), (sign * 0.82, 0.28), (sign * 0.64, -0.04), (sign * 0.18, -0.14)]
        w2 = [(sign * 0.18, -0.22), (sign * 0.68, -0.10), (sign * 0.50, -0.34), (sign * 0.18, -0.36)]
        w3 = [(sign * 0.18, -0.44), (sign * 0.50, -0.42), (sign * 0.36, -0.60), (sign * 0.18, -0.56)]
        poly(draw, w1, 255)
        poly(draw, w2, 255)
        poly(draw, w3, 255)


def draw_hunter(draw):
    # Sleek recurve bow + diagonal nocked arrow
    # Bow curved stave (upper & lower recurve limbs)
    bow_pts = (
        cubic_bezier((-0.56, 0.66), (-0.06, 0.86), (0.36, 0.52), (0.34, 0.0))
        + cubic_bezier((0.34, 0.0), (0.36, -0.52), (-0.06, -0.86), (-0.56, -0.66))
    )
    thick_curve(draw, bow_pts, 0.115, 255)
    # Bowstring
    line(draw, (-0.54, 0.64), (-0.54, -0.64), 0.040, 255)
    # Horizontal/slightly angled arrow piercing forward
    line(draw, (-0.78, 0.0), (0.70, 0.0), 0.065, 255)
    # Razor broadhead tip
    poly(draw, [(0.96, 0.0), (0.48, 0.22), (0.60, 0.0), (0.48, -0.22)], 255)
    # Fletching feathers at tail
    poly(draw, [(-0.84, 0.0), (-0.64, 0.22), (-0.46, 0.22), (-0.64, 0.0)], 255)
    poly(draw, [(-0.84, 0.0), (-0.64, -0.22), (-0.46, -0.22), (-0.64, 0.0)], 255)


def draw_rogue(draw):
    # Twin crossed sleek curved daggers
    def one_dagger(flip=1):
        # Blade along diagonal from (-0.62, -0.62) to (0.78, 0.78)
        b_raw = [
            (0.0, 0.94), (0.14, 0.42), (0.11, -0.22), (-0.09, -0.22), (-0.06, 0.48),
        ]
        g_raw = [(-0.24, -0.20), (0.24, -0.20), (0.16, -0.32), (-0.16, -0.32)]
        h_raw = [(-0.055, -0.32), (0.055, -0.32), (0.05, -0.74), (-0.05, -0.74)]
        p_raw = [(0.0, -0.70), (0.10, -0.82), (0.0, -0.92), (-0.10, -0.82)]
        ang = 40 * flip
        for shape in (b_raw, g_raw, h_raw, p_raw):
            pts = [(x * flip, y) for x, y in shape]
            poly(draw, rot(pts, ang), 255)
        # Blade fuller cutout
        f_raw = [(0.0, 0.66), (0.025, 0.30), (0.02, -0.14), (-0.02, -0.14)]
        poly(draw, rot([(x * flip, y) for x, y in f_raw], ang), 0)

    one_dagger(1)
    # Slight dark gap separator on blade crossing before second dagger
    gap = rot([(-0.10, 0.14), (0.10, 0.14), (0.10, -0.12), (-0.10, -0.12)], -40)
    poly(draw, gap, 0)
    one_dagger(-1)


def draw_priest(draw):
    # Sacred angel wings + luminous 4-point star + outer halo arc
    # Top halo crescent
    halo = cubic_bezier((-0.44, 0.64), (-0.20, 0.94), (0.20, 0.94), (0.44, 0.64))
    thick_curve(draw, halo, 0.068, 255)
    # Central 4-point radiant holy star
    star = [
        (0.0, 0.64), (0.10, 0.14), (0.56, 0.0), (0.10, -0.14),
        (0.0, -0.76), (-0.10, -0.14), (-0.56, 0.0), (-0.10, 0.14),
    ]
    poly(draw, star, 255)
    # Graceful sweeping wings on both sides
    for sign in (1, -1):
        feather1 = [
            (sign * 0.26, 0.18), (sign * 0.92, 0.56), (sign * 0.78, 0.20), (sign * 0.36, 0.02),
        ]
        feather2 = [
            (sign * 0.34, -0.06), (sign * 0.86, 0.08), (sign * 0.68, -0.22), (sign * 0.28, -0.22),
        ]
        feather3 = [
            (sign * 0.24, -0.30), (sign * 0.64, -0.32), (sign * 0.44, -0.56), (sign * 0.18, -0.46),
        ]
        poly(draw, feather1, 255)
        poly(draw, feather2, 255)
        poly(draw, feather3, 255)


def draw_shaman(draw):
    # Elemental storm lightning bolt framed by dual swirling storm arcs
    # Upper-left to lower-right elemental vortex arcs
    arc1 = cubic_bezier((-0.68, -0.18), (-0.78, 0.56), (-0.10, 0.88), (0.54, 0.62))
    arc2 = cubic_bezier((0.68, 0.18), (0.78, -0.56), (0.10, -0.88), (-0.54, -0.62))
    thick_curve(draw, arc1, 0.095, 255)
    thick_curve(draw, arc2, 0.095, 255)
    # Crisp central lightning bolt
    bolt = [
        (0.16, 0.84), (-0.36, 0.08), (-0.02, 0.08),
        (-0.22, -0.86), (0.38, -0.06), (0.04, -0.06),
    ]
    poly(draw, bolt, 255)


def draw_mage(draw):
    # Arcane 8-point geometric star + concentric thin rune ring
    circle(draw, 0, 0, 0.74, outline=255, width=0.065)
    # Primary 4-point arcane star
    star_big = [
        (0.0, 0.96), (0.16, 0.18), (0.96, 0.0), (0.16, -0.18),
        (0.0, -0.96), (-0.16, -0.18), (-0.96, 0.0), (-0.16, 0.18),
    ]
    poly(draw, star_big, 255)
    # Secondary diagonal 4-point facets
    star_diag = rot([
        (0.0, 0.58), (0.10, 0.12), (0.58, 0.0), (0.10, -0.12),
        (0.0, -0.58), (-0.10, -0.12), (-0.58, 0.0), (-0.10, 0.12),
    ], 45)
    poly(draw, star_diag, 255)
    # Crisp hollow diamond core
    poly(draw, [(0.0, 0.24), (0.24, 0.0), (0.0, -0.24), (-0.24, 0.0)], 0)
    poly(draw, [(0.0, 0.11), (0.11, 0.0), (0.0, -0.11), (-0.11, 0.0)], 255)


def draw_warlock(draw):
    # Demonic horned crest cradling a burning soul-shard diamond
    # Sweeping symmetrical demon horns
    for sign in (1, -1):
        outer_h = cubic_bezier((sign * 0.22, -0.68), (sign * 0.88, -0.34), (sign * 0.94, 0.44), (sign * 0.42, 0.92))
        inner_h = cubic_bezier((sign * 0.42, 0.92), (sign * 0.64, 0.36), (sign * 0.58, -0.18), (sign * 0.14, -0.44))
        poly(draw, outer_h + inner_h, 255)
    # Lower jaw / crescent base connecting horns
    base = cubic_bezier((-0.44, -0.56), (0.0, -0.98), (0.0, -0.98), (0.44, -0.56))
    thick_curve(draw, base, 0.085, 255)
    # Central floating soul-shard / fel flame diamond
    shard = [(0.0, 0.62), (0.28, 0.04), (0.0, -0.48), (-0.28, 0.04)]
    poly(draw, shard, 255)
    # Inner fel eye slit cutout
    poly(draw, [(0.0, 0.30), (0.07, 0.04), (0.0, -0.20), (-0.07, 0.04)], 0)


def draw_druid(draw):
    # Crescent moon + symmetrical stylized stag antlers / leaf sprout
    # Lower crescent moon
    circle(draw, 0.0, -0.18, 0.64, fill=255)
    circle(draw, 0.0, 0.04, 0.54, fill=0)
    # Clean central nature leaf / bud
    leaf = [
        (0.0, 0.48), (0.18, 0.12), (0.0, -0.20), (-0.18, 0.12),
    ]
    poly(draw, leaf, 255)
    poly(draw, [(0.0, 0.30), (0.025, 0.06), (0.0, -0.12), (-0.025, 0.06)], 0)
    # Graceful symmetrical antlers rising from crescent tips
    for sign in (1, -1):
        main_antler = cubic_bezier((sign * 0.48, -0.02), (sign * 0.72, 0.32), (sign * 0.62, 0.68), (sign * 0.24, 0.88))
        thick_curve(draw, main_antler, 0.082, 255)
        tine1 = quad_bezier((sign * 0.56, 0.36), (sign * 0.34, 0.46), (sign * 0.26, 0.66))
        thick_curve(draw, tine1, 0.068, 255)
        tine2 = quad_bezier((sign * 0.60, 0.54), (sign * 0.76, 0.62), (sign * 0.82, 0.78))
        thick_curve(draw, tine2, 0.062, 255)


def draw_deathknight(draw):
    # Frost runeblade + angular crowned rune wings
    # Vertical angular runeblade
    blade = [(0.0, 0.96), (0.13, 0.66), (0.10, -0.32), (-0.10, -0.32), (-0.13, 0.66)]
    poly(draw, blade, 255)
    # Frost rune diamond cutouts along blade
    for ry in (0.48, 0.18, -0.08):
        poly(draw, [(0.0, ry + 0.09), (0.045, ry), (0.0, ry - 0.09), (-0.045, ry)], 0)
    # Spiked crossguard
    poly(draw, [(-0.46, -0.24), (-0.30, -0.44), (0.30, -0.44), (0.46, -0.24), (0.22, -0.34), (-0.22, -0.34)], 255)
    poly(draw, [(-0.055, -0.44), (0.055, -0.44), (0.055, -0.82), (-0.055, -0.82)], 255)
    poly(draw, [(0.0, -0.74), (0.13, -0.88), (0.0, -0.98), (-0.13, -0.88)], 255)
    # Angular runic frost wings
    for sign in (1, -1):
        poly(draw, [(sign * 0.24, 0.36), (sign * 0.82, 0.64), (sign * 0.58, 0.14), (sign * 0.24, 0.10)], 255)
        poly(draw, [(sign * 0.24, 0.00), (sign * 0.70, 0.02), (sign * 0.48, -0.20), (sign * 0.24, -0.16)], 255)


CLASSES = [
    ("WARRIOR", draw_warrior),
    ("PALADIN", draw_paladin),
    ("HUNTER", draw_hunter),
    ("ROGUE", draw_rogue),
    ("PRIEST", draw_priest),
    ("SHAMAN", draw_shaman),
    ("MAGE", draw_mage),
    ("WARLOCK", draw_warlock),
    ("DRUID", draw_druid),
    ("DEATHKNIGHT", draw_deathknight),
]


def save_tga32(img_rgba, path):
    """Write uncompressed 32-bit BGRA TGA (type=2, bpp=32, bottom-left origin desc=0x08)."""
    w, h = img_rgba.size
    px = img_rgba.tobytes("raw", "BGRA")
    # Flip rows vertically for bottom-left TGA origin (desc=0x08)
    stride = w * 4
    rows = [px[y * stride:(y + 1) * stride] for y in range(h - 1, -1, -1)]
    header = struct.pack("<BBBHHBHHHHBB", 0, 0, 2, 0, 0, 0, 0, 0, w, h, 32, 0x08)
    path.write_bytes(header + b"".join(rows))


def render_class_icon(draw_fn):
    mask = Image.new("L", (S, S), 0)
    draw = ImageDraw.Draw(mask)
    draw_fn(draw)

    # Subtle outer luminous glow + subtle top-to-bottom bright metallic sheen
    glow = mask.filter(ImageFilter.GaussianBlur(radius=34))
    glow_scaled = glow.point(lambda v: min(255, int(v * 0.48)))
    alpha = ImageChops.lighter(mask, glow_scaled)

    # Vertical luminance subtle polish (255 top -> 228 bottom) on RGB so monochrome tint feels crisp & dimensional
    rgb = Image.new("RGB", (S, S), (255, 255, 255))
    r_px = rgb.load()
    for y in range(S):
        v = int(255 - (y / S) * 26)
        for x in range(S):
            r_px[x, y] = (v, v, v)

    rgba = Image.merge("RGBA", (*rgb.split(), alpha))
    return rgba.resize((OUT_SIZE, OUT_SIZE), Image.Resampling.LANCZOS)


def main():
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    preview = Image.new("RGBA", (OUT_SIZE * 5, OUT_SIZE * 2), (16, 20, 28, 255))
    class_colors = {
        "WARRIOR": (198, 155, 109),
        "PALADIN": (244, 140, 186),
        "HUNTER": (170, 211, 114),
        "ROGUE": (255, 244, 104),
        "PRIEST": (255, 255, 255),
        "SHAMAN": (0, 112, 221),
        "MAGE": (63, 199, 235),
        "WARLOCK": (135, 136, 238),
        "DRUID": (255, 124, 10),
        "DEATHKNIGHT": (196, 30, 58),
    }

    for idx, (cls, fn) in enumerate(CLASSES):
        icon = render_class_icon(fn)
        out_path = OUT_DIR / f"Class_{cls}.tga"
        save_tga32(icon, out_path)
        print(f"[OK] {out_path} ({out_path.stat().st_size} bytes)")

        # Tint for preview sheet
        cr, cg, cb = class_colors[cls]
        r, g, b, a = icon.split()
        tinted = Image.merge("RGBA", (
            r.point(lambda v: int(v * cr / 255)),
            g.point(lambda v: int(v * cg / 255)),
            b.point(lambda v: int(v * cb / 255)),
            a,
        ))
        col, row = idx % 5, idx // 5
        preview.alpha_composite(tinted, (col * OUT_SIZE, row * OUT_SIZE))

    scratch_dir = pathlib.Path(r"C:\Users\notmydog\.gemini\antigravity\brain\f4ad9e42-bbb5-467c-b9d5-d0e6e719250f\scratch")
    scratch_dir.mkdir(parents=True, exist_ok=True)
    preview_path = scratch_dir / "class_icons_preview.png"
    preview.save(preview_path)
    print(f"[PREVIEW] {preview_path}")


if __name__ == "__main__":
    main()

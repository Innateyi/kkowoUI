#!/usr/bin/env python3
"""
Generate high-DPI 32-bit BGRA TGA assets for kkowoUI_Media:
  1) MarkBar action buttons (Clear / Ready / Pull) at 256x256 (~87% optical fill,
     matching Mark1..Mark8 and aligned on a shared optical vertical center).
  2) RestZzz.tga (128x128 luminous white glyph for Rested Indicator).
  3) LockShield.tga (128x128 luminous white glyph for uninterruptible cast shield).
"""
import math
import os
import struct
import numpy as np
from PIL import Image, ImageDraw, ImageFilter

REPO = r"D:\code\wow\kkowoUI"
MARK_DIR = os.path.join(REPO, "Addon", "kkowoUI_Media", "Media", "MarkBar")
ICON_DIR = os.path.join(REPO, "Addon", "kkowoUI_Media", "Media", "Icons")


def write_tga_bgra(path: str, img: Image.Image):
    rgba = np.array(img.convert("RGBA"), dtype=np.uint8)
    h, w, _ = rgba.shape
    header = struct.pack("<BBBHHBHHHHBB", 0, 0, 2, 0, 0, 0, 0, 0, w, h, 32, 0x28)
    bgra = np.ascontiguousarray(rgba[:, :, [2, 1, 0, 3]])
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "wb") as f:
        f.write(header)
        f.write(bgra.tobytes())


def add_subtle_outline(img: Image.Image, radius=8, alpha_mul=0.55) -> Image.Image:
    """Adds a soft crisp dark drop-outline behind vibrant icons for dark-glass legibility."""
    a = img.getchannel("A")
    glow = a.filter(ImageFilter.GaussianBlur(radius))
    glow_arr = np.clip(np.array(glow, dtype=np.float32) * alpha_mul, 0, 255).astype(np.uint8)
    shadow = Image.new("RGBA", img.size, (10, 12, 18, 0))
    shadow.putalpha(Image.fromarray(glow_arr, mode="L"))
    return Image.alpha_composite(shadow, img)


def draw_ring_gradient(size, cx, cy, r_out, r_in, top_col, bot_col):
    yy, xx = np.mgrid[0:size, 0:size].astype(np.float32)
    dist = np.hypot(xx - cx, yy - cy)
    aa_out = np.clip((r_out + 1.5 - dist) / 3.0, 0.0, 1.0)
    aa_in = np.clip((dist - (r_in - 1.5)) / 3.0, 0.0, 1.0)
    alpha = aa_out * aa_in
    t = np.clip((yy - (cy - r_out)) / max(1.0, 2.0 * r_out), 0.0, 1.0)
    rgba = np.zeros((size, size, 4), dtype=np.uint8)
    for c in range(3):
        val = top_col[c] * (1.0 - t) + bot_col[c] * t
        rgba[:, :, c] = np.clip(val, 0, 255).astype(np.uint8)
    rgba[:, :, 3] = np.clip(alpha * 255.0, 0, 255).astype(np.uint8)
    return Image.fromarray(rgba, mode="RGBA")


def draw_capsule(draw, p0, p1, radius, fill):
    x0, y0 = p0
    x1, y1 = p1
    dx, dy = x1 - x0, y1 - y0
    length = math.hypot(dx, dy)
    if length < 1e-3:
        draw.ellipse([x0 - radius, y0 - radius, x0 + radius, y0 + radius], fill=fill)
        return
    nx, ny = -dy / length * radius, dx / length * radius
    poly = [
        (x0 + nx, y0 + ny),
        (x1 + nx, y1 + ny),
        (x1 - nx, y1 - ny),
        (x0 - nx, y0 - ny),
    ]
    draw.polygon(poly, fill=fill)
    draw.ellipse([x0 - radius, y0 - radius, x0 + radius, y0 + radius], fill=fill)
    draw.ellipse([x1 - radius, y1 - radius, x1 + radius, y1 + radius], fill=fill)


def build_clear():
    S = 1024
    cx, cy = 512.0, 512.0
    r_out, r_in = 446.0, 354.0
    # Soft coral-rose metallic gradient matching existing Clear hue
    ring = draw_ring_gradient(S, cx, cy, r_out, r_in, (242, 134, 140), (196, 86, 96))
    slash = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(slash)
    rad = 44.0
    off = 282.0
    draw_capsule(d, (cx - off, cy - off), (cx + off, cy + off), rad, (226, 112, 120, 255))
    out = Image.alpha_composite(ring, slash)
    out = add_subtle_outline(out, radius=14, alpha_mul=0.65)
    return out.resize((256, 256), Image.Resampling.LANCZOS)


def build_ready():
    S = 1024
    cx, cy = 512.0, 512.0
    r_out, r_in = 446.0, 354.0
    # Vibrant emerald-mint gradient matching existing Ready hue
    ring = draw_ring_gradient(S, cx, cy, r_out, r_in, (112, 228, 166), (56, 174, 118))
    chk = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(chk)
    rad = 45.0
    p0 = (cx - 196.0, cy + 12.0)
    p1 = (cx - 48.0, cy + 162.0)
    p2 = (cx + 218.0, cy - 134.0)
    col = (94, 214, 152, 255)
    draw_capsule(d, p0, p1, rad, col)
    draw_capsule(d, p1, p2, rad, col)
    out = Image.alpha_composite(ring, chk)
    out = add_subtle_outline(out, radius=14, alpha_mul=0.65)
    return out.resize((256, 256), Image.Resampling.LANCZOS)


def build_pull():
    S = 1024
    # Align optical weight of stopwatch body closely with Clear/Ready while keeping crown inside 88% bbox
    cx, cy = 512.0, 558.0
    r_out, r_in = 398.0, 312.0
    top_col, bot_col = (248, 206, 108), (206, 152, 58)
    ring = draw_ring_gradient(S, cx, cy, r_out, r_in, top_col, bot_col)
    ov = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(ov)
    gold = (232, 184, 84, 255)
    gold_hi = (248, 208, 114, 255)
    # Compact top crown & stem (top edge at ~y=72, bottom of ring at y=956 -> centered bbox [72..956]!)
    draw_capsule(d, (cx, cy - r_out + 16), (cx, 124.0), 34.0, gold)
    draw_capsule(d, (cx - 118.0, 108.0), (cx + 118.0, 108.0), 36.0, gold_hi)
    # Side pusher button at 42 deg upper-right
    ang = math.radians(-42.0)
    sx0 = cx + math.cos(ang) * (r_out - 12.0)
    sy0 = cy + math.sin(ang) * (r_out - 12.0)
    sx1 = cx + math.cos(ang) * (r_out + 82.0)
    sy1 = cy + math.sin(ang) * (r_out + 82.0)
    draw_capsule(d, (sx0, sy0), (sx1, sy1), 32.0, gold_hi)
    # Clock hand pointing up-right + center hub
    draw_capsule(d, (cx, cy), (cx + 158.0, cy - 150.0), 36.0, gold_hi)
    d.ellipse([cx - 50, cy - 50, cx + 50, cy + 50], fill=gold_hi)
    out = Image.alpha_composite(ring, ov)
    out = add_subtle_outline(out, radius=14, alpha_mul=0.65)
    return out.resize((256, 256), Image.Resampling.LANCZOS)


def draw_z(draw, x, y, size, thick, fill):
    x0, y0 = x, y
    x1, y1 = x + size, y + size
    r = thick * 0.5
    draw_capsule(draw, (x0, y0), (x1, y0), r, fill)
    draw_capsule(draw, (x1, y0), (x0, y1), r, fill)
    draw_capsule(draw, (x0, y1), (x1, y1), r, fill)


def build_rest_zzz():
    S = 512
    img = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    # Three ascending modern rounded Z glyphs (bottom-left small -> top-right large)
    draw_z(d, 74, 306, 114, 34, (235, 244, 255, 220))
    draw_z(d, 198, 192, 134, 38, (245, 250, 255, 240))
    draw_z(d, 314, 68, 146, 42, (255, 255, 255, 255))
    img = add_subtle_outline(img, radius=10, alpha_mul=0.70)
    return img.resize((128, 128), Image.Resampling.LANCZOS)


def build_lock_shield():
    S = 512
    img = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    # Crisp heraldic shield silhouette
    shield = [
        (256, 44), (424, 96), (408, 266), (344, 386), (256, 466),
        (168, 386), (104, 266), (88, 96),
    ]
    d.polygon(shield, fill=(235, 242, 250, 255))
    # Dark inner recessed shield
    inner = [
        (256, 86), (382, 126), (369, 258), (318, 354), (256, 414),
        (194, 354), (143, 258), (130, 126),
    ]
    d.polygon(inner, fill=(40, 48, 62, 235))
    # Center crisp padlock inside shield (white)
    # Shackle arc
    d.arc([204, 152, 308, 256], start=180, end=0, fill=(255, 255, 255, 255), width=26)
    draw_capsule(d, (217, 204), (217, 238), 13, (255, 255, 255, 255))
    draw_capsule(d, (295, 204), (295, 238), 13, (255, 255, 255, 255))
    # Lock body
    d.rounded_rectangle([184, 228, 328, 344], radius=22, fill=(255, 255, 255, 255))
    # Keyhole
    d.ellipse([238, 262, 274, 298], fill=(40, 48, 62, 255))
    d.polygon([(248, 292), (264, 292), (270, 322), (242, 322)], fill=(40, 48, 62, 255))
    img = add_subtle_outline(img, radius=10, alpha_mul=0.72)
    return img.resize((128, 128), Image.Resampling.LANCZOS)


def main():
    assets = [
        (os.path.join(MARK_DIR, "Clear.tga"), build_clear()),
        (os.path.join(MARK_DIR, "Ready.tga"), build_ready()),
        (os.path.join(MARK_DIR, "Pull.tga"), build_pull()),
        (os.path.join(ICON_DIR, "RestZzz.tga"), build_rest_zzz()),
        (os.path.join(ICON_DIR, "LockShield.tga"), build_lock_shield()),
    ]
    for path, im in assets:
        write_tga_bgra(path, im)
        a = im.getchannel("A")
        bb = a.point(lambda x: 255 if x > 32 else 0).getbbox()
        print(f"Wrote {os.path.basename(path)} {im.size} bbox={bb}")


if __name__ == "__main__":
    main()

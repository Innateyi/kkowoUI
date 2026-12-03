#!/usr/bin/env python3
# -*- coding: utf-8 -*-
r"""
kkowoUI — 鸿蒙黑体全符号/全语种补字形工具（不修改原始字体，零删除安全部署）

原理：
  1. 以 HarmonyOS_Sans_SC_{Medium, Bold, Black}.ttf 为底板（原有 29,063 码位、字形、
     行高、基线、OS/2 与 hhea 度量、GPOS/GSUB 100% 保持原样，绝不覆写任何原有汉字/数字/拉丁字形）。
  2. 仅针对 HarmonyOS_Sans_SC 缺失的 Unicode 码位，按视觉协调度依次从 Windows 系统字体提取静态
     TrueType 轮廓（自动分解复合字形、去除供体 hinting 字节码、等比缩放到 upem=1000）：
       (1) NotoSansSC-VF.ttf（按 wght=500/700/900 静态实例化，补齐 ✓ ⚠ ❶~❿ ⇄ 罕见汉字/假名）
       (2) seguisym.ttf（补齐全部几何三角 ▸▾▶◀、勾选 ✓✔✕✖、箭头、警示、带圈字母、框线、单色图标 🔥💀🎯🛡 等）
       (3) segoeuib.ttf / segoeui.ttf（补齐扩展拉丁、希腊、西里尔、音标、货币、标点）
       (4) msyhbd.ttc / msyh.ttc（补齐剩余 GBK 汉字）
       (5) YuGothB.ttc / YuGothM.ttc（补齐日文假名与日标汉字）
       (6) malgunbd.ttf / malgun.ttf（补齐全部 11,172 韩文音节与字母）
       (7) 零宽/窄空格兜底（U+200B / U+202F）
  3. 同步更新 cmap Format 4（BMP）与 Format 12（全平面含 U+1F300+ 图标）、hmtx、vmtx、maxp。
  4. 安装前严格校验 Wow* 进程未运行，备份原有 Fonts/*.ttf 与旧 *.slug/*.slugo 缓存到 backups\，
     再按 5 槽位写入游戏目录。

用法：
  python Tools/patch_mmo_fonts.py --build-only
  python Tools/patch_mmo_fonts.py --install
"""
import argparse
import datetime
import glob
import os
import shutil
import subprocess
import sys

from fontTools.pens.recordingPen import DecomposingRecordingPen
from fontTools.pens.roundingPen import RoundingPen
from fontTools.pens.transformPen import TransformPen
from fontTools.pens.ttGlyphPen import TTGlyphPen
from fontTools.ttLib import TTFont
from fontTools.ttLib.tables._c_m_a_p import CmapSubtable
from fontTools.ttLib.tables._g_l_y_f import Glyph
from fontTools.varLib.instancer import instantiateVariableFont

DEFAULT_SRC = r"E:\Downloads\HarmonyOS-Sans\HarmonyOS Sans\HarmonyOS_Sans_SC"
DEFAULT_OUT = r"E:\Downloads\HarmonyOS-Sans\HarmonyOS_Sans_SC_Full"
WIN_FONTS = r"C:\Windows\Fonts"
WOW_FONTS = os.path.join(
    os.environ.get("WOW_FOREVER_DIR", r"E:\Program Files\World of Warcraft\_forever_"),
    "Fonts",
)
BACKUP_ROOT = os.environ.get(
    "WOW_BACKUP_ROOT",
    os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "backups")),
)
SLOTS = ("ARKai_T.ttf", "ARHei.ttf", "ARIALN.ttf", "FRIZQT__.ttf", "ARKai_C.ttf")

MAX_TTF_GLYPHS = 65000  # 严控在 TrueType 65535 硬上限内留足余量


def wow_running():
    try:
        r = subprocess.run(
            ["tasklist", "/FO", "CSV", "/NH"],
            capture_output=True, text=True, encoding="mbcs", errors="replace", timeout=10,
        )
        if r.returncode != 0:
            return True
        return any(line.lower().startswith('"wow') for line in r.stdout.splitlines())
    except Exception:
        return True


def is_allowed_cp(cp):
    if cp < 0x20:
        return False
    if 0x7F <= cp <= 0x9F:
        return False
    if 0xD800 <= cp <= 0xDFFF:
        return False
    if 0xE000 <= cp <= 0xF8FF:
        return False
    if cp >= 0xF0000:
        return False
    if cp in (0xFFFC, 0xFFFE, 0xFFFF):
        return False
    return True


def open_donor(path, font_number=None, wght=None):
    kw = {}
    if font_number is not None and path.lower().endswith(".ttc"):
        kw["fontNumber"] = font_number
    font = TTFont(path, **kw)
    if wght is not None and "fvar" in font:
        font = instantiateVariableFont(font, {"wght": wght}, inplace=True)
    return font


def copy_decomposed_glyph(donor_glyphset, donor_glyf, donor_hmtx, gname, scale):
    adv, _lsb = donor_hmtx[gname]
    scaled_adv = max(0, int(round(adv * scale)))

    src_glyph = donor_glyf[gname]
    if src_glyph.numberOfContours == 0:
        empty = Glyph()
        return empty, scaled_adv, 0

    rec = DecomposingRecordingPen(donor_glyphset)
    try:
        donor_glyphset[gname].draw(rec)
    except Exception:
        return None, 0, 0

    tt_pen = TTGlyphPen(None)
    round_pen = RoundingPen(tt_pen)
    t_pen = TransformPen(round_pen, (scale, 0, 0, scale, 0, 0))
    try:
        rec.replay(t_pen)
        new_glyph = tt_pen.glyph()
    except Exception:
        return None, 0, 0

    if new_glyph.numberOfContours > 0:
        new_glyph.recalcBounds(None)
        lsb = int(new_glyph.xMin)
    else:
        lsb = 0
    return new_glyph, scaled_adv, lsb


def ensure_format12_cmaps(base_font, full_cmap):
    cmap_table = base_font["cmap"]
    existing_fmt12 = [st for st in cmap_table.tables if st.format == 12]
    if existing_fmt12:
        for st in existing_fmt12:
            st.cmap.update(full_cmap)
        return
    for plat_id, enc_id in ((0, 4), (3, 10)):
        st12 = CmapSubtable.newSubtable(12)
        st12.platformID = plat_id
        st12.platEncID = enc_id
        st12.language = 0
        st12.cmap = dict(full_cmap)
        cmap_table.tables.append(st12)


def patch_weight(base_path, out_path, weight_label, wght_axis, donor_specs):
    print(f"\n=== 构建 {weight_label} ({os.path.basename(base_path)}) ===")
    base = TTFont(base_path)

    # 锁定 HarmonyOS 原始行高与基线度量，确保补字形后界面排版零偏移
    orig_hhea = (base["hhea"].ascent, base["hhea"].descent, base["hhea"].lineGap)
    orig_os2 = (
        base["OS/2"].usWinAscent,
        base["OS/2"].usWinDescent,
        base["OS/2"].sTypoAscender,
        base["OS/2"].sTypoDescender,
        base["OS/2"].sTypoLineGap,
    )
    base_upem = base["head"].unitsPerEm
    base_glyf = base["glyf"]
    base_hmtx = base["hmtx"]
    base_vmtx = base["vmtx"] if "vmtx" in base else None
    glyph_order = list(base.getGlyphOrder())
    existing_gnames = set(glyph_order)

    full_cmap = dict(base.getBestCmap())
    orig_cp_count = len(full_cmap)
    bmp_subtables = [st for st in base["cmap"].tables if st.format == 4]

    total_added_cps = 0
    total_added_glyphs = 0

    for d_tag, d_path, d_idx, d_wght, cp_filter in donor_specs:
        if not os.path.isfile(d_path):
            print(f"  [SKIP] 缺少供体字体: {d_path}")
            continue
        donor = open_donor(d_path, font_number=d_idx, wght=d_wght)
        d_upem = donor["head"].unitsPerEm
        scale = float(base_upem) / float(d_upem)
        d_cmap = donor.getBestCmap()
        d_glyf = donor["glyf"]
        d_hmtx = donor["hmtx"]
        d_glyphset = donor.getGlyphSet()

        # 仅挑选底板缺失的有效码位
        needed_cps = sorted(
            cp for cp in d_cmap.keys()
            if cp not in full_cmap and is_allowed_cp(cp) and (cp_filter is None or cp_filter(cp))
        )

        # 按供体原字形名去重，多码位共用同一字形时只存一份轮廓
        donor_gname_to_new = {}
        added_cps = 0
        added_glyphs = 0

        for cp in needed_cps:
            src_gn = d_cmap[cp]
            if src_gn in donor_gname_to_new:
                new_gn = donor_gname_to_new[src_gn]
            else:
                if len(glyph_order) >= MAX_TTF_GLYPHS:
                    print(f"  [LIMIT] 触达安全字形上限 {MAX_TTF_GLYPHS}，停止继续追加")
                    break
                new_glyph, adv, lsb = copy_decomposed_glyph(d_glyphset, d_glyf, d_hmtx, src_gn, scale)
                if new_glyph is None:
                    continue
                new_gn = f"fb_{d_tag}_{cp:04X}"
                while new_gn in existing_gnames:
                    new_gn += "_"
                existing_gnames.add(new_gn)
                glyph_order.append(new_gn)
                base_glyf[new_gn] = new_glyph
                base_hmtx[new_gn] = (adv, lsb)
                if base_vmtx is not None:
                    tsb = max(0, orig_hhea[0] - int(new_glyph.yMax)) if new_glyph.numberOfContours > 0 else 0
                    base_vmtx[new_gn] = (base_upem, tsb)
                donor_gname_to_new[src_gn] = new_gn
                added_glyphs += 1

            full_cmap[cp] = new_gn
            if cp <= 0xFFFF:
                for st in bmp_subtables:
                    st.cmap[cp] = new_gn
            added_cps += 1

        donor.close()
        total_added_cps += added_cps
        total_added_glyphs += added_glyphs
        print(f"  + {d_tag:10s} ({os.path.basename(d_path)}): +{added_cps:5d} 码位 / +{added_glyphs:5d} 字形 (总字形 {len(glyph_order)})")

    # 显式补齐零宽空格与窄不换行空格（避免隐藏字符显示方块）
    for cp, gname, adv in (
        (0x200B, "fb_zwsp_200B", 0),
        (0x202F, "fb_nnbsp_202F", 150),
        (0xFEFF, "fb_zwnbsp_FEFF", 0),
    ):
        if cp not in full_cmap and len(glyph_order) < MAX_TTF_GLYPHS:
            while gname in existing_gnames:
                gname += "_"
            existing_gnames.add(gname)
            glyph_order.append(gname)
            base_glyf[gname] = Glyph()
            base_hmtx[gname] = (adv, 0)
            if base_vmtx is not None:
                base_vmtx[gname] = (base_upem, 0)
            full_cmap[cp] = gname
            for st in bmp_subtables:
                st.cmap[cp] = gname
            total_added_cps += 1
            total_added_glyphs += 1

    base.setGlyphOrder(glyph_order)
    ensure_format12_cmaps(base, full_cmap)

    # 移除失效的原厂数字签名表
    if "DSIG" in base:
        del base["DSIG"]

    # 确保 post 格式支持全部新增字形名（Format 2.0）
    if base["post"].formatType == 2.0:
        base["post"].extraNames = []
        base["post"].mapping = {}

    # 恢复原始行高与基线度量，确保游戏内排版高度完全不变
    base["hhea"].ascent, base["hhea"].descent, base["hhea"].lineGap = orig_hhea
    (
        base["OS/2"].usWinAscent,
        base["OS/2"].usWinDescent,
        base["OS/2"].sTypoAscender,
        base["OS/2"].sTypoDescender,
        base["OS/2"].sTypoLineGap,
    ) = orig_os2
    base["OS/2"].usFirstCharIndex = min(c for c in full_cmap if c <= 0xFFFF)
    base["OS/2"].usLastCharIndex = max(c for c in full_cmap if c <= 0xFFFF)

    os.makedirs(os.path.dirname(out_path), exist_ok=True)
    base.save(out_path)
    base.close()
    sz_mb = os.path.getsize(out_path) / (1024 * 1024)
    print(f"  [SAVED] {out_path} ({sz_mb:.2f} MB) | 原 {orig_cp_count} -> 现 {len(full_cmap)} 码位 (+{total_added_cps}), 总字形 {len(glyph_order)}")
    return out_path


def is_symbol_or_emoji_cp(cp):
    return (0x2000 <= cp <= 0x2BFF) or (0x1F000 <= cp <= 0x1FAFF)


def build_all(src_dir, out_dir):
    noto_vf = os.path.join(WIN_FONTS, "NotoSansSC-VF.ttf")
    seguisym = os.path.join(WIN_FONTS, "seguisym.ttf")
    seguiemj = os.path.join(WIN_FONTS, "seguiemj.ttf")

    donors_bold = [
        ("noto", noto_vf, None, 700, None),
        ("sym", seguisym, None, None, None),
        ("emj", seguiemj, None, None, is_symbol_or_emoji_cp),
        ("segoe", os.path.join(WIN_FONTS, "segoeuib.ttf"), None, None, None),
        ("msyh", os.path.join(WIN_FONTS, "msyhbd.ttc"), 0, None, None),
        ("yugoth", os.path.join(WIN_FONTS, "YuGothB.ttc"), 0, None, None),
        ("malgun", os.path.join(WIN_FONTS, "malgunbd.ttf"), None, None, None),
    ]
    donors_medium = [
        ("noto", noto_vf, None, 500, None),
        ("sym", seguisym, None, None, None),
        ("emj", seguiemj, None, None, is_symbol_or_emoji_cp),
        ("segoe", os.path.join(WIN_FONTS, "segoeui.ttf"), None, None, None),
        ("msyh", os.path.join(WIN_FONTS, "msyh.ttc"), 0, None, None),
        ("yugoth", os.path.join(WIN_FONTS, "YuGothM.ttc"), 0, None, None),
        ("malgun", os.path.join(WIN_FONTS, "malgun.ttf"), None, None, None),
    ]
    donors_black = [
        ("noto", noto_vf, None, 900, None),
        ("sym", seguisym, None, None, None),
        ("emj", seguiemj, None, None, is_symbol_or_emoji_cp),
        ("segoe", os.path.join(WIN_FONTS, "segoeuib.ttf"), None, None, None),
        ("msyh", os.path.join(WIN_FONTS, "msyhbd.ttc"), 0, None, None),
        ("yugoth", os.path.join(WIN_FONTS, "YuGothB.ttc"), 0, None, None),
        ("malgun", os.path.join(WIN_FONTS, "malgunbd.ttf"), None, None, None),
    ]

    jobs = [
        ("Medium", 500, "HarmonyOS_Sans_SC_Medium.ttf", "HarmonyOS_Sans_SC_Full_Medium.ttf", donors_medium),
        ("Bold",   700, "HarmonyOS_Sans_SC_Bold.ttf",   "HarmonyOS_Sans_SC_Full_Bold.ttf",   donors_bold),
        ("Black",  900, "HarmonyOS_Sans_SC_Black.ttf",  "HarmonyOS_Sans_SC_Full_Black.ttf",  donors_black),
    ]
    built = {}
    for label, wght, in_name, out_name, donors in jobs:
        in_p = os.path.join(src_dir, in_name)
        if not os.path.isfile(in_p):
            raise SystemExit(f"找不到源鸿蒙字体: {in_p}")
        out_p = os.path.join(out_dir, out_name)
        built[label] = patch_weight(in_p, out_p, label, wght, donors)
    return built


def verify_font(path, orig_path):
    f = TTFont(path)
    orig = TTFont(orig_path)
    cmap = f.getBestCmap()
    orig_cmap = orig.getBestCmap()

    # 1) 所有原鸿蒙码位 100% 保留原字形名（零改动）
    for cp, gn in orig_cmap.items():
        assert cmap.get(cp) == gn, f"{path}: 原鸿蒙码位 U+{cp:04X} 被意外改动 ({gn} -> {cmap.get(cp)})"

    # 2) 原行高与基线度量完全一致
    assert (f["hhea"].ascent, f["hhea"].descent, f["hhea"].lineGap) == (
        orig["hhea"].ascent, orig["hhea"].descent, orig["hhea"].lineGap
    ), f"{path}: hhea 度量被改动"
    assert (f["OS/2"].usWinAscent, f["OS/2"].usWinDescent) == (
        orig["OS/2"].usWinAscent, orig["OS/2"].usWinDescent
    ), f"{path}: OS/2 winAscent/Descent 被改动"
    assert f["maxp"].numGlyphs <= 65535, f"{path}: numGlyphs 超限 {f['maxp'].numGlyphs}"

    # 3) 关键符号与多语种必有有效轮廓
    must_have = "中A0▸▾◂▴▶▼◀▲►◄✓✔✕✖✗✘⚠⚡⚔☠⚙★☆◆◇●○■□❶❷❸❹⇄✅❌⭐🔥💀🎯📌🛡🔔🔒🔍💎❗❓❤🧙🧭🧪🏆→−•‹›가한글あア"
    glyf = f["glyf"]
    missing = []
    empty = []
    for ch in must_have:
        cp = ord(ch)
        if cp not in cmap:
            missing.append(f"{ch}(U+{cp:04X})")
        else:
            g = glyf[cmap[cp]]
            if g.numberOfContours == 0:
                empty.append(f"{ch}(U+{cp:04X})")
    assert not missing, f"{path}: 缺少关键字符 {missing}"
    assert not empty, f"{path}: 关键字符轮廓为空 {empty}"

    # 4) vmtx/hmtx 与 glyphOrder 完整对齐
    go = f.getGlyphOrder()
    assert len(f["hmtx"].metrics) == len(go), f"{path}: hmtx 长度与 glyphOrder 不一致"
    if "vmtx" in f:
        assert len(f["vmtx"].metrics) == len(go), f"{path}: vmtx 长度与 glyphOrder 不一致"

    fmts = sorted({st.format for st in f["cmap"].tables})
    assert 4 in fmts and 12 in fmts, f"{path}: cmap 缺少 Format 4 或 12 ({fmts})"

    info = f"{os.path.basename(path)}: glyphs={f['maxp'].numGlyphs}, cps={len(cmap)}, cmap_fmts={fmts} -> PASS"
    f.close()
    orig.close()
    print(f"  [VERIFY] {info}")


def backup_existing_and_clear_slugs():
    ts = datetime.datetime.now().strftime("%Y%m%d_%H%M%S")
    bak_dir = os.path.join(BACKUP_ROOT, f"Fonts_Backup_{ts}")
    os.makedirs(bak_dir, exist_ok=True)
    copied = 0
    for slot in SLOTS:
        p = os.path.join(WOW_FONTS, slot)
        if os.path.isfile(p):
            shutil.copy2(p, os.path.join(bak_dir, slot))
            copied += 1
    print(f"[BACKUP] 已备份 {copied} 个原字体到：{bak_dir}")

    slug_dir = os.path.join(BACKUP_ROOT, f"Fonts_SlugCache_{ts}")
    moved = 0
    for pat in ("*.slug", "*.slugo"):
        for fp in glob.glob(os.path.join(WOW_FONTS, pat)):
            os.makedirs(slug_dir, exist_ok=True)
            shutil.move(fp, os.path.join(slug_dir, os.path.basename(fp)))
            moved += 1
    print(f"[CACHE] 已将 {moved} 个旧 .slug/.slugo 字体缓存移入备份（下次启动游戏自动重建）")
    return bak_dir


def install_built(built):
    if wow_running():
        raise SystemExit("检测到魔兽世界正在运行：请完全退出游戏后再安装字体。")
    os.makedirs(WOW_FONTS, exist_ok=True)
    backup_existing_and_clear_slugs()
    mapping = {
        "ARKai_T.ttf":  built["Bold"],
        "ARHei.ttf":    built["Medium"],
        "ARIALN.ttf":   built["Bold"],
        "FRIZQT__.ttf": built["Bold"],
        "ARKai_C.ttf":  built["Black"],
    }
    for slot, src in mapping.items():
        shutil.copy2(src, os.path.join(WOW_FONTS, slot))
        print(f"  [INSTALL] {slot:14s} <- {os.path.basename(src)} ({os.path.getsize(src)/(1024*1024):.2f} MB)")
    print("[DONE] 全符号/全语种补全版鸿蒙字体已安全安装到 5 槽位，重启游戏即生效。")


def main():
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    parser = argparse.ArgumentParser(description="鸿蒙黑体全符号/全语种补字形构建与安装工具")
    parser.add_argument("--src", default=DEFAULT_SRC, help="原版 HarmonyOS_Sans_SC 目录")
    parser.add_argument("--out", default=DEFAULT_OUT, help="补全后字体输出目录")
    parser.add_argument("--install", action="store_true", help="构建校验后直接备份并安装到游戏 Fonts 目录")
    args = parser.parse_args()

    built = build_all(args.src, args.out)
    print("\n=== 严格结构与字形校验 ===")
    verify_font(built["Medium"], os.path.join(args.src, "HarmonyOS_Sans_SC_Medium.ttf"))
    verify_font(built["Bold"],   os.path.join(args.src, "HarmonyOS_Sans_SC_Bold.ttf"))
    verify_font(built["Black"],  os.path.join(args.src, "HarmonyOS_Sans_SC_Black.ttf"))

    if args.install:
        print("\n=== 备份并安装到魔兽世界 5 槽位 ===")
        install_built(built)


if __name__ == "__main__":
    main()

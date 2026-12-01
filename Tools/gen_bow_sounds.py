#!/usr/bin/env python3
"""
kkowoUI — 猎人弓箭技能音效合成器 v3.0（高冲击冷兵器 / 重战弓与猎龙弩建模 · 对标枪械爽感）
声学设计原则（对标 98K / M24 / 喷子 / AWM / 加特林 / 巴雷特实测响度与冲击曲线）：
  • 匹配枪械前 80ms 瞬态冲击（-6.0 ~ -9.0 dB）与厚实低频胸腔震感（30-600Hz 占 45-65%）
  • 彻底摒弃单薄吉他式 Karplus-Strong 中频嗡鸣与 40%+ 刺耳白噪风声；坚持零气声 / 零人声共振
  • 三段式强反馈结构（释放爆点 → 钢弦/箭簇破空 → 穿甲命中/上弦机械收尾）：
      - bow_autoshot.wav  : 重弦猎弓（0.52s，复合弓闷重回弹 + 破空穿靶 + 极轻搭箭卡扣）
      - bow_arcane.wav    : 奥术磁轨弓（0.92s，对标 M24 消音：深潜能量重击 + 钢弦震鸣 + 晶爆碎响）
      - bow_multishot.wav : 重弩三连射（0.85s，对标喷子：三连重弩轰发 + 破甲脆响 + 机械上弦咔哒）
      - bow_aimed.wav     : 百磅重战弓（1.12s，对标 AWM：巨弓炮击低频 + 钢弦裂空 + 穿甲碎铁回响）
      - bow_volley.wav    : 战阵箭雨（5.95s，对标加特林：低频密集重箭齐射与扎甲/入土重节奏，压低刺耳风噪）
      - bow_sniper.wav    : 猎龙重弩（1.18s，对标巴雷特：超高压弩机击发 + 胸腔冲击波 + 78ms 延迟音爆鞭响）
"""
import os
import wave
import numpy as np
from scipy import signal

SR = 32000
OUT_DIR = os.path.join(
    os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
    "Addon", "kkowoUI_Media", "Media", "SpellSounds",
)


def make_time(dur: float) -> np.ndarray:
    return np.arange(int(dur * SR), dtype=np.float64) / SR


def butter_filter(x: np.ndarray, cutoff, btype: str, order: int = 2) -> np.ndarray:
    nyq = SR * 0.5
    if isinstance(cutoff, (tuple, list)):
        wn = [max(24.0, min(cutoff[0], nyq - 200.0)) / nyq,
              max(60.0, min(cutoff[1], nyq - 50.0)) / nyq]
        if wn[1] <= wn[0] + 0.005:
            wn[1] = min(0.98, wn[0] + 0.02)
    else:
        wn = max(24.0, min(cutoff, nyq - 50.0)) / nyq
    sos = signal.butter(order, wn, btype=btype, output="sos")
    return signal.sosfilt(sos, x)


def shift_add(dst: np.ndarray, src: np.ndarray, delay_sec: float, gain: float = 1.0):
    i0 = int(round(delay_sec * SR))
    if i0 >= len(dst) or len(src) == 0:
        return
    if i0 < 0:
        src = src[-i0:]
        i0 = 0
    m = min(len(src), len(dst) - i0)
    if m > 0:
        dst[i0 : i0 + m] += src[:m] * gain


def kinetic_sub_punch(
    dur: float,
    f_start: float = 190.0,
    f_end: float = 46.0,
    pitch_ms: float = 24.0,
    decay_ms: float = 82.0,
    sat: float = 1.85,
) -> np.ndarray:
    """高磅数战弓/重弩释放瞬间胸腔冲击波（类枪口冲击低频，干净厚重、无拖泥带水）。"""
    t = make_time(dur)
    f_inst = f_end + (f_start - f_end) * np.exp(-t / (pitch_ms / 1000.0))
    ph = 2.0 * np.pi * np.cumsum(f_inst) / SR
    body = np.sin(ph) + 0.38 * np.sin(2.0 * ph + 0.4)
    env = np.minimum(1.0, t / 0.0012) * np.exp(-t / (decay_ms / 1000.0))
    sig = np.tanh(body * sat) * env
    return butter_filter(sig, (34.0, 420.0), "bandpass", order=2)


def taut_cable_whip(
    dur: float,
    f_base: float = 148.0,
    decay_ms: float = 95.0,
    tension_drop: float = 0.22,
    seed: int = 11,
) -> np.ndarray:
    """高张力钢缆/重弓弦崩响：短促紧绷、含非谐金属张力瞬态，绝无单薄吉他长嗡音。"""
    t = make_time(dur)
    rng = np.random.default_rng(seed)
    # 弦松手瞬间微下坠张力调制（真实重弓物理）
    f_t = f_base * (1.0 + tension_drop * np.exp(-t / 0.014))
    ph = 2.0 * np.pi * np.cumsum(f_t) / SR
    # 奇偶次紧绷张力泛音，快速按阶衰减
    out = np.zeros_like(t)
    harmonics = [
        (1.00, 1.00, decay_ms),
        (2.01, 0.62, decay_ms * 0.68),
        (3.04, 0.42, decay_ms * 0.45),
        (4.11, 0.28, decay_ms * 0.30),
        (5.22, 0.18, decay_ms * 0.20),
    ]
    for mult, amp, dms in harmonics:
        out += amp * np.sin(mult * ph) * np.exp(-t / (dms / 1000.0))
    # 叠加 10ms 高张力卡扣瞬态爆裂
    burst = butter_filter(rng.standard_normal(len(t)), (1100.0, 7800.0), "bandpass", order=2)
    burst *= np.exp(-t / 0.009)
    sig = (out * 0.72 + burst * 0.85) * np.minimum(1.0, t / 0.0007)
    return np.tanh(sig * 1.45)


def trigger_cam_snap(
    dur: float,
    decay_ms: float = 13.0,
    band: tuple = (1400.0, 10800.0),
    click_hz: float = 2900.0,
    seed: int = 21,
) -> np.ndarray:
    """复合弓滑轮/重弩扳机干脆击发爆裂（高能量锐利起音，赋予枪械级清脆爆破手感）。"""
    t = make_time(dur)
    rng = np.random.default_rng(seed)
    # 主裂响（宽带脆爆，经归一化确保在低频冲击之上依然清脆透亮）
    crisp = butter_filter(rng.standard_normal(len(t)), band, "bandpass", order=2)
    crisp = crisp / (np.max(np.abs(crisp)) + 1e-9)
    crisp *= np.exp(-t / (decay_ms / 1000.0)) * np.minimum(1.0, t / 0.00035)
    # 金属扳机/钢弦卡扣瞬态谐波
    metal = (
        0.75 * np.sin(2.0 * np.pi * click_hz * t) * np.exp(-t / 0.011)
        + 0.55 * np.sin(2.0 * np.pi * (click_hz * 1.58) * t) * np.exp(-t / 0.008)
        + 0.35 * np.sin(2.0 * np.pi * (click_hz * 2.27) * t) * np.exp(-t / 0.006)
    ) * np.minimum(1.0, t / 0.00035)
    return crisp * 1.45 + metal * 0.72


def steel_arrow_slash(
    dur: float,
    span_ms: float = 42.0,
    f_hi: float = 7200.0,
    f_lo: float = 3100.0,
    seed: int = 31,
) -> np.ndarray:
    """极短高频钢羽掠空切裂（严格 >3kHz，杜绝喘气/哈声，只留利箭破风锋利感）。"""
    t = make_time(dur)
    rng = np.random.default_rng(seed)
    raw = butter_filter(rng.standard_normal(len(t)), (f_lo, min(13200.0, f_hi * 1.8)), "bandpass", order=3)
    raw = raw / (np.max(np.abs(raw)) + 1e-9)
    tau = span_ms / 1000.0
    env = np.minimum(1.0, t / 0.0025) * np.exp(-t / tau)
    seg = raw * env
    blade_f = f_lo + (f_hi - f_lo) * np.exp(-t / (tau * 0.65))
    blade = np.sin(2.0 * np.pi * np.cumsum(blade_f) / SR) * env * 0.24
    return seg * 0.85 + blade


def broadhead_impact(
    dur: float,
    heavy: float = 1.0,
    metallic: float = 0.55,
    seed: int = 41,
) -> np.ndarray:
    """箭簇穿甲/钉靶第二拍爽点反馈（低频闷锤入体 + 高亮破甲钢刃脆裂）。"""
    t = make_time(dur)
    rng = np.random.default_rng(seed)
    thud = kinetic_sub_punch(
        dur,
        f_start=155.0 * (0.9 + 0.18 * heavy),
        f_end=48.0,
        pitch_ms=15.0,
        decay_ms=46.0 * (0.75 + 0.30 * heavy),
        sat=1.55,
    )
    crunch = butter_filter(rng.standard_normal(len(t)), (1400.0, 10600.0), "bandpass", order=2)
    crunch = crunch / (np.max(np.abs(crunch)) + 1e-9)
    crunch *= np.exp(-t / 0.016) * np.minimum(1.0, t / 0.0004)
    ring = (
        0.58 * np.sin(2.0 * np.pi * 2340.0 * t) * np.exp(-t / 0.065)
        + 0.45 * np.sin(2.0 * np.pi * 3680.0 * t) * np.exp(-t / 0.048)
        + 0.32 * np.sin(2.0 * np.pi * 5420.0 * t) * np.exp(-t / 0.034)
    ) * np.minimum(1.0, t / 0.0008)
    return thud * (0.62 * heavy) + crunch * (1.05 * heavy) + ring * (metallic * 1.15)


def mechanical_nock_clack(dur: float, crisp_gain: float = 1.0, double: bool = True, seed: int = 51) -> np.ndarray:
    """搭箭/重弩上弦机械双声咔哒（对应 98K 拉栓 / 喷子退壳的清脆机械收尾）。"""
    out = np.zeros(int(dur * SR), dtype=np.float64)
    c1 = trigger_cam_snap(0.06, decay_ms=7.0, band=(2000.0, 11000.0), click_hz=3150.0, seed=seed)
    b1 = kinetic_sub_punch(0.06, f_start=290.0, f_end=135.0, pitch_ms=7.0, decay_ms=14.0, sat=1.15)
    shift_add(out, c1 * 0.92 + b1 * 0.25, 0.000, crisp_gain)
    if double:
        c2 = trigger_cam_snap(0.08, decay_ms=8.5, band=(2400.0, 12000.0), click_hz=4180.0, seed=seed + 1)
        b2 = kinetic_sub_punch(0.08, f_start=340.0, f_end=150.0, pitch_ms=6.0, decay_ms=16.0, sat=1.25)
        shift_add(out, c2 * 1.15 + b2 * 0.32, 0.082, crisp_gain)
    return out


def supersonic_whip_crack(dur: float, seed: int = 61) -> np.ndarray:
    """猎龙弩/狙击箭音爆裂空双峰鞭响（暴烈干燥高频冲击 + 次声压回荡）。"""
    t = make_time(dur)
    rng = np.random.default_rng(seed)
    n1 = butter_filter(rng.standard_normal(len(t)), (1200.0, 12200.0), "bandpass", order=2)
    n1 = n1 / (np.max(np.abs(n1)) + 1e-9)
    e1 = np.minimum(1.0, t / 0.0004) * np.exp(-t / 0.022)
    n2 = butter_filter(rng.standard_normal(len(t)), (2400.0, 13000.0), "bandpass", order=2)
    n2 = n2 / (np.max(np.abs(n2)) + 1e-9)
    t2 = np.maximum(0.0, t - 0.018)
    e2 = (t >= 0.018) * np.minimum(1.0, t2 / 0.0005) * np.exp(-t2 / 0.042)
    boom = kinetic_sub_punch(dur, f_start=145.0, f_end=38.0, pitch_ms=30.0, decay_ms=115.0, sat=1.85)
    return n1 * e1 * 1.65 + n2 * e2 * 1.10 + boom * 0.65


def tight_room_tail(x: np.ndarray, mix: float = 0.14) -> np.ndarray:
    """紧实战场空间早期反射（增加厚重包围感，不拖糊起音瞬态）。"""
    taps = [(0.018, 0.48), (0.037, 0.34), (0.064, 0.22), (0.098, 0.13), (0.142, 0.07)]
    wet = np.zeros_like(x)
    for d_sec, gain in taps:
        d = int(d_sec * SR)
        if d < len(x):
            wet[d:] += x[:-d] * gain
    wet = butter_filter(wet, (90.0, 3800.0), "bandpass", order=1)
    return x * (1.0 - mix * 0.18) + wet * mix


def master_punch_and_save(
    path: str,
    x: np.ndarray,
    target_peak: float = 0.94,
    drive: float = 2.05,
    low_boost: float = 1.04,
    hi_shelf: float = 1.38,
):
    """枪械级母带收口：稳固低频冲击 + 高频清脆增益 + 软削波瞬态增厚 + 精准响度校准。"""
    x = x - np.mean(x)
    x = butter_filter(x, 34.0, "highpass", order=2)
    low = butter_filter(x, 160.0, "lowpass", order=2)
    hi = butter_filter(x, 1800.0, "highpass", order=2)
    x = x + low * (low_boost - 1.0) + hi * (hi_shelf - 1.0)

    peak = np.max(np.abs(x)) + 1e-9
    x = x / peak
    x = np.tanh(x * drive) / np.tanh(drive)
    x = butter_filter(x, 34.0, "highpass", order=2)
    peak2 = np.max(np.abs(x)) + 1e-9
    x = x * (target_peak / peak2)

    fade_in = min(int(0.0008 * SR), len(x) // 8)
    fade_out = min(int(0.025 * SR), len(x) // 4)
    if fade_in > 1:
        x[:fade_in] *= np.linspace(0.0, 1.0, fade_in)
    if fade_out > 1:
        x[-fade_out:] *= np.linspace(1.0, 0.0, fade_out)

    pcm = np.clip(np.round(x * 32767.0), -32768, 32767).astype(np.int16)
    with wave.open(path, "wb") as wf:
        wf.setnchannels(1)
        wf.setsampwidth(2)
        wf.setframerate(SR)
        wf.writeframes(pcm.tobytes())

    win = max(1, int(0.08 * SR))
    punch = np.sqrt(np.max(np.convolve(x ** 2, np.ones(win) / win, mode="valid"))) + 1e-9
    rms = np.sqrt(np.mean(x ** 2)) + 1e-9
    freqs = np.fft.rfftfreq(len(x), 1.0 / SR)
    m2 = np.abs(np.fft.rfft(x)) ** 2
    tot = np.sum(m2) + 1e-12
    sub = np.sum(m2[(freqs >= 30) & (freqs < 150)]) / tot * 100.0
    low_b = np.sum(m2[(freqs >= 150) & (freqs < 600)]) / tot * 100.0
    mid = np.sum(m2[(freqs >= 600) & (freqs < 2500)]) / tot * 100.0
    hi_b = np.sum(m2[(freqs >= 2500) & (freqs < 8000)]) / tot * 100.0
    air = np.sum(m2[freqs >= 8000]) / tot * 100.0
    print(
        f"Wrote {os.path.basename(path):18s} {len(pcm)/SR:4.2f}s {os.path.getsize(path):7d}B"
        f" | rms={20*np.log10(rms):5.1f}dB punch={20*np.log10(punch):5.1f}dB"
        f" | sub={sub:4.1f}% low={low_b:4.1f}% mid={mid:4.1f}% hi={hi_b:4.1f}% air={air:4.1f}%"
    )


def gen_bow_autoshot():
    """自动射击（0.52s）：重复合弓干脆瞬发重击 + 82ms 穿靶脆锤 + 225ms 轻脆搭箭卡扣。"""
    dur = 0.52
    mix = np.zeros(int(dur * SR), dtype=np.float64)
    shift_add(mix, kinetic_sub_punch(0.22, f_start=210.0, f_end=56.0, pitch_ms=18.0, decay_ms=62.0, sat=1.85), 0.000, 0.78)
    shift_add(mix, taut_cable_whip(0.22, f_base=168.0, decay_ms=68.0, tension_drop=0.26, seed=11), 0.000, 0.62)
    shift_add(mix, trigger_cam_snap(0.11, decay_ms=11.0, band=(1500.0, 10200.0), click_hz=3100.0, seed=12), 0.000, 1.15)
    shift_add(mix, steel_arrow_slash(0.14, span_ms=36.0, f_hi=7200.0, f_lo=3400.0, seed=13), 0.006, 0.58)
    shift_add(mix, broadhead_impact(0.20, heavy=0.80, metallic=0.55, seed=14), 0.082, 0.85)
    shift_add(mix, mechanical_nock_clack(0.16, crisp_gain=0.42, double=False, seed=15), 0.225, 1.0)
    return tight_room_tail(mix, mix=0.11)


def gen_bow_arcane():
    """奥术射击（0.92s）：对标 M24 消音——深潜磁轨低频重击 + 钢弦脆震 + 晶莹奥术裂晶爆响。"""
    dur = 0.92
    mix = np.zeros(int(dur * SR), dtype=np.float64)
    shift_add(mix, kinetic_sub_punch(0.32, f_start=185.0, f_end=44.0, pitch_ms=26.0, decay_ms=98.0, sat=1.95), 0.000, 0.88)
    shift_add(mix, taut_cable_whip(0.28, f_base=205.0, decay_ms=85.0, tension_drop=0.22, seed=21), 0.000, 0.56)
    shift_add(mix, trigger_cam_snap(0.11, decay_ms=11.5, band=(2000.0, 11400.0), click_hz=3650.0, seed=22), 0.000, 1.12)
    t = make_time(0.75)
    chime = (
        0.38 * np.sin(2.0 * np.pi * 1318.5 * t) * np.exp(-t / 0.16)
        + 0.32 * np.sin(2.0 * np.pi * 1975.5 * t) * np.exp(-t / 0.20)
        + 0.28 * np.sin(2.0 * np.pi * 2637.0 * t) * np.exp(-t / 0.15)
        + 0.20 * np.sin(2.0 * np.pi * 3951.1 * t) * np.exp(-t / 0.11)
    ) * np.minimum(1.0, t / 0.0025)
    shift_add(mix, chime, 0.006, 0.58)
    shift_add(mix, broadhead_impact(0.28, heavy=0.95, metallic=0.85, seed=23), 0.105, 0.88)
    shift_add(mix, mechanical_nock_clack(0.20, crisp_gain=0.46, double=True, seed=24), 0.340, 1.0)
    return tight_room_tail(mix, mix=0.16)


def gen_bow_multishot():
    """多重射击（0.85s）：对标喷子退壳——三发重弩密集轰射 + 破甲齐中 + 机械上弦咔哒！"""
    dur = 0.85
    mix = np.zeros(int(dur * SR), dtype=np.float64)
    shots = [
        (0.000, 205.0, 52.0, 155.0, 1.05, 31),
        (0.056, 225.0, 58.0, 182.0, 0.95, 32),
        (0.114, 190.0, 48.0, 142.0, 1.08, 33),
    ]
    for delay, fs, fe, fstr, gain, sd in shots:
        shift_add(mix, kinetic_sub_punch(0.20, f_start=fs, f_end=fe, pitch_ms=16.0, decay_ms=56.0, sat=1.80), delay, 0.72 * gain)
        shift_add(mix, taut_cable_whip(0.18, f_base=fstr, decay_ms=58.0, tension_drop=0.25, seed=sd), delay, 0.54 * gain)
        shift_add(mix, trigger_cam_snap(0.10, decay_ms=10.5, band=(1600.0, 10800.0), click_hz=3150.0 + (sd - 31) * 320.0, seed=sd + 10), delay, 1.18 * gain)
        shift_add(mix, steel_arrow_slash(0.11, span_ms=28.0, f_hi=7400.0, f_lo=3600.0, seed=sd + 20), delay + 0.005, 0.48 * gain)
        shift_add(mix, broadhead_impact(0.18, heavy=0.70, metallic=0.68, seed=sd + 30), delay + 0.078, 0.72 * gain)
    shift_add(mix, mechanical_nock_clack(0.22, crisp_gain=0.68, double=True, seed=39), 0.355, 1.0)
    return tight_room_tail(mix, mix=0.14)


def gen_bow_aimed():
    """瞄准射击（1.12s）：对标 AWM——180 磅巨型战弓/弩炮轰发 + 钢弦震荡 + 64ms 瞬发破甲重击 + 445ms 重弩复位。"""
    dur = 1.12
    mix = np.zeros(int(dur * SR), dtype=np.float64)
    shift_add(mix, kinetic_sub_punch(0.42, f_start=176.0, f_end=40.0, pitch_ms=26.0, decay_ms=118.0, sat=2.15), 0.000, 1.06)
    shift_add(mix, taut_cable_whip(0.34, f_base=122.0, decay_ms=105.0, tension_drop=0.28, seed=41), 0.000, 0.70)
    shift_add(mix, trigger_cam_snap(0.13, decay_ms=13.5, band=(1300.0, 10200.0), click_hz=2680.0, seed=42), 0.000, 1.28)
    shift_add(mix, steel_arrow_slash(0.16, span_ms=42.0, f_hi=6800.0, f_lo=3100.0, seed=43), 0.006, 0.58)
    shift_add(mix, broadhead_impact(0.36, heavy=1.18, metallic=0.95, seed=44), 0.064, 0.96)
    shift_add(mix, mechanical_nock_clack(0.24, crisp_gain=0.62, double=True, seed=45), 0.445, 1.0)
    return tight_room_tail(mix, mix=0.18)


def gen_bow_sniper():
    """狙击射击（1.18s）：对标巴雷特——猎龙重弩炸裂击发 + 78ms 超级音爆裂空鞭响 + 钢弓深鸣。"""
    dur = 1.18
    mix = np.zeros(int(dur * SR), dtype=np.float64)
    shift_add(mix, kinetic_sub_punch(0.40, f_start=205.0, f_end=38.0, pitch_ms=24.0, decay_ms=120.0, sat=2.25), 0.000, 1.04)
    shift_add(mix, taut_cable_whip(0.32, f_base=138.0, decay_ms=105.0, tension_drop=0.30, seed=71), 0.000, 0.68)
    shift_add(mix, trigger_cam_snap(0.13, decay_ms=13.0, band=(1400.0, 11200.0), click_hz=3300.0, seed=72), 0.000, 1.32)
    shift_add(mix, supersonic_whip_crack(0.46, seed=73), 0.078, 1.18)
    shift_add(mix, broadhead_impact(0.34, heavy=1.02, metallic=0.95, seed=74), 0.145, 0.85)
    shift_add(mix, mechanical_nock_clack(0.24, crisp_gain=0.65, double=True, seed=75), 0.510, 1.0)
    return tight_room_tail(mix, mix=0.20)


def gen_bow_volley():
    """乱射（5.95s 引导）：对标加特林——密集重战弓齐射 + 厚实低频箭雨砸甲连击，清脆有劲。"""
    dur = 5.95
    mix = np.zeros(int(dur * SR), dtype=np.float64)
    rng = np.random.default_rng(81)

    for k in range(6):
        d = k * 0.056
        shift_add(mix, kinetic_sub_punch(0.17, f_start=185.0 + k * 8.0, f_end=50.0, pitch_ms=15.0, decay_ms=52.0, sat=1.75), d, 0.58)
        shift_add(mix, taut_cable_whip(0.15, f_base=150.0 + k * 12.0, decay_ms=50.0, tension_drop=0.22, seed=90 + k), d, 0.42)
        shift_add(mix, trigger_cam_snap(0.09, decay_ms=9.0, band=(1600.0, 9800.0), click_hz=2850.0 + k * 140.0, seed=100 + k), d, 0.82)

    t_cursor = 0.18
    idx = 0
    while t_cursor < 5.58:
        jitter = float(rng.uniform(-0.014, 0.014))
        t0 = max(0.14, t_cursor + jitter)
        wave_mod = 0.78 + 0.28 * np.sin(2.0 * np.pi * t0 * 1.15)
        gain = float(rng.uniform(0.62, 1.05)) * wave_mod
        heavy = float(rng.uniform(0.72, 1.15))

        shift_add(mix, steel_arrow_slash(0.09, span_ms=24.0, f_hi=6200.0, f_lo=3300.0, seed=200 + idx), t0, 0.28 * gain)
        shift_add(mix, broadhead_impact(0.15, heavy=heavy, metallic=float(rng.uniform(0.40, 0.75)), seed=300 + idx), t0 + 0.022, 0.72 * gain)
        if idx % 3 == 0:
            shift_add(mix, trigger_cam_snap(0.08, decay_ms=8.0, band=(1500.0, 9600.0), click_hz=2700.0 + (idx % 5) * 220.0, seed=400 + idx), t0, 0.62 * gain)

        t_cursor += float(rng.uniform(0.060, 0.082))
        idx += 1

    shift_add(mix, broadhead_impact(0.26, heavy=1.18, metallic=0.75, seed=999), 5.62, 0.92)
    return tight_room_tail(mix, mix=0.13)


def main():
    os.makedirs(OUT_DIR, exist_ok=True)
    master_punch_and_save(os.path.join(OUT_DIR, "bow_autoshot.wav"),  gen_bow_autoshot(),  target_peak=0.95, drive=2.15, low_boost=1.00, hi_shelf=1.42)
    master_punch_and_save(os.path.join(OUT_DIR, "bow_arcane.wav"),    gen_bow_arcane(),    target_peak=0.94, drive=2.05, low_boost=1.02, hi_shelf=1.45)
    master_punch_and_save(os.path.join(OUT_DIR, "bow_multishot.wav"), gen_bow_multishot(), target_peak=0.95, drive=2.15, low_boost=0.96, hi_shelf=1.52)
    master_punch_and_save(os.path.join(OUT_DIR, "bow_aimed.wav"),     gen_bow_aimed(),     target_peak=0.96, drive=2.25, low_boost=1.06, hi_shelf=1.40)
    master_punch_and_save(os.path.join(OUT_DIR, "bow_volley.wav"),    gen_bow_volley(),    target_peak=0.92, drive=1.95, low_boost=1.00, hi_shelf=1.35)
    master_punch_and_save(os.path.join(OUT_DIR, "bow_sniper.wav"),    gen_bow_sniper(),    target_peak=0.97, drive=2.35, low_boost=1.06, hi_shelf=1.48)
    print("All 6 v3.0 high-impact warbow/crossbow spell sounds generated successfully.")


if __name__ == "__main__":
    main()

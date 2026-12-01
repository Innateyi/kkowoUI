#!/usr/bin/env python3
"""
kkowoUI — 猎人弓箭技能音效合成器 v2.0（纯冷兵器物理拨弦建模 · 零气声 / 零人声共振）
设计原则：
  • 彻底移除共振峰带通扫频白噪（消除「喘气/呼气/哈声」）与慢速中低频正弦滑降（消除「啊/嗯」人声听感）
  • 采用 Karplus-Strong 真实弦波导延迟线 + 短促干燥皮革/硬木弓梢瞬态 + 高频(>4.5kHz)极短羽箭锐掠
  • 6 枚 16-bit PCM 32kHz WAV 音效输出至 Addon/kkowoUI_Media/Media/SpellSounds/：
      - bow_autoshot.wav  : 猎弓利弦（自动射击，干脆短促不吵耳）
      - bow_arcane.wav    : 奥术晶弦（奥术射击，清脆弦鸣 + 晶莹高音钟琴）
      - bow_multishot.wav : 三连快弦（多重射击，三声颗粒分明连发）
      - bow_aimed.wav     : 重战弓破甲（瞄准射击，紧实硬木回弹 + 金属破甲锐音）
      - bow_volley.wav    : 齐射箭雨（乱射，6 秒引导，齐射拨弦 + 干脆箭雨入土，零呼吸底噪）
      - bow_sniper.wav    : 猎龙音爆（狙击射击，高压钢弦崩响 + 干燥高频音爆鞭响）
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
        wn = [max(25.0, min(cutoff[0], nyq - 200.0)) / nyq,
              max(60.0, min(cutoff[1], nyq - 50.0)) / nyq]
        if wn[1] <= wn[0] + 0.005:
            wn[1] = min(0.98, wn[0] + 0.02)
    else:
        wn = max(25.0, min(cutoff, nyq - 50.0)) / nyq
    sos = signal.butter(order, wn, btype=btype, output="sos")
    return signal.sosfilt(sos, x)


def ks_bowstring(
    dur: float,
    freq: float,
    damping: float = 0.991,
    brightness: float = 0.55,
    pluck_pos: float = 0.24,
    seed: int = 42,
) -> np.ndarray:
    """Karplus-Strong 真实物理拨弦波导：干脆机械弓弦质感，无任何模拟人声滑音。"""
    n_samples = int(dur * SR)
    period = max(12, int(round(SR / max(60.0, freq))))
    rng = np.random.default_rng(seed)

    # 干燥拨弦激励：短促宽带脉冲 + 拨弦位置梳状抵消（真实弦在 1/4 处松手）
    exc = rng.standard_normal(period)
    exc = butter_filter(exc, 160.0, "highpass", order=2)
    comb_delay = max(2, int(round(period * pluck_pos)))
    if comb_delay < period:
        exc[comb_delay:] -= 0.72 * exc[:-comb_delay]
    # 归一化激励
    exc = exc / (np.max(np.abs(exc)) + 1e-9)

    buf = np.zeros(n_samples + period + 4, dtype=np.float64)
    buf[:period] = exc

    # 一阶阻尼低通弦桥反射（brightness 越高，金属/复合弦泛音越清亮）
    a0 = 0.35 + 0.45 * np.clip(brightness, 0.0, 1.0)
    a1 = 1.0 - a0
    g = float(np.clip(damping, 0.90, 0.9985))

    for i in range(period, n_samples + period):
        buf[i] = g * (a0 * buf[i - period] + a1 * buf[i - period - 1])

    out = buf[period : period + n_samples]
    # 1.2ms 极短平顺起音防爆音 + 自然尾部收束
    t = np.arange(n_samples, dtype=np.float64) / SR
    attack = np.minimum(1.0, t / 0.0012)
    return out * attack


def leather_release_snap(dur: float, decay_ms: float = 4.5, hi_cut: float = 2400.0, seed: int = 10) -> np.ndarray:
    """护指/弓弦离手极短瞬态弹击（仅 3-6ms，全高频，绝无任何气声拖尾）。"""
    t = make_time(dur)
    rng = np.random.default_rng(seed)
    noise = rng.standard_normal(len(t))
    crisp = butter_filter(noise, (hi_cut, 11500.0), "bandpass", order=2)
    env = np.exp(-t / (decay_ms / 1000.0)) * np.minimum(1.0, t / 0.0006)
    return crisp * env


def wood_limb_knock(dur: float, f_body: float = 115.0, decay_ms: float = 26.0, click_hz: float = 980.0) -> np.ndarray:
    """硬木/牛角弓臂回弹紧实短击（纯低频木质敲击，20-35ms 立即收干净）。"""
    t = make_time(dur)
    # 低频硬木箱体冲量（绝不拖长）
    f_inst = f_body * 0.65 + (f_body * 0.85) * np.exp(-t / 0.008)
    ph = 2.0 * np.pi * np.cumsum(f_inst) / SR
    body = np.sin(ph) * np.exp(-t / (decay_ms / 1000.0))
    # 极短 7ms 硬木撞弦清脆木节声
    tap = np.sin(2.0 * np.pi * click_hz * t) * np.exp(-t / 0.007)
    env = np.minimum(1.0, t / 0.001)
    return (body + 0.28 * tap) * env


def feather_air_zip(
    dur: float,
    delay: float = 0.010,
    zip_ms: float = 48.0,
    hp_hz: float = 5200.0,
    seed: int = 99,
) -> np.ndarray:
    """极短高频箭羽破空锐掠（严格 >4.8kHz，仅 35-65ms，彻底杜绝 250-2000Hz 喘气/呼气感）。"""
    t = make_time(dur)
    out = np.zeros_like(t)
    i0 = int(delay * SR)
    n = min(int((zip_ms * 2.8 / 1000.0) * SR), len(t) - i0)
    if n <= 16:
        return out
    rng = np.random.default_rng(seed)
    lt = np.arange(n, dtype=np.float64) / SR
    hi_noise = butter_filter(rng.standard_normal(n), (hp_hz, 13200.0), "bandpass", order=3)
    tau = zip_ms / 1000.0
    env = np.minimum(1.0, lt / 0.004) * np.exp(-lt / tau)
    seg = hi_noise * env
    rms = np.sqrt(np.mean(seg ** 2)) + 1e-9
    out[i0 : i0 + n] = (seg / rms) * 0.14
    return out


def metal_arrow_ping(dur: float, delay: float, freqs_amps_decays, seed: int = 55) -> np.ndarray:
    """纯金属箭头/奥术晶鸣高音泛音（全 >1200Hz 纯清脆铃音，0 气声）。"""
    t = make_time(dur)
    out = np.zeros_like(t)
    lt = np.maximum(0.0, t - delay)
    mask = (t >= delay).astype(np.float64)
    attack = np.minimum(1.0, lt / 0.0025)
    for f0, amp, dec in freqs_amps_decays:
        out += amp * np.sin(2.0 * np.pi * f0 * lt) * np.exp(-lt / dec)
    return out * attack * mask


def crisp_early_reflections(x: np.ndarray, mix: float = 0.10) -> np.ndarray:
    """极克制开阔场地早期反射（不拖糊瞬态）。"""
    taps = [(0.015, 0.42), (0.029, 0.28), (0.047, 0.16)]
    wet = np.zeros_like(x)
    for d_sec, gain in taps:
        d = int(d_sec * SR)
        if d < len(x):
            wet[d:] += x[:-d] * gain
    wet = butter_filter(wet, 4200.0, "lowpass", order=1)
    return x * (1.0 - mix * 0.25) + wet * mix


def finish_and_save(path: str, x: np.ndarray, target_peak: float = 0.86, drive: float = 1.15):
    x = x - np.mean(x)
    x = butter_filter(x, 45.0, "highpass", order=2)
    peak = np.max(np.abs(x)) + 1e-9
    x = x / peak
    x = np.tanh(x * drive) / np.tanh(drive)
    peak2 = np.max(np.abs(x)) + 1e-9
    x = x * (target_peak / peak2)

    fade_in = min(int(0.0012 * SR), len(x) // 8)
    fade_out = min(int(0.028 * SR), len(x) // 4)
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
    print(f"Wrote {os.path.basename(path):20s}  {len(pcm)/SR:.2f}s  {os.path.getsize(path):7d} bytes")


def gen_bow_autoshot():
    """自动射击（0.34s）：利落紧绷的猎弓弦弹 + 干燥护指离弦 + 极短高频羽掠，高频连射绝不烦耳。"""
    dur = 0.34
    string = ks_bowstring(dur, freq=288.0, damping=0.976, brightness=0.58, pluck_pos=0.22, seed=11)
    snap = leather_release_snap(dur, decay_ms=4.2, hi_cut=2600.0, seed=12)
    wood = wood_limb_knock(dur, f_body=128.0, decay_ms=20.0, click_hz=1180.0)
    air = feather_air_zip(dur, delay=0.008, zip_ms=36.0, hp_hz=5600.0, seed=13)
    mix = 0.92 * string + 0.48 * snap + 0.36 * wood + 0.32 * air
    return crisp_early_reflections(mix, mix=0.08)


def gen_bow_arcane():
    """奥术射击（0.68s）：清脆高张力弓弦 + 晶莹奥术星辉钟琴泛音（纯高频清铃，0 气声）。"""
    dur = 0.68
    string = ks_bowstring(dur, freq=342.0, damping=0.984, brightness=0.72, pluck_pos=0.26, seed=21)
    snap = leather_release_snap(dur, decay_ms=4.5, hi_cut=3200.0, seed=22)
    wood = wood_limb_knock(dur, f_body=145.0, decay_ms=18.0, click_hz=1380.0)
    # 纯清亮奥术钟琴和弦（E6 / B6 / E7 / F#7，微双音闪烁）
    chime = metal_arrow_ping(
        dur,
        delay=0.006,
        freqs_amps_decays=[
            (1318.51, 0.34, 0.24),
            (1324.20, 0.22, 0.22),
            (1975.53, 0.28, 0.26),
            (2637.02, 0.20, 0.20),
            (2959.96, 0.14, 0.16),
            (3951.07, 0.08, 0.12),
        ],
        seed=23,
    )
    air = feather_air_zip(dur, delay=0.010, zip_ms=42.0, hp_hz=6400.0, seed=24)
    mix = 0.78 * string + 0.42 * snap + 0.26 * wood + 0.62 * chime + 0.24 * air
    return crisp_early_reflections(mix, mix=0.14)


def gen_bow_multishot():
    """多重射击（0.54s）：三箭密集干脆连发，三声颗粒分明物理拨弦，绝不糊成气声。"""
    dur = 0.54
    n_total = int(dur * SR)
    mix = np.zeros(n_total, dtype=np.float64)
    shots = [
        (0.000, 296.0, 132.0, 1.00, 31),
        (0.052, 338.0, 146.0, 0.92, 32),
        (0.104, 264.0, 118.0, 0.96, 33),
    ]
    for delay, f0, fb, gain, sd in shots:
        sdur = dur - delay
        i0 = int(delay * SR)
        st = ks_bowstring(sdur, freq=f0, damping=0.974, brightness=0.64, pluck_pos=0.23, seed=sd)
        sn = leather_release_snap(sdur, decay_ms=3.8, hi_cut=2800.0, seed=sd + 10)
        wd = wood_limb_knock(sdur, f_body=fb, decay_ms=17.0, click_hz=1240.0)
        ar = feather_air_zip(sdur, delay=0.006, zip_ms=32.0, hp_hz=5800.0, seed=sd + 20)
        seg = gain * (0.88 * st + 0.48 * sn + 0.34 * wd + 0.28 * ar)
        m = min(len(seg), n_total - i0)
        mix[i0 : i0 + m] += seg[:m]
    return crisp_early_reflections(mix, mix=0.10)


def gen_bow_aimed():
    """瞄准射击（0.78s）：百磅重战弓劲射，紧实硬木低频冲击 + 复合钢弦深震 + 破甲锐鸣。"""
    dur = 0.78
    string = ks_bowstring(dur, freq=172.0, damping=0.986, brightness=0.76, pluck_pos=0.19, seed=41)
    string_hi = ks_bowstring(dur, freq=344.0, damping=0.978, brightness=0.82, pluck_pos=0.27, seed=42)
    wood = wood_limb_knock(dur, f_body=92.0, decay_ms=34.0, click_hz=860.0)
    snap = leather_release_snap(dur, decay_ms=5.5, hi_cut=2200.0, seed=43)
    steel = metal_arrow_ping(
        dur,
        delay=0.004,
        freqs_amps_decays=[
            (2480.0, 0.20, 0.085),
            (3720.0, 0.16, 0.065),
            (5160.0, 0.11, 0.045),
        ],
        seed=44,
    )
    air = feather_air_zip(dur, delay=0.010, zip_ms=52.0, hp_hz=5000.0, seed=45)
    mix = 0.86 * string + 0.34 * string_hi + 0.78 * wood + 0.56 * snap + 0.36 * steel + 0.30 * air
    return crisp_early_reflections(mix, mix=0.12)


def gen_bow_sniper():
    """狙击射击（0.82s）：超高压猎龙长弓崩弦 + 85ms 后清脆高频音爆裂空鞭响。"""
    dur = 0.82
    string = ks_bowstring(dur, freq=226.0, damping=0.985, brightness=0.86, pluck_pos=0.18, seed=71)
    wood = wood_limb_knock(dur, f_body=106.0, decay_ms=28.0, click_hz=1040.0)
    snap = leather_release_snap(dur, decay_ms=5.0, hi_cut=2800.0, seed=72)
    # 85ms 处干燥高频音爆裂空鞭响（纯瞬态 14ms，绝非长风声/喘气声）
    t = make_time(dur)
    rng = np.random.default_rng(73)
    ct = np.maximum(0.0, t - 0.085)
    cmask = (t >= 0.085).astype(np.float64)
    crack = butter_filter(rng.standard_normal(len(t)), (2600.0, 11800.0), "bandpass", order=3)
    crack *= np.exp(-ct / 0.014) * np.minimum(1.0, ct / 0.0008) * cmask
    # 清冽钢弦高频泛音
    wire = metal_arrow_ping(
        dur,
        delay=0.002,
        freqs_amps_decays=[
            (1760.0, 0.16, 0.14),
            (3520.0, 0.13, 0.095),
            (5280.0, 0.08, 0.055),
        ],
        seed=74,
    )
    air = feather_air_zip(dur, delay=0.008, zip_ms=44.0, hp_hz=5800.0, seed=75)
    mix = 0.84 * string + 0.58 * wood + 0.52 * snap + 0.62 * crack + 0.34 * wire + 0.24 * air
    return crisp_early_reflections(mix, mix=0.14)


def gen_bow_volley():
    """乱射（5.95s 引导）：开场 5 声清脆齐射拨弦 + 48 枚清晰箭矢破空与入土笃笃声（彻底移除呼吸风噪）。"""
    dur = 5.95
    n_total = int(dur * SR)
    mix = np.zeros(n_total, dtype=np.float64)
    rng = np.random.default_rng(51)

    # 1) 前 0.32s 五声错落齐射拨弦
    for k in range(5):
        d = k * 0.062
        sdur = min(0.36, dur - d)
        i0 = int(d * SR)
        st = ks_bowstring(sdur, freq=255.0 + k * 20.0, damping=0.974, brightness=0.62, pluck_pos=0.22, seed=60 + k)
        sn = leather_release_snap(sdur, decay_ms=4.0, hi_cut=2600.0, seed=70 + k)
        wd = wood_limb_knock(sdur, f_body=120.0 + k * 8.0, decay_ms=18.0, click_hz=1120.0)
        seg = 0.52 * st + 0.30 * sn + 0.22 * wd
        m = min(len(seg), n_total - i0)
        mix[i0 : i0 + m] += seg[:m]

    # 2) 48 枚错落箭矢高频短掠 + 清脆扎地/箭靶木响（绝无低中频气声风床）
    num_arrows = 48
    times = np.sort(rng.uniform(0.12, 5.45, size=num_arrows))
    for idx, t0 in enumerate(times):
        gain = float(rng.uniform(0.45, 0.92))
        hp = float(rng.uniform(4900.0, 7600.0))
        zms = float(rng.uniform(26.0, 44.0))
        seg_dur = 0.16
        ar = feather_air_zip(seg_dur, delay=0.0, zip_ms=zms, hp_hz=hp, seed=200 + idx)
        # 紧接高频掠空后 45ms 一声干脆短促的箭矢入地/木靶笃响
        hit_d = 0.042
        th = wood_limb_knock(seg_dur, f_body=float(rng.uniform(105.0, 175.0)), decay_ms=16.0, click_hz=float(rng.uniform(920.0, 1550.0)))
        th_shift = np.zeros_like(th)
        hd = int(hit_d * SR)
        if hd < len(th):
            th_shift[hd:] = th[:-hd]
        seg = gain * (0.62 * ar + 0.34 * th_shift)
        i0 = int(t0 * SR)
        m = min(len(seg), n_total - i0)
        mix[i0 : i0 + m] += seg[:m]

    return crisp_early_reflections(mix, mix=0.10)


def main():
    os.makedirs(OUT_DIR, exist_ok=True)
    finish_and_save(os.path.join(OUT_DIR, "bow_autoshot.wav"), gen_bow_autoshot(), target_peak=0.84, drive=1.14)
    finish_and_save(os.path.join(OUT_DIR, "bow_arcane.wav"),   gen_bow_arcane(),   target_peak=0.84, drive=1.12)
    finish_and_save(os.path.join(OUT_DIR, "bow_multishot.wav"),gen_bow_multishot(),target_peak=0.86, drive=1.16)
    finish_and_save(os.path.join(OUT_DIR, "bow_aimed.wav"),    gen_bow_aimed(),    target_peak=0.88, drive=1.22)
    finish_and_save(os.path.join(OUT_DIR, "bow_volley.wav"),   gen_bow_volley(),   target_peak=0.82, drive=1.14)
    finish_and_save(os.path.join(OUT_DIR, "bow_sniper.wav"),   gen_bow_sniper(),   target_peak=0.88, drive=1.24)
    print("All 6 v2.0 clean cold-weapon bow spell sounds generated successfully.")


if __name__ == "__main__":
    main()

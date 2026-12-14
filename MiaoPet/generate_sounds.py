#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
摸鱼喵 · 撸宠音效生成脚本（零外部依赖，仅标准库）
生成两个 16-bit / 22.05kHz 单声道 WAV：
  - purr.wav  呼噜声：低通噪声 + 约 24Hz 幅度调制，循环友好
  - meow.wav  喵声：基频滑音 + 谐波 + 轻颤音，一次性播放

设计原则：声音只在用户主动撸宠时由 App 播放；素材本地生成、无授权风险。
重新生成：python3 generate_sounds.py
"""
import math
import os
import random
import struct
import wave

SR = 22050            # 采样率
OUT_DIR = os.path.join(os.path.dirname(os.path.abspath(__file__)), "Resources")


def _write_wav(path, samples):
    """samples: 浮点列表，范围约 [-1, 1]，写成 16-bit PCM。"""
    with wave.open(path, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(SR)
        frames = bytearray()
        for s in samples:
            v = int(max(-1.0, min(1.0, s)) * 32767)
            frames += struct.pack("<h", v)
        w.writeframes(frames)


def _fade(samples, fade_in, fade_out):
    n = len(samples)
    fi = int(SR * fade_in)
    fo = int(SR * fade_out)
    out = list(samples)
    for i in range(fi):
        out[i] *= i / fi if fi else 1.0
    for i in range(fo):
        out[n - 1 - i] *= i / fo if fo else 1.0
    return out


def make_purr():
    """呼噜声：低通白噪声做载体，24Hz 正弦做幅度调制，得到'呼噜噜'节律。"""
    dur = 1.6                      # 秒，稍长便于循环
    n = int(SR * dur)
    random.seed(7)
    lp = 0.0                       # 一阶低通状态
    alpha = 0.06                   # 低通系数，越小越低沉
    carrier = []
    for i in range(n):
        white = random.uniform(-1.0, 1.0)
        lp += alpha * (white - lp)
        carrier.append(lp)

    samples = []
    for i in range(n):
        t = i / SR
        # 24Hz 调制，叠加一点二次谐波让节律更自然
        mod = 0.55 + 0.45 * math.sin(2 * math.pi * 24.0 * t)
        mod += 0.12 * math.sin(2 * math.pi * 48.0 * t)
        samples.append(carrier[i] * mod * 3.2)

    # 首尾淡入淡出，循环时无爆音
    samples = _fade(samples, 0.12, 0.12)
    # 整体音量收敛
    peak = max(abs(s) for s in samples) or 1.0
    samples = [s / peak * 0.55 for s in samples]
    return samples


def make_meow():
    """喵声：基频滑音 + 三次谐波 + 轻颤音，模拟一声乖巧的'喵'。"""
    dur = 0.72
    n = int(SR * dur)
    samples = []
    for i in range(n):
        t = i / SR
        p = t / dur                          # 归一化进度 0..1
        # 基频包络：起音略低 → 快速上扬 → 缓缓下滑
        if p < 0.18:
            f0 = 480 + (860 - 480) * (p / 0.18)
        elif p < 0.45:
            f0 = 860
        else:
            f0 = 860 - (860 - 470) * ((p - 0.45) / 0.55)
        # 颤音
        f0 += 14 * math.sin(2 * math.pi * 5.5 * t)
        phase = 2 * math.pi * f0 * t
        # 谐波叠加：基频为主，2/3 次谐波递减
        wave = (math.sin(phase)
                + 0.32 * math.sin(2 * phase)
                + 0.12 * math.sin(3 * phase))
        # 幅度包络：快起音、 sustain、缓-release
        if p < 0.06:
            env = p / 0.06
        elif p < 0.55:
            env = 1.0
        else:
            env = (1.0 - p) / 0.45
        samples.append(wave * env * 0.5)

    samples = _fade(samples, 0.01, 0.03)
    peak = max(abs(s) for s in samples) or 1.0
    samples = [s / peak * 0.7 for s in samples]
    return samples


def main():
    os.makedirs(OUT_DIR, exist_ok=True)
    purr_path = os.path.join(OUT_DIR, "purr.wav")
    meow_path = os.path.join(OUT_DIR, "meow.wav")
    _write_wav(purr_path, make_purr())
    _write_wav(meow_path, make_meow())
    for p in (purr_path, meow_path):
        print("生成 %s (%d 字节)" % (p, os.path.getsize(p)))


if __name__ == "__main__":
    main()

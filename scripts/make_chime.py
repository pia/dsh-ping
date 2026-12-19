"""Generate assets/dingdong.wav: a soft two-note 'ding-dong' chime.

Run with:  python scripts/make_chime.py
The WAV is committed so the plugin needs no Python at runtime.
"""
from __future__ import annotations

import math
import struct
import wave
from pathlib import Path

SAMPLE_RATE = 44100
DURATION = 1.5


def add_note(buffer: list[float], start: float, freq: float, length: float, gain: float) -> None:
    first = int(start * SAMPLE_RATE)
    count = int(length * SAMPLE_RATE)
    # Two slightly inharmonic partials give a bell-like, not sine-like, tone.
    for i in range(count):
        t = i / SAMPLE_RATE
        attack = min(1.0, t / 0.004)
        envelope = attack * math.exp(-t / 0.22)
        tone = (
            math.sin(2 * math.pi * freq * t)
            + 0.32 * math.sin(2 * math.pi * freq * 2.0 * t) * math.exp(-t / 0.10)
            + 0.12 * math.sin(2 * math.pi * freq * 3.0 * t) * math.exp(-t / 0.06)
        )
        index = first + i
        if index < len(buffer):
            buffer[index] += gain * envelope * tone


def main() -> None:
    buffer = [0.0] * int(DURATION * SAMPLE_RATE)
    # Higher "ding" followed by a lower "dong".
    add_note(buffer, start=0.00, freq=987.77, length=0.55, gain=0.55)  # B5
    add_note(buffer, start=0.34, freq=783.99, length=0.95, gain=0.62)  # G5

    peak = max(abs(value) for value in buffer) or 1.0
    scale = 0.85 / peak
    samples = [int(max(-1.0, min(1.0, value * scale)) * 32767) for value in buffer]

    target = Path(__file__).resolve().parent.parent / "assets" / "dingdong.wav"
    target.parent.mkdir(parents=True, exist_ok=True)
    with wave.open(str(target), "wb") as handle:
        handle.setnchannels(1)
        handle.setsampwidth(2)
        handle.setframerate(SAMPLE_RATE)
        handle.writeframes(b"".join(struct.pack("<h", sample) for sample in samples))
    print(f"wrote {target} ({target.stat().st_size} bytes)")


if __name__ == "__main__":
    main()

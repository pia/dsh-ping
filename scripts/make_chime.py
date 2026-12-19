"""Generate assets/chime.wav: a soft, gentle ascending marimba-like arpeggio.

Run with:  python scripts/make_chime.py
The WAV is committed so the plugin needs no Python at runtime.
"""
from __future__ import annotations

import math
import struct
import wave
from pathlib import Path

SAMPLE_RATE = 44100
DURATION = 1.9

# D major arpeggio: D5, F#5, A5, D6 — rising, warm, unmistakably a "ping".
NOTES = [
    # (start seconds, frequency Hz, length seconds, gain, decay seconds)
    (0.000, 587.33, 1.105, 0.50, 0.42),
    (0.105, 739.99, 1.105, 0.50, 0.42),
    (0.210, 880.00, 1.105, 0.52, 0.42),
    (0.315, 1174.66, 1.500, 0.62, 0.62),
]
PARTIALS = ((2, 0.16), (3, 0.05), (4, 0.015))


def add_note(buffer: list[float], start: float, freq: float, length: float, gain: float, decay: float) -> None:
    first = int(start * SAMPLE_RATE)
    count = int(length * SAMPLE_RATE)
    for i in range(count):
        t = i / SAMPLE_RATE
        attack = min(1.0, t / 0.006)
        envelope = attack * math.exp(-t / decay)
        tone = math.sin(2 * math.pi * freq * t)
        for harmonic, weight in PARTIALS:
            tone += weight * math.sin(2 * math.pi * freq * harmonic * t) * math.exp(-t / (decay * 0.55))
        index = first + i
        if index < len(buffer):
            buffer[index] += gain * envelope * tone


def main() -> None:
    buffer = [0.0] * int(DURATION * SAMPLE_RATE)
    for start, freq, length, gain, decay in NOTES:
        add_note(buffer, start=start, freq=freq, length=length, gain=gain, decay=decay)

    peak = max(abs(value) for value in buffer) or 1.0
    scale = 0.62 / peak  # softer than the old doorbell chime
    samples = [int(max(-1.0, min(1.0, value * scale)) * 32767) for value in buffer]

    target = Path(__file__).resolve().parent.parent / "assets" / "chime.wav"
    target.parent.mkdir(parents=True, exist_ok=True)
    with wave.open(str(target), "wb") as handle:
        handle.setnchannels(1)
        handle.setsampwidth(2)
        handle.setframerate(SAMPLE_RATE)
        handle.writeframes(b"".join(struct.pack("<h", sample) for sample in samples))
    print(f"wrote {target} ({target.stat().st_size} bytes)")


if __name__ == "__main__":
    main()

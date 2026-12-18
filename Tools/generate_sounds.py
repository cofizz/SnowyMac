#!/usr/bin/env python3
"""Generate Hearthlight's sound set with ElevenLabs (text-to-sound v3).

The API key is read from an env file (ELEVENLABS_API_KEY=...) given with --env, or from the
environment. It is never printed, logged or copied. Output: Resources/Sounds/raw/<name>.wav
(not committed). Existing files are skipped, so re-runs cost nothing.
Tools/master_sounds.sh then turns the raw files into the bundled Resources/Sounds/<name>.wav.

Usage: python3 -I Tools/generate_sounds.py --env /path/to/.env [--only name ...]
"""
import argparse, json, os, sys, time, urllib.request, urllib.error, wave
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "Resources" / "Sounds" / "raw"

# name: (prompt, seconds, loop, prompt_influence)
SOUNDS = {
    # Continuous layers (seamless loops)
    "fire_loop": ("Cozy wood fire crackling in a stone fireplace, gentle crackles, soft pops and a warm low roar, close indoor recording, calm, no music", 20, True, 0.5),
    "plough_loop": ("Tiny vintage snowplough engine chugging steadily at low speed, soft muffled diesel putter, cute and small, no music", 8, True, 0.5),
    "bells_loop": ("Sleigh bells jingling in a gentle galloping rhythm, bright and magical, light and airy, distant, no music", 8, True, 0.5),
    "scrape_loop": ("Plastic ice scraper scraping frost off a car windshield, continuous crisp scraping texture", 4, True, 0.6),
    # One-shots (several takes of frequent ones, for natural variety)
    "crunch_1": ("Hands packing a snowball, short crisp snow crunch", 0.8, False, 0.7),
    "crunch_2": ("Squeezing fresh powder snow into a ball, crunchy squeak", 0.8, False, 0.7),
    "crunch_3": ("Small crunch of compacted snow", 0.6, False, 0.7),
    "thud_1": ("Snowball landing softly on packed snow, soft muffled thump", 0.6, False, 0.7),
    "thud_2": ("Soft heavy thud of a snow lump dropping onto snow", 0.6, False, 0.7),
    "pat_1": ("Gently patting packed snow with a gloved hand, single soft pat", 0.5, False, 0.7),
    "pat_2": ("Soft pat on a snowman, muffled snow tap", 0.5, False, 0.7),
    "splat_1": ("Snowball splatting and bursting apart on impact, powdery", 0.8, False, 0.7),
    "splat_2": ("Wet snowball smacking and breaking into powder", 0.8, False, 0.7),
    "chime": ("Warm magical sparkle chime, short whimsical celesta flourish rising, gentle and cozy", 2.2, False, 0.6),
    "pop": ("Gift box lid popping open with a soft paper whoosh and a little magical sparkle", 1.5, False, 0.6),
    "confetti": ("Party popper burst with paper confetti fluttering", 1.5, False, 0.6),
    "beep": ("Two short friendly toots from a tiny toy vehicle horn", 1.0, False, 0.7),
    "crackle_1": ("Single sharp wood pop and crackle from a fireplace log", 0.7, False, 0.7),
    "crackle_2": ("Loud sharp crack of a burning log splitting in a fireplace, bright pop with sparks, close", 0.8, False, 0.8),
    "freeze": ("Ice crystals forming and spreading across a glass window, crisp crackling frost with a delicate magical shimmer", 3.0, False, 0.6),
    "thaw": ("Frost melting off glass, soft ice cracking and gentle water drips", 2.5, False, 0.6),
}


def load_key(env_path):
    if env_path:
        for line in Path(env_path).read_text().splitlines():
            line = line.strip()
            if line.startswith("ELEVENLABS_API_KEY="):
                return line.split("=", 1)[1].strip().strip('"').strip("'")
    return os.environ.get("ELEVENLABS_API_KEY")


def generate(key, prompt, seconds, loop, influence):
    body = json.dumps({
        "text": prompt,
        "model_id": "eleven_text_to_sound_v3",
        "duration_seconds": seconds,
        "prompt_influence": influence,
        "loop": loop,
    }).encode()
    req = urllib.request.Request(
        "https://api.elevenlabs.io/v1/sound-generation?output_format=wav_44100",
        data=body, method="POST",
        headers={"xi-api-key": key, "Content-Type": "application/json"})
    for attempt in range(4):
        try:
            with urllib.request.urlopen(req, timeout=180) as r:
                return r.read()
        except urllib.error.HTTPError as e:
            msg = e.read()[:300].decode(errors="replace")
            if e.code == 429 and attempt < 3:
                time.sleep(5 * (attempt + 1)); continue
            raise SystemExit(f"API error {e.code}: {msg}")
    raise SystemExit("gave up after retries")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--env")
    ap.add_argument("--only", nargs="*")
    a = ap.parse_args()
    key = load_key(a.env)
    if not key:
        sys.exit("ELEVENLABS_API_KEY not found")
    OUT.mkdir(parents=True, exist_ok=True)
    names = a.only or list(SOUNDS)
    for name in names:
        prompt, secs, loop, infl = SOUNDS[name]
        wav = OUT / f"{name}.wav"
        if wav.exists():
            print(f"skip {name} (exists)"); continue
        data = generate(key, prompt, secs, loop, infl)
        if data[:4] != b"RIFF":
            raise SystemExit(f"{name}: unexpected response format {data[:4]!r}")
        wav.write_bytes(data)
        with wave.open(str(wav)) as w:
            print(f"ok   {name}: {w.getnframes() / w.getframerate():.2f}s, {w.getnchannels()} ch, {w.getframerate()} Hz")


if __name__ == "__main__":
    main()

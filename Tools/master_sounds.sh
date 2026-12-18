#!/bin/bash
# Masters Resources/Sounds/raw/*.wav → Resources/Sounds/*.wav
# One-shots: trim leading silence, level to a loudness target, peak-limit, 15 ms tail fade.
# Loops: gain + limiter only (edges untouched so the seam stays seamless).
set -euo pipefail
cd "$(dirname "$0")/../Resources/Sounds"
target() {
  case "$1" in
    fire_loop) echo -30 ;; plough_loop|bells_loop) echo -31 ;; scrape_loop) echo -29 ;;
    chime|pop|confetti|freeze|thaw) echo -22 ;;
    beep) echo -25 ;;
    *) echo -24 ;;    # crunch, thud, pat, splat, crackle
  esac
}
for f in raw/*.wav; do
  n=$(basename "$f" .wav)
  measured=$(ffmpeg -nostats -i "$f" -af ebur128 -f null - 2>&1 | awk '/^ +I:/{v=$2} END{print v}')
  t=$(target "$n")
  gain=$(echo "$t - ($measured)" | bc -l)
  if [[ "$n" == *_loop ]]; then
    af="volume=${gain}dB,alimiter=limit=0.79:level=false"
  else
    dur=$(ffprobe -v error -show_entries format=duration -of csv=p=0 "$f")
    af="silenceremove=start_periods=1:start_threshold=-48dB:start_silence=0.004,volume=${gain}dB,alimiter=limit=0.79:level=false,areverse,afade=t=in:d=0.015,areverse"
  fi
  ffmpeg -loglevel error -y -i "$f" -af "$af" -c:a pcm_s16le -ar 44100 "$n.wav"
done
echo "mastered $(ls *.wav | wc -l | tr -d ' ') files"

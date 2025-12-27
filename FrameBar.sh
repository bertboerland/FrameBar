#!/usr/bin/env bash
set -euo pipefail

# =========================
# Configuration
# =========================
WIDTH=1100
HEIGHT=300

# Optional: crop away top/bottom UI or letterbox areas before averaging.
# Set CROP_TOP/CROP_BOTTOM in fractions of the frame height.
# Example: CROP_TOP=0.10 and CROP_BOTTOM=0.10 removes 10% top and 10% bottom.
CROP_TOP=0.00
CROP_BOTTOM=0.00

# =========================
# Dependency checks
# =========================
for cmd in ffmpeg ffprobe magick awk; do
  command -v "$cmd" >/dev/null 2>&1 || { echo "Missing dependency in PATH: $cmd"; exit 1; }
done

shopt -s nullglob
MP4_FILES=( *.mp4 )
if [ "${#MP4_FILES[@]}" -eq 0 ]; then
  echo "No MP4 files found in the current directory."
  exit 1
fi

# =========================
# Helpers
# =========================

# Count frames using showinfo (works even when FPS metadata is missing / VFR).
count_frames_showinfo() {
  local f="$1"
  ffmpeg -hide_banner -loglevel info -i "$f" \
    -map 0:v:0 -an -sn -dn \
    -vf showinfo -f null - 2>&1 | \
  awk '
    {
      if (match($0, /n[:=][0-9]+/)) {
        s = substr($0, RSTART, RLENGTH)
        gsub(/n[:=]/, "", s)
        last = s
      }
    }
    END {
      if (last == "") exit 1
      print last + 1
    }'
}

# =========================
# Main loop
# =========================
for INPUT in "${MP4_FILES[@]}"; do
  BASENAME="${INPUT%.mp4}"
  OUTPUT="${BASENAME}.jpg"

  echo
  echo "Processing: $INPUT -> $OUTPUT"
  echo "  Counting frames (showinfo)..."

  TOTAL_FRAMES="$(count_frames_showinfo "$INPUT" || true)"
  if [[ -z "$TOTAL_FRAMES" || ! "$TOTAL_FRAMES" =~ ^[0-9]+$ || "$TOTAL_FRAMES" -le 0 ]]; then
    echo "  Skipping: could not determine frame count."
    continue
  fi

  STEP=$(( TOTAL_FRAMES / WIDTH ))
  [ "$STEP" -lt 1 ] && STEP=1

  echo "  Frames     : $TOTAL_FRAMES"
  echo "  Frame step : $STEP"
  echo "  Rendering..."

  # Build an ffmpeg crop expression based on fractions.
  # If CROP_TOP/BOTTOM are 0, this becomes a no-op crop (full height).
  CROP_EXPR="crop=w=iw:h=ih*(1-${CROP_TOP}-${CROP_BOTTOM}):x=0:y=ih*${CROP_TOP}"

  # Solid-color barcode approach:
  # 1) Optional crop (remove UI/letterbox)
  # 2) Select ~WIDTH frames
  # 3) Average the whole frame down to 1x1 (single color)
  # 4) Stretch that 1x1 to 1xHEIGHT (solid vertical stripe)
  # 5) Append stripes into the final barcode
  #
  # Critical detail: the comma in mod(n,STEP) must be escaped as \, for ffmpeg expressions.
  ffmpeg -hide_banner -loglevel error -i "$INPUT" \
    -vf "${CROP_EXPR},select=not(mod(n\\,${STEP})),scale=1:1:flags=area,scale=1:${HEIGHT}:flags=neighbor,setpts=N/(FRAME_RATE*TB)" \
    -f image2pipe -vcodec ppm - | \
  magick ppm:- +append -resize ${WIDTH}x${HEIGHT}\! "$OUTPUT"

  echo "  Done."
done

echo
echo "All videos processed."

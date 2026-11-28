#!/bin/sh
# Fabrique les médias du mode démo (Demo/media, servis par Git LFS, hors du build) à partir des films libres du Blender Studio
# (CC BY, download.blender.org) : un extrait par titre, des affiches et des fonds tirés des images.
# Usage : ./make-assets.sh <dossier des films téléchargés>
set -eu
SRC=${1:?dossier source}; OUT="$(cd "$(dirname "$0")/.." && pwd)/Demo/media"; mkdir -p "$OUT"
cd "$SRC"
# clip <source> <id> <début> <durée> [srt langue]...
clip() {
  src=$1 id=$2 start=$3 len=$4; shift 4
  set -- "$@"; inputs="" maps="" meta="" n=1
  while [ $# -ge 2 ]; do
    inputs="$inputs -ss $start -i $1"; maps="$maps -map $n:s"; meta="$meta -metadata:s:s:$((n-1)) language=$2"
    n=$((n+1)); shift 2
  done
  ffmpeg -v error -y -ss "$start" -i "$src" $inputs -t "$len" -map 0:v:0 -map 0:a:0 $maps \
    -vf scale=1280:-2 -c:v libx264 -preset slow -crf 28 -pix_fmt yuv420p -c:a aac -b:a 96k -ac 2 \
    -c:s mov_text $meta -map_chapters -1 -dn -write_tmcd 0 -movflags +faststart "$OUT/demo-$id.mp4"
}
# still <source> <secondes> <nom> [centre horizontal 0…1 pour une affiche 2:3]
still() {
  if [ $# -ge 4 ]; then f="crop=ih*2/3:ih:iw*$4-ih/3:0,scale=500:-2"; else f="scale=1280:-2"; fi
  ffmpeg -v error -y -ss "$2" -i "$1" -frames:v 1 -vf "$f" -q:v 4 "$OUT/demo-$3.jpg"
}
clip tos.mov tos 15 60 tos.en.srt eng tos.fr.srt fre
clip Sintel.2010.720p.mkv sintel 100 60 sintel.en.srt eng sintel.fr2.srt fre
clip ed.mov ed 30 45
clip big_buck_bunny_720p_h264.mov bbb 90 45
still tos.mov 180 tos-Backdrop;  still tos.mov 180 tos-Primary 0.6
still Sintel.2010.720p.mkv 270 sintel-Backdrop; still Sintel.2010.720p.mkv 270 sintel-Primary 0.47
still ed.mov 30 ed-Primary; still big_buck_bunny_720p_h264.mov 120 bbb-Primary
still big_buck_bunny_720p_h264.mov 60 shorts-Backdrop; still big_buck_bunny_720p_h264.mov 180 shorts-Primary 0.5
ls -la "$OUT"

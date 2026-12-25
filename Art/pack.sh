#!/bin/bash
# pack.sh <folder with the renders>: gathers them into the picture files in Resources/Art. The order is the one the app counts by.
# The telegraph's pictures are expected in <folder>/tele, those of the plant in <folder>/plant, those of the panel in <folder>/panel.
set -e; HERE="$(cd "$(dirname "$0")" && pwd)"; R="$1"; OUT="${2:-$HERE/../Resources/Art}"; mkdir -p "$OUT"; T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
PACK="${PACK:-$T/pack}"; [ -x "$PACK" ] || xcrun swiftc -O -o "$PACK" "$HERE/pack.swift"
for look in day night; do
  s=""; deep=1.7; shine=0.28; ground=E4ECE5; plate=F4F7F1; line=0.42*0.12; [ $look = night ] && s="-night" && deep=1.3 && shine=0.9 && ground=0E1815 && plate=15231E && line=0.62*0.3

  if [ -s "$R/tele/base$s.png" ]; then
    # The engine telegraph: the base, the glass, nine views of each rider, then thirteen of the pointer
    l=("soft*0.03*$deep:$R/tele/base$s.png" "screen*$shine:$R/tele/glass$s.png"); for m in cpu gpu memory; do for k in 0 1 2 3 4 5 6 7 8; do l+=("soft*0.08:$R/tele/mark-$m-$k$s.png"); done; done
    near=""; for k in $(seq 0 4 48); do f=$(printf "$R/tele/hand-%02d$s.png" $k); [ -s "$f" ] && near="$f" || echo "  missing: $(basename "$f")"; l+=("soft*0.06:$near"); done
    "$PACK" "$OUT/telegraph-$look.parts" "${l[@]}"
  fi

  if [ $look = day ] && [ -s "$R/tele/icon.png" ]; then
    # The icon: the plate with lettering, the plate without, the glass, then the pointer
    l=("$R/tele/icon.png" "$R/tele/icon-plain.png" "screen*0.34:$R/tele/glass.png"); for k in $(seq 0 4 48); do l+=("soft*0.06:$(printf "$R/tele/hand-%02d.png" $k)"); done; "$PACK" "$OUT/icon-day.parts" "${l[@]}"
  fi

  x() { sips -g pixelWidth "$P/$1$s-0.png" | awk -v w=$2 '/pixelWidth/ { printf "%d", $2 / w + 0.5 }'; }              # pixels to a unit
  part() { echo "matte*${3:-0.10}:$P/$1$s-0.png,$P/$1$s-1.png@$2"; }                                                  # a part on the ground it stands on
  onto() { echo "over*${4:-0.10}:$P/$1$s-0.png,$P/$1$s-1.png,$P/$2$s-0.png,$P/$2$s-1.png@$3"; }                        # what turns one part into another
  core() { awk -v u=$1 -v x=$2 -v y=$3 -v w=$4 -v h=$5 'BEGIN { printf "!%d,%d,%d,%d", x*u+0.5, y*u+0.5, w*u+0.5, h*u+0.5 }'; }
  cut() { awk -v u=$1 -v x=$2 -v y=$3 -v w=$4 -v h=$5 'BEGIN { printf "/%d,%d,%d,%d", x*u+0.5, y*u+0.5, w*u+0.5, h*u+0.5 }'; }
  P="$R/panel"
  if [ -s "$P/window$s-0.png" ]; then
    # Windows, slots, keys up and down, rails and the vessel with their fillings, and the collar. The sheet in a window and the face of a key are brought to one even colour.
    sheet=F7F9F3; well=F4F7F1; key=F8FAF5; low=E9EFE8; alike=1; [ $look = night ] && sheet=09110F && well=0A1411 && key=20332C && low=182721 && alike=0; u=200
    even() { echo "matte*0.10*$3:$P/$1$s-0.png,$P/$1$s-1.png@$ground=$2"; }
    hollow="$(even slot "$well*0.55" $alike)!24,24,180,100,6"; [ $look = day ] && [ -s "$P/recess-0.png" ] && hollow="relief*0.10:$P/recess$s-0.png@$ground=$well*0.4!24,24,180,100,6"; [ $look = night ] && [ -s "$P/bezel$s-0.png" ] && hollow="$(even bezel "$well*0.55" $alike)!24,24,180,100,6"
    l=("$(even window $sheet 0)!40,40,360,200,9" "$hollow" "$(even key $key $alike)" "$(even pressed $low $alike)")
    for m in rail filling; do l+=("$(part $m $ground 0.2)"); done; for m in vessel wine collar; do l+=("$(part $m $ground 0.1)"); done; [ -s "$P/tile$s-0.png" ] && l+=("$(even tile "808080*0*1" 0)")
    if [ -s "$P/box-on$s-0.png" ]; then q=1.04; [ $look = night ] && q=1.5; l+=("relief*0.18*$q:$P/box-off$s-0.png@$ground!79,79,130,130,27" "relief*0.18*$q:$P/box-on$s-0.png@$ground!79,79,130,130,27"); fi
    "$PACK" "$OUT/panel-$look.parts" "${l[@]}" ${PNG:+--png "$PNG-panel-$look"}
  fi
  if [ -s "$P/grain$s.png" ]; then
    # The wall: a piece of the powder coat that repeats, then the edges of the plates that stand on it, the sidebar's and the inspector's
    side=D3DFD6; relief=1.5; [ $look = night ] && side=0A1310 && relief=0.9
    "$PACK" "$OUT/wall-$look.parts" "coat*$relief:$P/grain$s.png@$ground" "edge*1:$P/proud$s-0.png@$ground=$side" "edge*-1:$P/right$s-0.png@$ground=$ground" ${PNG:+--png "$PNG-wall-$look"}
  fi

  P="$R/counter"
  if [ -s "$P/drum-0$s.png" ]; then
    # The counters: the brass frame, the drums 0 to 9 and a blank one, then the narrow plates with a point, a colon and nothing
    key=F8FAF5; [ $look = night ] && key=20332C; l=("$(part frame $key)"); for k in 0 1 2 3 4 5 6 7 8 9 10; do l+=("$P/drum-$k$s.png"); done; for k in 0 1 2; do l+=("$P/slim-$k$s.png"); done
    "$PACK" "$OUT/counter-$look.parts" "${l[@]}" ${PNG:+--png "$PNG-counter-$look"}
  fi

  P="$R/${PLANT:-plant}"; [ -s "$P/tube-empty$s-0.png" ] || continue
  l=("$(part tube-empty $plate)" "$(onto tube-empty tube-level $plate "0.10*0.35")$(core $(x tube-level 0.44) 0.158 0 0.124 1.64)$(cut $(x tube-level 0.44) 0 0.75 0.44 0.57)" "$(part lamp-off $plate)" "$(onto lamp-off lamp-on $plate)")
  l+=("$(part jar-empty $ground 0.05)"); for m in wired apps compressed cached; do l+=("$(onto jar-empty jar-$m $ground 0.05)"); done
  l+=("$(part pipe $ground 0.2)"); for m in memory disk network; do l+=("$(part slug-$m $ground 0.2)"); done
  l+=("$(part sight-empty $plate 0.2)" "$(onto sight-empty sight-level $plate "0.2*0.5")$(core $(x sight-level 1.80) 0 0.110 1.80 0.140)$(cut $(x sight-level 1.80) 0.40 0 0.70 0.36)" "$(part plate $ground 0.05)=$plate" "$(part fan $ground)" "$P/rotor$s.png")
  u=$(x jar-cap 2.20); strip=$(cut $u 0 0.806 2.20 0.18)      # the surface on top, and the line where one liquid stands on another
  l+=("$(onto jar-empty jar-cap $ground 0.05)$strip" "seam*$line:$P/jar-pair$s-0.png,$P/jar-compressed$s-0.png,$P/jar-apps$s-0.png!$(awk -v u=$u 'BEGIN { printf "%.1f,%.1f", 0.8518 * u, 0.9402 * u }')$strip~$((u / 50)),$((u / 50))")
  "$PACK" "$OUT/plant-$look.parts" "${l[@]}" ${PNG:+--png "$PNG-$look"}
done

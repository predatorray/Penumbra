#!/bin/bash
# Downloads the segmentation and depth models into Penumbra/Models (about 145 MB, Apache 2.0).
# The app builds and runs without them: object selection falls back to a simpler method, and the sky,
# landscape and depth tools report that their model is missing.
# Every file is pinned to a revision and checked against Scripts/models.txt. Safe to run again.
set -euo pipefail
cd "$(dirname "$0")/.."

sha() { if command -v shasum >/dev/null; then shasum -a 256 "$1"; else sha256sum "$1"; fi | cut -d' ' -f1; }

fetch() {
    local want=$1 repo=$2 revision=$3 file=$4 out="Penumbra/Models/$4"
    if [ -f "$out" ] && [ "$(sha "$out")" = "$want" ]; then return 0; fi
    mkdir -p "$(dirname "$out")"
    curl -fsSL --retry 3 -o "$out.part" "https://huggingface.co/$repo/resolve/$revision/$file"
    if [ "$(sha "$out.part")" != "$want" ]; then
        rm -f "$out.part"
        echo "Checksum mismatch: $file" >&2
        return 1
    fi
    mv "$out.part" "$out"
    echo "  $file"
}

echo "Fetching models..."
pids=()
while read -r want repo revision file; do
    fetch "$want" "$repo" "$revision" "$file" &
    pids+=($!)
done < Scripts/models.txt
failed=0
for pid in "${pids[@]}"; do wait "$pid" || failed=1; done
if [ $failed = 1 ]; then echo "Some models did not download. Run this again." >&2; exit 1; fi
echo "Models are ready."

#!/usr/bin/env bash
# Builds Plunder's cover packs: one <KEY>.zip per console (index.tsv + covers/*.webp)
# and manifest.json, from libretro-thumbnails' front covers.
#
#   build-packs.sh ARTPACK OUT_DIR [--only KEY] [--limit N]
#
#   ARTPACK   the artpack tool built from Plunder (tools/art/build.sh)
#   --only    build one console (testing)
#   --limit   fetch at most N new covers per console (testing; the index still lists every game)
#
# Env: REPO (owner/name of this repo, for release URLs), TAG (release tag, default
# packs-<today>), GH_TOKEN (optional, raises the GitHub API rate limit), PREVIOUS_BASE
# (where last week's packs are; default this repo's latest release).
#
# Safety: a console whose libretro listing fails, or whose pack would shrink by more
# than 20%, keeps last week's pack.
set -euo pipefail

artpack=$(realpath "$1"); out=$(realpath -m "$2"); shift 2
only=""; limit=0
while [ $# -gt 0 ]; do
    case "$1" in
        --only) only=$2; shift 2;;
        --limit) limit=$2; shift 2;;
        *) echo "unknown option $1" >&2; exit 2;;
    esac
done
here=$(cd "$(dirname "$0")" && pwd)
REPO=${REPO:-StefanAngelovski/plunder-art}
TAG=${TAG:-packs-$(date -u +%F)}
version=$(grep -oE "[0-9]{4}-[0-9]{2}-[0-9]{2}$" <<<"$TAG" || echo "$TAG")   # the date at the end of the tag
PREVIOUS_BASE=${PREVIOUS_BASE:-https://github.com/$REPO/releases/latest/download}
work=$(mktemp -d)
mkdir -p "$out"
auth=(); [ -n "${GH_TOKEN:-}" ] && auth=(-H "Authorization: Bearer $GH_TOKEN")

# One cover: libretro PNG -> WebP that fits 320x320, quality 80.
fetch_one() {   # "<libretro repo>\t<libretro name>\t<out file>"
    IFS=$'\t' read -r repo name file <<<"$1"
    local enc url tmp
    enc=$(jq -rn --arg s "$name" '$s|@uri')
    url="https://raw.githubusercontent.com/libretro-thumbnails/$repo/master/Named_Boxarts/$enc.png"
    tmp=$(mktemp --suffix=.png)
    if curl -fsSL --retry 3 -m 60 "$url" -o "$tmp" && convert "$tmp" -resize '320x320>' -quality 80 "webp:$file" 2>/dev/null; then
        :
    else
        echo "  could not fetch: $name" >&2
        rm -f "$file"
    fi
    rm -f "$tmp"
}
export -f fetch_one

entries=()
keyVersion=""
while IFS=$'\t' read -r key name repo; do
    case "$key" in ''|'#'*) continue;; esac
    [ -n "$only" ] && [ "$key" != "$only" ] && continue
    echo "== $key ($name)"
    rm -rf "${work:?}"/*          # last console's files (keeps the runner's disk free)
    d="$work/$key"; mkdir -p "$d/pack/covers" "$d/prev"
    prev_zip="$d/prev.zip"
    has_prev=0
    if curl -fsSL -m 600 "$PREVIOUS_BASE/$key.zip" -o "$prev_zip" 2>/dev/null; then
        unzip -q "$prev_zip" -d "$d/prev" && has_prev=1
    fi
    keep_previous() {
        if [ $has_prev = 1 ]; then
            echo "  keeping last week's pack: $1"
            cp "$prev_zip" "$out/$key.zip"
            prev_covers=$(find "$d/prev/covers" -type f | wc -l)
            entries+=("$(jq -cn --arg k "$key" --arg n "$name" --argjson c "$prev_covers" --argjson b "$(stat -c %s "$out/$key.zip")" \
                --arg s "$(sha256sum "$out/$key.zip" | cut -d' ' -f1)" --arg v "$(cat "$d/prev/version" 2>/dev/null || echo "$version")" \
                --arg u "https://github.com/$REPO/releases/download/$TAG/$key.zip" \
                '{key:$k,name:$n,covers:$c,bytes:$b,sha256:$s,version:$v,url:$u}')")
        else
            echo "  skipped: $1 (no previous pack)"
        fi
    }

    # Every front cover libretro has for this console (one API call).
    if ! curl -fsSL --retry 4 --retry-delay 15 --retry-all-errors "${auth[@]}" -m 120 "https://api.github.com/repos/libretro-thumbnails/$repo/git/trees/master?recursive=1" -o "$d/tree.json" ||
       [ "$(jq -r '.truncated' "$d/tree.json")" = "true" ]; then
        keep_previous "libretro listing failed"; continue
    fi
    jq -r '.tree[].path | select(startswith("Named_Boxarts/") and endswith(".png")) | sub("^Named_Boxarts/";"") | sub("\\.png$";"")' \
        "$d/tree.json" > "$d/names.txt"
    "$artpack" index "$d/names.txt" "$d/pack" | sed 's/^/  /'
    keyVersion=$(head -1 "$d/pack/index.tsv" | cut -f3)

    # Reuse last week's covers; fetch the rest.
    : > "$d/todo.tsv"
    while IFS=$'\t' read -r lname file; do
        if [ -f "$d/prev/covers/$file" ]; then cp "$d/prev/covers/$file" "$d/pack/covers/$file"
        else printf '%s\t%s\t%s\n' "$repo" "$lname" "$d/pack/covers/$file" >> "$d/todo.tsv"; fi
    done < "$d/pack/fetch.tsv"
    [ "$limit" -gt 0 ] && head -n "$limit" "$d/todo.tsv" > "$d/todo.lim" && mv "$d/todo.lim" "$d/todo.tsv"
    echo "  fetching $(wc -l < "$d/todo.tsv") new covers"
    tr '\n' '\0' < "$d/todo.tsv" | xargs -0 -P 8 -I{} bash -c 'fetch_one "$1"' _ {}

    covers=$(find "$d/pack/covers" -type f | wc -l)
    if [ $has_prev = 1 ] && [ "$limit" -eq 0 ]; then
        prev_covers=$(find "$d/prev/covers" -type f | wc -l)
        if [ "$covers" -lt $(( prev_covers * 8 / 10 )) ]; then keep_previous "shrank from $prev_covers to $covers covers"; continue; fi
    fi
    echo "$version" > "$d/pack/version"
    rm -f "$d/pack/fetch.tsv" "$out/$key.zip"
    (cd "$d/pack" && zip -q -r -X "$out/$key.zip" index.tsv version covers)
    bytes=$(stat -c %s "$out/$key.zip")
    echo "  $covers covers, $bytes bytes"
    entries+=("$(jq -cn --arg k "$key" --arg n "$name" --argjson c "$covers" --argjson b "$bytes" \
        --arg s "$(sha256sum "$out/$key.zip" | cut -d' ' -f1)" --arg v "$version" \
        --arg u "https://github.com/$REPO/releases/download/$TAG/$key.zip" \
        '{key:$k,name:$n,covers:$c,bytes:$b,sha256:$s,version:$v,url:$u}')")
    mkdir -p "$out/indexes/$key" && cp "$d/pack/index.tsv" "$out/indexes/$key/"
done < "$here/consoles.tsv"

# The matching rules the packs were built with (the app only uses packs it understands).
[ -n "$keyVersion" ] || { keyVersion=$(echo | "$artpack" index /dev/stdin "$work/kv" >/dev/null && head -1 "$work/kv/index.tsv" | cut -f3); }
printf '%s\n' "${entries[@]}" | jq -s --arg g "$(date -u +%FT%TZ)" --argjson kv "$keyVersion" \
    '{format:1,keyVersion:$kv,generated:$g,packs:map(select(. != null))}' > "$out/manifest.json"
echo "manifest: $(jq '.packs|length' "$out/manifest.json") packs"
rm -rf "$work"

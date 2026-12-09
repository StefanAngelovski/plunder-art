# plunder-art

Box-art packs for [Plunder](https://github.com/StefanAngelovski/Plunder): one zip per
console, downloaded from **Settings → Artwork** in the app. Nothing here ships inside Plunder.

## What's in a pack

```
GBA.zip
├── index.tsv      # "#plunder-art<TAB>keyVersion<TAB>1", then <title key><TAB><cover file>
├── version        # the release date, e.g. 2026-12-14
└── covers/*.webp  # front covers, fit inside 320×320, WebP quality 80
```

Each game gets one cover. The app crops it to the card shape you pick in Settings
(Wide, Square or Portrait), so there's one download per console.

`manifest.json` lists every pack (key, name, covers, bytes, sha256, version, url).
The app reads it from `releases/latest/download/manifest.json`.

## Where the covers come from

[libretro-thumbnails](https://github.com/libretro-thumbnails) (`Named_Boxarts`), the same
art RetroArch shows. Retail releases only; one cover per game, preferring USA, then
World, Europe, Japan. Title matching uses Plunder's own rules (`src/art/ArtMatch.cpp`),
and `keyVersion` changes whenever those rules change, so an older app never uses packs
it can't read.

## How it's built

`.github/workflows/packs.yml` runs every Monday and can be started by hand:

1. builds the `artpack` tool from Plunder's source,
2. runs `build-packs.sh` for every console in `consoles.tsv`. It reuses last week's
   covers and fetches only new ones,
3. writes a match report (what share of each site's games get a cover) into the release notes,
4. publishes the release `packs-YYYY-MM-DD` and keeps the last 3.

Starting it by hand with **only** set builds one console as a pre-release (`test-…`),
which the app never reads.

Safety: if libretro's listing fails, or a console's pack would lose more than 20% of
its covers, that console keeps last week's pack.

## Running it locally

```sh
plunder/tools/art/build.sh /tmp/artpack                       # needs g++
./build-packs.sh /tmp/artpack out --only GBA --limit 50       # needs curl, jq, zip, unzip, ImageMagick
```

## Adding a console

Add a line to `consoles.tsv`: Plunder's console folder key (see
`src/app/consolePolicies/ConsoleFolderMap.h`), the name shown in the app, and the
libretro-thumbnails repo name.

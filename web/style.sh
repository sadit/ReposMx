#!/bin/sh
# Regenerates ui/common/style.css with Tailwind's standalone binary (no Node), through RAGWebApps's `build_style`: the kit's
# kit.css (color tokens, themes, the classes of its JS and Julia) and this demo's ui/common/style.src.css. It is only
# needed when classes change in the app's pages (src/), in the JS files of ui/common or in the kit; the result is kept in
# git so that the other machine does not need it. The kit's folder changes with the commit pinned in the Manifest, so
# Julia gives it.
# The binary: https://github.com/tailwindlabs/tailwindcss/releases (tailwindcss-linux-x64) in the PATH.
HERE="$(cd "$(dirname "$0")" && pwd)"
command -v tailwindcss >/dev/null 2>&1 || { echo "tailwindcss is missing from the PATH" >&2; exit 1; }
exec julia +1.13.3 --project="$HERE" -e 'using RAGWebApps; build_style(ARGS[1])' "$HERE"

#!/bin/sh
# Regenerates ui/common/style.css with Tailwind's standalone binary (no Node). It is only needed when classes change in
# src/pages.jl or in the JS files of ui/common, or the themes of style.src.css; the result is kept in git.
# The binary: https://github.com/tailwindlabs/tailwindcss/releases (tailwindcss-linux-x64) in the PATH.
HERE="$(cd "$(dirname "$0")" && pwd)"
command -v tailwindcss >/dev/null 2>&1 || { echo "tailwindcss is missing from the PATH" >&2; exit 1; }
cd "$HERE" && exec tailwindcss --input ui/common/style.src.css --output ui/common/style.css --minify

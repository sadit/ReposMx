#!/bin/sh
# Starts the web demo: one Julia 1.13 process with its corpus embedded and Oxygen, served by RAGWebApps from a server.toml
# (where it listens, Ollama's URL, the generators, the systems it serves; the keys in the secrets file it names), on
# 127.0.0.1 only. Ready when it prints `ready: http://127.0.0.1:<port><mount>/`. The demo's plan: docs/plan-rag-web.md.
# Dense search needs Ollama with qwen3-embedding:0.6b-fp16 (the same as AmbientalWeb) and the dense project
# (ReposMx.Dense.export_units, colab/codifica_cli.sh, build_dense_project).
# Usage: web/serve.sh [server.toml]    (this folder's server.toml if not given)
# A second instance (a test): its own server.toml, with another port and other data folders (sessions, usage log).
HERE="$(cd "$(dirname "$0")" && pwd)"
CONF="${1:-$HERE/server.toml}"
[ -f "$CONF" ] || { echo "no server configuration at $CONF" >&2; exit 1; }
CONF="$(cd "$(dirname "$CONF")" && pwd)/$(basename "$CONF")"
CHANNEL="${JULIA_CHANNEL:-$(juliaup status 2>/dev/null | grep -o '1\.13[^ ]*' | head -1)}"
[ -n "$CHANNEL" ] || { echo "Julia 1.13 is missing (juliaup add 1.13)" >&2; exit 1; }
# the threads are a flag of julia: server.toml's [server] threads
THREADS="$(awk '/^[ \t]*\[/ { s = ($0 ~ /^[ \t]*\[server\][ \t]*(#.*)?$/) }
                s && /^[ \t]*threads[ \t]*=/ { sub(/#.*/, ""); sub(/^[^=]*=/, ""); gsub(/[ \t]/, ""); print; exit }' "$CONF")"
case "$THREADS" in ''|*[!0-9]*) echo "$CONF: [server] threads must be a number" >&2; exit 1 ;; esac
exec julia +"$CHANNEL" --project="$HERE" -t "$THREADS" -e 'using RAGWebApps, ReposMxWeb; RAGWebApps.serve(ARGS[1])' "$CONF"

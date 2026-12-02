#!/bin/sh
# Starts the web demo (docs/plan-rag-web.md, phase 2): one Julia 1.13 process with the ReposMx index embedded and
# Oxygen, on 127.0.0.1 only. Dense search needs Ollama with qwen3-embedding:0.6b-fp16 (the same as AmbientalWeb)
# and the dense project (reposmx export-units, colab/codifica_cli.sh, build_dense_project).
# Usage: web/serve.sh [port]        (8790; prefix in REPOSMX_PREFIX, /reposmx if not given)
HERE="$(cd "$(dirname "$0")" && pwd)"
CHANNEL="${JULIA_CHANNEL:-${JULIA_CANAL:-$(juliaup status 2>/dev/null | grep -o '1\.13[^ ]*' | head -1)}}"
[ -n "$CHANNEL" ] || { echo "Julia 1.13 is missing (juliaup add 1.13)" >&2; exit 1; }
export REPOSMX_PORT="${1:-${REPOSMX_PORT:-${REPOSMX_PUERTO:-8790}}}"
# The generator behind an OpenAI-compatible API: address, model and key in a file outside git, with lines
# VARIABLE=value (REPOSMX_GENERATOR_API, REPOSMX_GENERATOR, REPOSMX_GENERATOR_KEY, ...). Without it only search is
# served. What is already in the environment is not overwritten. The file used to be generador.env, with Spanish
# variable names (REPOSMX_GENERADOR_*): it is still read, and its names are mapped to the new ones.
GEN="$HERE/../data/web/generator.env"
[ -f "$GEN" ] || GEN="$HERE/../data/web/generador.env"
if [ -f "$GEN" ]; then
    while IFS='=' read -r k v; do
        case "$k" in
            *[!A-Z0-9_]*) continue ;;                          # only clean variable names
            REPOSMX_GENERADOR_API) k=REPOSMX_GENERATOR_API ;;
            REPOSMX_GENERADOR_LLAVE) k=REPOSMX_GENERATOR_KEY ;;
            REPOSMX_GENERADOR_NOMBRE) k=REPOSMX_GENERATOR_NAME ;;
            REPOSMX_GENERADOR_EXTRA) k=REPOSMX_GENERATOR_EXTRA ;;
            REPOSMX_GENERADOR) k=REPOSMX_GENERATOR ;;
        esac
        case "$k" in
            REPOSMX_*) eval "[ -n \"\${$k+x}\" ]" || export "$k=$v" ;;
        esac
    done < "$GEN"
fi
exec julia +"$CHANNEL" --project="$HERE" -t "${REPOSMX_THREADS:-${REPOSMX_HILOS:-16}}" -e 'using ReposMxWeb; ReposMxWeb.main()'

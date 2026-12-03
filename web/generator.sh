#!/bin/sh
# The generator through an API (docs/plan-rag-web.md): queries the OpenAI-compatible service of a generator of server.toml
# (its url and model; its key in the secrets file server.toml names), without going through the demo.
# Usage: web/generator.sh [-s server.toml] [-g generator] models          the models the API offers with that key
#        web/generator.sh [-s server.toml] [-g generator] probe [model]   a minimal answer (the generator's model if not given)
#   -s  another server.toml (this folder's by default); -g  another of its generators (its [generators] default by default)
HERE="$(cd "$(dirname "$0")" && pwd)"
CONF="$HERE/server.toml"; GEN=""
while getopts "s:g:" o; do
    case "$o" in s) CONF="$OPTARG" ;; g) GEN="$OPTARG" ;; *) exit 1 ;; esac
done
shift $((OPTIND - 1))
CHANNEL="${JULIA_CHANNEL:-$(juliaup status 2>/dev/null | grep -o '1\.13[^ ]*' | head -1)}"
[ -n "$CHANNEL" ] || { echo "Julia 1.13 is missing (juliaup add 1.13)" >&2; exit 1; }
# the generator's url, model and key (three lines), read with Julia's TOML; the key never reaches the terminal
OUT="$(julia +"$CHANNEL" --startup-file=no -e '
    import TOML
    f = abspath(ARGS[1]); s = TOML.parsefile(f)
    gs = get(s, "generators", Dict{String,Any}())
    g = isempty(ARGS[2]) ? get(gs, "default", "") : ARGS[2]
    (isempty(g) || !haskey(gs, g)) && (println(stderr, "$f: no generator \"$g\""); exit(1))
    x = gs[g]
    get(x, "api", "") == "openai" || (println(stderr, "the generator \"$g\" is not an OpenAI-compatible API"); exit(1))
    sec = s["server"]["secrets"]; isempty(sec) && (println(stderr, "$f names no secrets file"); exit(1))
    sec = isabspath(sec) ? sec : joinpath(dirname(f), sec)
    key = get(get(get(TOML.parsefile(sec), "generators", Dict{String,Any}()), g, Dict{String,Any}()), "key", "")
    isempty(key) && (println(stderr, "$sec has no [generators.$g] key"); exit(1))
    print(rstrip(x["url"], '\''/'\''), "\n", x["model"], "\n", key)' "$CONF" "$GEN")" || exit 1
API="$(printf '%s\n' "$OUT" | sed -n 1p)"; MODEL="$(printf '%s\n' "$OUT" | sed -n 2p)"; KEY="$(printf '%s\n' "$OUT" | sed -n 3p)"
[ -n "$API" ] || { echo "the generator has no url in $CONF" >&2; exit 1; }
case "$1" in
    models) curl -sS -m 30 -H "Authorization: Bearer $KEY" "$API/models" |
                 julia +"$CHANNEL" --project="$HERE" --startup-file=no -e 'import JSON
                     d = JSON.parse(read(stdin, String))
                     haskey(d, "data") ? foreach(println, sort([m["id"] for m in d["data"]])) : println(JSON.json(d, 1))' ;;
    probe) M="${2:-$MODEL}"
        [ -n "$M" ] || { echo "the model is missing: generator.sh probe MODEL" >&2; exit 1; }
        curl -sS -m 60 -H "Authorization: Bearer $KEY" -H 'Content-Type: application/json' "$API/chat/completions" \
             -d "{\"model\":\"$M\",\"messages\":[{\"role\":\"user\",\"content\":\"Responde sólo: listo\"}],\"max_tokens\":16,\"temperature\":0}"; echo ;;
    *) sed -n '2,7p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 1 ;;
esac

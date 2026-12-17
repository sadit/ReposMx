#!/bin/bash
# The weekly update of ReposMx's corpus in service, without a restart (docs/plan-rag-web.md; RAG-Ambiental PLAN.md 2.7,
# 2026-12-15: the corpus every week; the index by words, the authors and the references apart, now and then, with a
# restart). Only the documents that the corpus does not have yet enter; until the index by words is rebuilt, they are
# found by the dense search. Four steps, in order; each one can be run again and does only what is missing:
#
#   harvest  the new records of every repository (harvest_all, incremental), their files (download_all_files), their
#            text (parse_all_documents) and the corpus records again (build_all_corpus). A repository that fails keeps
#            its date and is asked again the next time.
#   pending  the texts of the new documents whose vector the machine's cache lacks (store/update.jl pending), and says
#            how many.
#   encode   those texts in Colab (colab/codifica_cli.sh with DENSE=data/store/pending), then their vectors into the
#            cache (store/update.jl cache). A paid session: run it only with the user's go-ahead, each time. Nothing to
#            encode: it does nothing.
#   acervo   the new documents as input documents, with their meta-disciplines (store/update.jl export); the assignment
#            of the meta-disciplines into the corpus (store/build.jl files); the upsert into the corpus in service
#            (RAGWebApps scripts/store.jl add), after which the server is asked to reopen it, with the admin key of
#            `reposmx` from the server's secrets, never printed; and the control queries' exact top 10 written again
#            over the corpus as it is now (store/build.jl control), checked.
#
# Use: store/update.sh harvest|pending|encode|acervo
#   Variables: SERVIDOR (default ~/Projects/Portero-Demos/servidor), URL (default http://127.0.0.1:8780/reposmx; empty:
#   no reopen, for a server that will be restarted), KIT
#   (default ~/Projects/RAGWebApps, whose tools env, KIT/scripts, runs the store; the same kit commit as the server's),
#   GPU (default A100).
set -euo pipefail
cd "$(dirname "$0")/.."
if [ -z "${SSL_CERT_FILE:-}" ]; then      # the websocket to the Colab kernel does not find the system's certificates
  for f in /etc/pki/tls/certs/ca-bundle.crt /etc/ssl/certs/ca-certificates.crt; do [ -e "$f" ] && export SSL_CERT_FILE=$f && break; done
fi
SERVIDOR=${SERVIDOR:-$HOME/Projects/Portero-Demos/servidor}
URL=${URL-http://127.0.0.1:8780/reposmx}       # empty: the upsert does not ask the server to reopen
KIT=${KIT:-$HOME/Projects/RAGWebApps}
GPU=${GPU:-A100}
STORE=data/store
PENDING=$STORE/pending
CACHE=$SERVIDOR/vector-cache
julia13() { JULIAUP_CHANNEL=1.13.3 bash -lc 'julia +1.13.3 "$@"' julia13 "$@"; }
say() { echo "== $(date '+%F %T') $*"; }

# files of texts whose vectors are not here
pending_vectors() {
    local n=0 f
    for f in "$PENDING"/textos/textos-*.jsonl; do
        [ -e "$f" ] || continue
        [ -e "$PENDING/vectores/$(basename "${f%.jsonl}").f16" ] || n=$((n + 1))
    done
    echo $n
}

# a Colab session for one step, closed whatever happens (it consumes compute units while it is open)
with_session() {
    local s=$1; shift
    say "opening the Colab session $s ($GPU)"
    colab new -s "$s" --gpu "$GPU" </dev/null
    trap "colab stop -s '$s' </dev/null || true" EXIT
    SESION=$s "$@"
    colab stop -s "$s" </dev/null || true
    trap - EXIT
    say "session $s closed"
}

harvest() {
    say "new records, their files, their text and the corpus records"
    julia13 --project=. -t 16 -e 'using ReposMx
        for (name, f) in (("harvest", harvest_all), ("downloads", download_all_files), ("text", parse_all_documents),
                          ("corpus records", build_all_corpus))
            t = @elapsed f(); println("== ", name, ": ", round(Int, t), " s"); flush(stdout)
        end'
}

pending() {
    say "the texts of the new documents without a vector"
    julia13 --project=web -t 16 store/update.jl pending --cache "$CACHE"
    say "$(pending_vectors) files of texts to encode (step encode, with the user's go-ahead)"
}

encode_run() {
    colab/codifica_cli.sh sube
    colab/codifica_cli.sh baja &        # downloads in rounds until the run writes its end
    local down=$!
    if ! colab/codifica_cli.sh corre; then
        kill $down 2>/dev/null || true
        return 1
    fi
    wait $down
}

encode() {
    local n; n=$(pending_vectors)
    if [ "$n" -gt 0 ]; then
        export DENSE=$PENDING
        # the validation with the local Ollama, before the session opens (it took more than 10 minutes on a loaded machine)
        [ -s "$PENDING/validacion.jsonl" ] || { say "the validation vectors with the local Ollama"; colab/codifica_cli.sh valida; }
        say "$n files of texts to encode in Colab (a paid session)"
        with_session reposmx encode_run
        n=$(pending_vectors)
        [ "$n" -eq 0 ] || { echo "$n files still without vectors: run the step again" >&2; exit 1; }
    else
        say "nothing to encode"
    fi
    say "the vectors into the cache"
    julia13 --project=web store/update.jl cache --cache "$CACHE"
}

acervo() {
    [ ! -d "$PENDING" ] || { echo "$PENDING is still there (step encode first)" >&2; exit 1; }
    say "the new documents as input documents"
    julia13 --project=web -t 16 store/update.jl export --cache "$CACHE"
    local docs
    docs=$(~/.local/bin/uv run --no-project --python 3.14 python -I -c \
        "import json,sys; print(json.load(open(sys.argv[1])).get('documents', 0))" "$STORE/update/documentos.json")
    [ "$docs" -gt 0 ] || { say "no new documents: nothing to add"; return; }
    say "the meta-disciplines' files into the corpus"
    julia13 --project=web -t 16 store/build.jl files --cache "$CACHE"
    say "upsert of $docs documents into the corpus in service"
    local key                           # in the environment of one command only: never on a command line
    key=$(~/.local/bin/uv run --no-project --python 3.14 python -I -c \
        "import tomllib,sys; print(tomllib.load(open(sys.argv[1],'rb'))['systems']['reposmx']['admin_key'])" \
        "$SERVIDOR/data/secrets.toml")
    [ -n "$key" ] || { echo "no admin key for reposmx in $SERVIDOR/data/secrets.toml" >&2; exit 1; }
    RAGWEBAPPS_ADMIN_KEY=$key julia13 --project="$KIT/scripts" -t 16 "$KIT/scripts/store.jl" add "$STORE/corpus" \
        "$STORE/update/documentos.jsonl" --server "$SERVIDOR/server.toml" ${URL:+--reopen "$URL"}
    [ -n "$URL" ] || say "URL is empty: the server was not asked to reopen (it sees the documents when it starts)"
    say "the exact top 10 of the control queries, again"
    julia13 --project=web -t 16 store/build.jl control --cache "$CACHE"
    julia13 --project="$KIT/scripts" "$KIT/scripts/store.jl" check "$STORE/corpus"
    say "done"
}

case "${1:-}" in
    harvest|pending|encode|acervo) "$1" ;;
    *) echo "usage: $0 harvest|pending|encode|acervo" >&2; exit 2 ;;
esac

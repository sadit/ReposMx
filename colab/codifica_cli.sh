#!/usr/bin/env bash
# Encodes in Colab, from the terminal (google-colab-cli), the files of texts of a folder: the whole export's
# (data/index/dense, ReposMx.Dense.export_units; docs/plan-rag-web.md, section 4) or, with DENSE=data/store/pending,
# the weekly update's (store/update.jl pending; store/update.sh opens and closes the session). A session must exist:
#   colab new -s reposmx --gpu A100            (or G4, L4)
#   colab/codifica_cli.sh valida    makes $DENSE/validacion.jsonl with the local Ollama (64 texts of the first file)
#   colab/codifica_cli.sh sube      uploads the validation and the files of texts the machine lacks
#   colab/codifica_cli.sh corre     runs colab/codifica_colab.py detached from the kernel (colab/colab_detached.sh);
#                                   its log in $DENSE/codifica-run.log, appended to $DENSE/codifica.log at the end
#   colab/codifica_cli.sh baja      downloads the finished vectors, in rounds, until the run ends
# `sube` and `baja` do not use the kernel, so they run while `corre` does. All four can be run again.
# Detached, the encoder does not keep the kernel busy: Colab closed two such sessions after 15-30 minutes on 2026-11-26
# (colab/orquesta.sh), so this is for runs of minutes, as the weekly one; the whole export goes with colab/orquesta.sh.
# At the end: colab stop -s reposmx
set -uo pipefail
export SSL_CERT_FILE="${SSL_CERT_FILE:-/etc/pki/tls/certs/ca-bundle.crt}"   # without it the kernel's websocket fails here
cd "$(dirname "$0")/.."
S="${SESION:-reposmx}"
D="${DENSE:-data/index/dense}"
R=/content/reposmx
OLLAMA="${OLLAMA_URL:-http://127.0.0.1:11434}"
MODELO="${OLLAMA_MODELO:-qwen3-embedding:0.6b-fp16}"
PY=(~/.local/bin/uv run --no-project --python 3.14 python -I)
. colab/colab_detached.sh            # colab_put, colab_detached
case "${1:-}" in
  valida)
    # 64 texts of the first file, encoded as the documents are: without an instruction.
    first=$(ls "$D"/textos/textos-*.jsonl | head -1)
    "${PY[@]}" - "$first" "$D/validacion.jsonl" "$OLLAMA" "$MODELO" <<'EOF'
import json, sys, urllib.request
src, dst, url, model = sys.argv[1:]
with open(src, encoding="utf-8") as f:
    rs = [json.loads(l) for _, l in zip(range(4000), f)]
rs = rs[::max(1, len(rs) // 64)][:64]
E = []
for i in range(0, len(rs), 8):        # by 8: on a loaded machine one request of 64 took more than 10 minutes (2026-12-17)
    body = json.dumps({"model": model, "input": [r["texto"] for r in rs[i:i + 8]], "truncate": True,
                       "options": {"num_ctx": 4096}}).encode()
    req = urllib.request.Request(url + "/api/embed", body, {"Content-Type": "application/json"})
    E += json.load(urllib.request.urlopen(req, timeout=1800))["embeddings"]
    print(f"{len(E)} of {len(rs)}", flush=True)
with open(dst, "w", encoding="utf-8") as f:
    for r, e in zip(rs, E):
        f.write(json.dumps({"sha": r["sha"], "texto": r["texto"], "vector": e}, ensure_ascii=False) + "\n")
print(f"{len(E)} vectors in {dst}")
EOF
    ;;
  sube)
    [ -s "$D/validacion.jsonl" ] || { echo "no $D/validacion.jsonl: run '$0 valida' first" >&2; exit 1; }
    # `colab upload` does not create folders: a short script does (by file; via stdin it hangs), retried
    mk=$(mktemp --suffix=.py)
    printf 'import os\nfor d in ("textos", "vectores", "hechos"):\n    os.makedirs(f"%s/{d}", exist_ok=True)\nprint("folders ready")\n' "$R" > "$mk"
    for k in 1 2 3 4 5; do
      colab exec -s "$S" -f "$mk" --timeout 60 </dev/null 2>/dev/null | grep -q 'folders ready' && break
      [ $k -eq 5 ] && { rm -f "$mk"; echo "$(date +%T) cannot create the folders in the session $S" >&2; exit 1; }
      sleep 15
    done
    rm -f "$mk"
    # without it the encoder waits forever
    colab_put "$S" "$D/validacion.jsonl" "$R/validacion.jsonl" || { echo "$(date +%T) cannot upload validacion.jsonl" >&2; exit 1; }
    have=$(colab ls -s "$S" "$R/textos" </dev/null 2>/dev/null)
    failed=0
    for f in "$D"/textos/textos-*.jsonl; do
      b=$(basename "$f")
      grep -qx "$b" <<<"$have" && continue
      # uploaded with its final name: the encoder does not touch a file written less than 20 s ago and, if it cannot
      # read it yet, tries it again in the next round
      colab_put "$S" "$f" "$R/textos/$b" && echo "$(date +%T) uploaded $b" || { echo "$(date +%T) FAILED $b"; failed=$((failed + 1)); }
    done
    [ $failed -eq 0 ] || { echo "$(date +%T) $failed files did not upload: the upload is not marked complete" >&2; exit 1; }
    rm -f "$D/codifica-run.log"        # the log of the coming run: `baja` waits for its end
    printf 'ok\n' > "/tmp/SUBIDA_COMPLETA.$$"
    colab_put "$S" "/tmp/SUBIDA_COMPLETA.$$" "$R/SUBIDA_COMPLETA"; ok=$?; rm -f "/tmp/SUBIDA_COMPLETA.$$"
    [ $ok -eq 0 ] || { echo "$(date +%T) cannot mark the upload complete" >&2; exit 1; }
    ;;
  corre)
    colab_detached "$S" "$R" colab/codifica_colab.py "$D/codifica-run.log"; ok=$?
    { echo "== run $(date '+%F %T')"; cat "$D/codifica-run.log" 2>/dev/null; } >> "$D/codifica.log"
    [ $ok -eq 0 ] || { tail -5 "$D/codifica-run.log" >&2; exit 1; }
    ;;
  baja)
    mkdir -p "$D/vectores"
    last=
    while true; do
      for b in $(colab ls -s "$S" "$R/vectores" </dev/null 2>/dev/null | grep '^textos-.*\.f16$'); do
        [ -e "$D/vectores/$b" ] && continue
        colab download -s "$S" "$R/vectores/$b" "$D/vectores/$b.part" </dev/null >/dev/null 2>&1 \
          && mv "$D/vectores/$b.part" "$D/vectores/$b" && echo "$(date +%T) downloaded $b"
      done
      if grep -aq "todo codificado" "$D/codifica-run.log" 2>/dev/null; then
        [ -n "$last" ] && break; last=1   # one more round after the end, for the last ones written
      fi
      sleep 60
    done
    echo "$(date +%T) all downloaded: $(ls "$D"/vectores/*.f16 | wc -l) of $(ls "$D"/textos/*.jsonl | wc -l) files"
    ;;
  *) sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 1 ;;
esac

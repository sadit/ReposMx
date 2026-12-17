# Runs a long Python script in a Colab session (google-colab-cli) detached from the kernel's connection. Sourced by
# colab/codifica_cli.sh. (The same as RAG-Ambiental's embed/colab_detached.sh.)
#
# `colab exec` keeps a websocket open to the kernel for as long as the script prints; on 2026-12-16 that connection was
# lost within seconds and the exec hung with no timeout while the session was billed. Here a short exec, retried,
# launches the script as its own process on the machine (once: a marker file says it was launched) and the log is
# followed over HTTP (`colab ls` / `colab download`), which is stable.
#
#   colab_detached SESSION REMOTE_DIR LOCAL_SCRIPT LOCAL_LOG
#
# Uploads LOCAL_SCRIPT to REMOTE_DIR, launches it there with REMOTE_DIR as the working directory, copies its log
# (REMOTE_DIR/<script>.log) to LOCAL_LOG every 30 s, and returns 0 if the script exited with 0. It fails if it cannot
# launch it, or if the log does not grow for STALL seconds (default 1200).

# colab_put SESSION LOCAL REMOTE: an upload with three tries (the machine's name failed to resolve once, 2026-12-16).
colab_put() {
    local k
    for k in 1 2 3; do
        colab upload -s "$1" "$2" "$3" </dev/null >/dev/null 2>&1 && return 0
        sleep 10
    done
    return 1
}

colab_detached() {
    local s=$1 dir=$2 script=$3 log=$4 name k
    name=$(basename "$script")
    colab_put "$s" "$script" "$dir/$name" || { echo "$(date +%T) cannot upload $name" >&2; return 1; }
    local launcher; launcher=$(mktemp --suffix=.py)
    cat > "$launcher" <<PY
import os, subprocess
mark = "$dir/.$name.launched"
if os.path.exists(mark):
    print("already launched")
else:
    open(mark, "w").close()
    subprocess.Popen(["bash", "-c", "python -u $name > $name.log 2>&1; echo \$? > $name.exit"], cwd="$dir",
                     start_new_session=True, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    print("launched")
PY
    for k in 1 2 3 4 5; do
        if colab exec -s "$s" -f "$launcher" --timeout 120 </dev/null 2>/dev/null | grep -q 'launched'; then break; fi
        [ $k -eq 5 ] && { rm -f "$launcher"; echo "$(date +%T) cannot launch $name in the session $s" >&2; return 1; }
        sleep 15
    done
    rm -f "$launcher"
    echo "$(date +%T) $name launched in $s; log in $log"
    local size=-1 still=0 code now tmp
    while true; do
        sleep 30
        if colab download -s "$s" "$dir/$name.log" "$log.part" </dev/null >/dev/null 2>&1; then
            mv "$log.part" "$log"
        fi
        if colab ls -s "$s" "$dir" </dev/null 2>/dev/null | grep -qx "$name.exit"; then
            colab download -s "$s" "$dir/$name.log" "$log" </dev/null >/dev/null 2>&1
            tmp=$(mktemp)
            colab download -s "$s" "$dir/$name.exit" "$tmp" </dev/null >/dev/null 2>&1; code=$(tr -dc '0-9' < "$tmp"); rm -f "$tmp"
            echo "$(date +%T) $name exited with ${code:-?}"
            [ "$code" = 0 ]
            return
        fi
        now=$(stat -c %s "$log" 2>/dev/null || echo 0)
        if [ "$now" -gt "$size" ]; then size=$now; still=0; else still=$((still + 30)); fi
        if [ $still -ge "${STALL:-1200}" ]; then
            echo "$(date +%T) the log of $name did not grow for $still s: giving up" >&2
            return 1
        fi
    done
}

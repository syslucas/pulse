#!/bin/bash
# Generate multiple workload configurations from ycsb_workload_template and call YCSB to produce data
# Output path: ${DATA_PATH_BASE}/1-node/<requestdistribution>/<filename>
# Note: Actually executing YCSB load/run is very time-consuming, please confirm environment, disk space and YCSB installation before running

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SETTINGS_SH="${SCRIPT_DIR}/settings.sh"
source "$SETTINGS_SH"

TEMPLATE="${SCRIPT_DIR}/../workload/ycsb/ycsb_workload_template"
YCSB_BIN="${SCRIPT_DIR}/../ycsb-0.17.0/bin/ycsb.sh"

if [ ! -f "$TEMPLATE" ]; then
    echo "Template file not found: $TEMPLATE" >&2
    exit 1
fi

if [ ! -x "$YCSB_BIN" ]; then
    echo "Executable YCSB not found: $YCSB_BIN" >&2
    exit 1
fi

distributions=(zipfian uniform)

# Format: name:recordcount:operationcount:read:update:scan:insert
load_jobs=(
    "load_10M_a:10000000:10000000:0.5:0.5:0:0"
    "insert_delete_100M_a:100000000:100000000:0.5:0.5:0:0"
)

run_jobs=(
    "read_100M_a:100000000:100000000:1.0:0:0:0"
    "update_100M_a:100000000:100000000:0:1.0:0:0"
)

render_config() {
    local dest=$1 req=$2 read=$3 upd=$4 scn=$5 ins=$6 rec=$7 op=$8
    awk -v req="$req" -v read="$read" -v upd="$upd" -v scn="$scn" -v ins="$ins" -v rec="$rec" -v op="$op" '
        /^requestdistribution=/ {print "requestdistribution="req; next}
        /^readproportion=/ {print "readproportion="read; next}
        /^updateproportion=/ {print "updateproportion="upd; next}
        /^scanproportion=/ {print "scanproportion="scn; next}
        /^insertproportion=/ {print "insertproportion="ins; next}
        /^recordcount=/ {print "recordcount="rec; next}
        /^operationcount=/ {print "operationcount="op; next}
        {print}
    ' "$TEMPLATE" > "$dest"
}

tmp_files=()
cleanup() {
    for f in "${tmp_files[@]}"; do
        [ -f "$f" ] && rm -f "$f"
    done
}
trap cleanup EXIT

# Record all actually generated result files (distribution:filename)
generated_files=()

# Format conversion for generated YCSB output
postprocess_file() {
    local dist=$1
    local name=$2
    local f="${DATA_PATH_BASE}/1-node/${dist}/${name}"

    if [ ! -f "$f" ]; then
        echo "[post] Skipping non-existent file: $f" >&2
        return 0
    fi

    echo "[post] Processing $f"
    local tmp
    tmp=$(mktemp)
    tmp_files+=("$tmp")

    awk 'NR>16 {print}' "$f" | \
        sed -e 's/usertable user/ /g' \
            -e 's/\[ field0=/ /g' \
            -e 's/\[ <all fields>/ /g' \
            -e 's/\]/ /g' \
            -e 's/INSERT/i/g' \
            -e 's/READ/r/g' \
            -e 's/UPDATE/u/g' \
            -e 's/DELETE/d/g' \
        > "$tmp"

    local total_lines
    total_lines=$(wc -l < "$tmp")
    local remainder=$((total_lines % 1000))

    if [ "$total_lines" -eq 0 ]; then
        : > "$f"
    elif [ "$remainder" -eq 0 ]; then
        cp "$tmp" "$f"
    else
        head -n $((total_lines - remainder)) "$tmp" > "$f"
    fi
}

run_ycsb() {
    local mode=$1 config=$2 output=$3
    echo "[YCSB] $mode -> $output"
    mkdir -p "$(dirname "$output")"
    "$YCSB_BIN" "$mode" basic -P "$config" > "$output"
}

split_into_parts() {
    local dist=$1
    local name=$2
    local parts=$3

    local src="${DATA_PATH_BASE}/1-node/${dist}/${name}"
    if [ ! -f "$src" ]; then
        echo "[split] Source file does not exist, skipping: $src" >&2
        return 0
    fi

    local base="${name%_[abcd]}"
    if [ "$base" = "$name" ]; then
        base="$name"
    fi

    local target_dir="${DATA_PATH_BASE}/${parts}-node/${dist}"
    mkdir -p "$target_dir"

    SRC_FILE="$src" TARGET_DIR="$target_dir" BASE_NAME="$base" PARTS="$parts" python3 <<'PYEOF'
import os
import sys

file_path = os.environ["SRC_FILE"]
target_dir = os.environ["TARGET_DIR"]
base_name = os.environ["BASE_NAME"]
parts = int(os.environ["PARTS"])
letters = ["a", "b", "c", "d"]

total_lines = 0
with open(file_path, "r") as f:
    for _ in f:
        total_lines += 1

if total_lines == 0:
    sys.exit(0)

base = total_lines // parts
remainder = total_lines % parts
counts = [base] * parts
counts[-1] += remainder

with open(file_path, "r") as src:
    for idx, count in enumerate(counts):
        if count == 0:
            continue
        suffix = letters[idx]
        out_path = os.path.join(target_dir, f"{base_name}_{suffix}")
        with open(out_path, "w") as out:
            for _ in range(count):
                line = src.readline()
                if not line:
                    break
                out.write(line)
PYEOF
}

# Simple concurrency control: run at most N YCSB processes simultaneously
MAX_JOBS=${MAX_JOBS:-8}

wait_for_slot() {
    while :; do
        # Current number of background tasks
        local current
        current=$(jobs -rp | wc -l || echo 0)
        if [ "$current" -lt "$MAX_JOBS" ]; then
            break
        fi
        sleep 1
    done
}

script_start=$(date +%s)

for dist in "${distributions[@]}"; do
    dist_dir="${DATA_PATH_BASE}/1-node/${dist}"
    mkdir -p "$dist_dir"

    for job in "${load_jobs[@]}"; do
        IFS=: read name rec op readp upd scn ins <<< "$job"
        tmp=$(mktemp)
        tmp_files+=("$tmp")
        render_config "$tmp" "$dist" "$readp" "$upd" "$scn" "$ins" "$rec" "$op"
        wait_for_slot
        run_ycsb load "$tmp" "${dist_dir}/${name}" 1>/dev/null &
        generated_files+=("${dist}:${name}")
    done

    for job in "${run_jobs[@]}"; do
        IFS=: read name rec op readp upd scn ins <<< "$job"
        tmp=$(mktemp)
        tmp_files+=("$tmp")
        render_config "$tmp" "$dist" "$readp" "$upd" "$scn" "$ins" "$rec" "$op"
        wait_for_slot
        run_ycsb run "$tmp" "${dist_dir}/${name}" 1>/dev/null &
        generated_files+=("${dist}:${name}")
    done
done

wait
load_run_end=$(date +%s)

# Post-process all generated files in parallel
for entry in "${generated_files[@]}"; do
    IFS=: read dist name <<< "$entry"
    wait_for_slot
    postprocess_file "$dist" "$name" &
done

wait
postprocess_end=$(date +%s)

for parts in 2 4; do
    for entry in "${generated_files[@]}"; do
        IFS=: read dist name <<< "$entry"
        wait_for_slot
        split_into_parts "$dist" "$name" "$parts" &
    done
done

wait
split_end=$(date +%s)

duration_load_run=$((load_run_end - script_start))
duration_postprocess=$((postprocess_end - load_run_end))
duration_split=$((split_end - postprocess_end))
duration_total=$((split_end - script_start))

echo "All tasks completed, results located at ${DATA_PATH_BASE}/1-node/<zipfian|uniform>/"
printf 'Time statistics: load/run=%ds, postprocess=%ds, split=%ds, total=%ds\n' \
    "$duration_load_run" "$duration_postprocess" "$duration_split" "$duration_total"

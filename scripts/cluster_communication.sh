#!/bin/bash
# Cluster communication and synchronization tool
#
# Functions:
#   1) source_broadcast  - Distribute source code to multiple machines and execute build
#   2) ycsb_broadcast    - Distribute YCSB data directory to multiple machines
#   3) log_gather        - Collect logs from multiple machines to local machine
#
# Usage examples:
#   ./cluster_communication.sh source_broadcast 4
#   ./cluster_communication.sh source_broadcast 2 /home/dgy/Pulse/pulse
#   ./cluster_communication.sh ycsb_broadcast 4 4-node/zipfian
#   ./cluster_communication.sh log_gather 4 /home/dgy/logs_collect

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SETTINGS_SH="${SCRIPT_DIR}/settings.sh"
UTIL_SH="${SCRIPT_DIR}/util.sh"

source "$SETTINGS_SH"
source "$UTIL_SH"

usage() {
    cat <<EOF
Usage: $0 <command> <machine_num> [extra_args...]

Available commands:
  source_broadcast <machine_num> [workload_dir]
      - Distribute source code directory to the first <machine_num> compute nodes and execute ./scripts/debug.sh
      - If workload_dir is not specified, defaults to the project root directory (parent of scripts)

  ycsb_broadcast <machine_num>
      - Distribute YCSB data directory to the first <machine_num> compute nodes
      - dataset_path defaults to DATA_PATH_BASE

  log_gather <machine_num> <local_target_dir>
      - Collect logs from the first <machine_num> compute nodes' LOG_DIR (${LOG_DIR})
        to local <local_target_dir> directory,
        with one subdirectory per node.

Examples:
  $0 source_broadcast 4
  $0 source_broadcast 2 /home/dgy/Pulse/pulse
  $0 ycsb_broadcast 4 4-node/zipfian
  $0 log_gather 4 /home/dgy/logs_collect
EOF
}

if [ $# -lt 2 ]; then
    usage
    exit 1
fi

command="$1"
machine_num="$2"
shift 2

case "$command" in
    source_broadcast)
        # workload_dir defaults to project root directory (parent of scripts)
        workload_dir="${1:-$(dirname "$SCRIPT_DIR")}"
        ensure_passwordless_ssh "$machine_num"
        start_time=$(date +%s.%N)
        source_broadcast "$workload_dir" "$machine_num"
        end_time=$(date +%s.%N)
        elapsed=$(echo "$end_time - $start_time" | bc)
        echo "[Time] source_broadcast total time: ${elapsed} seconds"
        ;;

    ycsb_broadcast)
        dataset_path="${1:-$DATA_PATH_BASE}"
        ensure_passwordless_ssh "$machine_num"
        start_time=$(date +%s.%N)
        ycsb_broadcast "$dataset_path" "$machine_num"
        end_time=$(date +%s.%N)
        elapsed=$(echo "$end_time - $start_time" | bc)
        echo "[Time] ycsb_broadcast total time: ${elapsed} seconds"
        ;;

    log_gather)
        if [ $# -lt 1 ]; then
            echo "log_gather: missing parameter local_target_dir" >&2
            usage
            exit 1
        fi
        target_dir="$1"
        ensure_passwordless_ssh "$machine_num"
        start_time=$(date +%s.%N)
        log_gather "$target_dir" "$machine_num"
        end_time=$(date +%s.%N)
        elapsed=$(echo "$end_time - $start_time" | bc)
        echo "[Time] log_gather total time: ${elapsed} seconds"
        ;;

    *)
        echo "Unknown command: $command" >&2
        usage
        exit 1
        ;;
esac

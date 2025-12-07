#!/bin/bash
# Utility function library

# Ensure global parameters are loaded
: "${BASE_DIR_PREFIX:?BASE_DIR_PREFIX is not defined, please source settings.sh first}"
: "${DATA_PATH_BASE:?DATA_PATH_BASE is not defined, please source settings.sh first}"
: "${LOG_DIR:?LOG_DIR is not defined, please source settings.sh first}"
: "${SSH_PORT:?SSH_PORT is not defined, please source settings.sh first}"

# Common helper functions ---------------------------------------------------------

# Extract IP address from compute_X variable
# Parameter: compute_node (e.g., "dell@192.168.6.2")
extract_ip() {
    local compute_node=$1
    echo "${compute_node##*@}"  # Extract IP after @
}

# Get compute node list based on machine count (includes username@IP)
get_compute_nodes() {
    local machine_num=$1
    local total=${#COMPUTE_NODES[@]}

    if [ -z "$machine_num" ] || [ "$machine_num" -le 0 ]; then
        echo "get_compute_nodes: machine_num must be greater than 0" >&2
        return 1
    fi

    if [ "$machine_num" -gt "$total" ]; then
        echo "get_compute_nodes: requested ${machine_num} machines, but only ${total} compute nodes configured" >&2
        return 1
    fi

    local nodes=()
    local limit=$machine_num
    for ((i=0; i<limit; i++)); do
        nodes+=("${COMPUTE_NODES[i]}")
    done

    printf '%s\n' "${nodes[@]}"
}

# Collect node list into specified array
collect_nodes() {
    local machine_num=$1
    local __resultvar=$2
    local _nodes=()
    while IFS= read -r node; do
        [ -z "$node" ] && continue
        _nodes+=("$node")
    done < <(get_compute_nodes "$machine_num")

    if [ -n "$__resultvar" ]; then
        eval "$__resultvar=(\"\${_nodes[@]}\")"
    else
        printf '%s\n' "${_nodes[@]}"
    fi
}

# Execute command remotely
remote_exec() {
    local node=$1
    shift
    ssh -p "$SSH_PORT" "$node" "$@"
}

# Execute background command remotely (returns immediately without waiting for output)
remote_exec_background() {
    local node=$1
    shift
    # Use -n option to prevent reading from stdin, ensuring command returns immediately after execution
    ssh -p "$SSH_PORT" -n "$node" "$@" < /dev/null
}

# Convert existing local directory to absolute path (directory must exist)
abs_existing_dir() {
    local dir=$1
    if [[ "$dir" == /* ]]; then
        echo "$dir"
    else
        cd "$dir" 2>/dev/null && pwd
    fi
}

# Convert any path to absolute path (may not exist)
abs_path() {
    local p=$1
    if [[ "$p" == /* ]]; then
        echo "$p"
    else
        echo "$(pwd)/$p"
    fi
}

# JSON update utilities ---------------------------------------------------------

json_update_value() {
    local file=$1
    local key=$2
    local value=$3

    if [ ! -f "$file" ]; then
        echo "json_update_value: file ${file} does not exist" >&2
        return 1
    fi

    FILE_PATH="$file" KEY_PATH="$key" VALUE_RAW="$value" python3 <<'PYEOF'
import json
import os
import re
import sys

file_path = os.environ["FILE_PATH"]
key_path = os.environ["KEY_PATH"]
value_str = os.environ["VALUE_RAW"]

keys = key_path.split(".")

def parse_value(s):
    s = s.strip()
    try:
        return json.loads(s)
    except Exception:
        pass
    if re.fullmatch(r"-?\d+", s):
        return int(s)
    if re.fullmatch(r"-?\d+\.\d+", s):
        return float(s)
    if s.lower() in ("true", "false"):
        return s.lower() == "true"
    return s

value = parse_value(value_str)

try:
    with open(file_path, "r") as f:
        data = json.load(f)

    current = data
    for k in keys[:-1]:
        if k not in current or not isinstance(current[k], dict):
            current[k] = {}
        current = current[k]

    current[keys[-1]] = value

    with open(file_path, "w") as f:
        json.dump(data, f, indent=2)
        f.write("\n")
except Exception as e:
    print(f"Error updating JSON: {e}", file=sys.stderr)
    sys.exit(1)
PYEOF
}

json_update_array() {
    local file=$1
    local key=$2
    local value=$3

    if [ ! -f "$file" ]; then
        echo "json_update_array: file ${file} does not exist" >&2
        return 1
    fi

    FILE_PATH="$file" KEY_PATH="$key" VALUE_RAW="$value" python3 <<'PYEOF'
import json
import os
import sys

file_path = os.environ["FILE_PATH"]
key_path = os.environ["KEY_PATH"]
value_str = os.environ["VALUE_RAW"]

keys = key_path.split(".")

try:
    value = json.loads(value_str)
    if not isinstance(value, list):
        value = [value]
except Exception:
    parts = [v.strip() for v in value_str.split(",") if v.strip()]
    converted = []
    for part in parts:
        try:
            converted.append(int(part))
        except ValueError:
            try:
                converted.append(float(part))
            except ValueError:
                converted.append(part)
    value = converted

try:
    with open(file_path, "r") as f:
        data = json.load(f)

    current = data
    for k in keys[:-1]:
        if k not in current or not isinstance(current[k], dict):
            current[k] = {}
        current = current[k]

    current[keys[-1]] = value

    with open(file_path, "w") as f:
        json.dump(data, f, indent=2)
        f.write("\n")
except Exception as e:
    print(f"Error updating JSON array: {e}", file=sys.stderr)
    sys.exit(1)
PYEOF
}

# Copy directory remotely (cleans target directory first, then copies)
remote_copy_directory() {
    local node=$1
    local local_path=$2
    local remote_path=$3

    local_path=$(abs_existing_dir "$local_path")

    if [ ! -d "$local_path" ]; then
        echo "remote_copy_directory: local directory ${local_path} does not exist" >&2
        return 1
    fi

    local remote_parent
    remote_parent=$(dirname "$remote_path")
    local local_basename
    local_basename=$(basename "$local_path")
    local remote_basename
    remote_basename=$(basename "$remote_path")

    remote_exec "$node" "mkdir -p '$remote_parent' && rm -rf '$remote_path'"
    scp -P "$SSH_PORT" -r "$local_path" "${node}:${remote_parent}/" 1>/dev/null

    if [ "$local_basename" != "$remote_basename" ]; then
        remote_exec "$node" "mv '${remote_parent}/${local_basename}' '$remote_path'"
    fi
}

# Normalize node name (for local directories)
sanitize_node_label() {
    local node=$1
    node=${node//@/_}
    node=${node//:/_}
    echo "$node"
}

# Get compute node IP list based on machine count
# Parameter: machine_num (1, 2, or 4)
# Dependencies: compute_A, compute_B, compute_C, compute_D variables
get_compute_ips() {
    local machine_num=$1
    local ips=()

    while IFS= read -r node; do
        [ -z "$node" ] && continue
        ips+=("$(extract_ip "$node")")
    done < <(get_compute_nodes "$machine_num")

    # Convert to JSON array format
    local json_ips="["
    for i in "${!ips[@]}"; do
        if [ $i -gt 0 ]; then
            json_ips+=","
        fi
        json_ips+="\"${ips[$i]}\""
    done
    json_ips+="]"
    echo "$json_ips"
}

# Get compute node port list based on machine count
get_compute_ports() {
    local machine_num=$1
    local ports=""
    for ((i=0; i<machine_num; i++)); do
        if [ -n "$ports" ]; then
            ports="$ports,12345"
        else
            ports="12345"
        fi
    done
    echo "[$ports]"
}

# Convert machine label (a, b, c...) to index starting from 0
get_machine_id() {
    local which_machine=$1
    if [[ "$which_machine" =~ ^[a-z]$ ]]; then
        local ascii
        printf -v ascii "%d" "'$which_machine"
        echo $((ascii - 97))
    else
        echo 0
    fi
}

# Get machine label based on index (0 -> a, 1 -> b, ...)
get_machine_label() {
    local index=$1
    if [ -z "$index" ] || [ "$index" -lt 0 ]; then
        echo "a"
        return
    fi
    local ascii=$((97 + index))
    printf "\\$(printf '%03o' "$ascii")"
}

# Generate data path suffix based on machine count and type
get_data_path_suffix() {
    local machine_num=$1
    local which_machine=$2
    echo "_${which_machine}"
}

# Generate node identifier based on machine count (for paths)
get_node_prefix() {
    local machine_num=$1
    echo "${machine_num}-node"
}

# Shutdown compute node process
compute_shutdown() {
    remote_exec "$1" "process_id=\$(ps -eT | grep hashrun | awk 'NR==1 {print \$1}') && kill -9 \$process_id; exit"
}

# Wait for compute node to finish
compute_finish() {
    ssh -p "$SSH_PORT" "$1" "process_id=\$(ps -eT | grep hashrun | awk 'NR==1 {print \$1}')
             while [[ -n \$process_id ]]; do
                 sleep 30
                 process_id=\$(ps -eT | grep hashrun | awk 'NR==1 {print \$1}')
             done
             exit"
}

# Distribute workload to specified number of machines
# Parameters: workload_name machine_num
# Business functions ---------------------------------------------------------

# Source code synchronization + build
source_broadcast() {
    local workload_dir=$1
    local machine_num=$2

    if [ -z "$workload_dir" ] || [ -z "$machine_num" ]; then
        echo "source_broadcast: missing parameter workload or machine_num" >&2
        return 1
    fi

    workload_dir=$(abs_existing_dir "$workload_dir")

    if [ -z "$workload_dir" ] || [ ! -d "$workload_dir" ]; then
        echo "source_broadcast: ${workload_dir} does not exist" >&2
        return 1
    fi

    local nodes=()
    collect_nodes "$machine_num" nodes

    for node in "${nodes[@]}"; do
        echo "[source] syncing ${workload_dir} -> ${node}"
        remote_copy_directory "$node" "$workload_dir" "$workload_dir"
        remote_exec "$node" "cd '${workload_dir}' && rm -rf build && ./scripts/debug.sh 1>/dev/null"
    done
}

# YCSB data synchronization (parallel transfer)
ycsb_broadcast() {
    local dataset_path=$1   # Path relative to DATA_PATH_BASE, or absolute path
    local machine_num=$2

    if [ -z "$dataset_path" ] || [ -z "$machine_num" ]; then
        echo "ycsb_broadcast: missing parameter dataset_path or machine_num" >&2
        return 1
    fi

    local local_dir remote_dir
    if [[ "$dataset_path" = /* ]]; then
        local_dir="$dataset_path"
        remote_dir="$dataset_path"
    else
        local_dir="${DATA_PATH_BASE}/${dataset_path}"
        remote_dir="${DATA_PATH_BASE}/${dataset_path}"
    fi

    local_dir=$(abs_existing_dir "$local_dir")

    if [ -z "$local_dir" ] || [ ! -d "$local_dir" ]; then
        echo "ycsb_broadcast: local directory ${local_dir} does not exist" >&2
        return 1
    fi

    local nodes=()
    collect_nodes "$machine_num" nodes

    echo "[ycsb] Starting parallel transfer to ${machine_num} machines"

    # Parallel transfer to each node
    local pids=()
    for node in "${nodes[@]}"; do
        (
            local transfer_start
            transfer_start=$(date +%s.%N)
            echo "[ycsb] [${node}] Starting transfer ${local_dir} -> ${node}:${remote_dir}"
            
            if remote_copy_directory "$node" "$local_dir" "$remote_dir"; then
                local transfer_end
                transfer_end=$(date +%s.%N)
                local transfer_elapsed
                transfer_elapsed=$(echo "$transfer_end - $transfer_start" | bc)
                echo "[ycsb] [${node}] Transfer completed, time: ${transfer_elapsed} seconds"
            else
                echo "[ycsb] [${node}] Transfer failed" >&2
                exit 1
            fi
        ) &
        pids+=($!)
    done

    # Wait for all transfers to complete
    local failed=0
    for i in "${!pids[@]}"; do
        local pid=${pids[$i]}
        local node=${nodes[$i]}
        if wait "$pid"; then
            echo "[ycsb] [${node}] Process completed"
        else
            echo "[ycsb] [${node}] Process failed" >&2
            ((failed++))
        fi
    done

    if [ $failed -gt 0 ]; then
        echo "[ycsb] Warning: ${failed} machines failed to transfer" >&2
        return 1
    fi

    echo "[ycsb] All machines transfer completed"
}

# Collect remote logs to local directory
# Parameters: local_target_dir machine_num
log_gather() {
    local target_dir=$1
    local machine_num=$2

    if [ -z "$target_dir" ] || [ -z "$machine_num" ]; then
        echo "log_gather: missing parameter target_dir or machine_num" >&2
        return 1
    fi

    target_dir=$(abs_path "$target_dir")
    mkdir -p "$target_dir"

    local nodes=()
    collect_nodes "$machine_num" nodes

    for node in "${nodes[@]}"; do
        local label
        label=$(sanitize_node_label "$node")
        local node_dir="${target_dir}/${label}"
        mkdir -p "$node_dir"

        if ! remote_exec "$node" "[ -d '$LOG_DIR' ]"; then
            echo "[log] ${node} does not have ${LOG_DIR}, skipping" >&2
            continue
        fi

        echo "[log] Collecting ${node}:${LOG_DIR} -> ${node_dir}"
        # Copy all contents of the log directory, avoid using '/.' which may cause parsing issues in some scp implementations
        scp -P "$SSH_PORT" -r "${node}:${LOG_DIR}/" "$node_dir/"
    done
}

# Ensure passwordless SSH login is configured for compute nodes
# Parameter: machine_num (optional, default 4, means configure for all nodes)
ensure_passwordless_ssh() {
    local machine_num=${1:-4}
    local key_path="${HOME}/.ssh/id_rsa"
    local pub_path="${key_path}.pub"

    if [ ! -f "$pub_path" ]; then
        mkdir -p "$(dirname "$key_path")"
        echo "[ssh] Public key not found locally, generating ${key_path}"
        ssh-keygen -t rsa -N "" -f "$key_path"
    fi

    if ! command -v ssh-copy-id >/dev/null 2>&1; then
        echo "[ssh] ssh-copy-id not found, cannot configure passwordless login automatically" >&2
        return 1
    fi

    local nodes=()
    collect_nodes "$machine_num" nodes

    for node in "${nodes[@]}"; do
        if ssh -p "$SSH_PORT" -o BatchMode=yes -o ConnectTimeout=5 "$node" "exit" >/dev/null 2>&1; then
            echo "[ssh] ${node} already has passwordless login, skipping"
            continue
        fi

        echo "[ssh] Configuring passwordless login for ${node} (may need to enter password once)"
        if ! ssh-copy-id -p "$SSH_PORT" "$node"; then
            echo "[ssh] Failed to configure passwordless login for ${node}" >&2
            return 1
        fi
    done
}

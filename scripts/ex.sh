#!/bin/bash
# Refactored script using dynamic JSON modification instead of file copying

# Get script directory
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SETTINGS_SH="${SCRIPT_DIR}/settings.sh"
UTIL_SH="${SCRIPT_DIR}/util.sh"

# Load global parameters and utility functions
source "$SETTINGS_SH"
source "$UTIL_SH"


# Memory node startup
# workload = $1, machine_number=$2
mem_start() {
    local workload=$1
    local machine_num=$2
    mem_shutdown "$machine_num"
    echo "----------mem_start-------------"
    local base_dir="${BASE_DIR_PREFIX}/${workload}"
    
    cd "$base_dir" || return 1
    
    # Dynamically update memory_node_config.json
    local mem_config="${base_dir}/config/memory_node_config.json"
    
    # Update machine_num
    json_update_value "$mem_config" "local_memory_node.machine_num" "$machine_num"
    
    # Update compute_node_ips
    local ips=$(get_compute_ips "$machine_num")
    json_update_array "$mem_config" "remote_compute_nodes.compute_node_ips" "$ips"
    
    # Update compute_node_ports
    local ports=$(get_compute_ports "$machine_num")
    json_update_array "$mem_config" "remote_compute_nodes.compute_node_ports" "$ports"
    
    # Build the project (server only)
    echo "----------building server-------------"
    cd "$base_dir" || return 1
    if ! "${SCRIPT_DIR}/build.sh" -s; then
        echo "Build failed, exiting" >&2
        return 1
    fi
    
    cd "${base_dir}/build/memory_pool/server/" || return 1
    nohup ./mem_pool >> "${workload}.log" &
    # Ensure memory node has started successfully
    sleep 60
}

# Shutdown memory node and the targeted compute nodes
mem_shutdown() {
    local machine_num=$1
    echo "---------mem_shutdown------------"
    for i in {1..3}; do
        process_id=$(ps -eT | grep mem_pool | awk 'END {print $1}')
        echo "ps -eT|grep mem_pool | awk END"
        if [ -n "$process_id" ]; then
            kill -9 "$process_id"
        fi
    done 
    
    echo "---------compute_shutdown------------"
    if [ -z "$machine_num" ]; then
        echo "mem_shutdown: machine_num is required to shutdown compute nodes" >&2
        return 1
    fi

    local nodes=()
    if ! collect_nodes "$machine_num" nodes; then
        echo "mem_shutdown: cannot get ${machine_num} compute nodes" >&2
        return 1
    fi

    for node in "${nodes[@]}"; do
        [ -z "$node" ] && continue
        compute_shutdown "$node"
    done
}

# server = $1, workload = $2, machine_number=$3, thread_number=$4, coro_number=$5, load_type=$6, which_machine=$7
compute_start() {
    local server=$1
    local workload=$2
    local machine_num=$3
    local thread_num=$4
    local coro_num=$5
    local load_type=$6
    local which_machine=$7
    
    echo "------now_run----$workload $thread_num $coro_num > ${workload}_${machine_num}_${thread_num}_${coro_num}_${load_type}_${which_machine}.log-----"
    
    local base_dir="${BASE_DIR_PREFIX}/${workload}"
    local machine_id=$(get_machine_id "$which_machine")
    local node_prefix=$(get_node_prefix "$machine_num")
    local path_suffix=$(get_data_path_suffix "$machine_num" "$which_machine")
    
    # Build remote command - use inline Python script to update JSON (no external script dependency)
    local remote_cmd="cd $base_dir; "
    
    # Update compute_node_config.json
    local compute_config="${base_dir}/config/compute_node_config.json"
    # Use unquoted heredoc to allow bash variable substitution
    remote_cmd+="python3 << PYEOF
import json
import sys
file_path = \"$compute_config\"
memory_node_ip = \"$MEMORY_NODE_IP\"
memory_node_port = $MEMORY_NODE_PORT
memory_node_meta_port = $MEMORY_NODE_META_PORT
with open(file_path, 'r') as f:
    data = json.load(f)
data['local_compute_node']['machine_num'] = $machine_num
data['local_compute_node']['machine_id'] = $machine_id
data['local_compute_node']['thread_num_per_machine'] = $thread_num
data['local_compute_node']['coroutine_num'] = $coro_num
# Update memory node configuration
data['remote_pm_nodes']['remote_ips'] = [memory_node_ip]
data['remote_pm_nodes']['remote_ports'] = [memory_node_port]
data['remote_pm_nodes']['remote_meta_ports'] = [memory_node_meta_port]
with open(file_path, 'w') as f:
    json.dump(data, f, indent=2)
    f.write('\\n')
PYEOF
"
    
    # Update workload_config.json (using pulse as example, other workloads are similar)
    local workload_config="${base_dir}/config/${workload}_config.json"
    
    # Calculate data volume based on machine_num (adjust according to actual business logic)
    local load_num run_num warm_num
    case $machine_num in
        1)
            load_num=100000000
            run_num=100000000
            warm_num=10000000
            ;;
        2)
            load_num=50000000
            run_num=50000000
            warm_num=5000000
            ;;
        4)
            load_num=25000000
            run_num=25000000
            warm_num=2500000
            ;;
        *)
            load_num=100000000
            run_num=100000000
            warm_num=10000000
            ;;
    esac
    
    # Update data paths (based on load_type and machine_num)
    local base_path="${DATA_PATH_BASE}/${node_prefix}/${load_type}"
    
    # Use inline Python script to update workload configuration
    remote_cmd+="python3 << 'PYEOF'
import json
file_path = '$workload_config'
with open(file_path, 'r') as f:
    data = json.load(f)
data['pulse']['load_num'] = $load_num
data['pulse']['run_num'] = $run_num
data['pulse']['warm_num'] = $warm_num
data['pulse']['update_num'] = $load_num
data['pulse']['delete_num'] = $load_num
data['pulse']['warm_data_path'] = '${base_path}/load_10M${path_suffix}'
data['pulse']['load_data_path'] = '${base_path}/insert_delete_100M${path_suffix}'
data['pulse']['run_data_path'] = '${base_path}/read_100M${path_suffix}'
data['pulse']['update_data_path'] = '${base_path}/update_100M${path_suffix}'
data['pulse']['delete_data_path'] = '${base_path}/insert_delete_100M${path_suffix}'
with open(file_path, 'w') as f:
    json.dump(data, f, indent=2)
    f.write('\n')
PYEOF
"
    
    # Start the program
    remote_cmd+="mkdir -p ${LOG_DIR} && cd ${base_dir}/build/compute_pool/run; "
    remote_cmd+="nohup ./hashrun $workload $thread_num $coro_num >> ${LOG_DIR}/${workload}_${machine_num}_${thread_num}_${coro_num}_${load_type}_${which_machine}.log 2>&1 &"
    
    echo "$server: $remote_cmd"
    
    # Use background execution function to ensure command returns immediately without blocking
    remote_exec_background "$server" "$remote_cmd"
}


# workload = $1, machine_number = $2, thread_number = $3, coro_number = $4, load_type = $5
ex() {
    echo "ex $1 $2 $3 $4 $5"
    # Start memory node
    mem_start "$1" "$2"
    
    local machine_num=$2
    local nodes=()
    if ! collect_nodes "$machine_num" nodes; then
        echo "ex: cannot get ${machine_num} compute nodes" >&2
        mem_shutdown "$machine_num"
        return 1
    fi

    for i in "${!nodes[@]}"; do
        local label
        label=$(get_machine_label "$i")
        compute_start "${nodes[$i]}" "$1" "$2" "$3" "$4" "$5" "$label"
    done

    for node in "${nodes[@]}"; do
        compute_finish "$node"
    done

    # Shutdown memory node
    mem_shutdown "$machine_num"
}

#machine_number=(1 2 4)
#machine_number=(1 2)
machine_number=(2)
#thread_number=(1 1 1 2 4 8 16)
thread_number=(16)
#coro_number=(2 3 5 5 5 5 5)
coro_number=(5)
load_type=("zipfian") #"uniform")
#load_type=("zipfian")

echo 'here'
for arg in "$@" 
do
    echo "------------${arg}--------------------"
    for type in "${load_type[@]}" 
    do
        echo "----------${type}-----------------"
        for machine in "${machine_number[@]}"
        do
            if [ $machine -lt 1 ]; then
                ex "$arg" "$machine" 1 2 "$type"
            else 
                for i in {0..0}
                do
                    ex "${arg}" "${machine}" "${thread_number[$i]}" "${coro_number[$i]}" "${type}"
                done
            fi
        done
    done
done

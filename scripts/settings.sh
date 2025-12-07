#!/bin/bash
# Global parameter configuration, shared by all scripts

# Get the directory where this script is located
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# Base directory: parent of parent of scripts directory (project root's parent)
BASE_DIR_PREFIX="$(dirname "$(dirname "$SCRIPT_DIR")")"

# Data and log directories based on BASE_DIR_PREFIX
DATA_PATH_BASE="${BASE_DIR_PREFIX}/ycsb_output"
# Log directory (must be a directory to avoid conflicts with existing files)
LOG_DIR="${BASE_DIR_PREFIX}/logs"

# SSH port
SSH_PORT=2222

# Compute node list (used in order)
COMPUTE_NODES=(
  "dgy@192.168.6.2"
  "dgy@192.168.6.3"
  "dgy@192.168.6.5"
)
#   "dgy@192.168.6.4"
# )

# Memory node definition
MEMORY_NODE_IP="192.168.6.6"
MEMORY_NODE_PORT=12346
MEMORY_NODE_META_PORT=12347

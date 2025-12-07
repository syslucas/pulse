#!/bin/bash

# Author: Ming Zhang
# Copyright (c) 2022

# Get the directory where this script is located
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# Get the parent directory (project root/TOP)
TOP_DIR="$(dirname "$SCRIPT_DIR")"

BUILD_TARGET=client
BUILD_TYPE=Release

# Remove build directory in TOP directory
BUILD_DIR="${TOP_DIR}/build"
rm -rf "$BUILD_DIR"

# Call build.sh with debug flag
"${SCRIPT_DIR}/build.sh" -d

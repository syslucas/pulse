#!/bin/bash

# Author: Ming Zhang
# Copyright (c) 2022

# Get the directory where this script is located
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# Get the parent directory (project root/TOP)
TOP_DIR="$(dirname "$SCRIPT_DIR")"

BUILD_TARGET=client
BUILD_TYPE=Release

while getopts "sd" arg
do
  case $arg in
    s)
      echo "building server";
      BUILD_TARGET="server";
      ;;
    d)
      BUILD_TYPE=Debug;
      ;;
    ?)
      echo "unkonw argument"
  exit 1
  ;;
  esac
done

# Ensure build directory is created in TOP directory
BUILD_DIR="${TOP_DIR}/build"
if [[ -d "$BUILD_DIR" ]]; then
  echo "Build directory exists: $BUILD_DIR";
else
  echo "Create build directory: $BUILD_DIR";
  mkdir -p "$BUILD_DIR"
fi

# Change to build directory and run cmake with TOP as source directory
CMAKE_CMD="cmake -DCMAKE_BUILD_TYPE=${BUILD_TYPE} ${TOP_DIR}"
echo ${CMAKE_CMD}
cd "$BUILD_DIR"
${CMAKE_CMD}

if [ "${BUILD_TARGET}" == "server" ];then
  echo "------------------- building server ------------------"
  make zm_mem_pool -j32
else
  echo "------------------- building client + server ------------------"
  make -j32
fi
echo "-------------------- build finish ----------------------"

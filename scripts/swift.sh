#!/bin/bash
set -euo pipefail

project_root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$project_root"
# Keep all compiler and package caches in the checkout, including in restricted environments.
export CLANG_MODULE_CACHE_PATH="$project_root/.build/ModuleCache"
export SWIFTPM_MODULECACHE_OVERRIDE="$project_root/.build/ModuleCache"
exec swift "$@" --disable-sandbox --cache-path .build/cache --config-path .build/config --security-path .build/security

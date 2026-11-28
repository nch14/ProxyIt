#!/bin/bash
set -euo pipefail
project_root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$project_root"
export CLANG_MODULE_CACHE_PATH="$project_root/.build/ModuleCache"
export SWIFTPM_MODULECACHE_OVERRIDE="$project_root/.build/ModuleCache"
swift scripts/generate-brand.swift "$project_root"
/usr/bin/iconutil --convert icns --output Resources/AppIcon.icns .build/brand/AppIcon.iconset

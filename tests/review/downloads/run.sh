#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
build_dir=$(mktemp -d)
trap 'rm -rf "$build_dir"' EXIT
swiftc iosApp/Features/Downloads/DownloadFileStore.swift tests/review/downloads/main.swift -o "$build_dir/test"
"$build_dir/test"

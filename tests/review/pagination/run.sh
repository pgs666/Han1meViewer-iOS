#!/usr/bin/env bash
# Exercise the production state machines with a fake network and challenge UI.
set -euo pipefail
cd "$(dirname "$0")/../../.."
build_dir=$(mktemp -d tests/review/pagination/build.XXXXXXXX)
trap 'rm -rf "$build_dir"' EXIT
sed '/^import SwiftUI$/d' iosApp/Core/UI/PaginatedViewModel.swift > "$build_dir/PaginatedViewModel.swift"
sed '/^import Han1meShared$/d' iosApp/Features/Auth/Cloudflare/CloudflareRetryCenter.swift > "$build_dir/CloudflareRetryCenter.swift"
swiftc -swift-version 5 "$build_dir/"*.swift iosApp/Core/Networking/DomainErrorCode.swift \
    iosApp/Core/UI/ErrorMessage.swift tests/review/pagination/Regression.swift -o "$build_dir/regression"
"$build_dir/regression"

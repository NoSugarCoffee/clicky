#!/usr/bin/env bash
#
# Type-checks every Swift file of the app target with the same language
# settings Xcode uses, without running xcodebuild (which resets the app's
# macOS privacy permissions).
#
# The Swift package dependencies (PostHog, Sparkle) are read from a previous
# Xcode build. Set CLICKY_DERIVED_DATA_DIRECTORY to use a specific one.

set -euo pipefail

repository_root_directory="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

find_newest_built_derived_data_directory() {
    local candidate_directory
    # ls -t sorts newest first. Read line by line so a home directory with
    # spaces in its path stays one candidate.
    while IFS= read -r candidate_directory; do
        if [[ -e "$candidate_directory/Build/Products/Debug/PostHog.swiftmodule" ]]; then
            printf '%s\n' "$candidate_directory"
            return 0
        fi
    done < <(ls -dt "$HOME"/Library/Developer/Xcode/DerivedData/leanring-buddy-* 2>/dev/null)
    return 1
}

if [[ -n "${CLICKY_DERIVED_DATA_DIRECTORY:-}" ]]; then
    derived_data_directory="$CLICKY_DERIVED_DATA_DIRECTORY"
    if [[ ! -e "$derived_data_directory/Build/Products/Debug/PostHog.swiftmodule" ]]; then
        echo "error: CLICKY_DERIVED_DATA_DIRECTORY=$derived_data_directory has no Build/Products/Debug/PostHog.swiftmodule." >&2
        echo "Point it at a DerivedData directory where the leanring-buddy scheme has been built (Debug) in Xcode." >&2
        exit 1
    fi
elif ! derived_data_directory="$(find_newest_built_derived_data_directory)"; then
    echo "error: no ~/Library/Developer/Xcode/DerivedData/leanring-buddy-* directory contains Build/Products/Debug/PostHog.swiftmodule." >&2
    echo "The type-check needs the Swift package modules from an Xcode build." >&2
    echo "Open leanring-buddy.xcodeproj in Xcode, build the leanring-buddy scheme once (Cmd+B), then run this script again." >&2
    exit 1
fi

built_products_directory="$derived_data_directory/Build/Products/Debug"
generated_module_maps_directory="$derived_data_directory/Build/Intermediates.noindex/GeneratedModuleMaps"

cd "$repository_root_directory"

xcrun swiftc -typecheck \
    -sdk "$(xcrun --show-sdk-path)" \
    -target "$(uname -m)-apple-macos14.2" \
    -swift-version 5 \
    -module-name Clicky \
    -D DEBUG \
    -default-isolation MainActor \
    -enable-upcoming-feature MemberImportVisibility \
    -enable-upcoming-feature InferIsolatedConformances \
    -enable-upcoming-feature NonisolatedNonsendingByDefault \
    -I "$built_products_directory" \
    -F "$built_products_directory" \
    -Xcc "-fmodule-map-file=$generated_module_maps_directory/CrashReporter.modulemap" \
    -Xcc "-fmodule-map-file=$generated_module_maps_directory/PostHog.modulemap" \
    -Xcc "-fmodule-map-file=$generated_module_maps_directory/phlibwebp.modulemap" \
    leanring-buddy/*.swift

#!/bin/bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
fixture="$root/Tests/ExternalPermissionConsumer"
remote="https://github.com/x0c/mac-kit-swift.git"

if [ "$#" -gt 1 ]; then
    echo "Usage: $0 [full-git-revision]" >&2
    exit 2
fi

if [ "$#" -eq 1 ]; then
    revision="$1"
else
    # Default verification must represent the committed source and test fixture,
    # not unpublished edits or an older revision retained by a package cache.
    if [ -n "$(git -C "$root" status --porcelain --untracked-files=all -- \
        Package.swift Sources/MacKitPermissions Tests/ExternalPermissionConsumer scripts/check-external-permissions.sh)" ]; then
        echo "Permission source or consumer check has uncommitted changes; commit and push before the default check." >&2
        exit 1
    fi
    revision="$(git -C "$root" rev-parse HEAD)"
    remote_revision="$(git ls-remote --heads "$remote" refs/heads/main | awk 'NR == 1 { print $1 }')"
    if [ "$revision" != "$remote_revision" ]; then
        echo "Current commit is not the GitHub main revision; push it before the default check." >&2
        exit 1
    fi
fi

if ! printf '%s\n' "$revision" | grep -Eq '^[0-9a-fA-F]{40}$'; then
    echo "Expected a full 40-character Git revision." >&2
    exit 2
fi

# Keep SwiftPM's generated lockfile and builds outside the checkout. This directory
# is created exclusively for this run and contains no product or user data.
sandbox="$(mktemp -d "${TMPDIR:-/tmp}/mackit-permission-consumer.XXXXXXXX")"
trap 'rm -rf -- "$sandbox"' EXIT
mkdir -p "$sandbox/Tests/PermissionConsumerTests"
cp "$fixture/Package.swift" "$sandbox/Package.swift"
cp "$fixture/Tests/PermissionConsumerTests/PermissionConsumerTests.swift" \
    "$sandbox/Tests/PermissionConsumerTests/PermissionConsumerTests.swift"

printf 'Checking public permission APIs from GitHub revision %s\n' "$revision"
for configuration in debug release; do
    printf '\n== %s ==\n' "$configuration"
    MACKIT_TEST_REVISION="$revision" swift test --package-path "$sandbox" \
        --configuration "$configuration" --jobs 2
done

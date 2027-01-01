#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
build="$(mktemp -d /private/tmp/moneynote-review-client.XXXXXX)"
trap 'rm -f "$build/check"; rmdir "$build"' EXIT
swiftc -D DEBUG -default-isolation MainActor -parse-as-library -target "$(uname -m)-apple-macosx14.0" \
    MoneyNote/ReviewClient.swift Tests/ReviewClientChecks.swift -o "$build/check"
"$build/check" --preview-data

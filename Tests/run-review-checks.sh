#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
build="$(mktemp -d /private/tmp/moneynote-review.XXXXXX)"
trap 'rm -f "$build/check"; rmdir "$build"' EXIT
swiftc -D DEBUG -parse-as-library -module-name MoneyNote -target "$(uname -m)-apple-macosx14.0" \
    MoneyNote/{Transaction,AccountModel,LedgerModel,InstallmentPlan,SubscriptionModel,SubscriptionEngine,ExchangeRate,Formatters,ReviewClient,ReviewLedger,ReviewIncome,ReviewPlan}.swift \
    Tests/ReviewChecks.swift -o "$build/check"
for zone in Asia/Shanghai America/Los_Angeles; do
    TZ="$zone" "$build/check" --preview-data
done

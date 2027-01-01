#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
out="$(mktemp -d /private/tmp/moneynote-stats.XXXXXX)"
trap 'rm -f "$out/check"; rmdir "$out"' EXIT
swiftc -parse-as-library -module-name MoneyNote -target "$(uname -m)-apple-macosx14.0" \
  MoneyNote/{Transaction,Category,AccountModel,BudgetModel,SubscriptionModel,LedgerModel,InstallmentPlan,ExchangeRate,SubscriptionEngine,ReviewLedger,Formatters,LedgerViews}.swift \
  Tests/StatsChecks.swift -o "$out/check"
"$out/check"

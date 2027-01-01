#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
out="$(mktemp -d /private/tmp/moneynote-payments.XXXXXX)"
swiftc -parse-as-library -module-name MoneyNote -target "$(uname -m)-apple-macosx14.0" \
  MoneyNote/{Transaction,Category,AccountModel,BudgetModel,SubscriptionModel,LedgerModel,InstallmentPlan,ExchangeRate,SubscriptionEngine}.swift \
  Tests/PaymentChecks.swift -o "$out/check"
"$out/check" "$out/test.store"
"$out/check" "$out/test.store" --reopen

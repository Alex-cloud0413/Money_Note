import Foundation
import SwiftData

/// Synthetic months only. No production SwiftData file, iCloud, network or credentials.
@main
struct StatsChecks {
    @MainActor static func main() throws {
        let schema = Schema([TxRecord.self, CategoryModel.self, AccountModel.self, BudgetModel.self,
                             LedgerModel.self, SubscriptionModel.self])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, configurations: [config])
        let context = container.mainContext
        let calendar = Calendar.current
        let now = Date.now
        let month = calendar.dateInterval(of: .month, for: now)!.start
        let previous = calendar.date(byAdding: .month, value: -1, to: month)!
        let nextMonth = calendar.date(byAdding: .month, value: 1, to: month)!
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: now)!

        @discardableResult
        func add(_ amount: Double, _ date: Date, _ category: String,
                 type: TransactionType = .expense, ledger: String = "life",
                 group: UUID? = nil, index: Int = 1) -> TxRecord {
            let row = TxRecord(amount: amount, type: type, categoryName: category, categoryIcon: "", date: date,
                               installmentGroupID: group, installmentIndex: index, installmentCount: group == nil ? 1 : 12)
            row.ledgerKey = ledger
            context.insert(row)
            return row
        }

        let annual = UUID()
        add(500, previous, "设备", group: annual).setPayment(.prepaid, paid: previous, total: 6000)
        add(500, month, "设备", group: annual, index: 2).setPayment(.prepaid)
        add(500, nextMonth, "设备", group: annual, index: 3).setPayment(.prepaid)
        let settled = add(150, previous, "家具", group: UUID())
        settled.setPayment(.installment, paid: now)
        let pending = add(300, month, "电脑", group: UUID())
        pending.setPayment(.installment)
        let legacy = add(20, month, "待核对", group: UUID())
        add(3000, month, "饮食")
        add(2000, month, "设备", ledger: "work")
        add(100, month, "其他", ledger: "custom")
        add(1000, tomorrow, "明天")
        add(100, now, "话费")
        add(2600, now, "稿费", type: .income, ledger: "work")
        add(600, month, "预付工资", type: .income, group: UUID()).setPayment(.prepaid, paid: month, total: 7200)
        add(888, now, "已删除").deletedAt = now

        let sub = SubscriptionModel(name: "工具订阅", cycle: .quarterly, amount: 1200, firstAmount: 1200,
                                    startDate: previous, categoryName: "工具", categoryIcon: "")
        sub.ledgerKey = "work"
        context.insert(sub)
        try SubscriptionEngine.sync(context, upTo: month)
        try context.save()
        let all = try context.fetch(FetchDescriptor<TxRecord>())
        let ledger = LedgerSnapshot(records: all, subscriptions: [sub], now: now)
        let current = ledger.amounts(from: month, to: ReviewRange.tomorrow(now), ledger: nil)
        precondition(current == ReviewAmounts(income: 9800, outflow: 5350, cost: 6270))
        precondition(ledger.amounts(from: previous, to: month, ledger: nil) ==
                     ReviewAmounts(income: 0, outflow: 7200, cost: 900))

        for scope in LedgerScope.allCases {
            for metric in StatsMetric.allCases {
                let stats = StatsSeries(all, subscriptions: [sub], ledger: scope.key, metric: metric)
                for start in [previous, month, nextMonth] {
                    let end = calendar.date(byAdding: .month, value: 1, to: start)!
                    let expected = ledger.amounts(from: start, to: end, ledger: scope.key)
                    let details = LedgerAnalytics.timeline(all, month: start).filter {
                        scope.key == nil || $0.ledgerKey == scope.key
                    }
                    let amount: Double = switch metric {
                    case .cost: LedgerAnalytics.detailExpenseTotal(details)
                    case .paid: expected.outflow
                    case .received: expected.income
                    }
                    let list = stats.inMonth(start)
                    if metric == .cost {
                        precondition(list.map(\.persistentModelID) == details.filter(\.isDetailExpense).map(\.persistentModelID))
                    }
                    let categories = LedgerAnalytics.categories(list, value: stats.amount)
                    precondition(stats.total(list) == amount)
                    precondition(categories.reduce(0) { $0 + $1.amount } == amount)
                    for category in categories {
                        let children = stats.inMonth(start, parent: category.name)
                        precondition(stats.total(children) == category.amount)
                        let totals = LedgerAnalytics.categories(children, children: true, value: stats.amount)
                        precondition(totals.reduce(0) { $0 + $1.amount } == category.amount)
                    }
                }
            }
        }
        print("PASS: 3 scopes × 3 months, cost matches details, cash matches review, categories and drill-downs reconcile")

        let timeline = LedgerAnalytics.timeline(all, month: month)
        precondition(timeline.contains(where: { $0 === pending }) && timeline.contains(where: { $0 === settled }))
        precondition(!pending.isDetailExpense && legacy.isDetailExpense)
        let spent = LedgerAnalytics.detailExpenseTotal(timeline)
        precondition(spent == (tomorrow < nextMonth ? 7270 : 6270))
        precondition(!timeline.contains(where: { $0.isTrashed }))
        let work = BudgetModel(amount: 2500, ledgerKey: "work")
        let category = BudgetModel(categoryName: "设备", amount: 3000)
        let total = BudgetModel(amount: 4000)
        for budget in [work, category, total] { budget.monthKey = SubscriptionEngine.monthKey(month) }
        let unset = BudgetRules.effective([work, category], month: month)
        precondition(!unset.contains(where: \.isTotal))
        let active = BudgetRules.effective([work, category, total], month: month)
        precondition(active.first(where: \.isTotal) === total)
        let limit = active.first { !$0.isTotal }!
        let used = LedgerAnalytics.detailExpenseTotal(timeline.filter { $0.categoryName == limit.categoryName })
        precondition(limit.amount - used == 500)
        print("PASS: budget keeps the original limit and counts all scopes, excluding unconfirmed payments")

        // Details add the amounts on each displayed row, never the original cash
        // payment on the first installment, and never both a group and its children.
        // Use a future month so the test also catches an accidental today cutoff on month-end.
        let day = calendar.date(byAdding: .day, value: 1, to: nextMonth)!
        let nextDay = calendar.date(byAdding: .day, value: 1, to: day)!
        let followingMonth = calendar.date(byAdding: .month, value: 1, to: nextMonth)!
        let group = UUID()
        let first = add(2, day, "年费", group: group)
        first.allocation = .day
        first.setPayment(.prepaid, paid: day, total: 730)
        let next = add(2, nextDay, "年费", group: group, index: 2)
        next.allocation = .day
        next.setPayment(.prepaid)
        let carried = add(31, day, "上月已付", ledger: "work", group: UUID(), index: 2)
        carried.setPayment(.prepaid)
        let renewal = add(15, day, "季度订阅")
        renewal.subscriptionUID = UUID().uuidString
        renewal.subscriptionMonthKey = SubscriptionEngine.monthKey(day)
        renewal.setSubscriptionPayment(total: 45, paid: day)
        let waiting = add(50, day, "未付", group: UUID())
        waiting.setPayment(.installment)
        let removed = add(30, day, "删除")
        removed.deletedAt = day
        let example = [first, next, carried, renewal, waiting, removed, add(10, day, "早餐"),
                       add(2000, day, "工资", type: .income), add(100, followingMonth, "下月")]
        let daily = example.filter { $0.isDetailExpense && calendar.isDate(LedgerSnapshot.recognitionDate($0), inSameDayAs: day) }
        let grouped = DailyLedgerRows(daily)
        precondition(LedgerAnalytics.detailExpenseTotal(daily) == 58)
        precondition(grouped.allocationTotal == 48 && grouped.regular.count == 1)
        let fullMonth = LedgerAnalytics.timeline(example, month: nextMonth)
        precondition(LedgerAnalytics.detailExpenseTotal(fullMonth) == 60)
        let cost = StatsSeries(example, subscriptions: [], ledger: nil, metric: .cost)
        precondition(cost.total(cost.inMonth(nextMonth)) == 60)
        precondition(cost.total(cost.inMonth(nextMonth, parent: "年费")) == 4)
        precondition(cost.total(cost.inMonth(followingMonth)) == 100)
        let paid = StatsSeries(example, subscriptions: [], ledger: nil, metric: .paid)
        precondition(paid.inMonth(nextMonth).isEmpty)
        let cash = LedgerSnapshot(records: example, subscriptions: [], now: day).amounts(from: day, to: nextDay, ledger: nil)
        precondition(cash == ReviewAmounts(income: 2000, outflow: 785, cost: 58))
        let shares = [add(0.10, day, "小额"), add(0.20, nextDay, "小额")]
        let cents = StatsSeries(shares, subscriptions: [], ledger: nil, metric: .cost)
        precondition(cents.total(cents.inMonth(nextMonth)) == 0.30)
        print("PASS: day and month use shares; future shares only affect full month, cash payments stay separate")

        // CloudKit's review zone may surface as otherwise empty SwiftData rows.
        // Do not expose any payload in the ledger or classify ordinary notes as metadata.
        func zero(_ json: String) -> TxRecord {
            let tx = add(0, now, "")
            tx.note = Data(json.utf8).base64EncodedString()
            return tx
        }
        let profile = #"{"goal":"","changed":0,"authorizationChanged":0,"balanceChanged":1}"#
        let replicas = [
            zero(profile),
            zero(#"{"goal":"存款","changed":1,"authorizationChanged":0,"balanceChanged":2,"rules":{}}"#),
            zero(#"{"id":"rule","text":"test","preference":false,"deleted":false,"changed":1}"#),
            zero(#"{"id":"job","kind":"周报","from":1,"to":2,"state":0,"fingerprint":"","proposalHandled":false,"changed":2}"#)
        ]
        let amount = zero(profile)
        amount.amount = 1
        let named = zero(profile)
        named.categoryName = "其他"
        let users = [amount, named, zero(#"{"goal":"存款","id":"custom","changed":1}"#), zero("普通备注")]
        try context.save()
        precondition(users.allSatisfy(\.isActiveTransaction))
        precondition(replicas.allSatisfy { $0.isReviewMetadata && !$0.isTrashed && !$0.isActiveTransaction })
        precondition(LedgerAnalytics.timeline(replicas + users, month: month).count == users.count)
        precondition(LedgerAnalytics.records(replicas, month: month).isEmpty)
        precondition(LedgerAnalytics.categories(replicas).isEmpty && DailyLedgerRows(replicas).regular.isEmpty)
        for metric in StatsMetric.allCases {
            precondition(StatsSeries(replicas, subscriptions: [], ledger: nil, metric: metric).inMonth(month).isEmpty)
        }
        let snapshot = LedgerSnapshot(records: replicas, subscriptions: [], now: now)
        precondition(snapshot.costs.isEmpty && snapshot.events.isEmpty && !context.hasChanges)
        print("PASS: mirrored review payloads stay out of active records, totals, and review without mutation")
    }
}

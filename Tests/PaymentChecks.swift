import Foundation
import SwiftData

/// Exercise migration and cash-flow metadata on an isolated store only.
@main
struct PaymentChecks {
    @MainActor static func main() throws {
        let schema = Schema([TxRecord.self, CategoryModel.self, AccountModel.self, BudgetModel.self,
                             LedgerModel.self, SubscriptionModel.self])
        let url = URL(fileURLWithPath: CommandLine.arguments[1])
        let configuration = ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, configurations: [configuration])
        let context = container.mainContext
        if CommandLine.arguments.contains("--reopen") {
            let all = try context.fetch(FetchDescriptor<TxRecord>())
            let prepaid = all.filter { $0.paymentMode == .prepaid }
            precondition(prepaid.count == 365 && prepaid.allSatisfy { $0.allocation == .day })
            precondition(prepaid.compactMap(\.prepaidTotal) == [6000])
            let charges = all.filter { $0.subscriptionPayment != nil }
            precondition(charges.count == 2 && charges.filter { $0.ledgerKey == "work" }.count == 1)
            let bills = all.filter { $0.paymentMode == .installment }
            precondition(bills.count == 2 && bills.compactMap(\.paidAt).count == 1)
            let old = all.first { $0.note == "old" }!
            precondition(old.reviewID == old.categoryName && old.allocation == .day)
            let subscription = try context.fetch(FetchDescriptor<SubscriptionModel>()).first!
            precondition(subscription.allocation == .day && subscription.owner(at: subscription.startDate) == "life")
            print("PASS: payment timestamps, identities and subscription ownership survive process restart")
            return
        }

        let cal = Calendar.current
        let today = cal.startOfDay(for: .now)
        let start = cal.date(byAdding: .day, value: -364, to: today)!
        precondition(InstallmentPlan.amounts(total: 100, periods: 3) == [33.33, 33.33, 33.34])
        let amounts = InstallmentPlan.shares(total: 6000, count: 365)
        let groupID = UUID()
        let rows: [TxRecord] = amounts.enumerated().map { index, amount in
            let date = cal.date(byAdding: .day, value: index, to: start)!
            let entry = TxRecord(amount: amount, type: .expense, categoryName: "设备", categoryIcon: "",
                                 date: date, installmentGroupID: groupID,
                                 installmentIndex: index + 1, installmentCount: 365)
            entry.allocationRaw = "按天"
            context.insert(entry)
            return entry
        }
        precondition(rows.allSatisfy { $0.paymentMode == .legacy && $0.allocationRaw == "按天" })
        rows[20].deletedAt = today
        precondition(!InstallmentPlan.verify(rows, as: .prepaid) && rows[20].deletedAt == today)
        rows[20].deletedAt = nil
        precondition(!InstallmentPlan.verify(Array(rows.dropLast()), as: .prepaid))
        precondition(InstallmentPlan.verify(rows, as: .prepaid))
        precondition(rows.compactMap(\.prepaidTotal) == [6000])
        precondition(Set(rows.map(\.reviewID)).count == 365)
        precondition(rows.compactMap(\.prepaidDate) == [start])
        precondition(rows.compactMap(\.reviewEditedAt).count == 1)
        let billsID = UUID()
        let bills = (1...2).map {
            TxRecord(amount: 500, type: .expense, categoryName: "设备", categoryIcon: "", date: today,
                     installmentGroupID: billsID, installmentIndex: $0, installmentCount: 2)
        }
        for bill in bills { context.insert(bill) }
        precondition(InstallmentPlan.verify(bills, as: .installment))
        precondition(bills.allSatisfy { $0.paidAt == nil })
        bills[1].setPayment(.installment, paid: today)
        bills[1].markForReview()
        precondition(bills[1].paidAt == today && bills[0].paidAt == nil)
        print("PASS: 365 legacy rows need explicit confirmation, one full payment, real installments default pending")

        let old = TxRecord(amount: 39, type: .income, categoryName: "", categoryIcon: "", note: "old", date: start)
        context.insert(old)
        old.allocationRaw = "按天"
        let key = old.reviewID
        old.categoryName = key
        precondition(old.allocationRaw == "按天")
        old.markForReview()
        old.date = today
        precondition(old.reviewID == key && old.allocation == .day)
        let newEntry = TxRecord(amount: 39, type: .income, categoryName: "", categoryIcon: "")
        newEntry.markForReview(newEntry: true)
        let uuid = String(newEntry.reviewID.dropFirst("entry.".count))
        precondition(UUID(uuidString: uuid) != nil)
        print("PASS: old identities survive date corrections, fresh entries receive UUIDs")

        let sub = SubscriptionModel(name: "业务", cycle: .quarterly, amount: 130, firstAmount: 90,
                                    startDate: today, categoryName: "工具", categoryIcon: "")
        sub.allocation = .day
        context.insert(sub)
        let next = cal.date(byAdding: .month, value: 3, to: today)!
        let end = cal.date(byAdding: .day, value: -1, to: next)!
        func subscriptionRows() throws -> [TxRecord] {
            try context.fetch(FetchDescriptor<TxRecord>()).filter { $0.subscriptionUID == sub.uid }
        }
        try SubscriptionEngine.sync(context, upTo: next)
        sub.changeOwnership(to: "work", on: today)
        try SubscriptionEngine.sync(context)
        let subRows = try subscriptionRows()
        precondition(subRows.filter { $0.date <= end }.allSatisfy { $0.ledgerKey == "life" })
        precondition(subRows.filter { $0.date >= next }.allSatisfy { $0.ledgerKey == "work" })
        precondition(subRows.compactMap(\.subscriptionPayment).sorted() == [90, 130])
        precondition(subRows.compactMap(\.subscriptionPaymentDate).sorted() == [today, next])
        let first = subRows.first { $0.date == today }!
        let encoded = first.allocationRaw
        first.allocationRaw = "按天"
        precondition(SubscriptionEngine.payment(for: first, subscription: sub)?.amount == 90)
        try SubscriptionEngine.sync(context)
        precondition(first.allocationRaw == "按天")
        first.allocationRaw = encoded
        precondition(subRows.compactMap { SubscriptionEngine.payment(for: $0, subscription: sub) }.count == 2)
        try context.save()
        print("PASS: only cycle starts create subscription payments, ownership changes wait for renewal")
    }
}

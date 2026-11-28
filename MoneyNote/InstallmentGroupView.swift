import SwiftUI
import SwiftData

struct InstallmentDeleteButtons: View {
    let record: TxRecord
    let records: [TxRecord]
    let onDelete: (InstallmentPlan.DeletionScope) -> Void

    var body: some View {
        Button("仅删除这一笔", role: .destructive) { onDelete(.single) }
        if record.installmentGroupID != nil {
            let following = InstallmentPlan.deletionTargets(for: record, scope: .following, among: records).count
            let all = InstallmentPlan.deletionTargets(for: record, scope: .all, among: records).count
            if following > 1 {
                Button("删除这一笔及后续（\(following) 笔）", role: .destructive) { onDelete(.following) }
            }
            if all > 1 {
                Button("删除整组分期（\(all) 笔）", role: .destructive) { onDelete(.all) }
            }
        }
    }
}

struct InstallmentGroupView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var session: AppSession
    @Query private var records: [TxRecord]
    let record: TxRecord
    @State private var confirmingDelete = false
    @State private var editing: TxRecord?

    init(record: TxRecord) {
        self.record = record
        let groupID = record.installmentGroupID ?? UUID()
        _records = Query(filter: #Predicate<TxRecord> { $0.installmentGroupID == groupID })
    }

    private var group: [TxRecord] { InstallmentPlan.records(for: record, among: records) }

    var body: some View {
        let entries = group
        let active = entries.filter { !$0.isTrashed }
        return NavigationStack {
            PaperList {
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(record.note.isEmpty ? record.displayCategory : record.note).font(.headline)
                        if let first = entries.first {
                            Text("首笔 \(first.date.formatted(date: .numeric, time: .omitted))" +
                                 (first.isTrashed ? " · 已删除" : ""))
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                        Text("\(record.allocation.rawValue)平摊 · 共 \(record.installmentCount) 笔 · 有效 \(active.count) 笔")
                            .font(.footnote).foregroundStyle(.secondary)
                        Text("当前选择第 \(record.installmentIndex) 笔")
                            .font(.footnote).foregroundStyle(.secondary)
                        MoneyText(value: active.reduce(0) { $0 + $1.amount }, style: .title)
                    }
                    .padding(.vertical, 8)
                }
                Section("按分期顺序") {
                    ForEach(active) { entry in
                        Button { editing = entry } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(entry.date.formatted(date: .numeric, time: .omitted))
                                    .font(.caption).foregroundStyle(.secondary)
                                TransactionRow(transaction: entry)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("installmentGroupRow")
                        .listRowSeparator(.hidden)
                    }
                }
            }
            .listStyle(.plain).readableWidth().paperScreen()
            .navigationTitle("整组分期").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button { dismiss() } label: { Label("完成", systemImage: "checkmark") }
                }
                ToolbarItem(placement: .bottomBar) {
                    Button { confirmingDelete = true } label: { Label("删除分期", systemImage: "trash") }
                        .tint(.red).disabled(active.isEmpty)
                        .accessibilityIdentifier("deleteInstallmentGroup")
                }
            }
            .sheet(item: $editing) { TransactionEditor(editing: $0) }
            .confirmationDialog("删除哪些记录？", isPresented: $confirmingDelete, titleVisibility: .visible) {
                InstallmentDeleteButtons(record: record, records: entries) { scope in
                    let targets = InstallmentPlan.deletionTargets(for: record, scope: scope, among: group)
                    if session.delete(targets, in: context) { dismiss() }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("所选记录会移到最近删除，可撤销或恢复。")
            }
        }
    }
}

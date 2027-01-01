//
//  SettingsView.swift
//  MoneyNote
//
//  设置页：外观（深色模式）切换、导出 CSV、关于。
//

import SwiftUI
import SwiftData

/// 外观模式
enum AppearanceMode: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }

    /// 对应 SwiftUI 的配色方案；system 返回 nil 表示跟随系统
    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

private enum ExportTypeFilter: String, CaseIterable, Identifiable {
    case all = "全部"
    case expense = "支出"
    case income = "收入"
    var id: String { rawValue }
    var transactionType: TransactionType? {
        switch self {
        case .all: return nil
        case .expense: return .expense
        case .income: return .income
        }
    }
}

struct SettingsView: View {
    @Query private var ledgers: [LedgerModel]
    @Query private var subscriptions: [SubscriptionModel]
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var session: AppSession
    @AppStorage("appearanceMode") private var appearanceRaw = AppearanceMode.system.rawValue
    @Query(sort: \TxRecord.date, order: .reverse) private var all: [TxRecord]
    private var transactions: [TxRecord] { all.filter(\.isActiveTransaction) }
    private var ledgerChoices: [LedgerChoice] { LedgerChoice.choices(ledgers) }
    private var exportRange: Range<Date>? {
        CSVExport.days(from: exportStart, through: exportEnd)
    }
    @State private var csvURL: URL?
    @State private var exportDate: Date?
    @State private var exportError: String?
    @State private var exporting = false
    @State private var exportStart = Date.now
    @State private var exportEnd = Date.now
    @State private var exportLedger: String?
    @State private var exportType = ExportTypeFilter.all
    @State private var initializedExport = false
    @State private var showCategories = false
    @State private var showSubscriptions = false
    @State private var showPinned = false
    @State private var showTrash = false
    var body: some View {
        NavigationStack {
            PaperForm {
                Section("管理") {
                    NavigationLink {
                        BudgetView()
                    } label: {
                        Label("预算", systemImage: "chart.pie.fill").labelStyle(LedgerLabelStyle(color: PaperTheme.accent))
                    }
                    .accessibilityIdentifier("settingsBudget")
                    Button { showCategories = true } label: { Label("分类管理", systemImage: "square.grid.2x2.fill").labelStyle(LedgerLabelStyle(color: PaperTheme.income)) }
                    Button { showSubscriptions = true } label: { Label("订阅管理", systemImage: "arrow.triangle.2.circlepath").labelStyle(LedgerLabelStyle(color: PaperTheme.accent)) }
                    Button { showPinned = true } label: { Label("关注分类", systemImage: "star.fill").labelStyle(LedgerLabelStyle(color: PaperTheme.yellow)) }
                    Button { showTrash = true } label: { Label("最近删除", systemImage: "trash").labelStyle(LedgerLabelStyle(color: PaperTheme.expense)) }
                }
                Section("外观") {
                    Picker("外观模式", selection: $appearanceRaw) {
                        ForEach(AppearanceMode.allCases) { Text($0.label).tag($0.rawValue) }
                    }
                }
                Section("数据状态") {
                    DisclosureGroup("复盘与隐私") {
                        Text("API Key 仅保存在当前设备的钥匙串。财务资料、原则、分析结果、反馈及报告通过个人 iCloud 在设备间同步。")
                        Text("复盘默认关闭。开启后，设备会直接向所选模型服务商发送本笔账目、相关历史明细与备注、收支汇总、原则、偏好和相关财务资料。使用自定义接口时，接收方是填写的服务地址。每次调用可能产生费用。")
                        Text("在「复盘」中关闭分析后停止新请求。已发送的数据由所选服务商按其政策处理。")
                    }
                    Label(session.cloudStatus, systemImage: "icloud")
                    if let success = session.lastCloudSuccess {
                        LabeledContent("最近同步完成", value: success.formatted(date: .abbreviated, time: .shortened))
                    }
                    if let saved = session.lastSaved {
                        LabeledContent("本次最近保存", value: saved.formatted(date: .omitted, time: .standard))
                    }
                    Text("账目先保存在本机，离线时可继续记账。这里显示账目的 iCloud 同步状态。")
                        .font(.footnote).foregroundStyle(PaperTheme.muted)
                }
                Section {
                    DatePicker("起始日期", selection: $exportStart, displayedComponents: .date)
                        .datePickerStyle(.compact)
                        .accessibilityIdentifier("exportStartDate")
                    DatePicker("结束日期", selection: $exportEnd, displayedComponents: .date)
                        .datePickerStyle(.compact)
                        .accessibilityIdentifier("exportEndDate")
                    Picker("归属", selection: $exportLedger) {
                        ForEach(LedgerScope.allCases, id: \.self) { Text($0.rawValue).tag($0.key) }
                        ForEach(ledgerChoices.filter { $0.id != "life" && $0.id != "work" }) {
                            Text($0.name).tag(Optional($0.id))
                        }
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("类型").font(.caption).foregroundStyle(PaperTheme.muted)
                        Picker("类型", selection: $exportType) {
                            ForEach(ExportTypeFilter.allCases) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                    }
                    Button(exporting ? "正在准备…" : "准备筛选账单 CSV", action: export)
                        .disabled(exporting || exportRange == nil)
                    if let url = csvURL {
                        ShareLink(item: url) { Label("分享已准备的账单", systemImage: "square.and.arrow.up") }
                        if let exportDate { Text("生成于 \(exportDate.formatted(date: .abbreviated, time: .shortened))").font(.caption).foregroundStyle(PaperTheme.muted) }
                    }
                    InlineValidation(message: exportRange == nil ? "结束日期不能早于起始日期。" : exportError)
                } header: { Text("导出") } footer: {
                    Text("按账目日期筛选，包含首尾两天。分摊成本和实际收付分列显示。分享前请核对范围，文件包含备注和金额。")
                }
                Section("关于") {
                    LabeledContent("名称", value: "轻账记")
                    LabeledContent("版本", value: appVersion)
                    LabeledContent("有效账目", value: "\(transactions.count) 笔")
                }
            }.readableWidth().paperScreen().navigationTitle("设置").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button { dismiss() } label: { Label("完成", systemImage: "checkmark") } } }
                .sheet(isPresented: $showCategories) { CategoryManagerView() }
                .sheet(isPresented: $showSubscriptions) { SubscriptionsView() }
                .sheet(isPresented: $showPinned) { PinnedCategoryPicker() }
                .sheet(isPresented: $showTrash) { RecentlyDeletedView() }
                .onAppear {
                    guard !initializedExport else { return }
                    let calendar = Calendar.current
                    if let month = calendar.dateInterval(of: .month, for: session.month) {
                        exportStart = month.start
                        exportEnd = calendar.date(byAdding: .day, value: -1, to: month.end) ?? session.month
                    }
                    initializedExport = true
                }
                .onChange(of: exportStart) { _, _ in invalidateExport() }
                .onChange(of: exportEnd) { _, _ in invalidateExport() }
                .onChange(of: exportLedger) { _, _ in invalidateExport() }
                .onChange(of: exportType) { _, _ in invalidateExport() }
        }
    }
    private var appVersion: String {
        let info = Bundle.main.infoDictionary ?? [:]
        return "\(info["CFBundleShortVersionString"] as? String ?? "1.3")（\(info["CFBundleVersion"] as? String ?? "8")）"
    }
    private func export() {
        guard let exportRange else { return }
        exporting = true
        defer { exporting = false }
        exportError = nil
        csvURL = nil
        exportDate = nil

        do {
            let filtered = transactions.filter {
                (exportLedger == nil || $0.ledgerKey == exportLedger) && exportRange.contains(LedgerSnapshot.recognitionDate($0))
                && (exportType.transactionType == nil || $0.type == exportType.transactionType)
            }
            guard !filtered.isEmpty else {
                exportError = "当前筛选条件下暂无账目。"
                return
            }
            let date = Date.now
            let df = DateFormatter()
            df.locale = Locale(identifier: "en_US_POSIX")
            df.calendar = Calendar(identifier: .gregorian)
            df.dateFormat = "yyyy-MM-dd HH:mm"
            let choices = ledgerChoices
            let snapshot = LedgerSnapshot(records: filtered, subscriptions: subscriptions, now: date)
            var payments = Dictionary(grouping: snapshot.events, by: \.id)
            var rows = ["日期,类型,金额,大类,子类,账本,备注,分期,状态,平摊方式,原币,原币金额,人民币汇率,汇率时间,收付方式,实际收付日期,实际收付金额"]
            for record in filtered {
                let foreign = record.foreignAmount
                let allocation = record.isInstallment || record.isSubscription ? record.allocation.rawValue : ""
                let baseFields: [String] = [
                    df.string(from: LedgerSnapshot.recognitionDate(record)), record.type.rawValue, String(format: "%.2f", record.amount),
                    record.categoryName, record.subcategoryName,
                    choices.first { $0.id == record.ledgerKey }?.name ?? record.ledgerKey,
                    record.note, record.isInstallment ? "\(record.installmentIndex)/\(record.installmentCount)" : "",
                    record.paymentState(at: date), allocation
                ]
                let currencyFields = foreign.map {
                    [$0.quote.currency.rawValue, String($0.original), String($0.quote.rate), df.string(from: $0.quote.timestamp)]
                } ?? ["", "", "", ""]
                // Keep the original columns. Match actual installment dates with statistics. Cash is reported only on the payment row.
                let payment = payments[record.reviewID]?.popLast()
                let method = record.isSubscription ? "订阅" : record.isInstallment ? record.paymentLabel : payment?.method ?? ""
                let cashFields = [method, payment.map { df.string(from: $0.date) } ?? "",
                                  payment.map { String(format: "%.2f", abs($0.signed)) } ?? ""]
                rows.append((baseFields + currencyFields + cashFields).map(CSVExport.escape).joined(separator: ","))
            }
            let csv = "\u{FEFF}" + rows.joined(separator: "\n")
            df.dateFormat = "yyyy-MM-dd"
            let filename = "轻账记-\(df.string(from: exportStart))-至-\(df.string(from: exportEnd))-\(UUID().uuidString.prefix(8)).csv"
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(filename)
            try Data(csv.utf8).write(to: url, options: [.atomic, .completeFileProtection])
            csvURL = url
            exportDate = date
        } catch {
            exportError = "未能准备账单，请稍后重试。"
        }
    }
    private func invalidateExport() {
        guard initializedExport else { return }
        csvURL = nil
        exportDate = nil
        exportError = nil
    }
}

import SwiftUI

struct ReviewCard: View {
    @EnvironmentObject private var store: ReviewStore
    @State private var opened: ReviewJob?
    var body: some View {
        VStack(spacing: 0) {
            if let job = store.alerts.first {
                HStack(alignment: .top, spacing: 4) {
                    Button { opened = job } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "sparkles")
                                .font(.title2.weight(.medium))
                                .foregroundStyle(PaperTheme.amber)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 5) {
                                Text(job.answer?.title ?? "有一条新提醒")
                                    .font(.headline).lineLimit(2)
                                Text(store.alerts.count > 1 ? "查看 \(store.alerts.count) 条提醒" : job.label)
                                    .foregroundStyle(PaperTheme.muted).font(.caption).lineLimit(2)
                            }
                            Spacer(minLength: 0)
                        }.frame(minHeight: 44).contentShape(Rectangle())
                    }.accessibilityIdentifier("reviewAlert")
                    Button { store.edit(job.id) { $0.dismissed = true } } label: {
                        Image(systemName: "xmark")
                            .font(.footnote.weight(.semibold)).foregroundStyle(PaperTheme.muted)
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }.accessibilityLabel("关闭复盘提醒")
                }
                .buttonStyle(.plain).padding(.leading, 16).padding(.trailing, 4).padding(.vertical, 12)
                .background(PaperTheme.tone(PaperTheme.yellow), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
        }
        .sheet(item: $opened) { job in
            NavigationStack {
                ReviewDetail(id: job.id)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("完成") { opened = nil } }
                    }
            }
        }
    }
}

struct ReviewView: View {
    @EnvironmentObject private var store: ReviewStore
    @State private var filter = ReviewRange.month
    @State private var showSetup = false
    @State private var showCash = false
    @State private var showCustom = false

    private var insights: [ReviewJob] { store.visible.filter { !$0.isReport && $0.answer?.issue == true } }
    private var reports: [ReviewJob] { store.visible.filter { $0.isReport && $0.state == .done } }
    private var waiting: [ReviewJob] { store.visible.filter { $0.state != .done } }
    private var current: [ReviewJob] {
        let first = filter.start(at: store.ledger.now)
        return reports.filter { $0.to > first && $0.to <= ReviewRange.tomorrow(store.ledger.now) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    overview.ledgerPanel()
                    rules
                    discoveries
                    history
                }
                .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 36)
                .readableWidth(760)
            }
            .navigationTitle("复盘")
            .navigationBarTitleDisplayMode(.inline)
            .paperScreen()
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showSetup = true } label: { Image(systemName: "slider.horizontal.3") }
                        .accessibilityLabel("复盘设置").accessibilityIdentifier("reviewSettings")
                }
            }
            .refreshable { store.refresh() }
            .onAppear { store.syncIfNeeded() }
            .onChange(of: store.account) { old, _ in
                if old != nil { showCash = false; showCustom = false; showSetup = false }
            }
            .sheet(isPresented: $showSetup) { NavigationStack { ReviewSettings() }.id(store.account) }
            .sheet(isPresented: $showCash) { NavigationStack { ReviewCashForm() } }
            .sheet(isPresented: $showCustom) { NavigationStack { ReviewPeriodForm() } }
        }
    }

    private var overview: some View {
        let ledger = store.ledger
        let start = ReviewRange.month.start(at: ledger.now)
        let end = ReviewRange.tomorrow(ledger.now)
        let total = ledger.amounts(from: start, to: end, ledger: nil)
        let life = ledger.amounts(from: start, to: end, ledger: "life")
        let work = ledger.amounts(from: start, to: end, ledger: "work")
        let cash = store.archive.profile.cash(in: ledger)
        return VStack(alignment: .leading, spacing: 14) {
            sectionTitle("财务概览", icon: "sparkles", color: PaperTheme.blue)
            Button { showCash = true } label: {
                VStack(alignment: .leading, spacing: 5) {
                    AdaptiveRow {
                        Text("当前可动用现金").font(.subheadline).foregroundStyle(PaperTheme.muted)
                        AdaptiveSpacer()
                        Label(cash == nil ? "填写" : "校准", systemImage: "pencil")
                            .font(.subheadline.weight(.medium)).foregroundStyle(PaperTheme.accent)
                    }
                    Text(cash?.asCurrency ?? "—").font(.system(.largeTitle, design: .rounded, weight: .semibold))
                        .monospacedDigit().minimumScaleFactor(0.6).lineLimit(1)
                        .foregroundStyle(cash == nil ? PaperTheme.rule : PaperTheme.ink)
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(!store.canEdit).accessibilityIdentifier("calibrateCash")
            Divider()
            AdaptiveRow {
                metric("本月实际收入", total.income, mark: PaperTheme.green)
                metric("本月实际支出", total.outflow, mark: PaperTheme.red)
            }
            AdaptiveRow {
                metric("生活成本", life.cost, mark: PaperTheme.yellow)
                metric("事业净收支", work.net, mark: PaperTheme.blue)
            }
            Divider()
            DisclosureGroup("个人事业") {
                AdaptiveRow {
                    metric("实际收入", work.income, mark: PaperTheme.green)
                    metric("实际支出", work.outflow, mark: PaperTheme.red)
                }.padding(.vertical, 8)
            }.font(.subheadline).frame(minHeight: 44)
            if ledger.pending > 0 {
                LabeledContent("分期待付", value: ledger.pending.asCurrency)
                    .font(.subheadline).foregroundStyle(PaperTheme.amber)
            }
            if let expected = store.expectedIncome {
                let cal = ReviewRange.calendar
                let days = Double(cal.range(of: .day, in: .month, for: ledger.now)?.count ?? 30)
                let elapsed = Double(cal.component(.day, from: ledger.now))
                let forecast = max(expected, total.income) - total.outflow * days / elapsed
                DisclosureGroup {
                    LabeledContent("本月预期收入", value: expected.asCurrency)
                    Text("收入取本月已到账与每月预期收入的较高值。支出按本月日均实付推算整月。一次性大额付款可能放大估算。")
                        .font(.footnote).foregroundStyle(PaperTheme.muted).padding(.top, 6)
                } label: { LabeledContent("预计月底结余", value: forecast.asCurrency) }
                .font(.subheadline).frame(minHeight: 44)
            }
            if ledger.unknown.contains(where: { $0 >= start }) {
                Text("本月有分摊记录的付款方式待核对，实际收付暂未计入这些记录。可在明细中打开分期确认。")
                    .font(.footnote).foregroundStyle(PaperTheme.amber)
            }
            if !store.enabled || !store.approved {
                Button { showSetup = true } label: {
                    Text(store.enabled ? "配置本机分析" : "设置智能复盘").frame(maxWidth: .infinity)
                }.buttonStyle(PrimaryButtonStyle())
            }
            if let status = store.status {
                Text(status).font(.footnote).foregroundStyle(PaperTheme.muted)
            }
            if !waiting.isEmpty {
                NavigationLink { ReviewArchiveList(title: "分析任务", scope: .tasks) } label: {
                    HStack {
                        if store.busy { ProgressView().controlSize(.small) }
                        Text("分析任务").font(.subheadline)
                        Spacer()
                        let errors = waiting.filter(\.canRetry).count
                        Text(errors == 0 ? "\(waiting.count) 条未完成" : "\(errors) 条需处理")
                            .font(.footnote).foregroundStyle(errors == 0 ? PaperTheme.accent : PaperTheme.amber)
                        Image(systemName: "chevron.right").font(.caption)
                    }.frame(minHeight: 44)
                }
            }
        }
    }

    private func metric(_ heading: String, _ value: Double, mark: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Circle().fill(mark).frame(width: 7, height: 7).accessibilityHidden(true)
                Text(heading).font(.footnote).foregroundStyle(PaperTheme.muted)
            }
            Text(value.asCurrency)
                .font(.system(.title3, design: .rounded, weight: .semibold))
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func sectionTitle(_ title: String, icon: String, color: Color) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).font(.headline).foregroundStyle(color).accessibilityHidden(true)
            Text(title).font(.title3.bold()).accessibilityAddTraits(.isHeader)
        }
    }

    private var rules: some View {
        VStack(alignment: .leading, spacing: 10) {
            AdaptiveRow {
                sectionTitle("原则执行情况", icon: "checkmark.seal.fill", color: PaperTheme.green)
                AdaptiveSpacer()
                NavigationLink("管理") { ReviewRuleList() }.font(.subheadline)
                    .accessibilityLabel("管理原则").frame(minHeight: 44)
            }
            if store.archive.principles.isEmpty {
                NavigationLink { ReviewRuleList() } label: {
                    Label("写下第一条消费原则", systemImage: "plus.circle").frame(minHeight: 44)
                }.disabled(!store.canEdit)
            }
            ForEach(store.archive.active.filter { !$0.preference }) { rule in
                let entries = store.visible.filter { !$0.isReport && $0.answer?.evaluations[rule.text] != nil }
                let issues = entries.filter { $0.answer?.evaluations[rule.text] == "需关注" }.count
                let matches = entries.filter { $0.answer?.evaluations[rule.text] == "符合" }.count
                NavigationLink { ReviewArchiveList(title: rule.text, scope: .rule(rule.text)) } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 7) {
                            Text(rule.text).font(.callout).lineSpacing(3)
                            Text("需关注 \(issues) · 符合 \(matches) · 依据不足 \(entries.count - issues - matches)")
                                .font(.caption).foregroundStyle(PaperTheme.muted).monospacedDigit()
                        }.multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }.frame(minHeight: 44).padding(.vertical, 6).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
    }

    private var discoveries: some View {
        VStack(alignment: .leading, spacing: 10) {
            Divider()
            AdaptiveRow {
                sectionTitle("洞察内容", icon: "lightbulb.fill", color: PaperTheme.amber)
                AdaptiveSpacer()
                NavigationLink("查看全部") { ReviewArchiveList(title: "洞察内容", scope: .insights) }
                    .font(.subheadline).frame(minHeight: 44)
            }
            if insights.isEmpty { Text("暂无需要关注的提醒").font(.subheadline).foregroundStyle(PaperTheme.muted) }
            ForEach(insights.prefix(3)) { job in ReviewLink(job: job) }
            ForEach(store.visible.filter { $0.answer?.proposedPrinciple?.isEmpty == false && !$0.proposalHandled }.prefix(3)) { job in
                NavigationLink { ReviewDetail(id: job.id) } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("待确认的原则").font(.caption.weight(.medium)).foregroundStyle(PaperTheme.amber)
                        Text(job.answer?.proposedPrinciple ?? "").multilineTextAlignment(.leading)
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
    }

    private var history: some View {
        VStack(alignment: .leading, spacing: 12) {
            Divider()
            AdaptiveRow {
                sectionTitle("历史复盘", icon: "clock.arrow.circlepath", color: PaperTheme.accent)
                AdaptiveSpacer()
                Button("自定义复盘") { showCustom = true }.font(.subheadline).frame(minHeight: 44)
                    .disabled(!store.enabled)
            }
            Picker("报告范围", selection: $filter) {
                ForEach(ReviewRange.allCases, id: \.self) { range in Text(range.rawValue).tag(range) }
            }.pickerStyle(.segmented)
            if current.isEmpty {
                Text("所选期间暂无报告").font(.subheadline).foregroundStyle(PaperTheme.muted)
                if let recent = reports.first {
                    Text("最近完成").font(.caption).foregroundStyle(PaperTheme.muted)
                    ReviewLink(job: recent)
                }
            } else {
                ForEach(current) { job in ReviewLink(job: job) }
            }
            NavigationLink { ReviewArchiveList(title: "全部报告", scope: .reports) } label: {
                HStack { Text("全部报告"); Spacer(); Text("\(reports.count)"); Image(systemName: "chevron.right") }
                    .font(.subheadline).frame(minHeight: 44)
            }
        }
    }
}

private struct ReviewLink: View {
    let job: ReviewJob
    var body: some View {
        NavigationLink { ReviewDetail(id: job.id) } label: {
            HStack {
                VStack(alignment: .leading, spacing: 5) {
                    Text(job.isReport ? "\(job.kind.rawValue) · \(job.period)" : job.label)
                        .font(.caption).foregroundStyle(PaperTheme.muted)
                    Text(job.answer?.title ?? (job.canRetry ? "待处理" : job.state == .sending ? "正在分析" : "等待分析"))
                        .font(.body.weight(.medium)).lineLimit(2)
                    if let feedback = job.feedback { Text(feedback.rawValue).font(.caption).foregroundStyle(PaperTheme.accent) }
                }.multilineTextAlignment(.leading)
                Spacer()
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary).accessibilityHidden(true)
            }.padding(.vertical, 7).frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

private struct ReviewArchiveList: View {
    enum Scope { case reports, insights, tasks, rule(String) }
    let title: String
    let scope: Scope
    @EnvironmentObject private var store: ReviewStore
    var body: some View {
        let jobs = store.visible.filter { item in
            switch scope {
            case .reports: item.isReport && item.state == .done
            case .insights: (!item.isReport && item.answer?.issue == true) || item.answer?.proposedPrinciple?.isEmpty == false
            case .tasks: item.state != .done
            case .rule(let rule): !item.isReport && item.answer?.evaluations[rule] != nil
            }
        }
        PaperList {
            ForEach(jobs) { job in
                VStack(alignment: .leading) {
                    if case .rule(let text) = scope { ReviewEvaluation(value: job.answer?.evaluations[text] ?? "") }
                    ReviewLink(job: job)
                }
            }
        }
        .overlay { if jobs.isEmpty { ContentUnavailableView("暂无记录", systemImage: "tray") } }
        .navigationTitle(title).navigationBarTitleDisplayMode(.inline).paperScreen()
    }
}

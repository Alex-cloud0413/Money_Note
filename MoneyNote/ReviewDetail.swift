import SwiftUI

struct ReviewEvaluation: View {
    let value: String

    var body: some View {
        Text(value)
            .font(.subheadline.weight(.medium))
            .foregroundStyle(value == "符合" ? PaperTheme.income :
                             value == "需关注" ? PaperTheme.amber : PaperTheme.ink)
    }
}

struct ReviewDetail: View {
    let id: String
    @EnvironmentObject private var store: ReviewStore
    @State private var preference = false
    @State private var reasonable = false
    @State private var reason = ""
    @State private var proposal = false
    @State private var resubmit = false

    var body: some View {
        Group {
            if let job = store.visible.first(where: { $0.id == id }) {
                PaperList {
                    Section {
                        HStack(spacing: 8) {
                            Image(systemName: job.isReport ? "doc.text" : "sparkles")
                                .foregroundStyle(PaperTheme.accent).accessibilityHidden(true)
                            Text(job.isReport ? job.period : job.label)
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                        if let event = store.ledger.events.first(where: { $0.id == job.eventID }) {
                            LabeledContent(event.ledger == "work" ? "个人事业" : event.ledger == "life" ? "生活" : "未归类",
                                           value: event.method)
                            if !event.note.isEmpty { Text(event.note).font(.subheadline) }
                        }
                        if let result = job.answer {
                            VStack(alignment: .leading, spacing: 12) {
                                Text(result.title).font(.title2.bold())
                                Text(result.detail).lineSpacing(5).textSelection(.enabled)
                            }.padding(.vertical, 4)
                            if !result.suggestion.isEmpty {
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Image(systemName: "lightbulb.fill").foregroundStyle(PaperTheme.amber)
                                        .accessibilityHidden(true)
                                    Text(result.suggestion).font(.body.weight(.medium))
                                        .lineSpacing(4).textSelection(.enabled)
                                }.padding(.vertical, 3)
                            }
                        } else {
                            Text(job.error ?? (job.canRetry ? "结果待确认，请先核对服务商用量。" : job.state == .sending ? "正在分析" : "等待分析"))
                        }
                    }
                    if let result = job.answer, !result.evaluations.isEmpty {
                        Section("原则执行情况") {
                            ForEach(result.evaluations.keys.sorted(), id: \.self) { rule in
                                LabeledContent(rule) {
                                    ReviewEvaluation(value: result.evaluations[rule] ?? "")
                                        .fixedSize(horizontal: true, vertical: false)
                                }
                            }
                        }
                    }
                    if let suggestion = job.answer?.proposedPrinciple, !suggestion.isEmpty, !job.proposalHandled {
                        Section("待确认的原则") {
                            Text(suggestion)
                            Button("确认并加入原则") { proposal = true }.accessibilityIdentifier("confirmProposal")
                            Button("不采纳") { store.edit(id) { $0.proposalHandled = true } }
                        }
                    }
                    if !job.isReport && job.answer?.issue == true {
                        Section("这条提醒对你有用吗？") {
                            ForEach(ReviewFeedback.allCases, id: \.self) { item in
                                Button {
                                    switch item {
                                    case .accept: feedback(item, "")
                                    case .reasonable: reason = job.feedback == item ? job.reason : ""; reasonable = true
                                    case .remember: preference = true
                                    }
                                } label: {
                                    HStack {
                                        Text(item.rawValue)
                                        Spacer()
                                        if job.feedback == item {
                                            Image(systemName: "checkmark.circle.fill").foregroundStyle(PaperTheme.income)
                                                .accessibilityHidden(true)
                                        }
                                    }
                                }.accessibilityAddTraits(job.feedback == item ? .isSelected : [])
                            }
                            if !job.reason.isEmpty { Text(job.reason).font(.footnote).foregroundStyle(.secondary) }
                        }
                    }
                    if job.isReport && job.answer != nil {
                        Section {
                            if !job.fingerprint.isEmpty && job.fingerprint != store.ledger.fingerprint(job.from, job.to) {
                                Text("报告生成后，期间内的账目有更新。").font(.footnote).foregroundStyle(PaperTheme.amber)
                            }
                            Button("重新生成并保留原报告") { resubmit = true }.disabled(!store.enabled)
                        } footer: { Text("按生成时的个人原则回看。") }
                    } else if store.needsCurrentLedger(job) {
                        Section {
                            Button("按本机现有流水重新请求") { resubmit = true }.disabled(!store.enabled)
                        } footer: { Text("账目仍在同步或已修改。请等同步完成，或确认以当前账目生成。") }
                    } else if job.canRetry {
                        Button("重新请求") { resubmit = true }.disabled(!store.enabled)
                    }
                    if !job.isReport && store.alerts.contains(where: { $0.id != job.id }) {
                        Section("其他提醒") {
                            ForEach(store.alerts.filter { $0.id != job.id }) { other in
                                NavigationLink(other.answer?.title ?? other.label) { ReviewDetail(id: other.id) }
                            }
                        }
                    }
                }
                .navigationTitle(job.kind.rawValue).navigationBarTitleDisplayMode(.inline)
                .sheet(isPresented: $proposal) {
                    ReviewTextForm(title: "确认新原则", text: job.answer?.proposedPrinciple ?? "") { value in
                        store.saveRule(ReviewRule(text: value))
                        store.edit(id) { $0.proposalHandled = true }
                    }
                }
                .alert("本次合理", isPresented: $reasonable) {
                    TextField("原因（选填）", text: $reason)
                    Button("取消", role: .cancel) {}
                    Button("确认") { feedback(.reasonable, reason) }
                } message: { Text("只解释这一笔，不影响下一次提醒。") }
                .sheet(isPresented: $preference) {
                    ReviewTextForm(title: "记住这个偏好", text: job.feedback == .remember ? job.reason : "") { text in
                        store.saveRule(ReviewRule(text: text, preference: true))
                        feedback(.remember, text)
                    }
                }
                .alert("再次发起模型请求？", isPresented: $resubmit) {
                    Button("取消", role: .cancel) {}
                    Button("确认请求") { store.retryJob(id) }
                } message: { Text("上次请求可能已计费，再次请求可能产生额外费用。") }
            } else {
                ContentUnavailableView("原账目已更新", systemImage: "arrow.clockwise")
            }
        }.paperScreen()
    }

    private func feedback(_ action: ReviewFeedback, _ explanation: String) {
        store.edit(id) { job in
            job.feedback = action
            job.reason = explanation
            job.dismissed = true
        }
    }
}

#if DEBUG
extension ReviewStore {
    func loadFixture() {
        guard let event = ledger.events.first else { return }
        var job = ReviewJob.entry(event)
        job.state = .done
        job.answer = ReviewAnswer(issue: true, title: "测试消费提醒", detail: "同类支出需要关注。",
                                  suggestion: "复核续费项目。", proposedPrinciple: "每月检查续费项目。", evaluations: [:])
        seedFixture(job)
    }
}
#endif

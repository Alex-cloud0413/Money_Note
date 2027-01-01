import SwiftUI

/// Keys are never read back into editable fields. Switching the destination clears
/// unsaved input so a pasted key cannot accidentally follow a new provider.
private struct ReviewModelDraft: Equatable {
    var endpoint = ReviewEndpoint()
    var key = ""

    func resolve(replacing old: ReviewCredential?) throws -> ReviewCredential {
        try ReviewCredential(endpoint, key: key, replacing: old)
    }
}

struct ReviewModelSettings: View {
    @Environment(\.dismiss) private var dismiss
    @State private var daily = ReviewModelDraft()
    @State private var monthly = ReviewModelDraft()
    @State private var separate = false
    @State private var savedDaily: ReviewEndpoint?
    @State private var savedMonthly: ReviewEndpoint?
    @State private var loaded = false
    @State private var errorMessage: String?
    @State private var confirmingRemoval = false
    @State private var testing = false

    var body: some View {
        PaperForm {
            Section {
                ReviewModelFields(draft: $daily, saved: savedDaily, busy: $testing, deep: false)
            } header: {
                Text("日常分析 · 单笔和周报")
            } footer: {
                Text("测试只发一条无账单的请求，可能按用量收费。")
            }
            Section {
                Toggle("单独选择模型", isOn: $separate)
                    .accessibilityIdentifier("separateMonthlyModel")
                    .onChange(of: separate) { _, enabled in
                        if enabled, savedMonthly == nil { monthly = ReviewModelDraft(endpoint: daily.endpoint) }
                        if !enabled { monthly.key = "" }
                    }
                if separate {
                    ReviewModelFields(draft: $monthly, saved: savedMonthly, busy: $testing, deep: true,
                                      daily: daily, savedDaily: savedDaily)
                }
            } header: {
                Text("月度深度复盘 · 月报和自定义复盘")
            } footer: {
                Text(separate ? "可为深度复盘选择不同的服务商和模型。" : "沿用日常分析的服务商、模型和密钥。")
            }
            Section {
                Label("API Key 仅保存在本机钥匙串", systemImage: "lock")
                Text("开启复盘后，本机将直接向所选服务商发送相关账目、收支汇总、个人原则、偏好和财务资料。每次请求可能产生费用。")
                    .font(.footnote).foregroundStyle(.secondary)
                if savedDaily != nil {
                    Button("删除本机模型配置", role: .destructive) { confirmingRemoval = true }
                }
            }
        }
        .paperScreen()
        .navigationTitle("模型设置")
        .navigationBarTitleDisplayMode(.inline)
        .disabled(testing)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("保存") { save() }
                    .disabled(!loaded || testing)
                    .accessibilityIdentifier("saveReviewModels")
            }
        }
        .onAppear { if !loaded { load() } }
        .alert("模型设置", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("好", role: .cancel) {}
        } message: { Text(errorMessage ?? "") }
        .confirmationDialog("删除本机模型配置和密钥？", isPresented: $confirmingRemoval, titleVisibility: .visible) {
            Button("删除本机配置", role: .destructive) {
                do {
                    try ReviewClient.save(nil)
                    dismiss()
                } catch { errorMessage = error.localizedDescription }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("本机将停止发起新请求。历史复盘和其他设备的配置会保留。")
        }
    }

    private func load() {
        do {
            if let config = try ReviewClient.configuration() {
                savedDaily = config.daily.endpoint
                savedMonthly = config.monthly?.endpoint
                daily.endpoint = config.daily.endpoint
                monthly.endpoint = config.credential(deep: true).endpoint
                separate = config.monthly != nil
            }
            loaded = true
        } catch { errorMessage = error.localizedDescription }
    }

    private func save() {
        do {
            let saved = try ReviewClient.configuration()
            let main = try daily.resolve(replacing: saved?.daily)
            let second = try separate ? monthly.resolve(replacing: saved?.monthly ?? main) : nil
            try ReviewClient.save(ReviewConfiguration(daily: main, monthly: second))
            daily.key = ""
            monthly.key = ""
            dismiss()
        } catch { errorMessage = error.localizedDescription }
    }
}

private struct ReviewModelFields: View {
    @Binding var draft: ReviewModelDraft
    let saved: ReviewEndpoint?
    @Binding var busy: Bool
    let deep: Bool
    var daily: ReviewModelDraft?
    var savedDaily: ReviewEndpoint?
    @State private var result: String?
    @State private var testingHere = false

    private var provider: Binding<ReviewProvider> {
        Binding(get: { draft.endpoint.provider }, set: { selected in
            guard selected != draft.endpoint.provider else { return }
            draft = ReviewModelDraft(endpoint: ReviewEndpoint(selected))
        })
    }

    private var keyHint: String {
        if let saved, draft.endpoint.matches(saved) { return "已保存，留空保留" }
        if saved == nil, let daily, draft.endpoint.matches(daily.endpoint) { return "留空沿用日常密钥" }
        return "输入 API Key"
    }

    var body: some View {
        Picker("服务商", selection: provider) {
            ForEach(ReviewProvider.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
        .accessibilityIdentifier(deep ? "monthlyReviewProvider" : "dailyReviewProvider")
        if draft.endpoint.provider == .custom {
            TextField("服务地址", text: $draft.endpoint.customURL, prompt: Text("https://example.com/v1"))
                .reviewTextInput().keyboardType(.URL)
                .onChange(of: draft.endpoint.customURL) { _, _ in draft.key = "" }
        }
        LabeledContent("模型") {
            TextField("模型名称或接入点 ID", text: $draft.endpoint.model)
                .reviewTextInput().multilineTextAlignment(.trailing)
        }
        LabeledContent("API Key") {
            SecureField(keyHint, text: $draft.key)
                .reviewTextInput().multilineTextAlignment(.trailing)
                .accessibilityIdentifier(deep ? "monthlyReviewKey" : "dailyReviewKey")
        }
        Button {
            busy = true
            testingHere = true
            result = nil
            Task {
                defer { busy = false; testingHere = false }
                do {
                    let config = try ReviewClient.configuration()
                    var old = deep ? config?.monthly : config?.daily
                    if old == nil, let daily, draft.key.isEmpty, draft.endpoint.matches(daily.endpoint) {
                        old = try daily.resolve(replacing: config?.daily)
                    }
                    try await ReviewClient.test(draft.resolve(replacing: old))
                    result = "连接成功"
                } catch { result = error.localizedDescription }
            }
        } label: {
            HStack {
                Text("测试连接")
                Spacer()
                if testingHere { ProgressView() }
            }
        }
        .onChange(of: draft) { _, _ in result = nil }
        .onChange(of: daily) { _, _ in result = nil }
        if let result { Text(result).font(.footnote).foregroundStyle(.secondary) }
        if let host = try? draft.endpoint.url().host() {
            Text("接收方  \(host)").font(.caption).foregroundStyle(.secondary)
        }
    }
}

private extension View {
    func reviewTextInput() -> some View {
        textInputAutocapitalization(.never).autocorrectionDisabled()
    }
}

import SwiftUI
import SwiftData
import CloudKit
import Combine
import UserNotifications
import BackgroundTasks
import UIKit

@MainActor
final class ReviewStore: ObservableObject {
    static let refreshID = "com.gaoyiming.MoneyNote.review"
    @Published private(set) var archive = ReviewArchive()
    @Published private(set) var ledger = LedgerSnapshot(records: [], subscriptions: [])
    @Published private(set) var visible: [ReviewJob] = []
    @Published private(set) var status: String?
    @Published private(set) var account: String?
    @Published private(set) var busy = false
    @Published var notify = UserDefaults.standard.bool(forKey: "review.notify")
    @Published var setupAfterEnable = false
    private var cloud: ReviewCloud?
    private var context: ModelContext?
    private var pendingRefresh = false
    private var debounce: Task<Void, Never>?
    private var worker: Task<Void, Never>?
    private var retry: Task<Void, Never>?
    private var retryDelay = 8
    private var lastAttempt: Date = .distantPast
    private var backgroundID: UIBackgroundTaskIdentifier = .invalid
    private var localCorrupt = false
    private var ledgerReady = false
    private var session = UUID()
    private var preview: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains("--preview-data")
        #else
        return false
        #endif
    }
    var enabled: Bool { archive.profile.enabledAt != nil }
    var expectedIncome: Double? { archive.profile.expectedIncome(at: ledger.now, ledger: ledger) }
    var alerts: [ReviewJob] { visible.filter { !$0.isReport && $0.answer?.issue == true && !$0.dismissed } }
    var missing: [ReviewJob] {
        guard let first = ledger.earliest else { return [] }
        return archive.missing(since: first, now: ledger.now)
    }
    private var consentKey: String { "review.approved." + (account ?? "") }
    private var destination: String {
        [false, true].compactMap { ReviewClient.destination(deep: $0) }.joined(separator: "\n")
    }
    var approved: Bool {
        guard let activation = archive.profile.enabledAt, !destination.isEmpty else { return false }
        return UserDefaults.standard.string(forKey: consentKey) == reviewDigest(destination + String(activation.timeIntervalSince1970))
    }
    var canEdit: Bool { account != nil && !localCorrupt }
    private var url: URL? {
        account.map { URL.applicationSupportDirectory.appending(path: "PersonalReview-\($0).json") }
    }

    func attach(_ context: ModelContext) {
        self.context = context
        if preview {
            account = "preview"
            readLedger()
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("--review-fixture"), archive.jobs.isEmpty {
                loadFixture()
            }
            #endif
            return
        }
        if cloud == nil { cloud = ReviewCloud() }
        refresh()
    }

    func accountChanged() {
        session = UUID()
        endBackgroundTime()
        worker?.cancel()
        retry?.cancel()
        worker = nil
        account = nil
        archive = ReviewArchive()
        visible = []
        localCorrupt = false
        busy = false
        if let context { cloud = nil; attach(context) }
    }

    private func readLedger() {
        guard let context else { return }
        do {
            ledger = try LedgerSnapshot(records: context.fetch(FetchDescriptor<TxRecord>()),
                                        subscriptions: context.fetch(FetchDescriptor<SubscriptionModel>()))
            ledgerReady = true
            if enabled {
                let count = archive.jobs.count
                archive.enqueue(ledger)
                if count != archive.jobs.count { persist() }
            }
            rebuild()
        } catch {
            ledgerReady = false
            status = "暂时无法读取流水，稍后会重试。"
            retryLater()
        }
    }

    private func rebuild() {
        visible = archive.jobs.isEmpty ? [] : archive.relevant(ledger)
    }

    @discardableResult
    private func persist() -> Bool {
        guard !preview else { return true }
        guard let url, !localCorrupt else { return false }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(archive).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            return true
        } catch {
            status = "复盘未能写入本机，请检查剩余空间。"
            return false
        }
    }

    func refresh() {
        debounce?.cancel()
        debounce = Task {
            try? await Task.sleep(for: .milliseconds(240))
            guard !Task.isCancelled else { return }
            readLedger()
            if !preview { start() }
        }
    }

    func syncIfNeeded() {
        if Date.now.timeIntervalSince(lastAttempt) > 5 { refresh() }
    }

    private func changed() {
        rebuild()
        guard persist() else { return }
        start()
    }

    func updateProfile(_ profile: ReviewProfile) {
        guard canEdit else { return }
        var value = archive.profile
        if value.expected != profile.expected || value.goal != profile.goal {
            value.expected = profile.expected
            value.goal = profile.goal
            value.changed = .now
        }
        if value.calibratedAt != profile.calibratedAt || value.calibration != profile.calibration {
            value.calibratedAt = profile.calibratedAt
            value.calibration = profile.calibration
            value.balanceChanged = .now
        }
        archive.profile = value
        changed()
    }

    func enable() {
        guard canEdit, !destination.isEmpty, expectedIncome != nil, !archive.profile.goal.isEmpty else { return }
        let date = archive.profile.enabledAt ?? Date.now
        if archive.profile.enabledAt == nil {
            archive.profile.enabledAt = date
            archive.profile.authorizationChanged = .now
        }
        if archive.profile.scheduleFrom == nil {
            archive.profile.scheduleFrom = date
            setupAfterEnable = !missing.isEmpty
        }
        UserDefaults.standard.set(reviewDigest(destination + String(date.timeIntervalSince1970)), forKey: consentKey)
        changed()
        schedule()
    }

    func disable() {
        archive.profile.enabledAt = nil
        archive.profile.authorizationChanged = .now
        UserDefaults.standard.removeObject(forKey: consentKey)
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.refreshID)
        changed()
    }

    func saveRule(_ input: ReviewRule) {
        var rule = input
        rule.text = rule.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard canEdit, !rule.text.isEmpty else { return }
        if rule.deleted { rule.text = "" }
        rule.changed = .now
        archive.rules[rule.id] = rule
        changed()
    }

    func saveIncomeMonth(_ key: String, plan: MonthlyIncomePlan) {
        guard canEdit else { return }
        var updated = plan
        updated.changed = .now
        if archive.profile.incomeMonths == nil { archive.profile.incomeMonths = [:] }
        archive.profile.incomeMonths?[key] = updated
        changed()
    }

    func edit(_ id: String, _ action: (inout ReviewJob) -> Void) {
        guard var job = archive.jobs[id] else { return }
        action(&job)
        job.changed = .now
        archive.jobs[id] = job
        changed()
    }

    func custom(from: Date, through: Date) {
        let start = ReviewRange.calendar.startOfDay(for: from)
        let end = ReviewRange.tomorrow(min(through, .now))
        guard enabled, start < end else { return }
        var report = ReviewJob.report(.custom, from: start, to: end)
        report.fingerprint = ledger.fingerprint(start, end)
        archive.jobs[report.id] = report
        changed()
    }

    func backfill() {
        guard enabled else { return }
        let batch = UUID().uuidString
        for var item in missing {
            item.batch = batch
            item.fingerprint = ledger.fingerprint(item.from, item.to)
            archive.jobs[item.id] = item
        }
        setupAfterEnable = false
        changed()
    }

    func needsCurrentLedger(_ job: ReviewJob) -> Bool {
        job.isReport && job.state == .queued && job.fingerprint != ledger.fingerprint(job.from, job.to)
    }

    func retryJob(_ id: String) {
        guard enabled, let item = archive.jobs[id], item.canRetry || needsCurrentLedger(item) || (item.isReport && item.state == .done) else { return }
        if item.isReport && item.state == .done {
            var new = ReviewJob.report(.custom, from: item.from, to: item.to)
            new.kind = item.kind
            new.fingerprint = ledger.fingerprint(item.from, item.to)
            archive.jobs[new.id] = new
            changed()
        } else {
            edit(id) { job in
                if job.isReport { job.fingerprint = ledger.fingerprint(job.from, job.to) }
                job.state = .queued
                job.error = nil
                job.requestID = nil
                job.attempt += 1
            }
        }
    }

    func setNotifications(_ flag: Bool) async {
        notify = flag && !preview
        if notify {
            notify = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) == true
            if !notify { status = "请在系统设置中允许轻账记发送通知。" }
        }
        UserDefaults.standard.set(notify, forKey: "review.notify")
    }

    private func notifyResult(_ job: ReviewJob) {
        guard notify, UIApplication.shared.applicationState != .active,
              job.isReport || job.answer?.issue == true else { return }
        if let batch = job.batch,
           archive.jobs.values.contains(where: { $0.batch == batch && $0.state != .done }) { return }
        let content = UNMutableNotificationContent()
        content.title = "轻账记"
        content.body = job.batch != nil ? "历史复盘已补齐" : job.isReport ? "复盘已生成" : "有一条新提醒"
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(
            identifier: job.batch ?? job.id, content: content, trigger: nil)) { _ in }
    }

    private func start() {
        guard !preview, !localCorrupt, ledgerReady, let cloud else { return }
        pendingRefresh = true
        if worker != nil { return }
        busy = true
        let original = session
        worker = Task {
            defer {
                if session == original {
                    worker = nil
                    busy = false
                    endBackgroundTime()
                }
            }
            while pendingRefresh && !Task.isCancelled {
                pendingRefresh = false
                do {
                    lastAttempt = .now
                    let name = try await cloud.identity()
                    guard session == original else { return }
                    if account != nil && account != name { accountChanged(); return }
                    if account == nil {
                        account = name
                        if let url, FileManager.default.fileExists(atPath: url.path) {
                            do { archive = try JSONDecoder().decode(ReviewArchive.self, from: Data(contentsOf: url)) }
                            catch {
                                localCorrupt = true
                                status = "本机复盘文件无法读取，已保留原文件并暂停分析。"
                                return
                            }
                        }
                    }
                    rebuild()
                    let remote = try await cloud.read(create: archive != ReviewArchive())
                    guard session == original else { return }
                    archive.merge(remote)
                    if enabled { archive.enqueue(ledger) }
                    rebuild()
                    if archive != ReviewArchive() {
                        guard persist() else { return }
                        try await cloud.upload(archive)
                    }
                    guard session == original else { return }
                    status = nil
                    retryDelay = 8
                    retry?.cancel()
                    if enabled && approved && ledgerReady { try await runNext(cloud, session: original) }
                } catch {
                    guard session == original else { return }
                    status = account == nil ? "等待连接个人 iCloud，记账不受影响。" : "等待 iCloud 同步，稍后自动继续。"
                    if let error = error as? CKError, error.code == .serverRecordChanged { pendingRefresh = true }
                    else { retryLater(); return }
                }
            }
        }
    }

    private func retryLater() {
        retry?.cancel()
        let delay = retryDelay
        retryDelay = min(300, delay * 2)
        retry = Task {
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            refresh()
        }
    }

    private func runNext(_ cloud: ReviewCloud, session original: UUID) async throws {
        let ordered = visible.filter { $0.state == .queued }.sorted {
            if $0.isReport != $1.isReport { return !$0.isReport }
            if ($0.batch == nil) != ($1.batch == nil) { return $0.batch == nil }
            return $0.to > $1.to
        }
        guard !ordered.isEmpty, ledger.earliest != nil else { return }
        let daily = ReviewClient.hasKey(deep: false)
        let deep = ReviewClient.hasKey(deep: true)
        guard let job = ordered.first(where: { item in
            guard item.kind.deep ? deep : daily else { return false }
            return !item.isReport || item.fingerprint == ledger.fingerprint(item.from, item.to)
        }) else {
            status = "正在等候完整的账目或可用的模型配置。"
            return
        }
        let principles = Set(archive.principles)
        let prompt = try archive.prompt(for: job, ledger: ledger)
        guard var sending = try await cloud.claim(job), session == original else { return }
        guard enabled && approved && ledgerReady && visible.contains(where: { $0.id == job.id }) && !Task.isCancelled else {
            sending.state = .queued
            sending.attempt += 1
            sending.changed = .now
            archive.jobs[job.id] = sending
            changed()
            try await cloud.upload(archive)
            return
        }
        archive.jobs[job.id] = sending
        rebuild()
        guard persist() else {
            sending.state = .queued
            sending.attempt += 1
            sending.changed = .now
            archive.jobs[job.id] = sending
            try await cloud.upload(archive)
            return
        }
        extendBackgroundTime()
        var pause = false
        do {
            var result = try await ReviewClient.analyze(prompt: prompt, deep: job.kind.deep)
            result.evaluations = result.evaluations.filter { principles.contains($0.key) }
            for principle in principles where result.evaluations[principle] == nil {
                result.evaluations[principle] = "依据不足"
            }
            sending.answer = result
            sending.state = .done
        } catch {
            let reason = error as? ReviewClientError ?? .unknown
            if reason == .offline || reason == .connection || reason == .missingKey {
                sending.state = .queued
                sending.attempt += 1
                pause = true
            } else {
                sending.state = reason.uncertain ? .uncertain : .failed
                pause = true
            }
            sending.error = reason.localizedDescription
        }
        guard session == original, archive.jobs[job.id]?.requestID == sending.requestID else { return }
        sending.changed = .now
        archive.jobs[job.id] = sending
        rebuild()
        guard persist() else { return }
        if sending.state == .done && visible.contains(where: { $0.id == job.id }) { notifyResult(sending) }
        try await cloud.upload(archive)
        if pause { status = sending.error; if sending.state == .queued { retryLater() } }
        else { pendingRefresh = true }
    }

    func schedule() {
        guard !preview, enabled else { return }
        let request = BGAppRefreshTaskRequest(identifier: Self.refreshID)
        let pending = visible.contains { $0.state == .queued }
        request.earliestBeginDate = pending ? .now.addingTimeInterval(900) : ReviewRange.tomorrow(.now)
        try? BGTaskScheduler.shared.submit(request)
    }

    func backgroundRefresh(_ context: ModelContext) async {
        if self.context == nil { self.context = context; cloud = ReviewCloud() }
        try? SubscriptionEngine.sync(context)
        readLedger()
        start()
        schedule()
        let operation = worker
        await withTaskCancellationHandler {
            await operation?.value
        } onCancel: {
            operation?.cancel()
        }
        schedule()
    }

    func extendBackgroundTime() {
        guard worker != nil, enabled, backgroundID == .invalid else { return }
        backgroundID = UIApplication.shared.beginBackgroundTask(withName: "完成复盘") { [weak self] in
            self?.worker?.cancel()
            self?.endBackgroundTime()
        }
    }
    private func endBackgroundTime() {
        guard backgroundID != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundID)
        backgroundID = .invalid
    }

    #if DEBUG
    func seedFixture(_ job: ReviewJob) {
        guard preview else { return }
        archive.jobs[job.id] = job
        rebuild()
    }
    #endif
}

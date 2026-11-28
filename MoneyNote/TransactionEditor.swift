import SwiftUI
import SwiftData

private struct EntryDraft: Codable {
    var amount: String
    var type: String
    var parent: String
    var child: String
    var ledger: String
    var note: String
    var date: Date
    var installment: Bool
    var periods: Int
    var currency: EntryCurrency?
    var allocation: String?
}

private enum EntryStep: Int, CaseIterable {
    case amount
    case category
    case details

    var title: String {
        switch self {
        case .amount: return "金额"
        case .category: return "分类"
        case .details: return "详情"
        }
    }
}

struct TransactionEditor: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var session: AppSession
    @Query(sort: \CategoryModel.sortOrder) private var categories: [CategoryModel]
    @Query private var ledgers: [LedgerModel]
    @Query private var installments: [TxRecord]
    @AppStorage("selectedLedger") private var currentLedger = LedgerChoice.legacyKey
    @AppStorage("transactionDraft") private var draftRaw = ""

    var editing: TxRecord? = nil
    var initialDate: Date? = nil

    init(editing: TxRecord? = nil, initialDate: Date? = nil) {
        self.editing = editing
        self.initialDate = initialDate
        let groupID = editing?.installmentGroupID ?? UUID()
        _installments = Query(filter: #Predicate<TxRecord> { $0.installmentGroupID == groupID })
    }

    @State private var step: EntryStep = .amount
    @State private var direction = 1
    @State private var ledgerKey = LedgerChoice.legacyKey
    @State private var type: TransactionType = .expense
    @State private var amountText = ""
    @State private var selectedParent: CategoryModel?
    @State private var selectedChild: CategoryModel?
    @State private var legacyChild = ""
    @State private var childChoiceMade = false
    @State private var note = ""
    @State private var date = Date.now
    @State private var isInstallment = false
    @State private var periods = 3
    @State private var allocation: AllocationUnit = .month
    @State private var currency: EntryCurrency = .CNY
    @StateObject private var fx = FXLookup()
    @State private var didSetup = false
    @State private var baseline = ""
    @State private var confirmDiscard = false
    @State private var confirmDelete = false
    @State private var showingInstallments = false
    @State private var saveError: String?
    @State private var restoredDraft = false
    @State private var clearOnNextInput = false
    @State private var managingCategories = false
    @State private var choosingChild = false
    @FocusState private var noteFocused: Bool
    @GestureState private var backSwipeOffset: CGFloat = 0

    private var keepsLegacyCategory: Bool {
        editing != nil && selectedParent == nil && editing?.type == type
    }
    private var activeChildren: [CategoryModel] {
        selectedParent?.sortedChildren.filter { !$0.isArchived || $0 === selectedChild } ?? []
    }
    private var selectedCategoryName: String {
        let parent = selectedParent?.name ?? (keepsLegacyCategory ? editing?.categoryName ?? "原分类" : "尚未选择")
        let child = selectedChild?.name ?? legacyChild
        return child.isEmpty ? parent : "\(parent) · \(child)"
    }
    private var topCategories: [CategoryModel] {
        categories.filter { $0.parent == nil && $0.type == type && !$0.isArchived }
    }
    private var draft: EntryDraft {
        EntryDraft(amount: amountText, type: type.rawValue,
                   parent: selectedParent?.name ?? "", child: selectedChild?.name ?? legacyChild,
                   ledger: ledgerKey, note: note, date: date,
                   installment: isInstallment, periods: periods,
                   currency: currency, allocation: allocation.rawValue)
    }
    private var fingerprint: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try? String(data: encoder.encode(draft), encoding: .utf8)) ?? ""
    }
    private var dirty: Bool { didSetup && fingerprint != baseline }
    private var amountValue: Double? { Calc.evaluate(amountText) }
    private var quote: FXQuote? { fx.matching(currency, date: date) }
    private var unchangedForeignAmount: Bool {
        guard let original = editing?.foreignAmount else { return false }
        return original.original == amountValue && original.quote == quote
    }
    private var baseAmount: Double? {
        guard let value = amountValue else { return nil }
        if unchangedForeignAmount { return editing?.amount }
        return currency == .CNY ? currency.rounded(value) : quote?.converted(value)
    }
    private var allocationCount: Int { allocation.count(start: date, months: periods) }

    private var amountValidation: String? {
        if amountText.isEmpty { return "请输入金额。" }
        guard let total = amountValue, total.isFinite else { return "算式无法计算，请检查除数是否为 0。" }
        if amountText.last.map({ "+-×÷".contains($0) }) == true { return "请补全算式，或删除末尾的运算符。" }
        if !unchangedForeignAmount && currency.rounded(total) < 1 / currency.scale {
            return "金额至少为 \(currency.display(1 / currency.scale))。"
        }
        if total >= 1_000_000_000 { return "金额需小于 10 亿。" }
        return nil
    }
    private var categoryValidation: String? {
        if selectedParent == nil && !keepsLegacyCategory { return "请先选择一级分类。" }
        if !activeChildren.isEmpty && !childChoiceMade { return "请选择子分类，或选择「不分子类」。" }
        return nil
    }
    private var finalValidation: String? {
        if let amountValidation { return amountValidation }
        if let categoryValidation { return categoryValidation }
        guard let total = baseAmount else { return "取得汇率后即可保存。" }
        if total < 0.01 && !unchangedForeignAmount { return "折合人民币需至少 ¥0.01。" }
        if !total.isFinite || total >= 1_000_000_000 { return "折合人民币需小于 10 亿元。" }
        if isInstallment && (allocationCount == 0 || Int((total * 100).rounded()) < allocationCount) {
            return "金额不足以平摊，每笔需至少 ¥0.01。"
        }
        return nil
    }
    private var stepTransition: AnyTransition {
        guard !reduceMotion else { return .opacity }
        return direction > 0
            ? .asymmetric(insertion: .move(edge: .trailing), removal: .move(edge: .leading))
            : .asymmetric(insertion: .move(edge: .leading), removal: .move(edge: .trailing))
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                stepIndicator
                ZStack {
                    stepContent
                        .id(step)
                        .transition(stepTransition)
                        .offset(x: step == .amount ? 0 : backSwipeOffset)
                }
                .clipped()
            }
            .paperScreen()
            .navigationTitle(editing == nil ? "记一笔" : "编辑账目")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        EntryFeedback.tap()
                        cancel()
                    } label: { Label("取消", systemImage: "xmark") }
                        .accessibilityIdentifier("entryCancel")
                }
                if let editing, editing.installmentGroupID != nil {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            EntryFeedback.tap()
                            showingInstallments = true
                        } label: { Label("整组分期", systemImage: "list.bullet") }
                        .accessibilityIdentifier("showInstallmentGroup")
                    }
                }
                if editing != nil {
                    ToolbarItem(placement: .bottomBar) {
                        Button(role: .destructive) {
                            EntryFeedback.tap()
                            confirmDelete = true
                        } label: {
                            Label("删除这笔账", systemImage: "trash")
                        }
                    }
                }
            }
            .sheet(isPresented: $managingCategories) { CategoryManagerView() }
            .sheet(isPresented: $showingInstallments, onDismiss: {
                if editing?.isTrashed == true { dismiss() }
            }) {
                if let editing { InstallmentGroupView(record: editing) }
            }
            .protectDraft(dirty, confirming: $confirmDiscard) {
                if editing == nil { draftRaw = "" }
                dismiss()
            }
            .confirmationDialog("删除哪些记录？", isPresented: $confirmDelete, titleVisibility: .visible) {
                if let editing {
                    InstallmentDeleteButtons(record: editing, records: installments) { scope in
                        let targets = InstallmentPlan.deletionTargets(for: editing, scope: scope, among: installments)
                        if session.delete(targets, in: context) { dismiss() }
                    }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("所选记录会移到最近删除，可撤销或恢复。")
            }
            .alert("未能保存", isPresented: Binding(get: { saveError != nil }, set: { if !$0 { saveError = nil } })) {
                Button("好") { saveError = nil }
            } message: { Text(saveError ?? "") }
            .onAppear {
                EntryFeedback.prepare()
                setup()
            }
            .task(id: fx.id(currency: currency, date: date)) {
                await fx.load(currency: currency, date: date)
            }
            .onChange(of: fingerprint) { _, _ in
                if editing == nil && didSetup && dirty { draftRaw = fingerprint }
            }
            .simultaneousGesture(previousStepSwipe)
        }
        .presentationDragIndicator(.visible)
    }

    private var stepIndicator: some View {
        VStack(spacing: 10) {
            HStack(spacing: 0) {
                ForEach(EntryStep.allCases, id: \.self) { item in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(String(format: "%02d", item.rawValue + 1))
                            .font(.caption2.monospacedDigit())
                        if !typeSize.isAccessibilitySize {
                            Text(item.title).font(.subheadline.weight(item == step ? .semibold : .regular))
                        }
                    }
                    .foregroundStyle(item == step ? PaperTheme.ink : Color.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Rectangle().fill(PaperTheme.rule).frame(height: 1)
                    Rectangle().fill(PaperTheme.ink)
                        .frame(width: geometry.size.width * CGFloat(step.rawValue + 1) / CGFloat(EntryStep.allCases.count), height: 1.5)
                }
            }
            .frame(height: 2)
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("第 \(step.rawValue + 1) 步，共 3 步，\(step.title)")
    }

    @ViewBuilder private var stepContent: some View {
        switch step {
        case .amount: amountStep
        case .category: categoryStep
        case .details: detailsStep
        }
    }

    private var amountStep: some View {
        GeometryReader { geometry in
            if geometry.size.width >= 700 && !typeSize.isAccessibilitySize {
                HStack(spacing: 0) {
                    amountOverview
                        .frame(width: geometry.size.width * 0.43)
                    Divider()
                    amountKeypad()
                }
            } else if geometry.size.height < 500 || typeSize.isAccessibilitySize {
                ScrollView {
                    VStack(spacing: 0) {
                        amountOverviewContent
                        amountKeypad(scrollsKeys: false)
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
            } else {
                VStack(spacing: 0) {
                    amountOverview
                    amountKeypad()
                        .frame(maxHeight: typeSize.isAccessibilitySize ? .infinity : 340)
                }
            }
        }
    }

    private var amountOverview: some View {
        ScrollView { amountOverviewContent }
    }

    private var amountOverviewContent: some View {
        VStack(alignment: .leading, spacing: 16) {
                Picker("收支类型", selection: Binding(get: { type }, set: { value in
                    guard type != value else { return }
                    EntryFeedback.tap()
                    type = value
                    selectedParent = nil
                    selectedChild = nil
                    legacyChild = ""
                    childChoiceMade = false
                })) {
                    ForEach(TransactionType.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("金额").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        Spacer()
                        CurrencyPicker(currency: $currency)
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        Text((currency == .CNY ? "¥" : currency.rawValue + " ") + (amountText.isEmpty ? "0" : amountText))
                            .font(.system(size: 50, weight: .regular, design: .serif)).monospacedDigit().fixedSize()
                            .minimumScaleFactor(0.62)
                    }
                    if amountText.contains(where: { "+-×÷".contains($0) }), let value = amountValue {
                        Text("计算结果 \(currency.display(value))").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 22)
                .overlay(alignment: .top) { Rectangle().fill(PaperTheme.ink).frame(height: 1.2) }
                .overlay(alignment: .bottom) { Rectangle().fill(PaperTheme.rule).frame(height: 0.7) }
                InlineValidation(message: amountText.isEmpty ? nil : amountValidation)
                if restoredDraft {
                    Text("已恢复上次未完成的记账")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .padding(20)
            .readableWidth()
    }

    private func amountKeypad(scrollsKeys: Bool = true) -> some View {
        CalculatorKeypad(text: $amountText, clearOnNextInput: $clearOnNextInput,
                         canContinue: amountValidation == nil, scrollsKeys: scrollsKeys) {
            if amountValidation == nil { move(to: .category, forward: true) }
        }
        .overlay(alignment: .top) { Divider() }
    }

    private var categoryStep: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                stepSummary(title: type.rawValue, value: currency == .CNY ? (amountValue ?? 0).asCurrency : currency.display(amountValue ?? 0))
                Text(choosingChild ? (selectedParent?.name ?? "") + " · 子分类" : "一级分类")
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                if choosingChild {
                    childCategoryChoices
                } else {
                    parentCategoryChoices
                }
                if keepsLegacyCategory && !choosingChild {
                    Button {
                        EntryFeedback.tap()
                        selectedParent = nil
                        selectedChild = nil
                        legacyChild = editing?.subcategoryName ?? ""
                        childChoiceMade = true
                        move(to: .details, forward: true)
                    } label: {
                        Label("保留原分类：\(selectedCategoryName)", systemImage: "clock.arrow.circlepath")
                            .frame(maxWidth: .infinity, alignment: .leading).frame(minHeight: 44)
                    }
                    .buttonStyle(.plain)
                }
                InlineValidation(message: selectedParent == nil ? nil : categoryValidation)
                Button {
                    EntryFeedback.tap()
                    managingCategories = true
                } label: {
                    Label("管理分类", systemImage: "slider.horizontal.3")
                        .frame(maxWidth: .infinity).frame(minHeight: 44)
                }
                .buttonStyle(.plain)
            }
            .padding(20)
            .readableWidth()
        }
        .safeAreaInset(edge: .bottom) {
            stepFooter("下一步", canContinue: categoryValidation == nil,
                       identifier: "entryNext") {
                move(to: .details, forward: true)
            }
        }
    }

    private var parentCategoryChoices: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: typeSize.isAccessibilitySize ? 2 : 3)
        return LazyVGrid(columns: columns, spacing: 10) {
            ForEach(topCategories) { parent in
                let selected = selectedParent === parent
                Button {
                    choose(parent)
                } label: {
                    VStack(spacing: 8) {
                        CategoryGlyph(name: parent.name, icon: parent.icon, size: 44)
                        Text(parent.name).font(.subheadline.weight(.medium)).lineLimit(2)
                    }
                    .frame(maxWidth: .infinity, minHeight: 92)
                    .padding(8)
                    .background(selected ? PaperTheme.soft.opacity(0.72) : Color.clear)
                    .overlay(alignment: .bottom) {
                        Rectangle().fill(selected ? PaperTheme.ink : PaperTheme.rule)
                            .frame(height: selected ? 1.5 : 0.6)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    private var childCategoryChoices: some View {
        VStack(alignment: .leading, spacing: 16) {
            Button {
                EntryFeedback.tap()
                choosingChild = false
            } label: {
                Label("返回分类", systemImage: "chevron.left")
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("entryParentCategories")

            let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: typeSize.isAccessibilitySize ? 1 : 2)
            LazyVGrid(columns: columns, spacing: 10) {
                childCategoryButton("不分子类", child: nil)
                ForEach(activeChildren) { child in
                    childCategoryButton(child.name, child: child)
                }
            }
        }
    }

    private func childCategoryButton(_ title: String, child: CategoryModel?) -> some View {
        Button {
            completeCategory(with: child)
        } label: {
            Text(title)
                .font(.subheadline.weight(.medium))
                .frame(maxWidth: .infinity, minHeight: 60)
                .padding(.horizontal, 12)
                .background(PaperTheme.soft.opacity(0.72), in: RoundedRectangle(cornerRadius: 4))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var detailsStep: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(selectedCategoryName).font(.headline)
                    if currency == .CNY {
                        MoneyText(value: amountValue ?? 0, style: .title)
                    } else {
                        Text(currency.display(amountValue ?? 0)).font(.title.monospacedDigit())
                        FXQuoteRow(quote: quote, amount: amountValue, fixedAmount: baseAmount,
                                   failed: fx.failed, retry: fx.retry)
                    }
                    Text(type.rawValue).font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 8)

                VStack(alignment: .leading, spacing: 12) {
                    Picker("账本", selection: $ledgerKey) {
                        ForEach(LedgerChoice.choices(ledgers)) { Text($0.name).tag($0.id) }
                    }
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("entryLedgerPicker")
                    DatePicker("日期", selection: $date, displayedComponents: [.date])
                        .datePickerStyle(.compact).frame(minHeight: 44)
                    if date > .now {
                        Text("未来日期会标记为计划，并计入所选月份的汇总与预算。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    TextField("备注（可不填）", text: $note, axis: .vertical)
                        .focused($noteFocused).frame(minHeight: 44)
                    if editing == nil {
                        Toggle("分期", isOn: $isInstallment).frame(minHeight: 44)
                        if isInstallment {
                            Picker("平摊方式", selection: $allocation) {
                                ForEach(AllocationUnit.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                            }.pickerStyle(.segmented)
                            Stepper("\(periods) 个月", value: $periods, in: 2...60).frame(minHeight: 44)
                            if let total = baseAmount, allocationCount > 0 {
                                let average = total / Double(allocationCount)
                                let duration = allocation == .day ? "\(allocationCount) 天" : "\(periods) 个月"
                                Text("\(duration) · \(allocation.averageLabel) \(average.asCurrency)")
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .padding(.vertical, 6)
                InlineValidation(message: finalValidation)
            }
            .padding(20)
            .readableWidth()
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) {
            stepFooter(editing == nil ? "完成记账" : "保存修改",
                       canContinue: finalValidation == nil,
                       identifier: "saveTransaction",
                       action: save)
        }
    }

    private func choose(_ parent: CategoryModel) {
        EntryFeedback.tap()
        selectedParent = parent
        selectedChild = nil
        legacyChild = ""
        childChoiceMade = false
        let children = parent.sortedChildren.filter { !$0.isArchived }
        if children.isEmpty {
            childChoiceMade = true
            move(to: .details, forward: true, animated: false)
        } else {
            choosingChild = true
        }
    }

    private func completeCategory(with child: CategoryModel?) {
        guard step == .category else { return }
        EntryFeedback.tap()
        selectedChild = child
        legacyChild = ""
        childChoiceMade = true
        choosingChild = false
        // No modal dismissal or slide animation sits between this tap and details.
        move(to: .details, forward: true, animated: false)
    }

    private func stepSummary(title: String, value: String) -> some View {
        HStack {
            Text(title).font(.subheadline).foregroundStyle(.secondary)
            Spacer()
            Text(value).font(.system(.title3, design: .serif)).monospacedDigit()
        }
        .padding(.vertical, 14)
        .overlay(alignment: .bottom) { Rectangle().fill(PaperTheme.rule).frame(height: 0.7) }
    }

    private func stepFooter(_ title: String, canContinue: Bool,
                            identifier: String, action: @escaping () -> Void) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                primaryStepButton(title, canContinue: canContinue,
                                  identifier: identifier, action: action)
                previousStepButton
            }
            VStack(alignment: .trailing, spacing: 8) {
                previousStepButton
                primaryStepButton(title, canContinue: canContinue,
                                  identifier: identifier, action: action)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(PaperTheme.surface.opacity(0.96))
        .overlay(alignment: .top) { Rectangle().fill(PaperTheme.rule).frame(height: 0.7) }
    }

    private func primaryStepButton(_ title: String, canContinue: Bool,
                                   identifier: String, action: @escaping () -> Void) -> some View {
        Button {
            EntryFeedback.tap()
            action()
        } label: { Text(title).frame(maxWidth: .infinity) }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(!canContinue)
            .accessibilityIdentifier(identifier)
    }

    private var previousStepButton: some View {
        Button {
            EntryFeedback.tap()
            backOrCancel()
        } label: {
            Label("上一步", systemImage: "chevron.left")
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .frame(minWidth: 88, minHeight: 48)
                .foregroundStyle(PaperTheme.ink)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("entryBack")
        .accessibilityHint("也可以从左向右滑动返回")
    }

    private var previousStepSwipe: some Gesture {
        DragGesture(minimumDistance: 10, coordinateSpace: .local)
            .updating($backSwipeOffset) { value, state, _ in
                guard step != .amount,
                      value.translation.width > 0,
                      value.translation.width > abs(value.translation.height) else { return }
                state = min(value.translation.width, 140)
            }
            .onEnded { value in
                guard step != .amount else { return }
                let horizontal = value.translation.width
                let vertical = abs(value.translation.height)
                let projected = value.predictedEndTranslation.width
                guard horizontal > 56,
                      max(horizontal, projected) > 96,
                      horizontal > vertical * 1.4 else { return }
                EntryFeedback.tap()
                backOrCancel()
            }
    }

    private func cancel() {
        if dirty { confirmDiscard = true } else { dismiss() }
    }

    private func backOrCancel() {
        switch step {
        case .amount:
            cancel()
        case .category:
            if choosingChild { choosingChild = false }
            else { move(to: .amount, forward: false) }
        case .details:
            noteFocused = false
            move(to: .category, forward: false)
        }
    }

    private func move(to newStep: EntryStep, forward: Bool, animated: Bool = true) {
        direction = forward ? 1 : -1
        withAnimation(reduceMotion || !animated ? nil : .easeOut(duration: 0.18)) { step = newStep }
    }

    private func setup() {
        guard !didSetup else { return }
        if let record = editing {
            type = record.type
            let foreign = record.foreignAmount
            currency = foreign?.quote.currency ?? .CNY
            amountText = Calc.format(foreign?.original ?? record.amount)
            note = record.note
            date = record.date
            fx.use(foreign?.quote, currency: currency, date: date)
            selectedParent = categories.first { $0.parent == nil && $0.type == record.type && $0.matches(record.categoryName) }
            selectedChild = selectedParent?.sortedChildren.first { $0.matches(record.subcategoryName) }
            if selectedChild == nil { legacyChild = record.subcategoryName }
            childChoiceMade = true
            ledgerKey = record.ledgerKey
        } else {
            ledgerKey = currentLedger
            date = initialDate ?? .now
            if let data = draftRaw.data(using: .utf8), let saved = try? JSONDecoder().decode(EntryDraft.self, from: data) {
                type = TransactionType(rawValue: saved.type) ?? .expense
                amountText = saved.amount
                note = saved.note
                date = saved.date
                ledgerKey = saved.ledger
                selectedParent = categories.first { $0.parent == nil && $0.type == type && $0.matches(saved.parent) }
                selectedChild = selectedParent?.sortedChildren.first { $0.matches(saved.child) }
                if selectedChild == nil { legacyChild = saved.child }
                childChoiceMade = selectedParent != nil
                isInstallment = saved.installment
                periods = min(max(saved.periods, 2), 60)
                currency = saved.currency ?? .CNY
                allocation = saved.allocation.flatMap(AllocationUnit.init(rawValue:)) ?? .month
                restoredDraft = true
            }
        }
        baseline = restoredDraft ? "" : fingerprint
        didSetup = true
    }

    private func save() {
        guard finalValidation == nil, let value = amountValue, let total = baseAmount else { return }
        let foreign = quote.map { ForeignAmount(original: currency.rounded(value), quote: $0) }
        let parentName = selectedParent?.name ?? editing?.categoryName ?? ""
        let icon = selectedParent?.icon ?? editing?.categoryIcon ?? ""
        let child = selectedChild?.name ?? legacyChild
        var savedRecord: TxRecord?

        if let record = editing {
            record.amount = total
            if record.foreignAmount != foreign { record.foreignAmount = foreign }
            record.type = type
            record.categoryName = parentName
            record.categoryIcon = icon
            record.subcategoryName = child
            record.note = note
            record.date = date
            record.ledgerKey = ledgerKey
            savedRecord = record
        } else {
            let unit = isInstallment ? allocation : .month
            let count = isInstallment ? allocationCount : 1
            let group: UUID? = isInstallment ? UUID() : nil
            let amounts = isInstallment && unit == .month
                ? InstallmentPlan.amounts(total: total, periods: periods)
                : (0..<count).map { AllocationUnit.share(total: total, count: count, index: $0) }
            for (index, amount) in amounts.enumerated() {
                let record = TxRecord(amount: amount, type: type,
                                      categoryName: parentName, categoryIcon: icon,
                                      subcategoryName: child, note: note,
                                      date: unit.date(at: index, start: date) ?? date,
                                      installmentGroupID: group, installmentIndex: index + 1,
                                      installmentCount: count)
                record.ledgerKey = ledgerKey
                record.allocation = unit
                record.foreignAmount = foreign.map {
                    ForeignAmount(original: AllocationUnit.share(total: $0.original, count: count, index: index,
                                                                  scale: currency.scale),
                                  quote: $0.quote)
                }
                context.insert(record)
                if index == 0 { savedRecord = record }
            }
        }

        do {
            try context.save()
            currentLedger = ledgerKey
            session.month = date
            session.selection = 0
            session.selectedRecord = savedRecord?.persistentModelID
            if editing == nil { draftRaw = "" }
            session.saved(isInstallment ? "已保存 \(allocation.rawValue)平摊 · 合计 \(total.asCurrency)" : "已保存 · \(total.asCurrency)")
            dismiss()
        } catch {
            context.rollback()
            saveError = "输入已保留，请稍后重试。"
            session.failed("这笔账尚未保存")
        }
    }
}

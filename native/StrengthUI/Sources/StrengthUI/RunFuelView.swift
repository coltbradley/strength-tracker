// Fuel on a run's page: the card, the sheet it is tapped in on, and the look
// back over long runs. What is said and sent is decided in
// StrengthPresentation (RunFuel.swift); how it is kept and sent is the app's,
// through `FuelDesk`. Without a desk (the Mac) fuel is read and not entered.

#if canImport(SwiftUI)
import Charts
import StrengthPresentation
import StrengthReads
import StrengthStyle
import SwiftUI

/// Where entered fuel goes: the iPhone's durable write log.
@MainActor
public struct FuelDesk {
    public var book: FuelBook
    public var save: (FuelSave) throws -> Void
    /// Puts one product away, adds one, or both.
    public var change: (_ retire: String?, _ add: FuelProduct?) throws -> Void

    public init(book: FuelBook, save: @escaping (FuelSave) throws -> Void, change: @escaping (_ retire: String?, _ add: FuelProduct?) throws -> Void) {
        self.book = book
        self.save = save
        self.change = change
    }
}

private struct FuelDeskKey: EnvironmentKey {
    static let defaultValue: FuelDesk? = nil
}

extension EnvironmentValues {
    /// Set outside the navigation stack, like `routeMap`.
    public var fuelDesk: FuelDesk? {
        get { self[FuelDeskKey.self] }
        set { self[FuelDeskKey.self] = newValue }
    }
}

// MARK: The card

struct RunFuelView: View {
    let subject: FuelSubject
    let reads: any FuelReads
    let timeZone: TimeZone

    @Environment(\.fuelDesk) private var desk
    @Environment(\.dynamicTypeSize) private var type
    @State private var read: Cached<RunFuel>?
    @State private var isAsked = false
    @State private var isEntering = false
    @State private var isLookingBack = false

    var body: some View {
        let book = desk?.book ?? FuelBook()
        let now = FuelNow(subject, read: read, book: book)
        Group {
            // Nothing to read and no way to enter it: nothing to show.
            if desk != nil || now.isSaid { card(FuelCard(now, subject, isAnswered: isAsked)) } else { Color.clear.frame(height: 0) }
        }
        // Again whenever something about fuel was saved or sent.
        .task(id: book) {
            if read == nil { read = await SavedCopy.of { [reads, subject] in await reads.runFuel(id: subject.id) } }
            let fresh = await reads.runFuel(id: subject.id)
            guard !Task.isCancelled else { return }
            read = fresh ?? read
            isAsked = true
        }
        .sheet(isPresented: $isEntering) { FuelSheet(subject: subject, reads: reads) }
        .sheet(isPresented: $isLookingBack) { FuelHistoryView(reads: reads, timeZone: timeZone) }
    }

    private var title: some View {
        Text("Fuel").font(Words.heading).foregroundStyle(Theme.text).accessibilityAddTraits(.isHeader)
    }

    private func card(_ card: FuelCard) -> some View {
        Group {
            if card.isQuiet {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Tokens.s6) {
                        title
                        Spacer(minLength: 0)
                        enter(card)
                    }
                    VStack(alignment: .leading, spacing: Tokens.s2) {
                        title
                        enter(card)
                    }
                }
            } else {
                whole(card)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("fuel-card")
    }

    private func whole(_ card: FuelCard) -> some View {
        VStack(alignment: .leading, spacing: Tokens.s6) {
            title
            if let nothing = card.nothing { Text(nothing).font(Words.strong).foregroundStyle(Theme.text).accessibilityIdentifier("fuel-nothing") }
            if !card.rows.isEmpty {
                let figures = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: Tokens.s6))
                    : AnyLayout(HStackLayout(alignment: .top, spacing: Tokens.s6))
                figures { ForEach(card.rows) { figure($0) } }
            }
            if let stomach = card.stomach { Text(stomach).font(Words.plain).foregroundStyle(Theme.text) }
            if let basis = card.basis { Text(basis).font(Words.note).foregroundStyle(Theme.textDim) }
            if let waiting = card.waiting {
                Label(waiting, systemImage: "arrow.up.circle").font(Words.note).foregroundStyle(Theme.textDim)
                    .accessibilityIdentifier("fuel-waiting")
            }
            if let problem = card.problem {
                Text(problem).font(Words.plain).foregroundStyle(Theme.danger).accessibilityIdentifier("fuel-problem")
            }
            if desk != nil { enter(card) }
            Button("Fuel on long runs") { isLookingBack = true }
                .buttonStyle(LinkButtonStyle(color: Theme.textDim))
                .accessibilityIdentifier("fuel-history")
        }
    }

    @ViewBuilder private func enter(_ card: FuelCard) -> some View {
        let button = Button(card.action) { isEntering = true }
            // What was said before is known first, or known not to be readable.
            .disabled(read == nil && !isAsked)
            .accessibilityHint("Opens your gels, bottles and the rest")
            .accessibilityIdentifier("fuel-enter")
        if card.isAsked {
            button.buttonStyle(PrimaryButtonStyle())
        } else if card.isQuiet {
            button.buttonStyle(LinkButtonStyle())
        } else {
            button.buttonStyle(KeyButtonStyle())
        }
    }

    private func figure(_ row: FuelCard.Row) -> some View {
        VStack(alignment: .leading, spacing: Tokens.s1) {
            Text(row.name).font(Words.note).foregroundStyle(Theme.textDim)
            Text(row.figure).font(Words.strong.monospacedDigit()).foregroundStyle(Theme.text)
            if let total = row.total { Text(total).font(Words.note).foregroundStyle(Theme.textDim) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.spoken)
        .accessibilityIdentifier("fuel-\(row.name.lowercased())")
    }
}

// MARK: The sheet

/// Entering it: taps on the person's own products, and plain fields for the rest.
public struct FuelSheet: View {
    let subject: FuelSubject
    let reads: any FuelReads

    public init(subject: FuelSubject, reads: any FuelReads) {
        self.subject = subject
        self.reads = reads
    }

    @Environment(\.fuelDesk) private var desk
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var type
    @State private var draft: FuelDraft?
    @State private var products: Cached<[FuelProduct]>?
    @State private var hasProducts = false
    @State private var starters = FuelProduct.starters { UUID().uuidString.lowercased() }
    @State private var isChanging = false
    @State private var form: Form?
    @State private var error: String?

    struct Form: Identifiable {
        /// The product being changed; nil for a new one.
        var product: FuelProduct?
        var id: String { product?.id ?? "new" }
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Tokens.s9) {
                    if let draft {
                        shelf(draft)
                        nothing(draft)
                        rest(draft)
                        stomach(draft)
                        // At the largest text they would hide the products from the foot.
                        if type.isAccessibilitySize { sums(draft) }
                    } else {
                        ProgressView().frame(maxWidth: .infinity)
                    }
                }
                .padding(Theme.gutter)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Theme.paper.ignoresSafeArea())
            .safeAreaInset(edge: .bottom, spacing: 0) { if let draft { totals(draft) } }
            .navigationTitle("What you took")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        // A swipe does not throw away what was tapped in; Cancel does.
        .interactiveDismissDisabled(draft?.canSave == true)
        .sheet(item: $form) { form in
            FuelProductForm(product: form.product) { try change(form.product, $0) }
        }
        .task { await load() }
    }

    private func load() async {
        products = await SavedCopy.of { [reads] in await reads.fuelProducts() }
        let source = reads
        async let latest = source.fuelProducts()
        if draft == nil {
            var run = await SavedCopy.of { [reads, subject] in await reads.runFuel(id: subject.id) }
            if run == nil { run = await reads.runFuel(id: subject.id) }
            draft = FuelDraft(subject, FuelNow(subject, read: run, book: desk?.book ?? FuelBook()))
        }
        products = await latest ?? products
        hasProducts = true
    }

    private var book: FuelBook { desk?.book ?? FuelBook() }
    private var kept: FuelShelf { FuelShelf(read: products, book: book, starters: starters) }

    // MARK: Products

    private func shelf(_ draft: FuelDraft) -> some View {
        let shelf = kept
        return VStack(alignment: .leading, spacing: Tokens.s4) {
            if !hasProducts, products == nil {
                ProgressView().frame(maxWidth: .infinity, minHeight: Tokens.tapLog)
            } else {
                if let problem = shelf.problem { Text(problem).font(Words.plain).foregroundStyle(Theme.danger) }
                ForEach(shelf.shown(draft)) { product in
                    if isChanging, shelf.known.contains(product.id), !book.retired.contains(product.id) {
                        Button { form = Form(product: product) } label: { face(product, count: draft.count(product.id), mark: "pencil") }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Change \(product.label), \(product.holds)")
                    } else {
                        row(product, draft.count(product.id))
                    }
                }
                HStack(spacing: Tokens.s9) {
                    Button("Add a product") { form = Form(product: nil) }.accessibilityIdentifier("fuel-add-product")
                    if !shelf.known.isDisjoint(with: shelf.products.map(\.id)) {
                        Button(isChanging ? "Done changing" : "Change products") { isChanging.toggle() }.accessibilityIdentifier("fuel-change-products")
                    }
                }
                .buttonStyle(LinkButtonStyle())
            }
        }
    }

    private func row(_ product: FuelProduct, _ count: Int) -> some View {
        HStack(spacing: Tokens.s4) {
            Button { draft?.add(product) } label: { face(product, count: count, mark: "plus") }
                .buttonStyle(.plain)
                .accessibilityLabel("\(product.label), \(product.holds)")
                .accessibilityValue(count == 0 ? "None" : "\(count)")
                .accessibilityHint("Adds one")
                .accessibilityIdentifier("fuel-add-\(product.label)")
            if count > 0 {
                Button { draft?.remove(product.id) } label: { Image(systemName: "minus").frame(maxHeight: .infinity) }
                    .buttonStyle(KeyButtonStyle(height: Tokens.tapLog))
                    .frame(width: Tokens.tapKey)
                    .accessibilityLabel("One \(product.label) fewer")
                    .accessibilityIdentifier("fuel-remove-\(product.label)")
            }
        }
        .sensoryFeedback(.selection, trigger: count)
    }

    private func face(_ product: FuelProduct, count: Int, mark: String) -> some View {
        HStack(spacing: Tokens.s5) {
            VStack(alignment: .leading, spacing: Tokens.s1) {
                Text(verbatim: product.label).font(Words.strong).foregroundStyle(Theme.text)
                Text(product.holds).font(Words.note).foregroundStyle(Theme.textDim)
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            if count > 0 { Text("× \(count)").font(Words.heading.monospacedDigit()).foregroundStyle(Theme.accent) }
            Image(systemName: mark).foregroundStyle(Theme.textDim).accessibilityHidden(true)
        }
        .padding(.horizontal, Tokens.s8)
        .padding(.vertical, Tokens.s4)
        .frame(maxWidth: .infinity, minHeight: Tokens.tapLog, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Tokens.rCard))
        .overlay(RoundedRectangle(cornerRadius: Tokens.rCard).stroke(count > 0 ? Theme.accent : Theme.controlOutline, lineWidth: count > 0 ? 2 : 1))
        .contentShape(Rectangle())
    }

    /// A change is a new product: runs already saved keep what they were given.
    private func change(_ old: FuelProduct?, _ typed: FuelProductDraft?) throws {
        let new = typed.flatMap { $0.product(id: UUID().uuidString.lowercased()) }
        if let old, let new, FuelProduct(id: old.id, label: new.label, carbsG: new.carbsG, fluidMl: new.fluidMl, sodiumMg: new.sodiumMg) == old { return }
        try desk?.change(old?.id, new)
        if let new {
            if let old { draft?.swap(old.id, for: new) } else { draft?.add(new) }
        }
        isChanging = false
    }

    // MARK: The rest

    private func nothing(_ draft: FuelDraft) -> some View {
        Button { self.draft?.setNothing(!draft.tookNothing) } label: {
            Label("Took nothing", systemImage: draft.tookNothing ? "checkmark" : "circle.slash")
        }
        .buttonStyle(KeyButtonStyle(selected: draft.tookNothing))
        .accessibilityAddTraits(draft.tookNothing ? .isSelected : [])
        .accessibilityIdentifier("fuel-took-nothing")
    }

    private func rest(_ draft: FuelDraft) -> some View {
        VStack(alignment: .leading, spacing: Tokens.s4) {
            Text("Anything else").font(Words.strong).foregroundStyle(Theme.text).accessibilityAddTraits(.isHeader)
            let fields = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: Tokens.s6))
                : AnyLayout(HStackLayout(alignment: .top, spacing: Tokens.s6))
            fields { ForEach(FuelField.taken, id: \.self) { field($0) } }
            Text("Added to what you tapped. Leave blank what you do not know.").font(Words.note).foregroundStyle(Theme.textDim)
        }
    }

    private func field(_ it: FuelField) -> some View {
        FuelNumberField(title: "\(it.name), \(it.unit)", text: Binding(get: { draft?.typed[it] ?? "" }, set: { draft?.typed[it] = $0 }))
            .accessibilityIdentifier("fuel-field-\(it.rawValue)")
    }

    private func stomach(_ draft: FuelDraft) -> some View {
        VStack(alignment: .leading, spacing: Tokens.s4) {
            Text("Stomach trouble (optional)").font(Words.strong).foregroundStyle(Theme.text).accessibilityAddTraits(.isHeader)
            EvenGrid(most: type.isAccessibilitySize ? 1 : 2, spacing: Tokens.s4, rowSpacing: Tokens.s4) {
                ForEach(Array(FuelStomach.choices.enumerated()), id: \.offset) { level, name in
                    Button(name) { self.draft?.gut = draft.gut == level ? nil : level }
                        .buttonStyle(KeyButtonStyle(selected: draft.gut == level))
                        .accessibilityAddTraits(draft.gut == level ? .isSelected : [])
                        .accessibilityIdentifier("fuel-stomach-\(level)")
                }
            }
        }
    }

    // MARK: Totals and Save

    private func totals(_ draft: FuelDraft) -> some View {
        VStack(alignment: .leading, spacing: Tokens.s4) {
            if !type.isAccessibilitySize { sums(draft) }
            if let problem = draft.problem ?? error {
                Text(problem).font(Words.plain).foregroundStyle(Theme.danger).accessibilityIdentifier("fuel-sheet-problem")
            }
            Button("Save") { save(draft) }
                .buttonStyle(PrimaryButtonStyle(height: Tokens.tap))
                .disabled(!draft.canSave || desk == nil)
                .accessibilityIdentifier("fuel-save")
        }
        .padding(.horizontal, Theme.gutter)
        .padding(.vertical, Tokens.s6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.dock.ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) { Rectangle().fill(Theme.dockEdge).frame(height: 1) }
    }

    @ViewBuilder private func sums(_ draft: FuelDraft) -> some View {
        VStack(alignment: .leading, spacing: Tokens.s4) {
            if draft.tookNothing {
                Text("Nothing taken").font(Words.strong).foregroundStyle(Theme.text)
            } else {
                let figures = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: Tokens.s6))
                    : AnyLayout(HStackLayout(alignment: .top, spacing: Tokens.s6))
                figures { ForEach(FuelField.taken, id: \.self) { total($0, draft) } }
                Text(subject.basis).font(Words.small).foregroundStyle(Theme.textDim)
            }
        }
    }

    private func total(_ field: FuelField, _ draft: FuelDraft) -> some View {
        let amount = draft.amount(field)
        return VStack(alignment: .leading, spacing: 0) {
            Text(amount.map { _ in draft.rate(field) ?? "" } ?? "Not said").font(Words.strong.monospacedDigit())
                .foregroundStyle(amount == nil ? Theme.textDim : Theme.text)
            Text(amount.map { "\($0) \(field.name.lowercased())" } ?? field.name).font(Words.small).foregroundStyle(Theme.textDim)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("fuel-total-\(field.rawValue)")
    }

    private func save(_ draft: FuelDraft) {
        guard let desk, let made = draft.save(id: UUID().uuidString.lowercased(), known: kept.known) else { return }
        do {
            try desk.save(made)
            dismiss()
        } catch {
            self.error = "Not saved: \(error.localizedDescription)"
        }
    }
}

/// One whole number with its name above it.
private struct FuelNumberField: View {
    let title: String
    @Binding var text: String
    @FocusState private var isTyping: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.s2) {
            Text(title).font(Words.note).foregroundStyle(Theme.textDim).accessibilityHidden(true)
            TextField("", text: $text)
                .font(Words.strong.monospacedDigit())
                .foregroundStyle(Theme.text)
                #if os(iOS)
                .keyboardType(.numberPad)
                #endif
                .textFieldStyle(.plain)
                .focused($isTyping)
                .padding(.horizontal, Tokens.s5)
                .frame(minHeight: Tokens.tapMd)
                .background(Theme.input, in: RoundedRectangle(cornerRadius: Tokens.rCard))
                .overlay(RoundedRectangle(cornerRadius: Tokens.rCard).stroke(Theme.controlOutline, lineWidth: 1))
                .accessibilityLabel(title)
        }
        #if os(iOS)
        // The number pad has no key that ends it.
        .toolbar {
            if isTyping {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { isTyping = false }
                }
            }
        }
        #endif
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A new product, or one to change or put away.
private struct FuelProductForm: View {
    let product: FuelProduct?
    /// nil puts it away.
    let done: (FuelProductDraft?) throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var draft: FuelProductDraft
    @State private var error: String?
    @State private var isTried = false

    init(product: FuelProduct?, done: @escaping (FuelProductDraft?) throws -> Void) {
        self.product = product
        self.done = done
        _draft = State(initialValue: product.map(FuelProductDraft.init) ?? FuelProductDraft())
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Tokens.s8) {
                    VStack(alignment: .leading, spacing: Tokens.s2) {
                        Text("Name").font(Words.note).foregroundStyle(Theme.textDim).accessibilityHidden(true)
                        TextField("Gel, bottle, banana", text: $draft.label)
                            .font(Words.strong)
                            .foregroundStyle(Theme.text)
                            .textFieldStyle(.plain)
                            .padding(.horizontal, Tokens.s5)
                            .frame(minHeight: Tokens.tapMd)
                            .background(Theme.input, in: RoundedRectangle(cornerRadius: Tokens.rCard))
                            .overlay(RoundedRectangle(cornerRadius: Tokens.rCard).stroke(Theme.controlOutline, lineWidth: 1))
                            .accessibilityLabel("Name")
                            .accessibilityIdentifier("fuel-product-name")
                    }
                    Text("What one holds").font(Words.strong).foregroundStyle(Theme.text)
                    FuelNumberField(title: "Carbs, g", text: $draft.carbs).accessibilityIdentifier("fuel-product-carbs")
                    FuelNumberField(title: "Fluid, ml", text: $draft.fluid).accessibilityIdentifier("fuel-product-fluid")
                    FuelNumberField(title: "Sodium, mg", text: $draft.sodium).accessibilityIdentifier("fuel-product-sodium")
                    Text("Leave blank what the packet does not say.").font(Words.note).foregroundStyle(Theme.textDim)
                    if let problem = error ?? (isTried ? draft.problem : nil) { Text(problem).font(Words.plain).foregroundStyle(Theme.danger) }
                    Button(product == nil ? "Add" : "Save") {
                        isTried = true
                        if draft.problem == nil { finish(draft) }
                    }
                    .buttonStyle(PrimaryButtonStyle(height: Tokens.tap))
                    .accessibilityIdentifier("fuel-product-save")
                    if product != nil {
                        Button("Remove from my products") { finish(nil) }.buttonStyle(LinkButtonStyle(color: Theme.danger))
                        Text("Runs you already saved keep what you took.").font(Words.note).foregroundStyle(Theme.textDim)
                    }
                }
                .padding(Theme.gutter)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Theme.paper.ignoresSafeArea())
            .navigationTitle(product == nil ? "New product" : "Change product")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }

    private func finish(_ draft: FuelProductDraft?) {
        do {
            try done(draft)
            dismiss()
        } catch {
            self.error = "Not saved: \(error.localizedDescription)"
        }
    }
}

// MARK: Long runs

/// Carbs per hour against how long the run was, and each run with how the stomach was.
struct FuelHistoryView: View {
    let reads: any FuelReads
    let timeZone: TimeZone

    @Environment(\.fuelDesk) private var desk
    @Environment(\.dismiss) private var dismiss
    @State private var read: Cached<[FuelRun]>?
    @State private var isRead = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Tokens.s8) {
                    if let read {
                        page(FuelHistory(read.value, book: desk?.book ?? FuelBook(), readAt: read.fetchedAt, today: Dates.localDate(Date(), timeZone)))
                        if isRead, read.stale != nil {
                            Text("This is the saved copy. It could not be refreshed.").font(Words.note).foregroundStyle(Theme.textDim)
                        }
                    } else if isRead {
                        Text("Your long runs could not be read. Try again when you are online.").font(Words.body).foregroundStyle(Theme.text)
                    } else {
                        ProgressView().frame(maxWidth: .infinity)
                    }
                }
                .padding(Theme.gutter)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Theme.paper.ignoresSafeArea())
            .navigationTitle("Fuel on long runs")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 520)
        #endif
        .task {
            read = await SavedCopy.of { [reads] in await reads.fuelHistory() }
            read = await reads.fuelHistory() ?? read
            isRead = true
        }
    }

    @ViewBuilder private func page(_ history: FuelHistory) -> some View {
        if history.rows.isEmpty {
            Text("No long runs yet.").font(Words.body).foregroundStyle(Theme.text)
        } else {
            VStack(alignment: .leading, spacing: Tokens.s4) {
                Text(history.summary).font(Words.strong).foregroundStyle(Theme.text)
                if history.points.count > 1 { chart(history.points) }
            }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(history.rows) { row in
                    line(row)
                    if row.id != history.rows.last?.id { Rectangle().fill(Theme.ruleHair).frame(height: 1).accessibilityHidden(true) }
                }
            }
            .cardStyle()
        }
        Text(FuelHistory.about).font(Words.note).foregroundStyle(Theme.textDim)
    }

    private func chart(_ points: [FuelHistory.Point]) -> some View {
        VStack(alignment: .leading, spacing: Tokens.s2) {
            Text("Carbs, g per hour").font(Words.small).foregroundStyle(Theme.textDim)
            Chart(points) { p in
                PointMark(x: .value("Hours", p.hours), y: .value("Carbs per hour", p.carbs))
                    .symbol(p.hadTrouble ? BasicChartSymbolShape.triangle : BasicChartSymbolShape.circle)
                    .symbolSize(90)
                    .foregroundStyle(p.hadTrouble ? Theme.danger : Theme.accent)
            }
            // Room for a whole mark at each edge.
            .chartXScale(domain: .automatic(includesZero: false), range: .plotDimension(startPadding: 8, endPadding: 8))
            .chartYScale(domain: .automatic(includesZero: true), range: .plotDimension(startPadding: 6, endPadding: 6))
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 3)) { value in
                    AxisGridLine().foregroundStyle(Theme.ruleHair)
                    AxisValueLabel { if let h = value.as(Double.self) { Text("\(h.formatted(.number.precision(.fractionLength(0...1)))) h").font(Words.small) } }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading) { value in
                    AxisGridLine().foregroundStyle(Theme.ruleHair)
                    AxisValueLabel { if let g = value.as(Double.self) { Text("\(Int(g))").font(Words.small) } }
                }
            }
            .frame(height: 180)
            // Every point is a row below, in words.
            .accessibilityHidden(true)
            Text(points.contains(where: \.hadTrouble) ? "Length of the run. A triangle is moderate or severe gut trouble." : "Length of the run")
                .font(Words.small).foregroundStyle(Theme.textDim)
        }
    }

    private func line(_ row: FuelHistory.Row) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: Tokens.s6) {
                words(row)
                Spacer(minLength: 0)
                figure(row)
            }
            VStack(alignment: .leading, spacing: Tokens.s1) {
                words(row)
                figure(row)
            }
        }
        .padding(.vertical, Tokens.s5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func words(_ row: FuelHistory.Row) -> some View {
        VStack(alignment: .leading, spacing: Tokens.s1) {
            Text(row.day).font(Words.plainStrong).foregroundStyle(Theme.text)
            Text([row.length, row.stomach].compactMap { $0 }.joined(separator: " · ")).font(Words.note).foregroundStyle(Theme.textDim)
        }
    }

    private func figure(_ row: FuelHistory.Row) -> some View {
        Text(row.figure).font(Words.strong.monospacedDigit()).foregroundStyle(row.isSaid ? Theme.text : Theme.textDim)
    }
}
#endif

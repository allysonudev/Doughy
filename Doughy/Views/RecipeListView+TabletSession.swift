//
//  RecipeListView+TabletSession.swift
//  Doughy
//

import SwiftUI

private struct BatchStepperButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(isEnabled ? Color.accentColor : Color.secondary)
            .frame(width: 26, height: 26)
            .background(
                configuration.isPressed ? Color.accentColor.opacity(0.18) : Color(.secondarySystemGroupedBackground),
                in: RoundedRectangle(cornerRadius: 6)
            )
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
    }
}

private struct TabletRepeatButton: View {
    let systemImage: String
    let action: () -> Void

    @State var repeatTask: Task<Void, Never>?

    var body: some View {
        Button(action: action) { Image(systemName: systemImage) }
            .buttonStyle(BatchStepperButtonStyle())
            .onLongPressGesture(minimumDuration: 0.35, maximumDistance: 44) {
            } onPressingChanged: { isPressing in
                if isPressing {
                    startRepeating()
                } else {
                    stopRepeating()
                }
            }
            .onDisappear {
                stopRepeating()
            }
    }

    func startRepeating() {
        guard repeatTask == nil else { return }
        repeatTask = Task {
            try? await Task.sleep(nanoseconds: 450_000_000)
            while !Task.isCancelled {
                await MainActor.run {
                    action()
                }
                try? await Task.sleep(nanoseconds: 120_000_000)
            }
        }
    }

    func stopRepeating() {
        repeatTask?.cancel()
        repeatTask = nil
    }
}
extension RecipeSessionMode {
    var sortIndex: Int {
        RecipeSessionMode.allCases.firstIndex(of: self) ?? 0
    }
}

private struct BatchNumberFieldStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .font(.subheadline.weight(.semibold))
            .monospacedDigit()
            .multilineTextAlignment(.center)
            .textFieldStyle(.plain)
            .padding(.horizontal, 4)
            .frame(minHeight: 44)
            .background {
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color(.secondarySystemGroupedBackground))
                    .padding(.vertical, 7)
            }
    }
}

enum TabletBakeSessionKeys {
    static let lastCollection = "tabletBakeSession.lastCollection"
    static let lastRecipe = "tabletBakeSession.lastRecipe"

    static func quantity(for recipe: any RecipeProtocol) -> String {
        "tabletBakeSession.quantity.\(recipe.collection).\(recipe.name)"
    }

    static func singleBatchSize(for recipe: any RecipeProtocol) -> String {
        "tabletBakeSession.singleBatchSize.\(recipe.collection).\(recipe.name)"
    }
}

struct TabletBakeSessionView: View {
    let recipe: any RecipeProtocol
    @Bindable var session: RecipeBakeSession
    let onEdit: () -> Void
    let onCopy: () -> Void
    let onShare: () -> Void
    let onHistory: () -> Void

    @Environment(RecipeStore.self) var store
    @Environment(\.colorScheme) var colorScheme
    @Environment(\.dynamicTypeSize) var dynamicTypeSize
    @ScaledMetric(relativeTo: .subheadline) var batchQuantityFieldWidth: CGFloat = 44
    @ScaledMetric(relativeTo: .subheadline) var batchWeightFieldWidth: CGFloat = 60
    @State var modeTransitionEdge: Edge = .bottom
    @State var calculatedRecipe: (any CalculatedRecipeProtocol)?
    @State var calculationError: String?
    @State var showingSessionNote = false
    @State var noteSaveError: String?
    @State var showingAddPreferment = false
    @State var showingRemovePrefermentConfirmation = false
    @State var showingSetAsDefaultConfirmation = false

    let calculator = Calculator.shared
    let settings = Settings.shared
    let weightFormatter = WeightFormatter.shared
    let percentFormatter = PercentFormatter.shared

    init(
        recipe: any RecipeProtocol,
        session: RecipeBakeSession,
        onEdit: @escaping () -> Void,
        onCopy: @escaping () -> Void,
        onShare: @escaping () -> Void,
        onHistory: @escaping () -> Void
    ) {
        self.recipe = recipe
        self.session = session
        self.onEdit = onEdit
        self.onCopy = onCopy
        self.onShare = onShare
        self.onHistory = onHistory
    }

    var currentRecipe: any RecipeProtocol {
        session.currentRecipe(in: store, fallback: recipe)
    }

    var quantity: Int {
        get { max(session.doughCount ?? 1, 1) }
        nonmutating set { session.doughCount = newValue }
    }

    var singleBatchSize: Double {
        get { session.singleDoughWeight ?? currentRecipe.defaultWeight }
        nonmutating set { session.singleDoughWeight = newValue }
    }

    var totalBatchSize: Double {
        singleBatchSize * Double(max(quantity, 1))
    }

    var overrideDiff: String? {
        RecipeDiff.summarize(from: RecipeSnapshot(from: currentRecipe), to: currentOverrides().applied(to: currentRecipe))
    }

    var modeBinding: Binding<RecipeSessionMode> {
        Binding {
            session.mode
        } set: { newMode in
            if newMode != session.mode {
                modeTransitionEdge = newMode.sortIndex > session.mode.sortIndex ? .bottom : .top
            }
            session.mode = newMode
        }
    }

    var modeTransition: AnyTransition {
        .asymmetric(
            insertion: .opacity.combined(with: .offset(y: modeTransitionEdge == .bottom ? 28 : -28)),
            removal: .opacity
        )
    }

    var prefermentRecipe: CalculatedPrefermentRecipe? {
        calculatedRecipe as? CalculatedPrefermentRecipe
    }

    var finalDoughIngredients: [CalculatedIngredient] {
        guard let calculatedRecipe else { return [] }
        return calculatedRecipe.ingredients.filter { ingredient in
            guard ingredient.extraAmount == nil else { return false }
            // Once a preferment claims effectively all of an ingredient, the final
            // dough's share of it rounds to zero (or a hair negative, from summing
            // two independently-computed weights) - hide that row instead of
            // showing a phantom "0g"/"-0g" line for an ingredient that's really
            // just living entirely in the preferment now.
            guard let prefermentWeight = prefermentRecipe?.preferment.ingredients
                .first(where: { $0.name == ingredient.name })?.weight else { return true }
            return ingredient.weight - prefermentWeight > CalculatorView.negligibleWeight
        }
    }

    var extraIngredients: [CalculatedIngredient] {
        calculatedRecipe?.ingredients.filter { $0.extraAmount != nil } ?? []
    }

    var preferment: Preferment? {
        (currentRecipe as? PrefermentRecipe)?.preferment
    }

    /// The preferment as it stands this session: the stored one, unless the
    /// user added or removed one via the Adjust tab this bake session.
    var effectivePreferment: Preferment? {
        if session.prefermentRemoved { return nil }
        return session.pendingPreferment ?? preferment
    }

    var canAddPreferment: Bool {
        effectivePreferment == nil && PrefermentTool.hasFlourWaterYeast(currentRecipe)
    }

    var hasTemperatures: Bool {
        currentRecipe.ingredients.contains { $0.temperature != nil && $0.name != session.pendingRemovedYeastName }
            || effectivePreferment?.ingredients.contains { $0.temperature != nil } == true
    }

    var isWeightRecipe: Bool {
        currentRecipe.measurementMode == .weight
    }

    var hasAdditionalIngredients: Bool {
        currentRecipe.ingredients.contains { $0.extraAmount != nil }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ZStack {
                Group {
                    switch session.mode {
                    case .recipe:
                        recipeFocus
                    case .adjust:
                        adjustFocus
                    }
                }
                .id(session.mode)
                .transition(modeTransition)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // Clip only the mode transition; the background sits outside the clip so it
            // can keep extending under the home indicator.
            .clipped()
            .paneBackground(Color(.systemBackground).opacity(0.72))
            .animation(.easeInOut(duration: 0.2), value: session.mode)
        }
        .paneBackground(Color(.systemGroupedBackground))
        .onAppear {
            store.recordOpened(recipe: currentRecipe)
            calculate()
        }
        .onChange(of: quantity) { _, _ in
            saveBatchSettings()
            calculate()
        }
        .onChange(of: singleBatchSize) { _, _ in
            saveBatchSettings()
            calculate()
        }
        .onChange(of: session.ingredientPercents) { _, _ in calculate() }
        .onChange(of: session.extraIngredientAmounts) { _, _ in calculate() }
        .onChange(of: session.ingredientTemps) { _, _ in calculate() }
        .onChange(of: session.prefermentIngredientPercents) { _, _ in calculate() }
        .onChange(of: session.ingredientWeights) { _, _ in calculate() }
        .onChange(of: session.prefermentIngredientWeights) { _, _ in calculate() }
        .onChange(of: session.prefermentTotalPercent) { _, _ in calculate() }
        .sheet(isPresented: $showingAddPreferment) {
            AddPrefermentView(recipe: currentRecipe) { preferment, removedYeastName in
                session.pendingPreferment = preferment
                session.pendingRemovedYeastName = removedYeastName
                session.prefermentRemoved = false
                resetPrefermentSessionOverrides()
            }
            .environment(store)
        }
        .alert(String(localized: "preferment.remove.confirm_title", defaultValue: "Remove Preferment?"), isPresented: $showingRemovePrefermentConfirmation) {
            Button(String(localized: "action.remove", defaultValue: "Remove"), role: .destructive) { removePreferment() }
            Button(String(localized: "action.cancel", defaultValue: "Cancel"), role: .cancel) { }
        } message: {
            Text(String(localized: "preferment.remove.confirm_message", defaultValue: "Its flour and water fold back into the main dough. Total hydration stays the same."))
        }
    }

    var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                recipeHeading
                Spacer(minLength: 0)
                recipeActionsMenu
            }
            HStack(alignment: .top, spacing: 12) {
                if session.mode == .recipe {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 16) {
                            modePicker
                            batchMetrics
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            modePicker
                            ViewThatFits(in: .horizontal) {
                                batchMetrics
                                VStack(alignment: .leading, spacing: 3) {
                                    batchMetricLabels
                                }
                            }
                        }
                    }
                } else {
                    modePicker
                }

                Spacer(minLength: 0)
                sessionNoteButton
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background {
            Color.clear
                .liquidGlassSurface(
                    in: Rectangle(),
                    tint: tabletHeaderTint
                )
        }
    }

    var recipeHeading: some View {
        HStack(spacing: 10) {
            CollectionAvatar(collection: currentRecipe.collection, size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(currentRecipe.name)
                    .font(.title2.bold())
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(DefaultLocalization.collectionName(currentRecipe.collection))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    var modePicker: some View {
        Picker("Mode", selection: modeBinding) {
            ForEach(RecipeSessionMode.allCases, id: \.self) { mode in
                Text(mode.title).tag(mode)
            }
        }
        .pickerStyle(.segmented)
        .frame(idealWidth: 170, maxWidth: 200)
    }

    var recipeActionsMenu: some View {
        Menu {
            Button("Edit", systemImage: "pencil", action: onEdit)
            Button("Copy", systemImage: "plus.square.on.square", action: onCopy)
            Button("Share", systemImage: "square.and.arrow.up", action: onShare)
            Button("History", systemImage: "clock.arrow.circlepath", action: onHistory)
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.title3)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Recipe Actions")
    }

    var recipeFocus: some View {
        GeometryReader { proxy in
            if let split = workspaceColumnSplit(in: proxy) {
                HStack(alignment: .top, spacing: 0) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Ingredients").font(.headline)
                        ScrollView { ingredientsContent }
                    }
                    .frame(width: split.leadingWidth)

                    Divider()
                        .frame(width: split.gutter)

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Instructions").font(.headline)
                        ScrollView { instructionsContent }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Ingredients").font(.headline)
                        ingredientsContent
                        Text("Instructions").font(.headline)
                            .padding(.top, 6)
                        instructionsContent
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                }
            }
        }
    }

    func workspaceColumnSplit(in proxy: GeometryProxy) -> (leadingWidth: CGFloat, gutter: CGFloat)? {
        guard !dynamicTypeSize.isAccessibilitySize else { return nil }
        let fold: CGRect?
        if #available(iOS 27.1, *) {
            // Match the physical hinge even when flat or when the side insets are asymmetric.
            fold = proxy.reservedRegions(kind: .division, options: .includeInactive)
                .map(\.frame)
                .first { $0.height > $0.width && $0.midX > 0 && $0.midX < proxy.size.width }
        } else {
            fold = nil
        }
        let gutter = max(24, (fold?.width ?? 0) + 12)
        let midpoint = fold?.midX ?? proxy.size.width / 2
        let leadingWidth = midpoint - 20 - gutter / 2
        let trailingWidth = proxy.size.width - midpoint - 20 - gutter / 2
        guard min(leadingWidth, trailingWidth) >= 224 else { return nil }
        return (leadingWidth, gutter)
    }

    var batchMetrics: some View {
        HStack(spacing: 12) {
            batchMetricLabels
        }
    }

    @ViewBuilder
    var batchMetricLabels: some View {
        batchMetric("Quantity", value: quantity.formatted(), accessibilityLabel: "Quantity")
        batchMetric("Each", value: weightFormatter.format(weight: singleBatchSize), accessibilityLabel: "Single Batch Size")
        batchMetric("Total", value: weightFormatter.format(weight: totalBatchSize), accessibilityLabel: "Total Batch Size")
    }

    func batchMetric(_ title: LocalizedStringKey, value: String, accessibilityLabel: LocalizedStringKey) -> some View {
        HStack(spacing: 4) {
            Text(title)
                .foregroundStyle(.secondary)
            Text(value)
                .monospacedDigit()
                .fontWeight(.semibold)
        }
        .font(.subheadline)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(accessibilityLabel))
        .accessibilityValue(value)
    }

    var ingredientsContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let prefermentRecipe {
                ingredientSection(
                    title: prefermentRecipe.preferment.name,
                    trailing: weightFormatter.format(weight: prefermentRecipe.preferment.weight),
                    ingredients: prefermentRecipe.preferment.ingredients,
                    keyPrefix: "preferment"
                )
                finalDoughSection(preferment: prefermentRecipe.preferment)
            } else {
                ingredientSection(ingredients: finalDoughIngredients, keyPrefix: "dough")
            }

            if !extraIngredients.isEmpty {
                extraIngredientSection
            }

            if let error = calculationError {
                Text(error)
                    .font(.callout)
                    .foregroundStyle(.red)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    func ingredientSection(
        title: String? = nil,
        trailing: String? = nil,
        ingredients: [CalculatedIngredient],
        keyPrefix: String
    ) -> some View {
        let names = ingredients.map(\.name)
        return VStack(alignment: .leading, spacing: 0) {
            if let title {
                HStack {
                    Text(title)
                        .font(.headline)
                    Spacer()
                    if let trailing {
                        Text(trailing)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.bottom, 8)
            }

            ForEach(Array(ingredients.enumerated()), id: \.offset) { index, ingredient in
                let key = "\(keyPrefix):\(ingredient.name)"
                ingredientWeightRow(
                    name: ingredient.name,
                    grams: ingredient.weight,
                    key: names.firstIndex(of: ingredient.name) == index ? key : "\(key):\(index)"
                )
            }
        }
        .padding(16)
        .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color(.separator), lineWidth: 1)
        }
    }

    func finalDoughSection(preferment: CalculatedPreferment) -> some View {
        let ingredients = finalDoughIngredients
        let names = ingredients.map(\.name)
        return VStack(alignment: .leading, spacing: 0) {
            Text("Final Dough")
                .font(.headline)
                .padding(.bottom, 8)
            ForEach(Array(ingredients.enumerated()), id: \.offset) { index, ingredient in
                let prefermentWeight = preferment.ingredients.first { $0.name == ingredient.name }?.weight ?? 0
                let key = "dough:\(ingredient.name)"
                ingredientWeightRow(
                    name: ingredient.name,
                    grams: ingredient.weight - prefermentWeight,
                    key: names.firstIndex(of: ingredient.name) == index ? key : "\(key):\(index)"
                )
            }
            ingredientRow(name: preferment.name, amount: weightFormatter.format(weight: preferment.weight))
        }
        .padding(16)
        .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color(.separator), lineWidth: 0.7)
        }
    }

    var extraIngredientSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Additional Ingredients")
                .font(.headline)
                .padding(.bottom, 8)
            ForEach(extraIngredients, id: \.name) { ingredient in
                if let amount = ingredient.extraAmount, let unit = ingredient.extraUnit {
                    ingredientRow(name: ingredient.name, amount: VolumeUnitFormatter.format(amount: amount, unit: unit))
                }
            }
        }
        .padding(16)
        .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color(.separator), lineWidth: 0.7)
        }
    }

    func ingredientRow(name: String, amount: String) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(name)
                    .lineLimit(2)
                Spacer(minLength: 12)
                Text(amount)
                    .fontWeight(.semibold)
                    .multilineTextAlignment(.trailing)
            }
            .padding(.vertical, 7)
            Divider()
        }
    }

    func ingredientWeightRow(name: String, grams: Double, key: String) -> some View {
        let units = IngredientUnitCycle.units(for: name, grams: grams)
        let currentUnit = session.ingredientDisplayUnits[key] ?? "grams"
        let amount = IngredientUnitCycle.display(grams: grams, unit: currentUnit, name: name)
        return ingredientRow(name: name, amount: amount)
            .contentShape(Rectangle())
            .onTapGesture {
                guard let units else { return }
                let index = units.firstIndex(of: currentUnit) ?? 0
                session.ingredientDisplayUnits[key] = units[(index + 1) % units.count]
            }
            .accessibilityAddTraits(units == nil ? [] : .isButton)
            .accessibilityHint(units == nil ? "" : String(localized: "Double-tap to cycle units"))
    }

    @ViewBuilder
    var instructionsContent: some View {
        if currentRecipe.instructions.isEmpty {
            ContentUnavailableView("No Instructions", systemImage: "list.number")
        } else {
            instructionRows
        }
    }

    var instructionRows: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Array(currentRecipe.instructions.enumerated()), id: \.offset) { index, instruction in
                HStack(alignment: .top, spacing: 12) {
                    Text("\(index + 1)")
                        .font(.headline)
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .background(.tint, in: Circle())
                    Text(instruction.step)
                        .font(.body)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(14)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 8))
            }
        }
    }

    var sessionNoteButton: some View {
        Button {
            noteSaveError = nil
            showingSessionNote = true
        } label: {
            Label("Session Note", systemImage: "note.text")
        }
        .buttonStyle(.bordered)
        .accessibilityIdentifier("sessionNoteButton")
        .popover(isPresented: $showingSessionNote, arrowEdge: .top) {
            sessionNoteEditor
        }
    }

    var sessionNoteEditor: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Session Note")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                TextField("Crumb, timing, temperature, substitutions...", text: $session.noteText, axis: .vertical)
                    .lineLimit(3...6)
                    .textFieldStyle(.plain)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 8))
                    .accessibilityIdentifier("sessionNoteField")

                if let noteSaveError {
                    Text(noteSaveError)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }

                HStack {
                    Spacer()
                    Button("Save Note") {
                        saveNote()
                    }
                    .buttonStyle(.borderedProminent)
                    .tabletProminentButtonChrome()
                    .disabled(session.noteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("saveNoteButton")
                }
            }
            .padding(16)
        }
        .frame(idealWidth: 340, idealHeight: 200)
        .scrollDismissesKeyboard(.interactively)
    }

    var adjustFocus: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    batchAdjustments
                    if let error = calculationError {
                        Text(error)
                            .font(.callout)
                            .foregroundStyle(.red)
                    }
                    if let split = workspaceColumnSplit(in: proxy), hasSupportingAdjustments {
                        HStack(alignment: .top, spacing: split.gutter) {
                            mainDoughAdjustPanel
                                .frame(width: split.leadingWidth)
                            supportingAdjustments
                        }
                    } else {
                        mainDoughAdjustPanel
                        if hasSupportingAdjustments {
                            supportingAdjustments
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
            }
            .scrollDismissesKeyboard(.interactively)
        }
    }

    var batchAdjustments: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                quantityControl.fixedSize(horizontal: true, vertical: false)
                singleBatchSizeControl.fixedSize(horizontal: true, vertical: false)
                batchTotal.fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 0)
                setBatchDefaultsButton
                    .fixedSize(horizontal: true, vertical: false)
            }
            VStack(alignment: .leading, spacing: 2) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        quantityControl.fixedSize(horizontal: true, vertical: false)
                        singleBatchSizeControl.fixedSize(horizontal: true, vertical: false)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        quantityControl
                        singleBatchSizeControl
                    }
                }
                HStack(spacing: 8) {
                    batchTotal
                        .padding(.vertical, 4)
                    Spacer(minLength: 0)
                    setBatchDefaultsButton
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 2)
        .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 8))
    }

    @ViewBuilder
    var setBatchDefaultsButton: some View {
        if currentOverrides().hasAnyOverride {
            Button("Set as Default") {
                showingSetAsDefaultConfirmation = true
            }
            .buttonStyle(.bordered)
            .frame(minHeight: 44)
            .accessibilityIdentifier("setAsDefaultButton")
            .confirmationDialog("Set as Default", isPresented: $showingSetAsDefaultConfirmation, titleVisibility: .visible) {
                Button("Set as Default") {
                    setAsDefault()
                }
                Button("Cancel", role: .cancel) { }
            } message: {
                Text(overrideDiff ?? "No changes to apply.")
            }
        }
    }

    var batchTotal: some View {
        batchMetric("Total", value: weightFormatter.format(weight: totalBatchSize), accessibilityLabel: "Total Batch Size")
    }

    var hasSupportingAdjustments: Bool {
        effectivePreferment != nil || canAddPreferment || hasTemperatures
    }

    var supportingAdjustments: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let preferment = effectivePreferment {
                prefermentAdjustPanel(preferment: preferment)
            } else if canAddPreferment {
                addPrefermentPanel
            }
            if hasTemperatures {
                temperatureAdjustPanel
            }
        }
    }

    var quantityControl: some View {
        HStack(spacing: 2) {
            Text("Quantity")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Button {
                quantity = max(1, quantity - 1)
            } label: {
                Image(systemName: "minus")
            }
            .buttonStyle(BatchStepperButtonStyle())
            .disabled(quantity <= 1)
            .accessibilityLabel("Decrease quantity")

            TextField("1", value: quantityBinding, format: .number)
                .keyboardType(.numberPad)
                .modifier(BatchNumberFieldStyle())
                .frame(width: max(44, batchQuantityFieldWidth))
                .accessibilityLabel("Quantity")
                .accessibilityIdentifier("doughCountField")

            Button {
                quantity = min(99, quantity + 1)
            } label: {
                Image(systemName: "plus")
            }
            .buttonStyle(BatchStepperButtonStyle())
            .disabled(quantity >= 99)
            .accessibilityLabel("Increase quantity")
        }
    }

    var quantityBinding: Binding<Int> {
        Binding(
            get: { quantity },
            set: { quantity = min(99, max(1, $0)) }
        )
    }

    var addPrefermentPanel: some View {
        adjustPanel(title: String(localized: "calculator.preferment.add_panel_title", defaultValue: "Preferment")) {
            Text(String(localized: "calculator.preferment.add_panel_body", defaultValue: "Carve out part of this dough into a poolish, biga, or starter. Total hydration stays the same."))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.bottom, 4)
            Button {
                showingAddPreferment = true
            } label: {
                Label(String(localized: "calculator.preferment.add_button", defaultValue: "Add Preferment"), systemImage: "plus")
                    .frame(maxWidth: .infinity)
            }
            .accessibilityIdentifier("addPrefermentButton")
        }
    }

    func prefermentAdjustPanel(preferment: Preferment) -> some View {
        adjustPanel(title: {
            HStack {
                Text(String(format: String(localized: "calculator.preferment.section_title", defaultValue: "Preferment: %@"), preferment.name))
                    .font(.headline)
                Spacer()
                Button(role: .destructive) {
                    showingRemovePrefermentConfirmation = true
                } label: {
                    Text(String(localized: "calculator.preferment.remove_button", defaultValue: "Remove"))
                        .font(.subheadline)
                }
                .accessibilityIdentifier("removePrefermentButton")
            }
        }) {
            adjustInputRow(
                title: "Flour of Total",
                placeholder: preferment.flourPercentage,
                value: $session.prefermentTotalPercent,
                unit: percentFormatter.percentSymbol
            )
            ForEach(Array(preferment.ingredients.enumerated()), id: \.offset) { index, ingredient in
                if isWeightRecipe {
                    adjustInputRow(
                        title: ingredient.name,
                        placeholder: ingredient.defaultWeight ?? 0,
                        value: Binding(
                            get: { session.prefermentIngredientWeights[index] },
                            set: { session.prefermentIngredientWeights[index] = $0 }
                        ),
                        unit: String(localized: "unit.grams.short", defaultValue: "g")
                    )
                } else if ingredient.isFlour {
                    adjustReadOnlyRow(
                        title: ingredient.name,
                        value: percentFormatter.format(percent: ingredient.defaultPercentage)
                    )
                } else {
                    adjustInputRow(
                        title: ingredient.name,
                        placeholder: ingredient.defaultPercentage,
                        value: Binding(
                            get: { session.prefermentIngredientPercents[index] },
                            set: { session.prefermentIngredientPercents[index] = $0 }
                        ),
                        unit: percentFormatter.percentSymbol
                    )
                }
            }
        }
    }

    var mainDoughAdjustPanel: some View {
        adjustPanel(title: isWeightRecipe ? "Main Dough Weights" : "Main Dough") {
            ForEach(Array(currentRecipe.ingredients.enumerated()), id: \.offset) { index, ingredient in
                if ingredient.extraAmount != nil || session.pendingRemovedYeastName == ingredient.name {
                    EmptyView()
                } else if isWeightRecipe {
                    adjustInputRow(
                        title: ingredient.name,
                        placeholder: ingredient.defaultWeight ?? 0,
                        value: Binding(
                            get: { session.ingredientWeights[index] },
                            set: { session.ingredientWeights[index] = $0 }
                        ),
                        unit: String(localized: "unit.grams.short", defaultValue: "g")
                    )
                } else if ingredient.isFlour {
                    adjustReadOnlyRow(
                        title: ingredient.name,
                        value: percentFormatter.format(percent: ingredient.defaultPercentage)
                    )
                } else {
                    adjustInputRow(
                        title: ingredient.name,
                        placeholder: ingredient.defaultPercentage,
                        value: Binding(
                            get: { session.ingredientPercents[index] },
                            set: { session.ingredientPercents[index] = $0 }
                        ),
                        unit: percentFormatter.percentSymbol
                    )
                }
            }

            if hasAdditionalIngredients {
                Text("Additional Ingredients")
                    .font(.caption)
                    .textCase(.uppercase)
                    .foregroundStyle(.secondary)
                    .padding(.top, 10)
                ForEach(Array(currentRecipe.ingredients.enumerated()), id: \.offset) { index, ingredient in
                    if ingredient.extraUnit == Ingredient.unmeasuredExtraUnit {
                        adjustReadOnlyRow(title: ingredient.name, value: "")
                    } else if let amount = ingredient.extraAmount, let unit = ingredient.extraUnit {
                        adjustInputRow(
                            title: ingredient.name,
                            placeholder: amount,
                            value: Binding(
                                get: { session.extraIngredientAmounts[index] },
                                set: { session.extraIngredientAmounts[index] = $0 }
                            ),
                            unit: VolumeUnitFormatter.label(unit: unit, amount: session.extraIngredientAmounts[index] ?? amount)
                        )
                    }
                }
            }
        }
    }

    var temperatureAdjustPanel: some View {
        adjustPanel(title: "Temperature") {
            ForEach(Array(currentRecipe.ingredients.enumerated()), id: \.offset) { index, ingredient in
                if let temperature = ingredient.temperature, session.pendingRemovedYeastName != ingredient.name {
                    adjustInputRow(
                        title: ingredient.name,
                        placeholder: temperature.value,
                        value: Binding(
                            get: { session.ingredientTemps[index] },
                            set: { session.ingredientTemps[index] = $0 }
                        ),
                        unit: settings.preferredTemp().localizedSymbol
                    )
                }
            }
            if let preferment = effectivePreferment {
                ForEach(Array(preferment.ingredients.enumerated()), id: \.offset) { index, ingredient in
                    if let temperature = ingredient.temperature {
                        adjustInputRow(
                            title: "\(preferment.name) – \(ingredient.name)",
                            placeholder: temperature.value,
                            value: Binding(
                                get: { session.ingredientTemps[1000 + index] },
                                set: { session.ingredientTemps[1000 + index] = $0 }
                            ),
                            unit: settings.preferredTemp().localizedSymbol
                        )
                    }
                }
            }
        }
    }

    func adjustPanel<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        adjustPanel(title: { Text(title).font(.headline) }, content: content)
    }

    func adjustPanel<TitleContent: View, Content: View>(
        @ViewBuilder title: () -> TitleContent,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            title()
            VStack(alignment: .leading, spacing: 0) {
                content()
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color(.separator), lineWidth: 0.7)
        }
    }

    func adjustInputRow(title: String, placeholder: Double, value: Binding<Double?>, unit: String) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text(title)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 4) {
                    TextField(
                        String(format: "%.4g", placeholder),
                        value: value,
                        format: .number
                    )
                    .multilineTextAlignment(.trailing)
                    .keyboardType(.decimalPad)
                    .textFieldStyle(.plain)
                    .frame(width: 70)
                    .padding(.horizontal, 7)
                    .frame(minHeight: 44)
                    .background {
                        RoundedRectangle(cornerRadius: 6)
                            .fill(Color(.secondarySystemGroupedBackground))
                            .padding(.vertical, 6)
                    }
                    .accessibilityLabel(title)
                    Text(unit)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 18, alignment: .leading)
                }
                .environment(\.layoutDirection, .leftToRight)
            }
            .font(.subheadline)
            .frame(minHeight: 44)
            Divider()
        }
    }

    func adjustReadOnlyRow(title: String, value: String) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(title)
                    .lineLimit(2)
                Spacer(minLength: 10)
                Text(value)
                    .fontWeight(.semibold)
                    .foregroundStyle(.secondary)
            }
            .font(.subheadline)
            .frame(minHeight: 44)
            Divider()
        }
    }

    var singleBatchSizeControl: some View {
        HStack(spacing: 2) {
            Text("Each")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TabletRepeatButton(systemImage: "minus") {
                decrementSingleBatchSize()
            }
            .accessibilityLabel("Decrease single batch size")

            HStack(spacing: 2) {
                TextField(currentRecipe.defaultWeight.formatted(.number),
                          value: $session.singleDoughWeight,
                          format: .number)
                    .keyboardType(.decimalPad)
                    .modifier(BatchNumberFieldStyle())
                    .frame(width: batchWeightFieldWidth)
                    .accessibilityLabel("Single Batch Size")
                    .accessibilityIdentifier("singleBatchSizeField")
                Text(String(localized: "unit.grams.short", defaultValue: "g"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .environment(\.layoutDirection, .leftToRight)

            TabletRepeatButton(systemImage: "plus") {
                incrementSingleBatchSize()
            }
            .accessibilityLabel("Increase single batch size")
        }
    }

    var singleBatchSizeStep: Double {
        switch abs(singleBatchSize) {
        case ..<10:
            1
        case ..<100:
            5
        case ..<500:
            10
        case ..<1_000:
            25
        default:
            50
        }
    }

    var tabletHeaderTint: Color {
        Color(.systemBackground).opacity(colorScheme == .dark ? 0.28 : 0.34)
    }

    func incrementSingleBatchSize() {
        singleBatchSize += singleBatchSizeStep
    }

    func decrementSingleBatchSize() {
        singleBatchSize = max(1, singleBatchSize - singleBatchSizeStep)
    }

    func calculate() {
        do {
            calculatedRecipe = try calculator.calculate(
                ingredients: measuredIngredients(),
                preferment: measuredPreferment(),
                recipe: currentRecipe,
                totalWeight: totalBatchSize
            )
            calculationError = nil
        } catch CalculationError.finalDoughNegativeValue(let name, let value) {
            calculationError = String(
                format: String(localized: "calculator.error.final_dough_negative", defaultValue: "Calculated final dough %@ weight is %@. Please adjust input."),
                name,
                weightFormatter.format(weight: value)
            )
        } catch CalculationError.prefermentNegativeValue(let name, let value) {
            calculationError = String(
                format: String(localized: "calculator.error.preferment_negative", defaultValue: "Calculated preferment %@ weight is %@. Please adjust input."),
                name,
                weightFormatter.format(weight: value)
            )
        } catch {
            calculationError = String(localized: "calculator.error.unexpected", defaultValue: "An unexpected calculation error occurred.")
        }
    }

    func measuredIngredients() -> [MeasuredIngredient] {
        currentRecipe.ingredients.enumerated().compactMap { index, ingredient in
            if session.pendingRemovedYeastName == ingredient.name { return nil }
            var temperature = ingredient.temperature
            if let rawTemp = session.ingredientTemps[index] {
                temperature = Temperature(value: rawTemp, measurement: settings.preferredTemp())
            }
            return MeasuredIngredient(
                ingredient: ingredient,
                percent: session.ingredientPercents[index] ?? ingredient.defaultPercentage,
                temperature: temperature,
                weight: session.ingredientWeights[index] ?? ingredient.defaultWeight,
                extraAmountOverride: session.extraIngredientAmounts[index]
            )
        }
    }

    func measuredPreferment() -> MeasuredPreferment? {
        guard let preferment = effectivePreferment else { return nil }
        return MeasuredPreferment(
            ingredients: preferment.ingredients.enumerated().map { index, ingredient in
                var temperature = ingredient.temperature
                if let rawTemp = session.ingredientTemps[1000 + index] {
                    temperature = Temperature(value: rawTemp, measurement: settings.preferredTemp())
                }
                return MeasuredIngredient(
                    ingredient: ingredient,
                    percent: session.prefermentIngredientPercents[index] ?? ingredient.defaultPercentage,
                    temperature: temperature,
                    weight: session.prefermentIngredientWeights[index] ?? ingredient.defaultWeight
                )
            },
            name: preferment.name,
            flourPercentage: session.prefermentTotalPercent ?? preferment.flourPercentage
        )
    }

    func saveBatchSettings() {
        UserDefaults.standard.set(quantity, forKey: TabletBakeSessionKeys.quantity(for: currentRecipe))
        UserDefaults.standard.set(singleBatchSize, forKey: TabletBakeSessionKeys.singleBatchSize(for: currentRecipe))
    }

    func saveNote() {
        let text = session.noteText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        do {
            try store.addNote(text, to: currentRecipe)
            session.noteText = ""
            showingSessionNote = false
        } catch {
            noteSaveError = String(localized: "calculated.error.save_note", defaultValue: "Could not save this note.")
        }
    }

    /// Undoes a preferment added earlier this session, or - for the recipe's
    /// actual stored preferment - marks it removed for this session.
    func removePreferment() {
        if session.pendingPreferment != nil {
            session.pendingPreferment = nil
            session.pendingRemovedYeastName = nil
        } else {
            session.prefermentRemoved = true
        }
        resetPrefermentSessionOverrides()
    }

    func resetPrefermentSessionOverrides() {
        session.prefermentIngredientPercents = [:]
        session.prefermentIngredientWeights = [:]
        session.prefermentTotalPercent = nil
        calculate()
    }

    func currentOverrides() -> CalculatorOverrides {
        CalculatorOverrides(
            ingredientPercents: session.ingredientPercents,
            ingredientWeights: session.ingredientWeights,
            ingredientTemps: session.ingredientTemps,
            prefermentIngredientPercents: session.prefermentIngredientPercents,
            prefermentIngredientWeights: session.prefermentIngredientWeights,
            prefermentTotalPercent: session.prefermentTotalPercent,
            singleDoughWeight: singleBatchSize == currentRecipe.defaultWeight ? nil : singleBatchSize,
            extraIngredientAmounts: session.extraIngredientAmounts,
            temperatureMeasurement: settings.preferredTemp(),
            pendingPreferment: session.pendingPreferment,
            pendingRemovedYeastName: session.pendingRemovedYeastName,
            prefermentRemoved: session.prefermentRemoved
        )
    }

    func setAsDefault() {
        do {
            try store.setAsDefault(recipe: currentRecipe, overrides: currentOverrides())
            store.refresh()
            // These are now baked into the stored recipe `currentRecipe` resolves to - clear
            // them so a later "Remove" tap treats the (now real) preferment as stored rather
            // than as an undo of this already-committed pending add.
            session.pendingPreferment = nil
            session.pendingRemovedYeastName = nil
            session.prefermentRemoved = false
        } catch {
            calculationError = String(localized: "calculated.error.set_default", defaultValue: "Could not update this recipe's default values.")
        }
    }
}

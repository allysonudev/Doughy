//
//  CalculatorView.swift
//  Doughy

import SwiftUI

/// The active recipe's inputs and draft survive changes between compact and expanded layouts.
@Observable
final class RecipeBakeSession {
    var mode: RecipeSessionMode = .recipe
    var doughCount: Int?
    var singleDoughWeight: Double?
    var ingredientPercents: [Int: Double] = [:]
    var extraIngredientAmounts: [Int: Double] = [:]
    var ingredientTemps: [Int: Double] = [:]
    var prefermentIngredientPercents: [Int: Double] = [:]
    var ingredientWeights: [Int: Double] = [:]
    var prefermentIngredientWeights: [Int: Double] = [:]
    var prefermentTotalPercent: Double?
    var ingredientDisplayUnits: [String: String] = [:]
    var pendingPreferment: Preferment?
    var pendingRemovedYeastName: String?
    var prefermentRemoved = false
    var noteText = ""
    var lastSavedNoteText: String?
    var tweakText: String?

    func currentRecipe(in store: RecipeStore, fallback recipe: any RecipeProtocol) -> any RecipeProtocol {
        return store.collections
            .first { $0.name == recipe.collection }?
            .recipes.first { $0.name == recipe.name } ?? recipe
    }

    func resetIngredientAdjustmentsAfterEdit() {
        ingredientPercents = [:]
        extraIngredientAmounts = [:]
        ingredientTemps = [:]
        prefermentIngredientPercents = [:]
        ingredientWeights = [:]
        prefermentIngredientWeights = [:]
        prefermentTotalPercent = nil
        ingredientDisplayUnits = [:]
        pendingPreferment = nil
        pendingRemovedYeastName = nil
        prefermentRemoved = false
        tweakText = nil
    }
}

struct CalculatorView: View {
    let recipe: any RecipeProtocol
    @Bindable var session: RecipeBakeSession
    let onEdit: (any RecipeProtocol) -> Void
    let onCopy: (any RecipeProtocol) -> Void
    let onShare: (any RecipeProtocol) -> Void
    @Environment(RecipeStore.self) var store
    @Environment(\.colorScheme) var colorScheme

    @State var calculatedRecipe: (any CalculatedRecipeProtocol)?
    @State var calculationError: String?
    @State var actionError: String?
    @State var showingHistory = false
    @State var showingAddPreferment = false
    @State var showingRemovePrefermentConfirmation = false
    @State var sharedBy: String? = nil
    @State var sharedNote: String? = nil
    @State var noteExpanded: Bool = true
    @State var showingSetAsDefaultConfirmation = false

    /// Ingredients sit at the top of the Recipe-mode scroll. Once the bottom-most ingredient row
    /// scrolls off the top, a floating bar fades in; tapping it expands the ingredient list above
    /// that bar. `ingredientsVisible` is driven by that row's `onAppear`/`onDisappear` — the only
    /// scroll signal `List`/`Form` reliably delivers to its rows (preferences and
    /// `onScrollVisibilityChange` never fire for List rows).
    @State var ingredientsExpanded = false
    @State var ingredientsDragOffset: CGFloat = 0
    @State var ingredientsVisible = true

    var ingredientsOffscreen: Bool { !ingredientsVisible }
    var ingredientsPeekBarHeight: CGFloat { 52 }
    var ingredientsPanelExpandedHeight: CGFloat { 360 }
    var ingredientsPanelHeight: CGFloat {
        guard ingredientsExpanded else { return 0 }
        if ingredientsDragOffset >= 0 {
            return max(0, ingredientsPanelExpandedHeight - ingredientsDragOffset)
        } else {
            return ingredientsPanelExpandedHeight - ingredientsDragOffset
        }
    }

    var noteExpandedKey: String { "sharedNoteExpanded_\(currentRecipe.collection)_\(currentRecipe.name)" }

    let calculator = Calculator.shared
    let settings = Settings.shared
    let weightFormatter = WeightFormatter.shared
    let percentFormatter = PercentFormatter.shared
    let tempFormatter = TemperatureFormatter.shared
    let densityStore = IngredientDensityStore.shared
    let conversionStore = IngredientConversionStore.shared

    var currentRecipe: any RecipeProtocol {
        session.currentRecipe(in: store, fallback: recipe)
    }

    var prefermentRecipe: PrefermentRecipe? { currentRecipe as? PrefermentRecipe }
    var preferment: Preferment? { prefermentRecipe?.preferment }
    /// The preferment as it stands this session: the stored one, unless the
    /// user added or removed one via the Adjust tab without saving yet.
    var effectivePreferment: Preferment? {
        if session.prefermentRemoved { return nil }
        return session.pendingPreferment ?? preferment
    }
    var canAddPreferment: Bool {
        effectivePreferment == nil && PrefermentTool.hasFlourWaterYeast(currentRecipe)
    }
    var hasTemps: Bool { currentRecipe.containsVariableTemps() }
    var isWeightRecipe: Bool { currentRecipe.measurementMode == .weight }
    var effectiveWeight: Double { session.singleDoughWeight ?? currentRecipe.defaultWeight }
    var effectiveDoughCount: Int { max(session.doughCount ?? 1, 1) }
    var totalWeight: Double { effectiveWeight * Double(effectiveDoughCount) }
    var hasAdditionalIngredients: Bool {
        currentRecipe.ingredients.contains { $0.extraAmount != nil }
    }

    var calculatedPrefermentRecipe: CalculatedPrefermentRecipe? {
        calculatedRecipe as? CalculatedPrefermentRecipe
    }

    var extraIngredients: [CalculatedIngredient] {
        calculatedRecipe?.ingredients.filter { $0.extraAmount != nil } ?? []
    }

    /// The `0.0001`g threshold below which a final-dough amount is treated as
    /// nothing rather than a real, if tiny, quantity - matches the tolerance
    /// `Calculator` uses to shrug off the same floating-point noise.
    static let negligibleWeight = 0.0001

    var doughIngredients: [CalculatedIngredient] {
        guard let calculatedRecipe else { return [] }
        return calculatedRecipe.ingredients.filter { ingredient in
            guard ingredient.extraAmount == nil else { return false }
            // Once a preferment claims effectively all of an ingredient, the final
            // dough's share of it rounds to zero (or a hair negative, from summing
            // two independently-computed weights) - hide that row instead of
            // showing a phantom "0g"/"-0g" line for an ingredient that's really
            // just living entirely in the preferment now.
            guard let prefermentWeight = calculatedPrefermentRecipe?.preferment.ingredients
                .first(where: { $0.name == ingredient.name })?.weight else { return true }
            return ingredient.weight - prefermentWeight > Self.negligibleWeight
        }
    }

    var overrideDiff: String? {
        RecipeDiff.summarize(from: RecipeSnapshot(from: currentRecipe), to: currentOverrides().applied(to: currentRecipe))
    }

    var combinedNoteText: String {
        let tweaks = tweakText.trimmingCharacters(in: .whitespacesAndNewlines)
        let notes = session.noteText.trimmingCharacters(in: .whitespacesAndNewlines)
        return [tweaks, notes].filter { !$0.isEmpty }.joined(separator: "\n")
    }

    var tweakText: String {
        get { session.tweakText ?? overrideDiff ?? "" }
        nonmutating set { session.tweakText = newValue }
    }

    var body: some View {
        ZStack(alignment: .top) {
            calculatorNavigationBackdrop

            content
                .safeAreaInset(edge: .top) {
                    Color.clear.frame(height: calculatorTopChromeHeight)
                }
                .overlay(alignment: .bottom) {
                    if session.mode == .recipe && calculatedRecipe != nil && ingredientsOffscreen {
                        ZStack(alignment: .bottom) {
                            if ingredientsExpanded {
                                Color.black.opacity(0.001)
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        collapseIngredientsPeek()
                                    }
                                    .simultaneousGesture(
                                        DragGesture(minimumDistance: 8)
                                            .onChanged { _ in
                                                collapseIngredientsPeek()
                                            }
                                    )
                                    .transition(.opacity)
                            }
                            ingredientsPeekOverlay
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    }
                }
                .animation(.easeInOut(duration: 0.2), value: ingredientsOffscreen)

            modePickerBar
        }
        .navigationTitle(currentRecipe.name)
        .navigationBarTitleDisplayMode(.inline)
        .calculatorNavigationGlass()
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        onShare(currentRecipe)
                    } label: {
                        Label("Share", systemImage: "square.and.arrow.up")
                    }
                    .accessibilityIdentifier("calculatorShareButton")

                    Button {
                        showingHistory = true
                    } label: {
                        Label("History", systemImage: "clock.arrow.circlepath")
                    }
                    .accessibilityIdentifier("historyButton")

                    Button {
                        onCopy(currentRecipe)
                    } label: {
                        Label("Copy", systemImage: "plus.square.on.square")
                    }
                    .accessibilityIdentifier("calculatorCopyButton")

                    Button {
                        onEdit(currentRecipe)
                    } label: {
                        Label("Edit", systemImage: "pencil")
                    }
                    .accessibilityIdentifier("calculatorEditButton")
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("Recipe Actions")
                .accessibilityIdentifier("calculatorActionsMenu")
            }
        }
        .navigationDestination(isPresented: $showingHistory) {
            RecipeHistoryView(recipe: currentRecipe)
        }
        .sheet(isPresented: $showingAddPreferment) {
            AddPrefermentView(recipe: currentRecipe) { preferment, removedYeastName in
                session.pendingPreferment = preferment
                session.pendingRemovedYeastName = removedYeastName
                session.prefermentRemoved = false
                resetPrefermentSessionOverrides()
            }
            .environment(store)
        }
        .alert("Something Went Wrong", isPresented: Binding(
            get: { actionError != nil },
            set: { if !$0 { actionError = nil } }
        )) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(actionError ?? "")
        }
        .alert(String(localized: "preferment.remove.confirm_title", defaultValue: "Remove Preferment?"), isPresented: $showingRemovePrefermentConfirmation) {
            Button(String(localized: "action.remove", defaultValue: "Remove"), role: .destructive) { removePreferment() }
            Button(String(localized: "action.cancel", defaultValue: "Cancel"), role: .cancel) { }
        } message: {
            Text(String(localized: "preferment.remove.confirm_message", defaultValue: "Its flour and water fold back into the main dough. Total hydration stays the same."))
        }
        .onAppear {
            store.recordOpened(recipe: currentRecipe)
            loadSharedNote()
            calculate()
        }
        .onChange(of: session.doughCount) { _, _ in calculate() }
        .onChange(of: session.singleDoughWeight) { _, _ in calculateAndRefreshTweakText() }
        .onChange(of: session.ingredientPercents) { _, _ in calculateAndRefreshTweakText() }
        .onChange(of: session.extraIngredientAmounts) { _, _ in calculateAndRefreshTweakText() }
        .onChange(of: session.ingredientTemps) { _, _ in calculateAndRefreshTweakText() }
        .onChange(of: session.prefermentIngredientPercents) { _, _ in calculateAndRefreshTweakText() }
        .onChange(of: session.ingredientWeights) { _, _ in calculateAndRefreshTweakText() }
        .onChange(of: session.prefermentIngredientWeights) { _, _ in calculateAndRefreshTweakText() }
        .onChange(of: session.prefermentTotalPercent) { _, _ in calculateAndRefreshTweakText() }
        .onChange(of: ingredientsOffscreen) { _, offscreen in
            if !offscreen {
                ingredientsExpanded = false
            }
        }
        .onChange(of: session.mode) { _, newMode in
            if newMode != .recipe {
                ingredientsExpanded = false
            }
        }
    }

    var modePicker: some View {
        Picker("Mode", selection: $session.mode) {
            Text(RecipeSessionMode.recipe.title)
                .tag(RecipeSessionMode.recipe)
                .accessibilityIdentifier("recipeModeButton")
            Text(RecipeSessionMode.adjust.title)
                .tag(RecipeSessionMode.adjust)
                .accessibilityIdentifier("adjustModeButton")
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("recipeSessionModePicker")
    }

    var modePickerBar: some View {
        VStack(spacing: 0) {
            modePicker
                .padding(.horizontal)
                .padding(.vertical, 10)
            Divider()
        }
        .background {
            Color.clear
                .liquidGlassSurface(
                    in: Rectangle(),
                    tint: calculatorChromeTint
                )
        }
    }

    var calculatorChromeTint: Color {
        Color(.systemBackground).opacity(colorScheme == .dark ? 0.28 : 0.34)
    }

    var calculatorTopChromeHeight: CGFloat { 61 }

    var calculatorNavigationBackdrop: some View {
        Color(.systemGroupedBackground)
            .opacity(colorScheme == .dark ? 0.86 : 0.92)
            .frame(height: 160)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .ignoresSafeArea(edges: .top)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    @ViewBuilder
    var content: some View {
        ZStack {
            recipeContent
                .opacity(session.mode == .recipe ? 1 : 0)
                .allowsHitTesting(session.mode == .recipe)
                .accessibilityHidden(session.mode != .recipe)

            adjustContent
                .opacity(session.mode == .adjust ? 1 : 0)
                .allowsHitTesting(session.mode == .adjust)
                .accessibilityHidden(session.mode != .adjust)
        }
    }


}

enum RecipeSessionMode: CaseIterable {
    case recipe
    case adjust

    var title: LocalizedStringResource {
        switch self {
        case .recipe: "Recipe"
        case .adjust: LocalizedStringResource("Adjust", defaultValue: "Tweak")
        }
    }
}

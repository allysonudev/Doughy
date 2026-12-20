//
//  CalculatorView+Actions.swift
//  Doughy
//

import SwiftUI

extension CalculatorView {
    // MARK: - Actions

    func loadSharedNote() {
        let entries = store.historyEntries(for: currentRecipe)
        sharedBy = entries
            .first { $0.kind == .note && $0.text.hasPrefix("Shared by ") }
            .map { String($0.text.dropFirst("Shared by ".count)) }
        sharedNote = entries
            .first { $0.kind == .note && $0.text.hasPrefix("Share note: ") }
            .map { String($0.text.dropFirst("Share note: ".count)) }
        if let saved = UserDefaults.standard.object(forKey: noteExpandedKey) as? Bool {
            noteExpanded = saved
        }
    }

    func saveNote() {
        let text = combinedNoteText
        guard !text.isEmpty else { return }
        do {
            try store.addNote(text, to: currentRecipe)
            session.lastSavedNoteText = text
        } catch {
            actionError = String(localized: "calculated.error.save_note", defaultValue: "Could not save this note.")
        }
    }

    /// Undoes a preferment added earlier this session, or - for the recipe's
    /// actual stored preferment - marks it removed for this session. Either
    /// way nothing is written until "Set as Default".
    func removePreferment() {
        if session.pendingPreferment != nil {
            session.pendingPreferment = nil
            session.pendingRemovedYeastName = nil
        } else {
            session.prefermentRemoved = true
        }
        resetPrefermentSessionOverrides()
    }

    /// Clears preferment-ingredient overrides, whose indices point into
    /// whichever preferment array was on screen when they were set - stale
    /// once that preferment is replaced or removed this session.
    func resetPrefermentSessionOverrides() {
        session.prefermentIngredientPercents = [:]
        session.prefermentIngredientWeights = [:]
        session.prefermentTotalPercent = nil
        calculateAndRefreshTweakText()
    }

    func setAsDefault() {
        do {
            try store.setAsDefault(recipe: currentRecipe, overrides: currentOverrides())
            tweakText = ""
            store.refresh()
        } catch {
            actionError = String(localized: "calculated.error.set_default", defaultValue: "Could not update this recipe's default values.")
        }
    }

    func calculateAndRefreshTweakText() {
        calculate()
        session.tweakText = nil
    }

    func calculate() {
        let ingredients = buildMeasuredIngredients()
        let preferment = buildMeasuredPreferment()

        do {
            calculatedRecipe = try calculator.calculate(
                ingredients: ingredients,
                preferment: preferment,
                recipe: currentRecipe,
                totalWeight: totalWeight
            )
            calculationError = nil
        } catch CalculationError.finalDoughNegativeValue(let name, let value) {
            calculatedRecipe = nil
            calculationError = String(
                format: String(localized: "calculator.error.final_dough_negative", defaultValue: "Calculated final dough %@ weight is %@. Please adjust input."),
                name,
                weightFormatter.format(weight: value)
            )
        } catch CalculationError.prefermentNegativeValue(let name, let value) {
            calculatedRecipe = nil
            calculationError = String(
                format: String(localized: "calculator.error.preferment_negative", defaultValue: "Calculated preferment %@ weight is %@. Please adjust input."),
                name,
                weightFormatter.format(weight: value)
            )
        } catch {
            calculatedRecipe = nil
            calculationError = String(localized: "calculator.error.unexpected", defaultValue: "An unexpected calculation error occurred.")
        }
    }

    func currentOverrides() -> CalculatorOverrides {
        CalculatorOverrides(
            ingredientPercents: session.ingredientPercents,
            ingredientWeights: session.ingredientWeights,
            ingredientTemps: session.ingredientTemps,
            prefermentIngredientPercents: session.prefermentIngredientPercents,
            prefermentIngredientWeights: session.prefermentIngredientWeights,
            prefermentTotalPercent: session.prefermentTotalPercent,
            singleDoughWeight: session.singleDoughWeight,
            extraIngredientAmounts: session.extraIngredientAmounts,
            temperatureMeasurement: settings.preferredTemp(),
            pendingPreferment: session.pendingPreferment,
            pendingRemovedYeastName: session.pendingRemovedYeastName,
            prefermentRemoved: session.prefermentRemoved
        )
    }

    func buildMeasuredIngredients() -> [MeasuredIngredient] {
        currentRecipe.ingredients.enumerated().compactMap { index, ingredient in
            if session.pendingRemovedYeastName == ingredient.name { return nil }
            let percent = session.ingredientPercents[index] ?? ingredient.defaultPercentage
            var temp = ingredient.temperature
            if let rawTemp = session.ingredientTemps[index] {
                temp = Temperature(value: rawTemp, measurement: settings.preferredTemp())
            }
            return MeasuredIngredient(
                ingredient: ingredient,
                percent: percent,
                temperature: temp,
                weight: session.ingredientWeights[index] ?? ingredient.defaultWeight,
                extraAmountOverride: session.extraIngredientAmounts[index]
            )
        }
    }

    func buildMeasuredPreferment() -> MeasuredPreferment? {
        guard let effectivePreferment else { return nil }
        let fermentPercent = session.prefermentTotalPercent ?? effectivePreferment.flourPercentage
        let fermentIngredients = effectivePreferment.ingredients.enumerated().map { index, ingredient in
            let percent = session.prefermentIngredientPercents[index] ?? ingredient.defaultPercentage
            var temp = ingredient.temperature
            if let rawTemp = session.ingredientTemps[1000 + index] {
                temp = Temperature(value: rawTemp, measurement: settings.preferredTemp())
            }
            return MeasuredIngredient(
                ingredient: ingredient,
                percent: percent,
                temperature: temp,
                weight: session.prefermentIngredientWeights[index] ?? ingredient.defaultWeight
            )
        }
        return MeasuredPreferment(ingredients: fermentIngredients, name: effectivePreferment.name, flourPercentage: fermentPercent)
    }
}

//
//  APISpendCard.swift
//  Nudge
//
//  The card in Settings with what the API key has spent this month. A tap steps
//  through budgets to compare it with. A budget only colors the card: it never
//  stops a request.
//

import SwiftUI

struct APISpendCard: View {
    @ObservedObject var spendStore: APISpendStore

    @State private var isHovering = false

    private var hasBudget: Bool { spendStore.monthlyBudget > 0 }
    private var isOverBudget: Bool { hasBudget && spendStore.dollarsThisMonth > spendStore.monthlyBudget }

    private var budgetText: String {
        guard hasBudget else { return "Tap to set a monthly budget" }
        let budget = String(format: "$%.0f", spendStore.monthlyBudget)
        return isOverBudget ? "Over your \(budget) budget" : "of your \(budget) budget"
    }

    var body: some View {
        Button(action: spendStore.chooseNextBudget) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Spent this month")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(DS.Colors.textPrimary)
                    Spacer()
                    Text(spendStore.formattedTotal)
                        .font(.system(size: 12, weight: .semibold))
                        .monospacedDigit()
                        .foregroundColor(isOverBudget ? DS.Colors.notchDictating : DS.Colors.textPrimary)
                }

                if hasBudget {
                    budgetBar
                }

                HStack {
                    Text(budgetText)
                    Spacer()
                    Text("Estimate from this Mac")
                }
                .font(.system(size: 11))
                .foregroundColor(DS.Colors.textTertiary)
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: DS.CornerRadius.panelCard, style: .continuous)
                    .fill(DS.Colors.panelCard)
            )
            .overlay(
                RoundedRectangle(cornerRadius: DS.CornerRadius.panelCard, style: .continuous)
                    .strokeBorder(Color.white.opacity(isHovering ? 0.2 : 0), lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointerCursor()
        .onHover { isHovering = $0 }
        // A new month may have begun since the last request
        .onAppear { spendStore.readCurrentMonth() }
        .help("Counted from Nudge's own requests. Your Claude Console has the real bill.")
    }

    private var budgetBar: some View {
        GeometryReader { geometry in
            let spentFraction = min(1, spendStore.dollarsThisMonth / spendStore.monthlyBudget)
            ZStack(alignment: .leading) {
                Capsule().fill(DS.Colors.panelSelectedTab)
                Capsule()
                    .fill(isOverBudget ? DS.Colors.notchDictating : DS.Colors.notchThinking)
                    .frame(width: geometry.size.width * spentFraction)
            }
        }
        .frame(height: 6)
    }
}

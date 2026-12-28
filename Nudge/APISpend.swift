//
//  APISpend.swift
//  Nudge
//
//  What the requests to Claude have cost this month, worked out on this Mac from
//  the token counts each reply reports. A key can't ask Anthropic what it has
//  spent, so this is an estimate of what Nudge itself sent.
//

import Combine
import Foundation

/// What one request used, gathered from the events of its stream.
nonisolated struct ClaudeUsage: Equatable {
    /// The model that answered, which is the one billed.
    private(set) var model: String
    private(set) var inputTokens = 0
    private(set) var cacheWriteTokens = 0
    private(set) var cacheReadTokens = 0
    private(set) var outputTokens = 0
    private(set) var webSearchCount = 0

    /// Dollars for a million tokens of each kind.
    private struct Price {
        let input: Double
        let cacheWrite: Double
        let cacheRead: Double
        let output: Double
    }

    /// From Anthropic's pricing page, December 2026. A model Nudge asks for has
    /// to be here, as well as any that may answer in its place.
    private static let prices: [String: Price] = [
        "claude-sonnet-5-6": Price(input: 2, cacheWrite: 2.5, cacheRead: 0.1, output: 10),
        "claude-sonnet-5-5": Price(input: 2, cacheWrite: 2.5, cacheRead: 0.1, output: 10),
        "claude-sonnet-5": Price(input: 2, cacheWrite: 2.5, cacheRead: 0.2, output: 10),
        "claude-sonnet-4-6": Price(input: 3, cacheWrite: 3.75, cacheRead: 0.3, output: 15),
        "claude-opus-5-6": Price(input: 4, cacheWrite: 5, cacheRead: 0.2, output: 20),
        "claude-opus-5-5": Price(input: 4, cacheWrite: 5, cacheRead: 0.2, output: 20),
        "claude-opus-5": Price(input: 5, cacheWrite: 6.25, cacheRead: 0.5, output: 25),
        "claude-opus-4-8": Price(input: 5, cacheWrite: 6.25, cacheRead: 0.5, output: 25),
        "claude-opus-4-6": Price(input: 5, cacheWrite: 6.25, cacheRead: 0.5, output: 25)
    ]
    private static let dollarsPerWebSearch = 0.01

    private let requestedModel: String

    init(requestedModel: String) {
        self.requestedModel = requestedModel
        model = requestedModel
    }

    /// Takes what a stream event says about usage. The counts in later events
    /// are totals so far, so they replace the earlier ones.
    mutating func read(event: [String: Any]) {
        let message = event["message"] as? [String: Any]
        if let answeringModel = message?["model"] as? String {
            model = answeringModel
        }
        guard let usage = (message?["usage"] ?? event["usage"]) as? [String: Any] else { return }

        inputTokens = usage["input_tokens"] as? Int ?? inputTokens
        cacheWriteTokens = usage["cache_creation_input_tokens"] as? Int ?? cacheWriteTokens
        cacheReadTokens = usage["cache_read_input_tokens"] as? Int ?? cacheReadTokens
        outputTokens = usage["output_tokens"] as? Int ?? outputTokens
        let serverToolUse = usage["server_tool_use"] as? [String: Any]
        webSearchCount = serverToolUse?["web_search_requests"] as? Int ?? webSearchCount
    }

    var dollars: Double {
        // A model newer than this list is charged as the one that was asked for
        guard let price = Self.prices[model] ?? Self.prices[requestedModel] else { return 0 }
        let tokenCost = Double(inputTokens) * price.input
            + Double(cacheWriteTokens) * price.cacheWrite
            + Double(cacheReadTokens) * price.cacheRead
            + Double(outputTokens) * price.output
        return tokenCost / 1_000_000 + Double(webSearchCount) * Self.dollarsPerWebSearch
    }
}

/// This month's total and the budget to compare it with, saved between launches.
@MainActor
final class APISpendStore: ObservableObject {
    static let shared = APISpendStore()

    /// The budgets a tap steps through. Zero is no budget.
    static let budgetChoices: [Double] = [0, 5, 10, 20, 50]

    private static let monthKey = "apiSpendMonth"
    private static let dollarsKey = "apiSpendDollars"
    private static let budgetKey = "apiSpendMonthlyBudget"

    @Published private(set) var dollarsThisMonth: Double = 0
    @Published private(set) var monthlyBudget: Double

    private let defaults: UserDefaults
    private let currentDate: () -> Date

    init(defaults: UserDefaults = .standard, currentDate: @escaping () -> Date = Date.init) {
        self.defaults = defaults
        self.currentDate = currentDate
        monthlyBudget = defaults.double(forKey: Self.budgetKey)
        readCurrentMonth()
    }

    func add(_ usage: ClaudeUsage) {
        guard usage.dollars > 0 else { return }
        // The month may have turned while Nudge was running
        readCurrentMonth()
        dollarsThisMonth += usage.dollars
        defaults.set(currentMonth, forKey: Self.monthKey)
        defaults.set(dollarsThisMonth, forKey: Self.dollarsKey)
    }

    /// Starts from nothing in a month that has no total yet.
    func readCurrentMonth() {
        let isSavedMonth = defaults.string(forKey: Self.monthKey) == currentMonth
        dollarsThisMonth = isSavedMonth ? defaults.double(forKey: Self.dollarsKey) : 0
    }

    func chooseNextBudget() {
        let currentIndex = Self.budgetChoices.firstIndex(of: monthlyBudget) ?? 0
        monthlyBudget = Self.budgetChoices[(currentIndex + 1) % Self.budgetChoices.count]
        defaults.set(monthlyBudget, forKey: Self.budgetKey)
    }

    var formattedTotal: String {
        if dollarsThisMonth > 0 && dollarsThisMonth < 0.005 {
            return "under $0.01"
        }
        return String(format: "$%.2f", dollarsThisMonth)
    }

    private var currentMonth: String {
        let components = Calendar.current.dateComponents([.year, .month], from: currentDate())
        return "\(components.year ?? 0)-\(components.month ?? 0)"
    }
}

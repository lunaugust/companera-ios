import Foundation

struct Qwen35Exchange: Identifiable, Equatable, Sendable {
    let id = UUID()
    let user: String
    let assistant: String
}

struct Qwen35BudgetedContext {
    let system: String
    let history: [Qwen35Exchange]
    let tokenCount: Int
    let removedExchanges: Int
    let noteShortened: Bool
}

enum Qwen35BudgetError: Error { case questionTooLong }

enum Qwen35ContextBudget {
    static let inputLimit = 4096 - 512

    /// `count` must render the exact model template, including role tokens and
    /// the generation prefix. The latest question is always passed separately.
    static func fit(instructions: String, note: String, history: [Qwen35Exchange], question: String,
                    noteHeading: String = CompanionPrompt.spanishNotesHeading,
                    count: (String, [Qwen35Exchange], String) throws -> Int) throws -> Qwen35BudgetedContext {
        let original = note.trimmingCharacters(in: .whitespacesAndNewlines)
        var reference = original
        var retained = history
        while true {
            let system = reference.isEmpty ? instructions : instructions + "\n\n" + noteHeading + "\nPerfil.md:\n" + reference
            let tokens = try count(system, retained, question)
            if tokens <= inputLimit {
                return Qwen35BudgetedContext(system: system, history: retained, tokenCount: tokens,
                    removedExchanges: history.count - retained.count, noteShortened: reference != original)
            }
            if !retained.isEmpty { retained.removeFirst() }
            else if !reference.isEmpty { reference = String(reference.prefix(reference.count / 2)) }
            else { throw Qwen35BudgetError.questionTooLong }
        }
    }
}

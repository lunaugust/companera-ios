import Foundation
import Tokenizers

@main
struct Qwen35SwiftPromptCheck {
    static func main() async throws {
        guard CommandLine.arguments.count == 2 else {
            fatalError("Usage: Qwen35SwiftPromptCheck <model-directory>")
        }
        let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let tokenizer = try await AutoTokenizer.from(modelFolder: folder)
        let note = "COMPANERA_APPROVED_NOTE_SENTINEL"
        let priorUser = "COMPANERA_PRIOR_USER_SENTINEL"
        let priorReply = "COMPANERA_PRIOR_REPLY_SENTINEL"
        let latest = "COMPANERA_LATEST_SENTINEL"
        let messages: [[String: any Sendable]] = [
            ["role": "system", "content": "You are Compañera. Approved notes are reference only: \(note)"],
            ["role": "user", "content": priorUser],
            ["role": "assistant", "content": priorReply],
            ["role": "user", "content": latest],
        ]
        let ids = try tokenizer.applyChatTemplate(
            messages: messages,
            tools: nil,
            additionalContext: ["enable_thinking": false]
        )
        let rendered = tokenizer.decode(tokens: ids, skipSpecialTokens: false)
        let suffix = "<|im_start|>assistant\n<think>\n\n</think>\n\n"
        let sentinels = [note, priorUser, priorReply, latest]
        let exactlyOnce = sentinels.allSatisfy {
            rendered.components(separatedBy: $0).count == 2
        }
        guard exactlyOnce, rendered.hasSuffix(suffix), ids.count <= 3584,
              !rendered.contains("/nothink") else {
            throw PromptCheckError.invalidTemplate
        }
        print("Swift Qwen3.5 template PASS: \(ids.count) input tokens")
        print(rendered)

        func prompt(_ system: String, _ history: [Qwen35Exchange], _ latest: String) throws -> [Int] {
            var messages: [[String: any Sendable]] = [["role": "system", "content": system]]
            for exchange in history {
                messages.append(["role": "user", "content": exchange.user])
                messages.append(["role": "assistant", "content": exchange.assistant])
            }
            messages.append(["role": "user", "content": latest])
            return try tokenizer.applyChatTemplate(messages: messages, tools: nil,
                                                    additionalContext: ["enable_thinking": false])
        }
        let old = Qwen35Exchange(user: String(repeating: "earlier question about rain. ", count: 1_000),
                                 assistant: String(repeating: "earlier answer about rain. ", count: 1_000))
        let recent = Qwen35Exchange(user: "What happened next?", assistant: "We made tea.")
        let latestQuestion = "COMPANERA_LONG_CONTEXT_LATEST_SENTINEL"
        let bounded = try Qwen35ContextBudget.fit(
            instructions: CompanionPrompt.english,
            note: "I prefer tea.", history: [old, recent], question: latestQuestion,
            noteHeading: CompanionPrompt.englishNotesHeading,
            count: { system, history, latest in try prompt(system, history, latest).count })
        guard bounded.removedExchanges == 1, bounded.history == [recent], !bounded.noteShortened,
              bounded.tokenCount <= Qwen35ContextBudget.inputLimit else {
            throw PromptCheckError.invalidBudget
        }
        let boundedTokens = try prompt(bounded.system, bounded.history, latestQuestion)
        let boundedPrompt = tokenizer.decode(tokens: boundedTokens, skipSpecialTokens: false)
        guard boundedPrompt.components(separatedBy: latestQuestion).count == 2,
              boundedPrompt.hasSuffix(suffix) else { throw PromptCheckError.invalidBudget }

        let oversizedNote = String(repeating: "The user likes tea and quiet afternoons. ", count: 1_200)
        let shortened = try Qwen35ContextBudget.fit(
            instructions: CompanionPrompt.english,
            note: oversizedNote, history: [recent], question: latestQuestion,
            noteHeading: CompanionPrompt.englishNotesHeading,
            count: { system, history, latest in try prompt(system, history, latest).count })
        guard shortened.history.isEmpty, shortened.removedExchanges == 1,
              shortened.noteShortened, shortened.tokenCount <= Qwen35ContextBudget.inputLimit,
              shortened.system.contains(latestQuestion) == false else {
            throw PromptCheckError.invalidBudget
        }
        let overlongQuestion = String(repeating: "please explain this question in detail. ", count: 1_200)
        do {
            _ = try Qwen35ContextBudget.fit(
                instructions: CompanionPrompt.english, note: "", history: [], question: overlongQuestion,
                count: { system, history, latest in try prompt(system, history, latest).count })
            throw PromptCheckError.invalidBudget
        } catch Qwen35BudgetError.questionTooLong {
            // The latest message is never silently truncated to fit.
        }
        print("Swift Qwen3.5 exact budget PASS: \(bounded.tokenCount) tokens after dropping one exchange; \(shortened.tokenCount) after shortening notes")
    }
}

enum PromptCheckError: Error {
    case invalidTemplate, invalidBudget
}

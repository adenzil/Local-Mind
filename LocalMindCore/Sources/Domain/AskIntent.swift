import Foundation

public enum AskIntent: Sendable {
    case keywordLookup, question

    public init(_ input: String) {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let isBareTerm = text.contains { $0.isLetter || $0.isNumber } && text.allSatisfy {
            $0.isLetter || $0.isNumber || "-_./".contains($0)
        }
        self = isBareTerm ? .keywordLookup : .question
    }
}

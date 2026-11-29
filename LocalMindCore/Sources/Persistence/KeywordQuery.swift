import Domain
import Foundation

struct KeywordQuery {
    let expression: String
    let identifiers: [String]
    let identifierOnly: Bool

    init?(_ input: String) {
        let stopWords: Set<String> = ["a", "an", "and", "are", "can", "does", "for", "how", "i", "in",
                                      "is", "me", "of", "on", "the", "to", "what", "when", "where", "which",
                                      "who", "with", "der", "die", "das", "ist", "und", "was", "wie", "wo"]
        let matches = String(input.prefix(1200)).matches(of: /"([^"]+)"|([^\s"]+)/).prefix(24)
        var terms: [String] = []
        var fallback: [String] = []
        var identifiers: [String] = []

        for match in matches {
            let raw = String(match.1 ?? match.2 ?? "").lowercased()
            let words = raw.split { !$0.isLetter && !$0.isNumber }
            guard !words.isEmpty else { continue }
            let phrase = "\"" + words.joined(separator: " ") + "\""

            let termIdentifiers = ExactIdentifier.inQuery(raw)
            identifiers.append(contentsOf: termIdentifiers)
            if match.1 != nil || !termIdentifiers.isEmpty {
                terms.append(phrase)
            } else {
                for word in words {
                    let token = "\"\(word)\""
                    fallback.append(token)
                    if !stopWords.contains(String(word)) { terms.append(token) }
                }
            }
        }
        if terms.isEmpty { terms = fallback }
        guard !terms.isEmpty else { return nil }
        expression = terms.joined(separator: " OR ")
        self.identifiers = identifiers
        let trimmed = input.lowercased().trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"")))
        identifierOnly = identifiers.count == 1 && identifiers.first == trimmed
    }
}

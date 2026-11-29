import Domain
import Testing

@Suite struct AskIntentTests {
    @Test(arguments: ["kino", "  Kino \n", "INV-2026-00429", "日本語", "Bühne", "xxxxxxx"])
    func bareTermsUseKeywordLookup(_ input: String) {
        #expect(AskIntent(input) == .keywordLookup)
    }

    @Test(arguments: ["Kino?", "Kino heute?", "what is kino", "?", ""])
    func questionsKeepAnswerGeneration(_ input: String) {
        #expect(AskIntent(input) == .question)
    }
}

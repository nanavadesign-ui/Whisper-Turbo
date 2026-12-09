import Foundation

/// Extra punctuation at the end of a phrase.
///
/// Whisper large-v3-turbo regularly loses "?" and "!", especially on short
/// phrases. The model prompt (`promptTokens`) helps but does not guarantee
/// the result, so a careful safety net is added: if there is no mark at the end,
/// a full stop is added; if the phrase starts with a question word (or contains
/// the Russian particle "ли"), a question mark is put even in place of an already placed full stop.
enum Punctuation {
    private static let terminal: Set<Character> = [".", "!", "?", "…"]
    private static let closing: Set<Character> = ["\"", "'", "»", "”", "’", ")", "]", "}"]
    private static let sentenceEnding: Set<Character> = [",", ";", ":", "—", "-"]

    static func improve(_ text: String, language: String?) -> String {
        var result = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = result.first else { return result }
        if first.isLowercase {
            result = first.uppercased() + String(result.dropFirst())
        }

        // Split off trailing quotes/brackets: the mark must go before them.
        var end = result.endIndex
        var closers = ""
        while end > result.startIndex {
            let index = result.index(before: end)
            let character = result[index]
            guard closing.contains(character) else { break }
            closers = String(character) + closers
            end = index
        }
        guard end > result.startIndex else { return result }

        let lastIndex = result.index(before: end)
        let last = result[lastIndex]
        let sentence = String(result[..<end])

        if terminal.contains(last) {
            // A full stop instead of a question is a common mistake of the turbo model.
            let tail = lastSentence(of: sentence)
            if last == ".", !tail.contains(","), isQuestion(tail, language: language) {
                return String(result[..<lastIndex]) + "?" + String(result[end...])
            }
            return result
        }
        if sentenceEnding.contains(last) {
            return result
        }

        let mark = isQuestion(lastSentence(of: sentence), language: language) ? "?" : "."
        return sentence + closers + mark
    }

    /// The last sentence of the text. A question word at the start of the first sentence ("Can we move it? I will send notes.")
    /// must not turn the end of the whole text into a question. A sentence boundary is a mark and a space after it,
    /// so "3.5" and abbreviations like "e.g." are not split.
    static func lastSentence(of sentence: String) -> String {
        var text = sentence
        if let last = text.last, terminal.contains(last) { text.removeLast() }
        var start = text.startIndex
        var index = text.startIndex
        while index < text.endIndex {
            let next = text.index(after: index)
            if terminal.contains(text[index]), next < text.endIndex, text[next].isWhitespace {
                start = next
            }
            index = next
        }
        return String(text[start...]).trimmingCharacters(in: .whitespaces)
    }

    private static func isQuestion(_ sentence: String, language: String?) -> Bool {
        let lower = sentence.lowercased()
        var words = lower.split(whereSeparator: { !$0.isLetter && $0 != "-" }).map(String.init)
        guard !words.isEmpty else { return false }

        // Russian "А ты придёшь?" / "Ну что, поехали?": look at the word after the introductory one.
        let leadIns: Set<String> = ["а", "и", "но", "ну", "так", "ой", "ох"]
        if let first = words.first, leadIns.contains(first), words.count > 1 {
            words.removeFirst()
        }
        guard let firstWord = words.first else { return false }

        let code = language ?? (lower.unicodeScalars.contains { (0x0400...0x04FF).contains($0.value) } ? "ru" : "en")

        switch code {
        case "ru", "uk":
            if russianQuestionWords.contains(firstWord) { return true }
            return words.contains("ли")
        case "en":
            return englishQuestionWords.contains(firstWord)
        case "de":
            return germanQuestionWords.contains(firstWord)
        case "es":
            return spanishQuestionWords.contains(firstWord)
        case "fr":
            return frenchQuestionWords.contains(firstWord)
        default:
            return false
        }
    }

    private static let russianQuestionWords: Set<String> = [
        "кто", "что", "где", "когда", "куда", "откуда", "почему", "зачем", "как",
        "какой", "какая", "какое", "какие", "какого", "какому", "каким", "каком",
        "какую", "каких", "сколько", "чей", "чья", "чьё", "чьи", "который",
        "которая", "которое", "которые", "разве", "неужели", "можно", "нельзя",
        "стоит", "правда"
    ]

    private static let englishQuestionWords: Set<String> = [
        "what", "who", "whom", "whose", "where", "when", "why", "how", "which",
        "is", "are", "was", "were", "am", "do", "does", "did", "can", "could",
        "will", "would", "should", "shall", "may", "might", "have", "has", "had"
    ]

    private static let germanQuestionWords: Set<String> = [
        "wer", "was", "wo", "wann", "warum", "wieso", "weshalb", "wie", "welche",
        "welcher", "welches", "welchen", "welchem", "wohin", "woher", "ist", "sind",
        "war", "waren", "bin", "bist", "hast", "habt", "haben", "hatte", "kann",
        "kannst", "können", "könnte", "darf", "darfst", "soll", "sollst", "will",
        "willst", "muss", "musst", "möchtest", "möchten", "gibt"
    ]

    private static let spanishQuestionWords: Set<String> = [
        "quién", "quiénes", "dónde", "cuándo", "porqué", "cómo", "cuánto", "cuánta",
        "cuántos", "cuántas", "cuál", "cuáles", "hay", "está", "están", "eres", "es",
        "son", "tienes", "tiene", "puedes", "puede"
    ]

    private static let frenchQuestionWords: Set<String> = [
        "qui", "quoi", "où", "quand", "pourquoi", "comment", "combien", "quel",
        "quelle", "quels", "quelles", "est-ce", "est", "sont", "as", "avez", "ai",
        "peut", "peux", "pouvez", "veux", "voulez", "vas", "allez"
    ]
}

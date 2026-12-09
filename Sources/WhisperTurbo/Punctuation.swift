import Foundation

/// Дополнительная расстановка знаков в конце фразы.
///
/// Whisper large-v3-turbo регулярно теряет «?» и «!» — особенно на коротких
/// фразах. Подсказка модели (`promptTokens`) помогает, но не гарантирует
/// результат, поэтому включаем аккуратную страховку: если в конце нет знака —
/// ставим точку; если фраза начинается с вопросительного слова (или содержит
/// «ли») — ставим вопросительный знак даже вместо уже поставленной точки.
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

        // Отделяем хвостовые кавычки/скобки: знак должен встать перед ними.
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
            // Точка вместо вопроса — частая ошибка turbo-модели.
            if last == ".", !sentence.contains(","), isQuestion(sentence, language: language) {
                return String(result[..<lastIndex]) + "?" + String(result[end...])
            }
            return result
        }
        if sentenceEnding.contains(last) {
            return result
        }

        let mark = isQuestion(sentence, language: language) ? "?" : "."
        return sentence + closers + mark
    }

    private static func isQuestion(_ sentence: String, language: String?) -> Bool {
        let lower = sentence.lowercased()
        var words = lower.split(whereSeparator: { !$0.isLetter && $0 != "-" }).map(String.init)
        guard !words.isEmpty else { return false }

        // «А ты придёшь?», «Ну что, поехали?» — смотрим на слово после вводного.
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

import Foundation

/// Lê a frase falada sem depender do modelo da Apple, que pode estar desligado no aparelho:
/// acha o valor (em algarismos ou por extenso), diz se a frase fala mesmo de um gasto e tira
/// uma descrição curta. "Meu computador está com 10% de bateria" não é gasto; "fui na loja de
/// roupas e gastei R$50 no crédito" é, com valor 50 e descrição "Loja de roupas".
struct SpokenExpense {
    private(set) var amount: Decimal?
    private(set) var description: String?
    /// A frase tem cara de gasto: valor em dinheiro ("reais", "R$"), verbo ("gastei", "paguei")
    /// ou forma de pagamento ("no pix", "no crédito").
    private(set) var hasExpenseCue = false
    /// Frase curta só com o quê e quanto ("Uber 23,50"): vale como gasto se o modelo não disser o contrário.
    private(set) var isTerse = false

    /// Para guardar sem internet, quando não dá para perguntar ao modelo.
    var looksLikeExpense: Bool {
        amount != nil && (hasExpenseCue || isTerse)
    }

    /// `cardDigits` são os finais dos cartões ("final 1234" não é valor). `ignoredNames` são nomes
    /// de cartões e contas: "no Nubank" é a forma de pagar, não a descrição.
    init(_ transcript: String, cardDigits: Set<String> = [], ignoredNames: [String] = []) {
        let tokens = Self.tokens(in: transcript)
        let keys = Set(tokens.map(\.key))

        hasExpenseCue = !keys.isDisjoint(with: Self.moneyUnits)
            || !keys.isDisjoint(with: Self.spendingVerbs)
            || !keys.isDisjoint(with: Self.paymentWords)
            || keys.contains("r$")
        isTerse = tokens.count <= 4
        amount = Self.bestAmount(in: tokens, cardDigits: cardDigits)

        let ignored = Set(ignoredNames.flatMap { Self.tokens(in: $0).map(\.key) })
            .subtracting(["cartao", "conta", "banco", "bank", "credito", "debito", "de", "do", "da", "e"])
        description = Self.description(in: tokens, ignoring: ignored)
    }

    // MARK: - Palavras

    private struct Token {
        let text: String
        let key: String
    }

    private static let moneyUnits: Set<String> = [
        "reais", "real", "conto", "contos", "pila", "pilas", "pau", "paus", "mangos", "centavos", "centavo",
    ]

    private static let spendingVerbs: Set<String> = [
        "gastei", "gastou", "gastamos", "gastaram", "gastar", "gasto", "gastos",
        "paguei", "pagou", "pagamos", "pagaram", "pagar", "pago",
        "comprei", "comprou", "compramos", "compraram", "comprar", "compra", "compras",
        "custou", "custaram", "custa", "custam", "saiu", "sairam", "deu", "deram", "ficou", "ficaram",
        "torrei", "desembolsei", "transferi", "mandei", "passei", "abasteci", "almocei", "jantei",
        "lanchei", "pedi", "assinei", "renovei", "recarreguei", "coloquei",
    ]

    private static let paymentWords: Set<String> = [
        "pix", "cartao", "credito", "debito", "boleto", "dinheiro", "especie", "parcelado", "parcelei",
        "fatura", "transferencia", "ted",
    ]

    /// Depois do número, indicam que não é dinheiro: "10% de bateria", "10 horas", "3 vezes".
    private static let nonMoneyUnits: Set<String> = [
        "%", "porcento", "hora", "horas", "h", "minuto", "minutos", "min", "segundo", "segundos",
        "dia", "dias", "semana", "semanas", "mes", "meses", "ano", "anos", "grau", "graus",
        "km", "quilometro", "quilometros", "metro", "metros", "gb", "giga", "gigas", "mb", "kg",
        "quilo", "quilos", "grama", "gramas", "g", "litro", "litros", "l", "vez", "vezes", "x",
        "parcela", "parcelas", "pessoa", "pessoas", "andar", "andares",
    ]

    /// Antes do número, indicam data, hora ou identificação: "dia 10", "às 10", "final 1234".
    private static let nonMoneyBefore: Set<String> = [
        "dia", "as", "numero", "final", "n", "andar", "parcela", "versao", "iphone", "capitulo",
    ]

    /// O que pode vir logo depois de um valor. Outra palavra ("3 maçãs") indica quantidade.
    private static let amountFollowers: Set<String> = [
        "no", "na", "nos", "nas", "num", "numa", "em", "de", "do", "da", "dos", "das", "com",
        "pro", "pra", "para", "pelo", "pela", "por", "e", "hoje", "ontem", "anteontem", "agora",
        "la", "ai", "so", "mais", "ao", "a", "o", "que", "foi",
    ]

    private static let numberWords: [String: (value: Int, rank: Int)] = [
        "um": (1, 1), "uma": (1, 1), "dois": (2, 1), "duas": (2, 1), "tres": (3, 1), "quatro": (4, 1),
        "cinco": (5, 1), "seis": (6, 1), "sete": (7, 1), "oito": (8, 1), "nove": (9, 1),
        "dez": (10, 1), "onze": (11, 1), "doze": (12, 1), "treze": (13, 1), "quatorze": (14, 1),
        "catorze": (14, 1), "quinze": (15, 1), "dezesseis": (16, 1), "dezessete": (17, 1),
        "dezoito": (18, 1), "dezenove": (19, 1),
        "vinte": (20, 2), "trinta": (30, 2), "quarenta": (40, 2), "cinquenta": (50, 2),
        "sessenta": (60, 2), "setenta": (70, 2), "oitenta": (80, 2), "noventa": (90, 2),
        "cem": (100, 3), "cento": (100, 3), "duzentos": (200, 3), "duzentas": (200, 3),
        "trezentos": (300, 3), "quatrocentos": (400, 3), "quinhentos": (500, 3), "seiscentos": (600, 3),
        "setecentos": (700, 3), "oitocentos": (800, 3), "novecentos": (900, 3),
    ]

    private static func tokens(in text: String) -> [Token] {
        text.matches(of: /[Rr]\$|[\p{L}\d]+(?:[.,]\d+)*|%/).map { match in
            let text = String(match.output)
            let key = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "pt_BR"))
            return Token(text: text, key: key)
        }
    }

    // MARK: - Valor

    private struct Candidate {
        let value: Decimal
        let start: Int
        let score: Int
    }

    private static func bestAmount(in tokens: [Token], cardDigits: Set<String>) -> Decimal? {
        var candidates: [Candidate] = []
        var index = 0
        while index < tokens.count {
            guard let number = number(in: tokens, at: index) else {
                index += 1
                continue
            }
            defer { index = number.end }

            let key = tokens[index].key
            let previous = index > 0 ? tokens[index - 1].key : nil
            let next = number.integerEnd < tokens.count ? tokens[number.integerEnd].key : nil
            let afterNext = number.integerEnd + 1 < tokens.count ? tokens[number.integerEnd + 1].key : nil
            let unitFollows = next.map(moneyUnits.contains) ?? false
            let currencyBefore = previous == "r$"

            if cardDigits.contains(key) { continue }
            if let next, nonMoneyUnits.contains(next) || (next == "por" && afterNext == "cento") { continue }
            if let previous, nonMoneyBefore.contains(previous), !currencyBefore { continue }
            // "um café", "uma coxinha": artigo, não valor. "um real" passa.
            if number.isLoneArticle, !unitFollows { continue }
            // "3 maçãs": quantidade. Valor vem no fim, antes de preposição ou de "reais".
            if let next, !unitFollows, !amountFollowers.contains(next), !paymentWords.contains(next) { continue }

            let verbBefore = tokens[max(0, index - 3)..<index].contains { spendingVerbs.contains($0.key) }
            let score = unitFollows || currencyBefore ? 4
                : previous == "por" || previous == "de" ? 3
                : verbBefore ? 2
                : 1
            candidates.append(Candidate(value: number.value, start: index, score: score))
        }
        return candidates.max { $0.score < $1.score || ($0.score == $1.score && $0.start > $1.start) }?.value
    }

    private struct Number {
        let value: Decimal
        /// Logo depois da parte inteira, para olhar a unidade ("10 reais", "10%").
        let integerEnd: Int
        /// Depois de tudo o que foi usado, centavos inclusive.
        let end: Int
        let isLoneArticle: Bool
    }

    /// Lê um valor a partir de `index`: "23,90", "R$ 1.200", "vinte e três e noventa",
    /// "dez reais e cinquenta centavos".
    private static func number(in tokens: [Token], at index: Int) -> Number? {
        let integer: (value: Decimal, end: Int)
        if let digits = digitValue(tokens[index].key) {
            integer = (digits, index + 1)
        } else if let spelled = spelledNumber(in: tokens, from: index) {
            integer = (Decimal(spelled.value), spelled.end)
        } else {
            return nil
        }

        var end = integer.end
        var value = integer.value
        if end < tokens.count, moneyUnits.contains(tokens[end].key), tokens[end].key != "centavos" {
            end += 1
        }
        // Centavos ditos à parte: "dez e cinquenta", "23 reais e 90 centavos".
        let isWhole = Decimal((value as NSDecimalNumber).intValue) == value
        if end + 1 < tokens.count, tokens[end].key == "e", isWhole,
           let cents = wholeNumber(in: tokens, at: end + 1), cents.value < 100 {
            value += Decimal(cents.value) / 100
            end = cents.end
            if end < tokens.count, tokens[end].key.hasPrefix("centavo") { end += 1 }
        } else if end == integer.end + 1 {
            end = integer.end
        }

        let isLoneArticle = integer.end == index + 1 && (tokens[index].key == "um" || tokens[index].key == "uma")
        return Number(value: value, integerEnd: integer.end, end: max(end, integer.end), isLoneArticle: isLoneArticle)
    }

    private static func wholeNumber(in tokens: [Token], at index: Int) -> (value: Int, end: Int)? {
        let key = tokens[index].key
        if key.count <= 2, key.allSatisfy(\.isNumber), let value = Int(key) {
            return (value, index + 1)
        }
        return spelledNumber(in: tokens, from: index)
    }

    /// "23,90", "1.200", "1.200,50", "10.50". Algarismo junto de letra ("C6", "3x") não é valor.
    private static func digitValue(_ key: String) -> Decimal? {
        guard key.first?.isNumber == true, key.allSatisfy({ $0.isNumber || $0 == "." || $0 == "," }) else { return nil }

        var integer = key
        var cents = ""
        if let comma = key.lastIndex(of: ","), key[key.index(after: comma)...].count <= 2 {
            integer = String(key[..<comma])
            cents = String(key[key.index(after: comma)...])
        } else if !key.contains(","), let dot = key.lastIndex(of: "."), key[key.index(after: dot)...].count <= 2 {
            integer = String(key[..<dot])
            cents = String(key[key.index(after: dot)...])
        }
        integer.removeAll { $0 == "." || $0 == "," }
        if cents.count == 1 { cents += "0" }

        let value = Decimal(string: cents.isEmpty ? integer : "\(integer).\(cents)", locale: Locale(identifier: "en_US_POSIX"))
        return value.flatMap { $0 > 0 ? $0 : nil }
    }

    /// Número por extenso: "cento e vinte e três", "dois mil e quinhentos". Para na primeira
    /// palavra que não continua o número ("vinte e três e noventa" para antes do "e noventa").
    private static func spelledNumber(in tokens: [Token], from start: Int) -> (value: Int, end: Int)? {
        var total = 0
        var group = 0
        var lastRank: Int?
        var lastWasTen = false
        var end: Int?
        var index = start

        while index < tokens.count {
            var cursor = index
            if cursor > start, tokens[cursor].key == "e" { cursor += 1 }
            guard cursor < tokens.count else { break }
            let key = tokens[cursor].key

            if key == "mil", lastRank != 4 {
                total += max(group, 1) * 1000
                group = 0
                lastRank = 4
                lastWasTen = false
            } else if let word = numberWords[key] {
                if let last = lastRank, last != 4 {
                    guard word.rank < last, !(lastWasTen && word.value >= 10) else { break }
                }
                group += word.value
                lastRank = word.rank
                lastWasTen = word.rank == 2
            } else {
                break
            }
            index = cursor + 1
            end = index
        }

        guard let end else { return nil }
        return (total + group, end)
    }

    // MARK: - Descrição

    private static let placePrepositions: Set<String> = [
        "no", "na", "nos", "nas", "num", "numa", "em", "com", "pro", "pra", "para",
    ]

    private static let purchaseVerbs: Set<String> = [
        "comprei", "comprou", "compramos", "paguei", "pagou", "pagamos", "pedi", "assinei", "renovei",
    ]

    /// Encerram a descrição: "loja de roupas | e gastei", "mercado | no débito".
    private static let descriptionStops: Set<String> = [
        "e", "no", "na", "nos", "nas", "num", "numa", "em", "com", "pro", "pra", "para", "pelo", "pela",
        "por", "que", "porque", "mas", "hoje", "ontem", "anteontem", "agora", "r$", "eu", "fui", "foi",
        "fomos", "estava", "estive", "tava", "ai", "la", "so", "dei", "fiz", "fizemos", "tive", "teve",
    ]

    private static let leadingFillers: Set<String> = [
        "o", "a", "os", "as", "um", "uma", "uns", "umas", "meu", "minha", "meus", "minhas",
    ]

    private static func description(in tokens: [Token], ignoring ignored: Set<String>) -> String? {
        // "Uber 23,50", "Conta de luz 184,70": o que vem antes do valor, sem verbo.
        var leadStart = 0
        while leadStart < tokens.count, ["eu", "hoje", "ontem", "anteontem", "agora"].contains(tokens[leadStart].key) {
            leadStart += 1
        }
        if let lead = phrase(in: tokens, from: leadStart, ignoring: ignored) {
            let next = lead.end < tokens.count ? tokens[lead.end].key : nil
            if next == nil || next.map({ spendingVerbs.contains($0) || moneyUnits.contains($0) || $0 == "r$" }) == true
                || number(in: tokens, at: lead.end) != nil {
                return lead.text
            }
        }

        // "comprei um tênis", "paguei a conta de luz".
        for (index, token) in tokens.enumerated() where purchaseVerbs.contains(token.key) {
            if let object = phrase(in: tokens, from: index + 1, ignoring: ignored) {
                return object.text
            }
        }

        // "fui na loja de roupas", "gastei 30 no uber".
        for (index, token) in tokens.enumerated() where placePrepositions.contains(token.key) {
            if let place = phrase(in: tokens, from: index + 1, ignoring: ignored) {
                return place.text
            }
        }
        return nil
    }

    private static func phrase(in tokens: [Token], from start: Int, ignoring ignored: Set<String>) -> (text: String, end: Int)? {
        var index = start
        // Artigo e quantidade ficam de fora: "um tênis", "dois pães".
        while index < tokens.count,
              leadingFillers.contains(tokens[index].key)
                || (index + 1 < tokens.count && number(in: tokens, at: index) != nil && isDescriptionWord(tokens[index + 1].key)) {
            index += 1
        }
        guard index < tokens.count, isDescriptionWord(tokens[index].key), !ignored.contains(tokens[index].key) else {
            return nil
        }

        var words: [String] = []
        while index < tokens.count, words.count < 5 {
            let key = tokens[index].key
            if ["de", "do", "da", "dos", "das"].contains(key) {
                // "loja de roupas" continua; "tênis de 300" e "cartão de débito" param.
                guard index + 1 < tokens.count, isDescriptionWord(tokens[index + 1].key),
                      !ignored.contains(tokens[index + 1].key)
                else { break }
            } else if !isDescriptionWord(key) || ignored.contains(key) {
                break
            }
            words.append(tokens[index].text)
            index += 1
        }
        guard !words.isEmpty else { return nil }

        let lowercased = words.joined(separator: " ").lowercased(with: Locale(identifier: "pt_BR"))
        return (String((lowercased.prefix(1).uppercased() + lowercased.dropFirst()).prefix(150)), index)
    }

    private static func isDescriptionWord(_ key: String) -> Bool {
        !descriptionStops.contains(key)
            && !spendingVerbs.contains(key)
            && !paymentWords.contains(key)
            && !moneyUnits.contains(key)
            && !nonMoneyUnits.contains(key)
            && numberWords[key] == nil
            && key != "mil"
            && digitValue(key) == nil
            && key.contains(where: \.isLetter)
    }
}

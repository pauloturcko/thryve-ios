import Foundation
import OpenAPIRuntime

enum ExpenseDraftError: LocalizedError {
    case sessionExpired
    case connection
    case notAnExpense
    case unexpected

    var errorDescription: String? {
        switch self {
        case .sessionExpired: "Sua sessão expirou. Entre de novo."
        case .connection: "Não foi possível conectar. Verifique sua internet."
        case .notAnExpense: "Não entendi o valor do gasto. Diga quanto e com o quê, por exemplo: “25 reais no almoço”."
        case .unexpected: "Não foi possível salvar o gasto. Tente de novo."
        }
    }
}

extension ExpenseDraftError {
    /// Falhas que passam sozinhas: vale guardar o gasto e tentar de novo depois.
    var isRecoverable: Bool {
        self == .connection || self == .sessionExpired
    }
}

struct SavedExpenseDraft: Sendable {
    let transcript: String
    let amount: Decimal
    let description: String?
    let date: Date
    let categoryName: String?
    let cardName: String?
    let accountName: String?
    let paymentMethodName: String?
    let usedModel: Bool
}

struct ExpenseDraftService: Sendable {
    let client: Client

    /// Vale guardar para enviar depois? Sem internet não dá para interpretar a frase, então a
    /// conferência é simples: tem algarismo ou número por extenso.
    static func mightBeExpense(_ transcript: String) -> Bool {
        let words = transcript
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "pt_BR"))
            .split { !$0.isLetter && !$0.isNumber }
        return words.contains { word in word.contains(where: \.isNumber) || numberWords.contains(String(word)) }
    }

    private static let numberWords: Set<String> = [
        "um", "uma", "dois", "duas", "tres", "quatro", "cinco", "seis", "sete", "oito", "nove", "dez",
        "onze", "doze", "treze", "quatorze", "catorze", "quinze", "dezesseis", "dezessete", "dezoito", "dezenove",
        "vinte", "trinta", "quarenta", "cinquenta", "sessenta", "setenta", "oitenta", "noventa",
        "cem", "cento", "duzentos", "trezentos", "quatrocentos", "quinhentos", "seiscentos", "setecentos",
        "oitocentos", "novecentos", "mil", "reais", "real", "centavos",
    ]

    /// `spokenAt` é quando a frase foi dita: um gasto guardado sem internet e enviado no dia
    /// seguinte mantém o "ontem" e o "hoje" de quando foi falado. `onValidated` avisa quando a
    /// frase passou na conferência e o envio para a API vai começar.
    func save(
        transcript: String,
        spokenAt: Date = .now,
        onValidated: (@MainActor () -> Void)? = nil
    ) async throws -> SavedExpenseDraft {
        let context = try await loadContext()
        let mentions = ExplicitMentions(transcript: transcript, context: context)

        var interpreted: ExpenseInterpreter.Result?
        if ExpenseInterpreter.isAvailable {
            interpreted = try? await ExpenseInterpreter().interpret(transcript, categories: context.categories)
        }

        // Sem valor não é gasto: "pão com batata" sozinho não vira rascunho.
        guard let amount = interpreted?.amount ?? mentions.amount else { throw ExpenseDraftError.notAnExpense }
        let date = Calendar.current.date(byAdding: .day, value: -(mentions.daysAgo ?? 0), to: spokenAt) ?? spokenAt

        let input = Components.Schemas.ExpenseDraftInput(
            transcript: transcript,
            description: interpreted?.description,
            amount: Self.apiAmount(amount),
            date: Self.apiDate(date),
            expenseKind: ._1,
            categoryId: interpreted?.categoryId,
            bankAccountId: mentions.accountId,
            paymentMethodId: mentions.paymentMethodId,
            cardId: mentions.cardId
        )
        await onValidated?()
        try await register(input)

        return SavedExpenseDraft(
            transcript: transcript,
            amount: amount,
            description: input.description,
            date: date,
            categoryName: context.categories.first { $0.id == input.categoryId }?.name,
            cardName: context.cards.first { $0.id == input.cardId }?.name,
            accountName: context.accounts.first { $0.id == input.bankAccountId }?.name,
            paymentMethodName: context.paymentMethods.first { $0.id == input.paymentMethodId }?.name,
            usedModel: interpreted != nil
        )
    }

    private func loadContext() async throws -> ExpenseContext {
        switch try await call({ try await client.getExpenseDraftsContext() }) {
        case let .ok(response):
            guard let body = try? response.body.json else { throw ExpenseDraftError.unexpected }
            return ExpenseContext(body)
        case .unauthorized:
            throw ExpenseDraftError.sessionExpired
        case .undocumented:
            throw ExpenseDraftError.unexpected
        }
    }

    private func register(_ input: Components.Schemas.ExpenseDraftInput) async throws {
        switch try await call({ try await client.postExpenseDraftsRegister(body: .json(input)) }) {
        case .created:
            return
        case .unauthorized:
            throw ExpenseDraftError.sessionExpired
        default:
            throw ExpenseDraftError.unexpected
        }
    }

    private func call<Output>(_ operation: () async throws -> Output) async throws -> Output {
        do {
            return try await operation()
        } catch let error as ClientError where error.underlyingError is URLError {
            throw ExpenseDraftError.connection
        } catch {
            throw ExpenseDraftError.unexpected
        }
    }

    private static func apiAmount(_ value: Decimal) -> String {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = 2
        formatter.usesGroupingSeparator = false
        return formatter.string(from: value as NSDecimalNumber) ?? "\(value)"
    }

    private static func apiDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
}

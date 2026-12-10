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
        case .notAnExpense: "Não encontrei um gasto nessa frase. Diga quanto gastou, por exemplo: “25 reais no almoço”."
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

    /// Vale guardar para enviar depois? Sem internet não dá para perguntar ao modelo, então vale
    /// só a leitura da frase: valor em dinheiro e alguma pista de gasto.
    static func mightBeExpense(_ transcript: String) -> Bool {
        SpokenExpense(transcript).looksLikeExpense
    }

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
        let spoken = SpokenExpense(
            transcript,
            cardDigits: Set(context.cards.map(\.lastFourDigits)),
            ignoredNames: context.cards.map(\.name) + context.accounts.map(\.name)
        )

        var interpreted: ExpenseInterpreter.Result?
        if ExpenseInterpreter.isAvailable {
            interpreted = try? await ExpenseInterpreter().interpret(transcript, categories: context.categories)
        }

        // Só o valor é obrigatório, e a frase precisa falar de gasto: "pão com batata" e "10% de
        // bateria" não viram rascunho. A leitura da frase decide; o modelo só confirma frases curtas
        // ("Uber 23,50") e acha o valor quando ela já tem pista de gasto mas o número escapou.
        let isExpense = spoken.hasExpenseCue
            || interpreted?.isExpense == true
            || (spoken.isTerse && interpreted?.isExpense != false)
        let amount = spoken.amount ?? (spoken.hasExpenseCue ? interpreted?.amount : nil)
        guard isExpense, let amount else { throw ExpenseDraftError.notAnExpense }
        let date = Calendar.current.date(byAdding: .day, value: -(mentions.daysAgo ?? 0), to: spokenAt) ?? spokenAt

        let input = Components.Schemas.ExpenseDraftInput(
            transcript: transcript,
            description: interpreted?.description ?? spoken.description,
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

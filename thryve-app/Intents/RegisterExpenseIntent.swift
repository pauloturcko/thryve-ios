import AppIntents
import Foundation

/// Registro de gasto pela Siri. A frase falada segue o mesmo caminho da tela inicial e vira rascunho.
struct RegisterExpenseIntent: AppIntent {
    static let title: LocalizedStringResource = "Registrar gasto"
    static let description = IntentDescription("Salva um gasto falado como rascunho para revisar depois.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Gasto", requestValueDialog: "Qual foi o gasto?")
    var phrase: String

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let transcript = phrase.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !transcript.isEmpty else { throw RegisterExpenseIntentError.emptyPhrase }

        let tokenStore = TokenStore()
        let signedIn = tokenStore.read() != nil || tokenStore.readRefresh() != nil
        let client = APIClient.make(tokenStore: tokenStore)
        do {
            guard signedIn else { throw ExpenseDraftError.sessionExpired }
            let draft = try await ExpenseDraftService(client: client).save(transcript: transcript)
            await PendingExpenses.shared.flush(using: client)
            return .result(dialog: Self.dialog(for: draft))
        } catch let error as ExpenseDraftError where error.isRecoverable && ExpenseDraftService.mightBeExpense(transcript) {
            // Não deu para enviar agora: guarda no aparelho e envia na próxima vez que der.
            await PendingExpenses.shared.add(transcript)
            return .result(dialog: error == .connection
                ? "Sem conexão agora. Guardei o gasto e envio assim que der."
                : "Guardei o gasto. Abra o Thryve e entre na sua conta para enviar.")
        } catch ExpenseDraftError.sessionExpired {
            throw RegisterExpenseIntentError.signedOut
        } catch {
            throw RegisterExpenseIntentError.failed(error as? ExpenseDraftError ?? .unexpected)
        }
    }

    private static func dialog(for draft: SavedExpenseDraft) -> IntentDialog {
        let value = draft.amount.formatted(.currency(code: "BRL").locale(Locale(identifier: "pt_BR")))
        guard let description = draft.description else {
            return "Anotado: \(value). Ficou nos rascunhos para revisar."
        }
        return "Anotado: \(value) em \(description). Ficou nos rascunhos para revisar."
    }
}

enum RegisterExpenseIntentError: Error, CustomLocalizedStringResourceConvertible {
    case signedOut
    case emptyPhrase
    case failed(ExpenseDraftError)

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .signedOut: "Abra o Thryve e entre na sua conta primeiro."
        case .emptyPhrase: "Não ouvi nenhum gasto. Tente de novo."
        case let .failed(error): "\(error.errorDescription ?? "Não foi possível salvar o gasto.")"
        }
    }
}

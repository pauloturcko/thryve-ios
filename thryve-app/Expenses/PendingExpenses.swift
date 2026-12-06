import Foundation
import Observation

/// Gastos falados que não puderam ser enviados (sem internet ou sem sessão). Ficam guardados
/// no aparelho, com a hora em que foram ditos, e vão sozinhos na próxima oportunidade.
@MainActor
@Observable
final class PendingExpenses {
    struct Item: Codable, Identifiable, Sendable {
        let id: UUID
        let transcript: String
        let spokenAt: Date
    }

    static let shared = PendingExpenses()

    private(set) var items: [Item] = []
    private var isFlushing = false
    private let fileURL = URL.applicationSupportDirectory.appending(path: "pending-expenses.json")

    private init() {
        items = (try? Data(contentsOf: fileURL)).flatMap { try? JSONDecoder().decode([Item].self, from: $0) } ?? []
    }

    func add(_ transcript: String, spokenAt: Date = .now) {
        items.append(Item(id: UUID(), transcript: transcript, spokenAt: spokenAt))
        persist()
    }

    /// Envia o que estiver guardado, na ordem em que foi falado. Para na primeira falha de
    /// conexão ou de sessão; o que não for gasto (sem valor) é descartado.
    func flush(using client: Client) async {
        guard !isFlushing else { return }
        isFlushing = true
        defer { isFlushing = false }

        while let item = items.first {
            do {
                _ = try await ExpenseDraftService(client: client).save(transcript: item.transcript, spokenAt: item.spokenAt)
            } catch ExpenseDraftError.notAnExpense {
                // Não é gasto: sai da fila sem enviar.
            } catch {
                return
            }
            items.removeAll { $0.id == item.id }
            persist()
        }
    }

    private func persist() {
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(items).write(to: fileURL, options: .atomic)
        } catch {
            // Sem espaço ou sem acesso ao disco: a fila continua na memória até o app fechar.
        }
    }
}

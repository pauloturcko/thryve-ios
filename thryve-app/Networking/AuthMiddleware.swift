import Foundation
import HTTPTypes
import OpenAPIRuntime

/// Põe o token em toda chamada autenticada. Se a API responder 401 (token de acesso vencido),
/// renova a sessão com o refresh token e repete a chamada uma vez, sem quem chamou perceber.
struct AuthMiddleware: ClientMiddleware {
    let tokenStore: TokenStore

    private static let publicOperations: Set<String> = [
        Operations.PostUsersLogin.id,
        Operations.PostUsersRefresh.id,
        Operations.PostUsersLogout.id,
    ]

    func intercept(
        _ request: HTTPRequest,
        body: HTTPBody?,
        baseURL: URL,
        operationID: String,
        next: @concurrent @Sendable (HTTPRequest, HTTPBody?, URL) async throws -> (HTTPResponse, HTTPBody?)
    ) async throws -> (HTTPResponse, HTTPBody?) {
        guard !Self.publicOperations.contains(operationID) else {
            return try await next(request, body, baseURL)
        }

        var authorized = request
        let sentToken = tokenStore.read()
        if let sentToken {
            authorized.headerFields[.authorization] = "Bearer \(sentToken)"
        }
        let (response, responseBody) = try await next(authorized, body, baseURL)
        guard response.status == .unauthorized,
              let freshToken = try await SessionRefresher.shared.refresh(replacing: sentToken, tokenStore: tokenStore, baseURL: baseURL)
        else { return (response, responseBody) }

        authorized.headerFields[.authorization] = "Bearer \(freshToken)"
        return try await next(authorized, body, baseURL)
    }
}

/// Renova a sessão uma vez só, mesmo com várias chamadas recebendo 401 ao mesmo tempo
/// (o refresh token só vale uma vez: duas renovações paralelas derrubariam a sessão).
actor SessionRefresher {
    static let shared = SessionRefresher()

    private var inFlight: Task<String?, Error>?

    /// Devolve um token de acesso novo, ou nil se a sessão acabou (refresh token vencido ou
    /// revogado: aí os tokens são apagados). Falha de rede é lançada, para a sessão não cair à toa.
    func refresh(replacing rejectedToken: String?, tokenStore: TokenStore, baseURL: URL) async throws -> String? {
        // Outra chamada já renovou enquanto esta esperava.
        if let current = tokenStore.read(), current != rejectedToken {
            return current
        }
        if let inFlight {
            return try await inFlight.value
        }

        let task = Task { try await Self.performRefresh(tokenStore: tokenStore, baseURL: baseURL) }
        inFlight = task
        defer { inFlight = nil }
        return try await task.value
    }

    private static func performRefresh(tokenStore: TokenStore, baseURL: URL) async throws -> String? {
        guard let refreshToken = tokenStore.readRefresh() else { return nil }

        let client = APIClient.makePublic(serverURL: baseURL)
        switch try await client.postUsersRefresh(body: .json(.init(refreshToken: refreshToken))) {
        case let .ok(response):
            let session = try response.body.json
            tokenStore.save(session.token, refreshToken: session.refreshToken)
            return session.token
        case .unauthorized:
            tokenStore.delete()
            return nil
        case .badRequest, .undocumented:
            return nil
        }
    }
}

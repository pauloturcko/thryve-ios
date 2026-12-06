import Foundation
import OpenAPIRuntime
import OpenAPIURLSession

enum APIClient {
    static var baseURL: URL {
        #if DEBUG
        URL(string: "http://localhost:3000")!
        #else
        URL(string: "https://apithryve.pauloturcko.dev")!
        #endif
    }

    static func make(tokenStore: TokenStore) -> Client {
        Client(
            serverURL: baseURL,
            configuration: configuration,
            transport: URLSessionTransport(),
            middlewares: [AuthMiddleware(tokenStore: tokenStore)]
        )
    }

    /// Sem token: só para as rotas públicas, como a renovação da sessão.
    static func makePublic(serverURL: URL = baseURL) -> Client {
        Client(serverURL: serverURL, configuration: configuration, transport: URLSessionTransport())
    }

    private static let configuration = Configuration(dateTranscoder: .iso8601WithFractionalSeconds)
}

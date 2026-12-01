import Foundation

public enum ServiceAddressError: ProblemError, Equatable {
    case empty
    case malformed
    case notHTTPS
    case containsCredentials

    public var problem: Problem {
        switch self {
        case .empty: Problem("address.empty", "Enter the address of the service. It starts with https://.")
        case .malformed: Problem("address.malformed", "Enter a full address that starts with https://, such as https://host/v1.")
        case .notHTTPS: Problem("address.not-https", "Use an https address. Plain http is allowed only for this Mac (localhost).")
        case .containsCredentials: Problem("address.credentials", "Take the name and password out of the address. A key goes in the Key field.")
        }
    }
}

public struct ServiceAddress: Sendable, Equatable {
    private static let thisMac: Set<String> = ["localhost", "127.0.0.1", "::1"]
    private static let ports = ["http": 80, "https": 443]

    public let url: URL
    // As it is sent, so a lookalike name shows in its xn-- form, with the port when one is given and the path, which can name another account.
    let shown: String
    // Scheme, host and port: what a key belongs to.
    let origin: String
    // The origin with the path and query: what an approval belongs to.
    let full: String

    public init(_ text: String) throws(ServiceAddressError) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw .empty }
        guard
            let components = URLComponents(string: trimmed),
            let scheme = components.scheme?.lowercased(), let defaultPort = Self.ports[scheme],
            let url = components.url,
            let name = url.host()?.lowercased(), !name.isEmpty
        else { throw .malformed }
        // A key belongs in the Keychain, never inside an address that is stored in settings.
        guard components.user == nil, components.password == nil else { throw .containsCredentials }
        guard scheme == "https" || Self.thisMac.contains(name) else { throw .notHTTPS }
        self.url = url
        let place = components.percentEncodedPath + (components.percentEncodedQuery.map { "?\($0)" } ?? "")
        shown = (components.port.map { "\(name):\($0)" } ?? name) + place
        origin = "\(scheme)://\(name):\(components.port ?? defaultPort)"
        full = origin + place
    }

    static func origin(of text: String) -> String? {
        (try? ServiceAddress(text))?.origin
    }

    // The message a settings field shows for this text, or nil when the address can be used.
    public static func problem(with text: String) -> String? {
        do {
            _ = try ServiceAddress(text)
            return nil
        } catch {
            return error.problem.message
        }
    }

    func endpoint(_ path: String) -> URL {
        url.appending(path: path)
    }
}

public enum OutsideService {
    public static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        return URLSession(configuration: configuration)
    }

    // The key goes only to the scheme, host and port it was saved for. Nil when it belongs to another, so the request is never made.
    static func authorized(_ request: URLRequest, to address: ServiceAddress, with key: ServiceKey?) -> URLRequest? {
        guard let key, !key.key.isEmpty else { return request }
        guard key.origin == address.origin else { return nil }
        var request = request
        request.setValue("Bearer \(key.key)", forHTTPHeaderField: "Authorization")
        return request
    }

    static func send(_ request: URLRequest, with session: URLSession) async throws -> (data: Data, status: Int) {
        let (data, response) = try await session.data(for: request, delegate: RedirectRefuser())
        guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, response.statusCode)
    }
}

// A redirect could carry the key to another host or over plain http, so none is followed.
private final class RedirectRefuser: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        nil
    }
}

import Foundation

public struct ChatClient: CleanupEngine {
    public let name: String
    public let runsInApp = false
    public var state: ModelState { .ready }

    private let address: ServiceAddress
    private let key: ServiceKey?
    private let session: URLSession

    public init(address: ServiceAddress, model: String, key: ServiceKey?, session: URLSession = OutsideService.makeSession()) {
        name = model
        self.address = address
        self.key = key
        self.session = session
    }

    public static func isSetUp(settings: SettingsStore, keychain: any KeyStoring) -> Bool {
        ServiceAddress.problem(with: Approvals(keychain: keychain).value(CleanupSettings.chatAddress)) == nil
            && !settings.value(CleanupSettings.chatModel).trimmingCharacters(in: .whitespaces).isEmpty
    }

    // The allowed address, never the stored one, which may be waiting for the user's OK.
    public init?(settings: SettingsStore, keychain: any KeyStoring) {
        let text = Approvals(keychain: keychain).value(CleanupSettings.chatAddress)
        guard !text.isEmpty else {
            Log.failure("chat-address-missing")
            return nil
        }
        let address: ServiceAddress
        do {
            address = try ServiceAddress(text)
        } catch {
            Log.failure("chat-address-refused", error: error)
            return nil
        }
        let key: ServiceKey?
        do {
            key = try ServiceKey.read(CleanupSettings.chatKeyAccount, from: keychain)
        } catch {
            Log.failure("chat-key-read", error: error)
            key = nil
        }
        self.init(address: address, model: settings.value(CleanupSettings.chatModel), key: key)
    }

    public func load() async throws {}
    public func unload() async {}

    public func rewrite(_ transcript: String, instruction: String, growth _: ReplyGrowth) async throws -> String {
        var plain = URLRequest(url: address.endpoint("chat/completions"))
        plain.httpMethod = "POST"
        plain.setValue("application/json", forHTTPHeaderField: "Content-Type")
        guard var request = OutsideService.authorized(plain, to: address, with: key) else {
            Log.failure("chat-key-other-host")
            throw CleanupEngineError.keyForOtherAddress
        }
        request.httpBody = try JSONEncoder().encode(ChatRequest(
            model: name,
            messages: [.init(role: "system", content: instruction), .init(role: "user", content: transcript)],
            temperature: 0,
            stream: false
        ))

        let reply: (data: Data, status: Int)
        do {
            reply = try await OutsideService.send(request, with: session)
        } catch {
            Log.failure("chat-request", error: error)
            throw CleanupEngineError.generationFailed()
        }
        guard (200..<300).contains(reply.status) else {
            throw CleanupEngineError.generationFailed(status: reply.status)
        }
        guard
            let decoded = try? JSONDecoder().decode(ChatReply.self, from: reply.data),
            let content = decoded.choices.first?.message.content
        else {
            throw CleanupEngineError.generationFailed()
        }
        return content
    }
}

private struct ChatRequest: Encodable {
    struct Message: Encodable {
        let role: String
        let content: String
    }

    let model: String
    let messages: [Message]
    let temperature: Double
    let stream: Bool
}

private struct ChatReply: Decodable {
    struct Choice: Decodable {
        let message: Message
    }

    struct Message: Decodable {
        let content: String?
    }

    let choices: [Choice]
}

//
//  MCPHostService.swift
//  App
//
//  Hosts the MCP server inside the app (loopback HTTP), so clients and the in-app assistant
//  reach the open editor. Opt-in: nothing listens until the user turns it on.
//

import Combine
import EngineKit
import Foundation
import Security
import CameramanMCPCore

@MainActor
final class MCPHostService: ObservableObject {
    enum State: Equatable { case stopped, running(port: UInt16), failed(String) }

    static let shared = MCPHostService()
    static let defaultPort: UInt16 = 8765

    private static let enabledKey = "mcp.host.enabled"
    /// A Debug build has another signature: sharing the item made macOS ask for the password in the release app.
    #if DEBUG
    nonisolated private static let keychainService = "dev.dpeluche.CameramanApp.mcp.debug"
    #else
    nonisolated private static let keychainService = "dev.dpeluche.CameramanApp.mcp"
    #endif

    @Published private(set) var state: State = .stopped
    /// Empty until the server first starts, so the Keychain is untouched while the feature is off.
    @Published private(set) var token = ""

    private var http: MCPHTTPServer?
    /// The bind in flight, so overlapping starts (launch, Preferences, the assistant) share one listener.
    private var starting: Task<Void, Never>?

    /// Set for this launch by the in-app assistant, leaving the user's Preferences switch alone.
    private var assistantNeedsIt = false

    var isEnabled: Bool { UserDefaults.standard.bool(forKey: Self.enabledKey) }

    var endpoint: String? {
        guard case .running(let port) = state else { return nil }
        return "http://127.0.0.1:\(port)/mcp"
    }

    private init() {}

    func startIfEnabled() {
        if isEnabled { Task { await start() } }
    }

    func setEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: Self.enabledKey)
        if enabled { Task { await start() } } else { stop() }
    }

    /// Turns the server on for the in-app assistant. Nil when the port is taken.
    func ensureRunning() async -> (endpoint: URL, token: String)? {
        assistantNeedsIt = true
        await start()
        return endpoint.flatMap(URL.init(string:)).map { ($0, token) }
    }

    private var isWanted: Bool { isEnabled || assistantNeedsIt }

    func start() async {
        if let starting {
            await starting.value
            // That bind may have ended because it was turned off, or the token changed, before this call.
            if state == .stopped && isWanted { await start() }
            return
        }
        guard http == nil, isWanted else { return }
        let task = Task {
            await bind()
            starting = nil
        }
        starting = task
        await task.value
    }

    private func bind() async {
        state = .stopped
        if token.isEmpty {
            // Off the main thread: macOS may ask for permission, and the library must load meanwhile.
            let stored = await Task.detached { Self.loadOrCreateToken() }.value
            if token.isEmpty { token = stored ?? "" }
        }
        guard isWanted else { return }
        guard !token.isEmpty else {
            state = .failed("Cameraman could not read its connection key from the Keychain. Try again and choose Always Allow.")
            return
        }
        let port = Self.defaultPort
        let boundToken = token
        let server = MCPHTTPServer(server: Self.makeServer(), token: boundToken, port: port)
        do {
            let bound = try await server.start()
            // Turned off, or given a new token, while the listener was coming up.
            guard isWanted, token == boundToken else { server.stop(); return }
            http = server
            state = .running(port: bound)
            LogInfo(.ui, "[MCP] in-app server listening on 127.0.0.1:\(bound)")
        } catch {
            guard isWanted else { return }
            // No silent fallback to another port: it would break every pasted client config.
            state = .failed("Port \(port) is unavailable. Close what is using it and turn this on again.")
            LogError(.ui, "[MCP] could not listen on port \(port): \(error)")
        }
    }

    /// MCP edits go straight to disk. AgentActivityCenter freezes the open editor, flushes its
    /// unsaved work first, and reloads once the agent goes quiet.
    private static func makeServer() -> MCPServer {
        MCPServer(
            supportsRendering: true,
            onProjectChanged: { id in Task { @MainActor in AgentActivityCenter.shared.agentDidEdit(id) } },
            onProjectWillChange: { id in await AgentActivityCenter.shared.agentWillEdit(id) }
        )
    }

    func stop() {
        http?.stop()
        http = nil
        state = .stopped
    }

    /// New token invalidates every client config; restart so the listener uses it.
    func regenerateToken() async {
        if let starting { await starting.value }
        token = await Task.detached { Self.storeNewToken() }.value
        stop()
        await start()
    }

    // MARK: - Keychain

    /// Nil when macOS or the user refuses. A new token then would break every client already connected.
    nonisolated private static func loadOrCreateToken() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: "token",
            kSecReturnData as String: true,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecSuccess, let data = item as? Data, let value = String(data: data, encoding: .utf8) {
            return value
        }
        guard status == errSecSuccess || status == errSecItemNotFound else {
            LogError(.ui, "[MCP] could not read token from Keychain (\(status))")
            return nil
        }
        return storeNewToken()
    }

    nonisolated private static func storeNewToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let value = bytes.map { String(format: "%02x", $0) }.joined()

        let identity: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: "token",
        ]
        SecItemDelete(identity as CFDictionary)
        var add = identity
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let status = SecItemAdd(add as CFDictionary, nil)
        if status != errSecSuccess { LogError(.ui, "[MCP] could not store token in Keychain (\(status))") }
        return value
    }
}

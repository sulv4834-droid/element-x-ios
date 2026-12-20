//
// Copyright 2026 TEMA.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Security
import SwiftUI

/// An account in one step: a random account on the TEMA server, its key kept in this phone's Keychain.
enum TemaQuickStart {
    static let serverName = "77-216-202-188.sslip.io"
    static let serverURL: URL = "https://77-216-202-188.sslip.io"

    struct Credentials: Codable {
        let username: String
        let password: String
    }

    enum QuickStartError: Error {
        case registrationClosed
        case failed
    }

    private static let keychainService = "kg.tema.app.quickstart"
    private static let keychainAccount = "account"

    /// The account already made on this phone, so «Начать» signs back into it instead of making another.
    static var savedCredentials: Credentials? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: keychainService,
                                    kSecAttrAccount as String: keychainAccount,
                                    kSecReturnData as String: true]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return try? JSONDecoder().decode(Credentials.self, from: data)
    }

    /// Makes a new account on the TEMA server and keeps it on this phone.
    static func register() async -> Result<Credentials, QuickStartError> {
        let credentials = Credentials(username: "t" + randomString(10, alphabet: "abcdefghijklmnopqrstuvwxyz0123456789"),
                                      password: randomString(32, alphabet: "ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789"))
        var body: [String: Any] = ["username": credentials.username, "password": credentials.password, "inhibit_login": true]
        guard let first = await post(body) else { return .failure(.failed) }
        var (code, response) = first
        if code == 401 {
            // User-interactive auth: Synapse offers the "dummy" stage when nothing needs verifying.
            let flows = (response["flows"] as? [[String: Any]] ?? []).flatMap { $0["stages"] as? [String] ?? [] }
            guard flows.contains("m.login.dummy") else { return .failure(.registrationClosed) }
            body["auth"] = ["type": "m.login.dummy", "session": response["session"] as? String ?? ""]
            guard let retry = await post(body) else { return .failure(.failed) }
            (code, response) = retry
        }
        guard code == 200 else { return .failure(code == 403 ? .registrationClosed : .failed) }
        save(credentials)
        return .success(credentials)
    }

    /// Forgets the account made on this phone (emergency wipe).
    static func clearCredentials() {
        SecItemDelete([kSecClass as String: kSecClassGenericPassword,
                       kSecAttrService as String: keychainService,
                       kSecAttrAccount as String: keychainAccount] as CFDictionary)
    }

    private static func save(_ credentials: Credentials) {
        guard let data = try? JSONEncoder().encode(credentials) else { return }
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: keychainService,
                                    kSecAttrAccount as String: keychainAccount]
        SecItemDelete(query as CFDictionary)
        var attributes = query
        attributes[kSecValueData as String] = data
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(attributes as CFDictionary, nil)
    }

    private static func post(_ body: [String: Any]) async -> (Int, [String: Any])? {
        var request = URLRequest(url: serverURL.appending(path: "_matrix/client/v3/register"))
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse else { return nil }
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        return (http.statusCode, json)
    }

    private static func randomString(_ length: Int, alphabet: String) -> String {
        let characters = Array(alphabet)
        return String((0..<length).map { _ in characters[Int.random(in: 0..<characters.count)] })
    }
}

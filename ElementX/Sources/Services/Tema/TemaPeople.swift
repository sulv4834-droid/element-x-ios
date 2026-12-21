//
// Copyright 2026 TEMA.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Contacts
import CryptoKit
import SwiftUI

/// TEMA: plain authenticated calls to the TEMA server, for what the SDK has no API for.
enum TemaHTTP {
    static func request(_ clientProxy: ClientProxyProtocol?, _ method: String, _ path: String,
                        json: [String: Any]? = nil, allowMissing: Bool = false) async throws -> Any {
        guard let clientProxy, let token = clientProxy.temaAccessToken,
              let url = URL(string: clientProxy.homeserver.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + path) else {
            throw URLError(.userAuthenticationRequired)
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let json {
            request.httpBody = try JSONSerialization.data(withJSONObject: json)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 404, allowMissing { return [String: Any]() }
        guard (200..<300).contains(status) else { throw URLError(.badServerResponse) }
        return (try? JSONSerialization.jsonObject(with: data)) ?? [String: Any]()
    }

    static func enc(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~"))) ?? text
    }
}

/// TEMA: people search by @username and phone number, and the QR code, the same as on Android.
///
/// Each user who sets a @username or a phone gets a small «profile room» that nobody joins. Its alias
/// `#u.<username>:<server>` makes the username unique; its topic `tema-profile @mxid ph:<hash>` says whose it is.
/// «Меня можно найти» lists that room in the server's directory. The settings live in the account data `io.tema.profile`.
@Observable final class TemaPeople {
    struct Settings: Equatable {
        var roomID: String?
        var username: String?
        var phone: String?
        var discoverable = true
    }

    struct Person: Identifiable, Equatable {
        let userID: String
        let username: String?
        let phoneHash: String?
        var id: String { userID }
    }

    enum UsernameCheck { case ok, invalid, taken }

    static let shared = TemaPeople()
    static let accountDataType = "io.tema.profile"
    static let topicPrefix = "tema-profile "
    static let foundTopic = "tema-found"
    /// Names of TEMA's own rooms, which never show in the chat list.
    static let hiddenRoomNames: Set<String> = ["TEMA Profile", "TEMA Stories", "Обращение в TEMA"]

    private(set) var settings = Settings()
    @ObservationIgnored private var clientProxy: ClientProxyProtocol?
    /// Asks the app to open a room (set by the app, which owns navigation).
    @ObservationIgnored var openRoom: ((String) -> Void)?

    private init() { }

    func attach(_ clientProxy: ClientProxyProtocol) {
        self.clientProxy = clientProxy
        Task { await load() }
    }

    var me: String { clientProxy?.userID ?? "" }

    /// The session, for TEMA's other server features (invite links).
    var client: ClientProxyProtocol? { clientProxy }

    /// Opens a one-time link found in text or tapped in a chat: a direct chat with its maker.
    @discardableResult
    func openInviteLink(_ text: String) async -> Bool {
        guard let link = TemaInvites.parse(text, serverName: serverName),
              let roomID = try? await TemaInvites.accept(link, clientProxy) else { return false }
        openRoom?(roomID)
        return true
    }
    var serverName: String { clientProxy?.userIDServerName ?? "" }

    static func normalizeUsername(_ text: String) -> String {
        var name = text.trimmingCharacters(in: .whitespaces).lowercased()
        if name.hasPrefix("@") { name.removeFirst() }
        return name
    }

    static func isValidUsername(_ name: String) -> Bool {
        name.range(of: "^[a-z0-9_]{5,32}$", options: .regularExpression) != nil
    }

    /// Digits only; a local 0… number is read as Kyrgyz (+996).
    static func normalizePhone(_ phone: String) -> String? {
        var digits = phone.filter(\.isNumber)
        if digits.hasPrefix("0"), digits.count == 10 { digits = "996" + digits.dropFirst() }
        return digits.count >= 9 ? digits : nil
    }

    static func phoneHash(_ phone: String) -> String? {
        guard let digits = normalizePhone(phone) else { return nil }
        return SHA256.hash(data: Data("tema:\(digits)".utf8)).prefix(10).map { String(format: "%02x", $0) }.joined()
    }

    /// The QR code's content, or nil while there is no @username.
    var qrContent: String? {
        guard let username = settings.username else { return nil }
        let localpart = me.dropFirst().split(separator: ":").first.map(String.init) ?? ""
        return "https://\(serverName)/tema/u/\(username)#\(localpart)"
    }

    @discardableResult
    func load() async -> Settings {
        guard let json = try? await TemaHTTP.request(clientProxy, "GET", "/_matrix/client/v3/user/\(TemaHTTP.enc(me))/account_data/\(Self.accountDataType)",
                                                     allowMissing: true) as? [String: Any] else { return settings }
        settings = Settings(roomID: (json["room"] as? String).flatMap { $0.isEmpty ? nil : $0 },
                            username: (json["username"] as? String).flatMap { $0.isEmpty ? nil : $0 },
                            phone: (json["phone"] as? String).flatMap { $0.isEmpty ? nil : $0 },
                            discoverable: json["discoverable"] as? Bool ?? true)
        return settings
    }

    func checkUsername(_ name: String) async -> UsernameCheck {
        guard Self.isValidUsername(name) else { return .invalid }
        let alias = "#u.\(name):\(serverName)"
        guard let json = try? await TemaHTTP.request(clientProxy, "GET", "/_matrix/client/v3/directory/room/\(TemaHTTP.enc(alias))",
                                                     allowMissing: true) as? [String: Any],
              let roomID = json["room_id"] as? String else { return .ok }
        return roomID == settings.roomID ? .ok : .taken
    }

    /// Saves the settings and updates the profile room to match.
    func save(username rawUsername: String?, phone rawPhone: String?, discoverable: Bool) async throws {
        let current = await load()
        let username = rawUsername.map(Self.normalizeUsername).flatMap { $0.isEmpty ? nil : $0 }
        let trimmedPhone = rawPhone?.trimmingCharacters(in: .whitespaces) ?? ""
        let phone: String? = trimmedPhone.isEmpty ? nil : trimmedPhone
        if let username, await checkUsername(username) != .ok { throw TemaPeopleError.usernameTaken }
        var topic = Self.topicPrefix + me
        if let hash = phone.flatMap(Self.phoneHash) { topic += " ph:" + hash }
        let visibility = discoverable && (username != nil || phone != nil) ? "public" : "private"
        let roomID: String
        if let existing = current.roomID {
            roomID = existing
            let room = TemaHTTP.enc(existing)
            if username != current.username {
                if let username {
                    _ = try await TemaHTTP.request(clientProxy, "PUT", "/_matrix/client/v3/directory/room/\(TemaHTTP.enc("#u.\(username):\(serverName)"))",
                                                   json: ["room_id": existing])
                }
                if let old = current.username {
                    _ = try? await TemaHTTP.request(clientProxy, "DELETE", "/_matrix/client/v3/directory/room/\(TemaHTTP.enc("#u.\(old):\(serverName)"))")
                }
                let aliasContent: [String: Any] = username.map { ["alias": "#u.\($0):\(serverName)"] } ?? [:]
                _ = try? await TemaHTTP.request(clientProxy, "PUT", "/_matrix/client/v3/rooms/\(room)/state/m.room.canonical_alias", json: aliasContent)
            }
            _ = try await TemaHTTP.request(clientProxy, "PUT", "/_matrix/client/v3/rooms/\(room)/state/m.room.topic", json: ["topic": topic])
            _ = try await TemaHTTP.request(clientProxy, "PUT", "/_matrix/client/v3/directory/list/room/\(room)", json: ["visibility": visibility])
        } else {
            var body: [String: Any] = ["name": "TEMA Profile", "topic": topic, "visibility": visibility, "preset": "private_chat",
                                       "initial_state": [["type": "m.room.history_visibility", "state_key": "", "content": ["history_visibility": "joined"]]]]
            if let username { body["room_alias_name"] = "u." + username }
            let json = try await TemaHTTP.request(clientProxy, "POST", "/_matrix/client/v3/createRoom", json: body) as? [String: Any]
            guard let created = json?["room_id"] as? String else { throw TemaPeopleError.failed }
            roomID = created
        }
        let saved: [String: Any] = ["room": roomID, "username": username ?? "", "phone": phone ?? "", "discoverable": discoverable]
        _ = try await TemaHTTP.request(clientProxy, "PUT", "/_matrix/client/v3/user/\(TemaHTTP.enc(me))/account_data/\(Self.accountDataType)", json: saved)
        settings = Settings(roomID: roomID, username: username, phone: phone, discoverable: discoverable)
    }

    /// Everybody on the server who can be found in search.
    func listPeople() async -> [Person] {
        var people: [Person] = []
        var since: String?
        for _ in 0..<20 {
            var body: [String: Any] = ["limit": 500]
            if let since { body["since"] = since }
            guard let json = try? await TemaHTTP.request(clientProxy, "POST", "/_matrix/client/v3/publicRooms", json: body) as? [String: Any] else { break }
            for room in json["chunk"] as? [[String: Any]] ?? [] {
                guard let topic = room["topic"] as? String, topic.hasPrefix(Self.topicPrefix) else { continue }
                let parts = topic.dropFirst(Self.topicPrefix.count).split(separator: " ").map(String.init)
                guard let userID = parts.first, userID.hasPrefix("@"), userID != me else { continue }
                let alias = room["canonical_alias"] as? String
                let username = alias.flatMap { $0.hasPrefix("#u.") ? String($0.dropFirst(3).split(separator: ":").first ?? "") : nil }
                let hash = parts.first { $0.hasPrefix("ph:") }.map { String($0.dropFirst(3)) }
                people.append(Person(userID: userID, username: username, phoneHash: hash))
            }
            since = json["next_batch"] as? String
            if since == nil { break }
        }
        return people
    }

    /// People whose @username contains the query, or whose phone is the typed number.
    func search(_ query: String) async -> [Person] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        let people = await listPeople()
        if let hash = Self.phoneHash(trimmed), trimmed.filter(\.isNumber).count >= 9 {
            return people.filter { $0.phoneHash == hash }
        }
        let name = Self.normalizeUsername(trimmed)
        guard name.count >= 2 else { return [] }
        return people.filter { $0.username?.contains(name) == true }
    }

    /// People from the phone's contacts who use TEMA and can be found. Numbers are only hashed here, never sent.
    func contactsOnTema() async -> [(person: Person, contactName: String)] {
        guard (try? await CNContactStore().requestAccess(for: .contacts)) == true else { return [] }
        let contacts = await Task.detached { () -> [(String, [String])] in
            var result: [(String, [String])] = []
            let request = CNContactFetchRequest(keysToFetch: [CNContactGivenNameKey, CNContactFamilyNameKey, CNContactPhoneNumbersKey] as [CNKeyDescriptor])
            try? CNContactStore().enumerateContacts(with: request) { contact, _ in
                let name = [contact.givenName, contact.familyName].filter { !$0.isEmpty }.joined(separator: " ")
                result.append((name, contact.phoneNumbers.map(\.value.stringValue)))
            }
            return result
        }.value
        var byHash: [String: String] = [:]
        for (name, phones) in contacts {
            for phone in phones {
                if let hash = Self.phoneHash(phone) { byHash[hash] = name }
            }
        }
        return await listPeople().compactMap { person in
            guard let hash = person.phoneHash, let name = byHash[hash] else { return nil }
            return (person, name)
        }
    }

    /// Opens a direct chat with someone found, creating it the first time.
    func startChat(with userID: String) async throws {
        if case let .success(existing?) = clientProxy?.directRoomForUserID(userID) {
            openRoom?(existing)
            return
        }
        let roomID = try await createDirectRoom(with: userID, topic: Self.foundTopic)
        openRoom?(roomID)
    }

    /// A new encrypted direct chat, recorded in m.direct; the topic tells the other TEMA why it may be accepted.
    func createDirectRoom(with userID: String, topic: String) async throws -> String {
        let body: [String: Any] = ["is_direct": true, "invite": [userID], "preset": "trusted_private_chat", "topic": topic,
                                   "initial_state": [["type": "m.room.encryption", "state_key": "", "content": ["algorithm": "m.megolm.v1.aes-sha2"]],
                                                     ["type": "m.room.history_visibility", "state_key": "", "content": ["history_visibility": "invited"]]]]
        let json = try await TemaHTTP.request(clientProxy, "POST", "/_matrix/client/v3/createRoom", json: body) as? [String: Any]
        guard let roomID = json?["room_id"] as? String else { throw TemaPeopleError.failed }
        let directPath = "/_matrix/client/v3/user/\(TemaHTTP.enc(me))/account_data/m.direct"
        var direct = (try? await TemaHTTP.request(clientProxy, "GET", directPath, allowMissing: true) as? [String: Any]) ?? [:]
        direct[userID] = ((direct[userID] as? [String]) ?? []) + [roomID]
        _ = try? await TemaHTTP.request(clientProxy, "PUT", directPath, json: direct)
        return roomID
    }
}

enum TemaPeopleError: Error {
    case usernameTaken
    case failed
}

//
// Copyright 2026 TEMA.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
import SwiftUI

/// TEMA one-time invite links, the same as on Android.
///
/// The inviter's app keeps a random secret in the account data `io.tema.invites` and shares
/// `https://<server>/tema/add#<localpart>.<secret>`. Whoever opens it starts a direct chat whose topic carries the
/// secret; the inviter's app accepts that invite only once, then forgets the secret.
enum TemaInvites {
    static let accountDataType = "io.tema.invites"
    static let topicPrefix = "tema-invite:"
    private static let maxPending = 30

    struct Link {
        let userID: String
        let secret: String
    }

    static func createLink(_ clientProxy: ClientProxyProtocol?) async throws -> String {
        guard let clientProxy, let serverName = clientProxy.userIDServerName else { throw TemaPeopleError.failed }
        let alphabet = Array("ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789")
        let secret = String((0..<20).map { _ in alphabet[Int.random(in: 0..<alphabet.count)] })
        let secrets = Array((await pendingSecrets(clientProxy) + [secret]).suffix(maxPending))
        try await save(secrets, clientProxy)
        let localpart = clientProxy.userID.dropFirst().split(separator: ":").first.map(String.init) ?? ""
        return "https://\(serverName)/tema/add#\(localpart).\(secret)"
    }

    /// Finds a TEMA link in any text.
    static func parse(_ text: String, serverName: String) -> Link? {
        guard let match = text.range(of: #"/tema/add#[a-z0-9._=\-/]+\.[A-Za-z0-9]{12,64}"#, options: .regularExpression) else { return nil }
        let tail = text[match].dropFirst("/tema/add#".count)
        guard let dot = tail.lastIndex(of: ".") else { return nil }
        return Link(userID: "@\(tail[..<dot]):\(serverName)", secret: String(tail[tail.index(after: dot)...]))
    }

    /// Opens a link: a direct chat with the person who made it.
    static func accept(_ link: Link, _ clientProxy: ClientProxyProtocol?) async throws -> String {
        guard let clientProxy, link.userID != clientProxy.userID else { throw TemaPeopleError.failed }
        if case let .success(existing?) = clientProxy.directRoomForUserID(link.userID) { return existing }
        return try await TemaPeople.shared.createDirectRoom(with: link.userID, topic: topicPrefix + link.secret)
    }

    static func pendingSecrets(_ clientProxy: ClientProxyProtocol?) async -> [String] {
        let path = "/_matrix/client/v3/user/\(TemaHTTP.enc(clientProxy?.userID ?? ""))/account_data/\(accountDataType)"
        let json = (try? await TemaHTTP.request(clientProxy, "GET", path, allowMissing: true)) as? [String: Any]
        return json?["secrets"] as? [String] ?? []
    }

    /// Uses up a secret: true if it was valid, and then it is gone for good.
    static func consume(_ secret: String, _ clientProxy: ClientProxyProtocol?) async -> Bool {
        let secrets = await pendingSecrets(clientProxy)
        guard secrets.contains(secret) else { return false }
        try? await save(secrets.filter { $0 != secret }, clientProxy)
        return true
    }

    private static func save(_ secrets: [String], _ clientProxy: ClientProxyProtocol?) async throws {
        let path = "/_matrix/client/v3/user/\(TemaHTTP.enc(clientProxy?.userID ?? ""))/account_data/\(accountDataType)"
        _ = try await TemaHTTP.request(clientProxy, "PUT", path, json: ["secrets": secrets])
    }
}

/// TEMA: which invites are accepted on their own, as on Android.
///
/// - A direct chat carrying one of my unused link secrets: joined, the secret used up.
/// - A direct chat from someone who found me by @username, phone or QR code: joined, if I can be found.
/// - Stories of a contact: joined. An appeal, on the support account: joined.
/// - Any other direct-chat invite from someone I have no chat with: declined. Groups are left to me.
final class TemaInviteGuard {
    static let shared = TemaInviteGuard()

    private var clientProxy: ClientProxyProtocol?
    private var handled: Set<String> = []
    private var cancellable: AnyCancellable?

    private init() { }

    func start(_ clientProxy: ClientProxyProtocol) {
        self.clientProxy = clientProxy
        cancellable = clientProxy.staticRoomSummaryProvider.roomListPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] summaries in
                guard let self else { return }
                for summary in summaries where summary.joinRequestType?.isInvite == true && !handled.contains(summary.id) {
                    handled.insert(summary.id)
                    Task { await self.handle(summary.id) }
                }
            }
    }

    private func handle(_ roomID: String) async {
        guard let clientProxy, case let .invited(room) = await clientProxy.roomForIdentifier(roomID) else { return }
        let topic = room.info.topic ?? ""
        let inviterID = room.inviter?.userID
        let hasOtherChat: Bool = {
            guard let inviterID, case let .success(existing?) = clientProxy.directRoomForUserID(inviterID) else { return false }
            return existing != roomID
        }()
        if topic.hasPrefix(TemaInvites.topicPrefix) {
            if await TemaInvites.consume(String(topic.dropFirst(TemaInvites.topicPrefix.count)), clientProxy) {
                await joinAndClearTopic(roomID)
            } else if room.info.isDirect, !hasOtherChat {
                _ = await room.rejectInvitation()
            }
        } else if room.info.isDirect, topic == TemaPeople.foundTopic {
            let settings = await TemaPeople.shared.load()
            if settings.roomID != nil, settings.username != nil || settings.phone != nil {
                await joinAndClearTopic(roomID)
            }
        } else if topic == "tema-stories" {
            if hasOtherChat {
                _ = await clientProxy.joinRoom(roomID, via: [])
            } else {
                _ = await room.rejectInvitation()
            }
        } else if topic == "tema-appeal" {
            if clientProxy.userID.hasPrefix("@support:") { _ = await clientProxy.joinRoom(roomID, via: []) }
        } else if room.info.isDirect, !hasOtherChat {
            _ = await room.rejectInvitation()
        }
    }

    private func joinAndClearTopic(_ roomID: String) async {
        guard case .success = await clientProxy?.joinRoom(roomID, via: []) else { return }
        _ = try? await TemaHTTP.request(clientProxy, "PUT", "/_matrix/client/v3/rooms/\(TemaHTTP.enc(roomID))/state/m.room.topic", json: ["topic": ""])
    }
}

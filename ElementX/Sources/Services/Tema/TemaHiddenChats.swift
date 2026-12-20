//
// Copyright 2026 TEMA.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Compound
import CryptoKit
import SwiftUI

/// TEMA: chats hidden from the chat list, as on Android. They show only after the secret code is typed in the chat
/// list search, until TEMA goes to the background.
@Observable final class TemaHiddenChats {
    static let shared = TemaHiddenChats()
    static let changedNotification = Notification.Name("TemaHiddenChatsChanged")

    private(set) var hiddenIDs: Set<String>
    private(set) var hasCode: Bool
    private(set) var isRevealed = false
    @ObservationIgnored private var observer: NSObjectProtocol?

    private init() {
        hiddenIDs = Set(UserDefaults.standard.stringArray(forKey: "tema_hidden_chats") ?? [])
        hasCode = UserDefaults.standard.string(forKey: "tema_hidden_code") != nil
        observer = NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in TemaHiddenChats.shared.conceal() }
        }
    }

    /// The chats to leave out of the list right now: none while they are revealed.
    var idsToHide: Set<String> { isRevealed ? [] : hiddenIDs }

    func isHidden(_ roomID: String) -> Bool { hiddenIDs.contains(roomID) }

    func setHidden(_ roomID: String, _ hidden: Bool) {
        if hidden { hiddenIDs.insert(roomID) } else { hiddenIDs.remove(roomID) }
        UserDefaults.standard.set(Array(hiddenIDs), forKey: "tema_hidden_chats")
        changed()
    }

    func setCode(_ code: String?) {
        let trimmed = code?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        UserDefaults.standard.set(trimmed.isEmpty ? nil : Self.hash(trimmed), forKey: "tema_hidden_code")
        hasCode = !trimmed.isEmpty
        if !hasCode {
            // Without a code nothing could bring them back: the hidden chats show again.
            hiddenIDs = []
            UserDefaults.standard.removeObject(forKey: "tema_hidden_chats")
        }
        changed()
    }

    /// Reveals the hidden chats if the search text is the secret code.
    @discardableResult
    func tryReveal(_ query: String) -> Bool {
        guard !isRevealed, let stored = UserDefaults.standard.string(forKey: "tema_hidden_code"),
              Self.hash(query.trimmingCharacters(in: .whitespacesAndNewlines)) == stored else { return false }
        isRevealed = true
        changed()
        return true
    }

    func conceal() {
        guard isRevealed else { return }
        isRevealed = false
        changed()
    }

    private func changed() {
        NotificationCenter.default.post(name: Self.changedNotification, object: nil)
    }

    private static func hash(_ code: String) -> String {
        SHA256.hash(data: Data(("tema-hidden:" + code).utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

/// TEMA: «Скрытый чат» in the chat's details.
struct TemaHiddenChatRow: View {
    let roomID: String
    @State private var store = TemaHiddenChats.shared

    var body: some View {
        if store.hasCode {
            ListRow(label: .default(title: "Скрытый чат", icon: \.visibilityOff),
                    kind: .toggle(Binding(get: { store.isHidden(roomID) }, set: { store.setHidden(roomID, $0) })))
        } else {
            ListRow(label: .default(title: "Скрытый чат",
                                    description: "Сначала задайте код скрытых чатов в настройках",
                                    icon: \.visibilityOff),
                    kind: .label)
        }
    }
}

/// TEMA: the secret code of hidden chats, in the settings.
struct TemaHiddenChatsCodeRow: View {
    @State private var store = TemaHiddenChats.shared
    @State private var isEditing = false
    @State private var code = ""

    var body: some View {
        ListRow(label: .default(title: "Скрытые чаты",
                                description: store.hasCode ? "Наберите код в поиске чатов, чтобы их увидеть" : "Код не задан",
                                icon: \.lock),
                kind: .button { isEditing = true })
            .alert("Код скрытых чатов", isPresented: $isEditing) {
                SecureField("Код", text: $code)
                Button("Сохранить") {
                    store.setCode(code)
                    code = ""
                }
                if store.hasCode {
                    Button("Убрать код", role: .destructive) { store.setCode(nil) }
                }
                Button("Отмена", role: .cancel) { code = "" }
            } message: {
                Text("Скрытые чаты не видны в списке. Чтобы показать их, наберите этот код в поиске чатов — они пропадут снова, когда TEMA уйдёт в фон.")
            }
    }
}

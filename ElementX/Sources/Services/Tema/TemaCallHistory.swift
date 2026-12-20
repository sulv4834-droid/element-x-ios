//
// Copyright 2026 TEMA.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
import SwiftUI

/// A local log of the calls made and received on this phone. It is never sent anywhere.
final class TemaCallHistory {
    struct Entry: Codable, Identifiable, Equatable {
        enum Kind: String, Codable { case outgoing, answered, declined, missed }

        var id: UUID = .init()
        let roomID: String
        let roomName: String?
        let kind: Kind
        let isAudioOnly: Bool
        let startedAt: Date
        var duration: TimeInterval?
    }

    static let shared = TemaCallHistory()

    private let key = "tema_call_history"
    let entriesSubject: CurrentValueSubject<[Entry], Never>

    private init() {
        let data = UserDefaults.standard.data(forKey: key)
        entriesSubject = .init(data.flatMap { try? JSONDecoder().decode([Entry].self, from: $0) } ?? [])
    }

    func add(_ entry: Entry) {
        update { entries in entries.insert(entry, at: 0) }
    }

    /// Sets the duration of the latest outgoing or answered call in the room that has none yet.
    func finishLastCall(roomID: String, endedAt: Date = .now) {
        update { entries in
            guard let index = entries.firstIndex(where: { $0.roomID == roomID && $0.duration == nil && ($0.kind == .outgoing || $0.kind == .answered) }) else { return }
            entries[index].duration = max(0, endedAt.timeIntervalSince(entries[index].startedAt))
        }
    }

    func clear() {
        update { $0.removeAll() }
    }

    private func update(_ change: (inout [Entry]) -> Void) {
        var entries = entriesSubject.value
        change(&entries)
        entries = Array(entries.prefix(500))
        if let data = try? JSONEncoder().encode(entries) { UserDefaults.standard.set(data, forKey: key) }
        entriesSubject.send(entries)
    }
}

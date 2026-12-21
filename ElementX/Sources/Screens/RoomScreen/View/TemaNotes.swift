//
// Copyright 2026 TEMA.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Compound
import SwiftUI

/// TEMA: private notes in a chat, as on Android — kept on this phone only, never sent.
@Observable final class TemaNotes {
    struct Note: Codable, Identifiable, Equatable {
        let id: String
        var text: String
        let createdAt: Date
    }

    static let shared = TemaNotes()

    private(set) var notes: [String: [Note]]
    /// The room whose notes sheet is open.
    var openRoomID: String?

    private init() {
        notes = UserDefaults.standard.data(forKey: "tema_notes").flatMap { try? JSONDecoder().decode([String: [Note]].self, from: $0) } ?? [:]
    }

    func notes(in roomID: String) -> [Note] {
        (notes[roomID] ?? []).sorted { $0.createdAt > $1.createdAt }
    }

    func add(_ text: String, in roomID: String) {
        notes[roomID, default: []].append(Note(id: UUID().uuidString, text: text, createdAt: .now))
        save()
    }

    func delete(_ id: String, in roomID: String) {
        notes[roomID]?.removeAll { $0.id == id }
        save()
    }

    private func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(notes), forKey: "tema_notes")
    }
}

/// TEMA: «📝 Заметки» under the chat header when the chat has any.
struct TemaNotesChip: View {
    let roomID: String
    @State private var store = TemaNotes.shared

    var body: some View {
        let count = store.notes(in: roomID).count
        if count > 0 {
            Button { store.openRoomID = roomID } label: {
                HStack(spacing: 6) {
                    CompoundIcon(\.visibilityOff, size: .xSmall, relativeTo: .compound.bodySM)
                    Text("Мои заметки: \(count)")
                        .font(.compound.bodySMSemibold)
                    Spacer()
                }
                .foregroundStyle(Color.accentColor)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
            }
        }
    }
}

struct TemaNotesSheet: View {
    let roomID: String
    @Environment(\.dismiss) private var dismiss
    @State private var store = TemaNotes.shared
    @State private var text = ""

    var body: some View {
        ElementNavigationStack {
            List {
                Section {
                    TextField("Новая заметка", text: $text, axis: .vertical)
                        .lineLimit(1...5)
                    Button("Добавить") {
                        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !trimmed.isEmpty else { return }
                        store.add(trimmed, in: roomID)
                        text = ""
                    }
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } footer: {
                    Text("Заметки видны только вам, на этом телефоне.")
                }
                ForEach(store.notes(in: roomID)) { note in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(note.text)
                            .font(.compound.bodyLG)
                            .foregroundStyle(.compound.textPrimary)
                            .textSelection(.enabled)
                        Text(note.createdAt.formatted(date: .abbreviated, time: .shortened))
                            .font(.compound.bodyXS)
                            .foregroundStyle(.compound.textSecondary)
                    }
                }
                .onDelete { offsets in
                    let list = store.notes(in: roomID)
                    offsets.forEach { store.delete(list[$0].id, in: roomID) }
                }
            }
            .navigationTitle("Мои заметки")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") { dismiss() }
                }
            }
        }
    }
}

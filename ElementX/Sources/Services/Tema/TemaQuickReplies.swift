//
// Copyright 2026 TEMA.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Compound
import SwiftUI

/// TEMA: a saved reply typed with «/key» in the composer, as on Android.
struct TemaQuickReply: Codable, Equatable, Identifiable {
    var key: String
    var text: String
    var folderID: String

    var id: String { key }
}

struct TemaQuickReplyFolder: Codable, Equatable, Identifiable {
    var id: String
    var name: String
}

/// TEMA: quick replies and their folders, kept on the phone.
@Observable final class TemaQuickReplies {
    static let shared = TemaQuickReplies()

    private(set) var replies: [TemaQuickReply]
    private(set) var folders: [TemaQuickReplyFolder]

    private init() {
        let defaults = UserDefaults.standard
        replies = defaults.data(forKey: "tema_quick_replies").flatMap { try? JSONDecoder().decode([TemaQuickReply].self, from: $0) } ?? [
            .init(key: "привет", text: "Привет! Рад тебя слышать 🙂", folderID: "f_hello"),
            .init(key: "занят", text: "Сейчас занят, отвечу чуть позже.", folderID: "f_calls"),
            .init(key: "спасибо", text: "Спасибо большое! 🙏", folderID: "f_bye"),
            .init(key: "созвон", text: "Давай созвонимся вечером, после 19:00?", folderID: "f_calls"),
            .init(key: "еду", text: "Уже еду, буду минут через 15.", folderID: "f_meet")
        ]
        folders = defaults.data(forKey: "tema_quick_folders").flatMap { try? JSONDecoder().decode([TemaQuickReplyFolder].self, from: $0) } ?? [
            .init(id: "f_hello", name: "Приветствие"),
            .init(id: "f_meet", name: "Встречи"),
            .init(id: "f_calls", name: "Звонки"),
            .init(id: "f_bye", name: "Завершение")
        ]
    }

    /// Replies whose key starts with what follows «/», best matches first.
    func matching(_ query: String) -> [TemaQuickReply] {
        let query = query.lowercased()
        guard !query.isEmpty else { return replies }
        return replies.filter { $0.key.lowercased().hasPrefix(query) } + replies.filter { !$0.key.lowercased().hasPrefix(query) && $0.key.lowercased().contains(query) }
    }

    func save(_ reply: TemaQuickReply, replacing previousKey: String?) {
        replies.removeAll { $0.key == reply.key || $0.key == previousKey }
        replies.append(reply)
        persist()
    }

    func delete(key: String) {
        replies.removeAll { $0.key == key }
        persist()
    }

    func addFolder(named name: String) {
        folders.append(.init(id: "f_" + UUID().uuidString.prefix(8), name: name))
        persist()
    }

    func deleteFolder(id: String) {
        folders.removeAll { $0.id == id }
        persist()
    }

    private func persist() {
        UserDefaults.standard.set(try? JSONEncoder().encode(replies), forKey: "tema_quick_replies")
        UserDefaults.standard.set(try? JSONEncoder().encode(folders), forKey: "tema_quick_folders")
    }
}

/// TEMA: the quick replies manager, opened from the composer's «+» menu.
struct TemaQuickRepliesScreen: View {
    @Environment(\.dismiss) private var dismiss
    @State private var store = TemaQuickReplies.shared
    @State private var editing: TemaQuickReply?
    @State private var editingKey: String?
    @State private var newFolderName = ""
    @State private var isAddingFolder = false

    var body: some View {
        ElementNavigationStack {
            Form {
                Section {
                    Text("Наберите «/» и слово в поле сообщения, чтобы вставить ответ.")
                        .font(.compound.bodySM)
                        .foregroundStyle(.compound.textSecondary)
                }
                ForEach(sections, id: \.id) { section in
                    Section(section.name) {
                        ForEach(section.replies) { reply in
                            Button { edit(reply) } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("/" + reply.key).font(.compound.bodyMDSemibold).foregroundStyle(.compound.textPrimary)
                                    Text(reply.text).font(.compound.bodySM).foregroundStyle(.compound.textSecondary).lineLimit(2)
                                }
                            }
                        }
                        .onDelete { offsets in offsets.forEach { store.delete(key: section.replies[$0].key) } }
                    }
                }
            }
            .compoundList()
            .navigationTitle("Быстрые ответы")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Готово") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button("Новый ответ") { edit(.init(key: "", text: "", folderID: store.folders.first?.id ?? "")) }
                        Button("Новая папка") { isAddingFolder = true }
                    } label: {
                        CompoundIcon(\.plus)
                    }
                }
            }
            .alert("Новая папка", isPresented: $isAddingFolder) {
                TextField("Название", text: $newFolderName)
                Button("Добавить") {
                    let name = newFolderName.trimmingCharacters(in: .whitespaces)
                    if !name.isEmpty { store.addFolder(named: name) }
                    newFolderName = ""
                }
                Button("Отмена", role: .cancel) { newFolderName = "" }
            }
            .sheet(item: $editing) { reply in
                TemaQuickReplyEditor(reply: reply, folders: store.folders) { saved in
                    store.save(saved, replacing: editingKey)
                }
            }
        }
    }

    private var sections: [(id: String, name: String, replies: [TemaQuickReply])] {
        let known = Set(store.folders.map(\.id))
        var result = store.folders.map { folder in (id: folder.id, name: folder.name, replies: store.replies.filter { $0.folderID == folder.id }) }
        let loose = store.replies.filter { !known.contains($0.folderID) }
        if !loose.isEmpty { result.append((id: "none", name: "Без папки", replies: loose)) }
        return result
    }

    private func edit(_ reply: TemaQuickReply) {
        editingKey = reply.key.isEmpty ? nil : reply.key
        editing = reply.key.isEmpty ? TemaQuickReply(key: " ", text: "", folderID: reply.folderID) : reply
    }
}

private struct TemaQuickReplyEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var reply: TemaQuickReply
    let folders: [TemaQuickReplyFolder]
    let onSave: (TemaQuickReply) -> Void

    var body: some View {
        ElementNavigationStack {
            Form {
                Section("Слово после «/»") {
                    TextField("например, привет", text: $reply.key)
                        .textInputAutocapitalization(.never)
                }
                Section("Текст ответа") {
                    TextField("Текст", text: $reply.text, axis: .vertical)
                        .lineLimit(3...8)
                }
                Section {
                    Picker("Папка", selection: $reply.folderID) {
                        Text("Без папки").tag("")
                        ForEach(folders) { Text($0.name).tag($0.id) }
                    }
                }
            }
            .compoundList()
            .navigationTitle("Быстрый ответ")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { if reply.key == " " { reply.key = "" } }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Сохранить") {
                        reply.key = reply.key.lowercased().filter { $0.isLetter || $0.isNumber }
                        onSave(reply)
                        dismiss()
                    }
                    .disabled(reply.key.filter { $0.isLetter || $0.isNumber }.isEmpty || reply.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}

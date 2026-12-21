//
// Copyright 2026 TEMA.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Compound
import SwiftUI

/// TEMA: the composer's extra sheets (stickers, hidden text) and the revealed hidden text.
@Observable final class TemaChatExtras {
    enum Sheet: String, Identifiable {
        case stickers, hiddenText
        var id: String { rawValue }
    }

    static let shared = TemaChatExtras()
    static let spoilerScheme = "tema-spoiler"

    var sheet: Sheet?
    var roomID = ""
    /// Hidden text tapped in a message, shown in an alert.
    var revealed: String?

    /// The same stickers as Android: big emoji sent as a message.
    static let stickers = ["😀", "😂", "🥲", "😍", "😎", "🤔", "😴", "😡", "🥳", "👍", "👎", "🙏",
                           "👏", "💪", "🔥", "❤️", "💔", "🎉", "😱", "🤝", "🐱", "🍕", "☕", "🚀"]

    private init() { }

    func open(_ sheet: Sheet, roomID: String) {
        self.roomID = roomID
        self.sheet = sheet
    }

    /// Hidden text taps arrive as links; returns true when the URL was one.
    func handle(_ url: URL) -> Bool {
        // A TEMA one-time link opens a chat with its maker instead of the browser.
        if url.absoluteString.contains("/tema/add#") {
            let text = url.absoluteString
            Task { await TemaPeople.shared.openInviteLink(text) }
            return true
        }
        guard url.scheme == Self.spoilerScheme else { return false }
        revealed = String(url.absoluteString.dropFirst(Self.spoilerScheme.count + 1)).removingPercentEncoding ?? ""
        return true
    }

    func send(_ body: String, html: String?) {
        let roomID = roomID
        Task { await TemaScheduled.shared.sendNow(roomID: roomID, body: body, html: html) }
    }
}

struct TemaStickersSheet: View {
    @Environment(\.dismiss) private var dismiss
    private let columns = Array(repeating: GridItem(.flexible()), count: 4)

    var body: some View {
        ElementNavigationStack {
            ScrollView {
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(TemaChatExtras.stickers, id: \.self) { sticker in
                        Button {
                            TemaChatExtras.shared.send(sticker, html: nil)
                            dismiss()
                        } label: {
                            Text(sticker)
                                .font(.system(size: 48))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(8)
            }
            .navigationTitle("Стикеры")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

struct TemaHiddenTextSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var visible = ""
    @State private var hidden = ""

    var body: some View {
        ElementNavigationStack {
            Form {
                Section {
                    TextField("Видимый текст (необязательно)", text: $visible, axis: .vertical)
                    TextField("Скрытый текст", text: $hidden, axis: .vertical)
                        .lineLimit(2...6)
                } footer: {
                    Text("Скрытый текст показывается точками ▒▒▒, пока его не нажмут.")
                }
            }
            .compoundList()
            .navigationTitle("Скрытый текст")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Отправить") {
                        let text = hidden.trimmingCharacters(in: .whitespacesAndNewlines)
                        let prefix = visible.trimmingCharacters(in: .whitespacesAndNewlines)
                        TemaChatExtras.shared.send((prefix.isEmpty ? "" : prefix + " ") + "▒▒▒",
                                                   html: (prefix.isEmpty ? "" : escape(prefix) + " ") + "<span data-mx-spoiler>\(escape(text))</span>")
                        dismiss()
                    }
                    .disabled(hidden.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\n", with: "<br>")
    }
}

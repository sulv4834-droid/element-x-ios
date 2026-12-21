//
// Copyright 2026 TEMA.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Observation
import SwiftUI

/// Highlighted messages: a colored glow around the bubble, kept on this phone, as on Android.
@Observable
final class TemaHighlights {
    static let shared = TemaHighlights()

    /// The same six colors as Android; orange (the last) is the default.
    static let colors: [(name: String, color: Color)] = [("Жёлтый", Color(red: 0.98, green: 0.80, blue: 0.08)),
                                                         ("Зелёный", Color(red: 0.29, green: 0.87, blue: 0.50)),
                                                         ("Синий", Color(red: 0.38, green: 0.65, blue: 0.98)),
                                                         ("Красный", Color(red: 0.97, green: 0.44, blue: 0.44)),
                                                         ("Фиолетовый", Color(red: 0.75, green: 0.52, blue: 0.99)),
                                                         ("Оранжевый", Color(red: 1, green: 0.54, blue: 0.12))]
    static let defaultIndex = 5

    /// A message waiting for its color, from the long-press menu.
    var pendingEventID: String?

    private(set) var colorIndices: [String: Int]
    @ObservationIgnored private let key = "tema_highlight_colors"

    private init() {
        var indices = UserDefaults.standard.dictionary(forKey: "tema_highlight_colors") as? [String: Int] ?? [:]
        // Highlights saved before colors could be chosen are orange.
        for eventID in UserDefaults.standard.stringArray(forKey: "tema_highlights") ?? [] where indices[eventID] == nil {
            indices[eventID] = Self.defaultIndex
        }
        colorIndices = indices
    }

    func contains(_ eventID: String?) -> Bool {
        eventID.map { colorIndices[$0] != nil } ?? false
    }

    func color(for eventID: String?) -> Color? {
        guard let eventID, let index = colorIndices[eventID] else { return nil }
        return Self.colors[min(max(index, 0), Self.colors.count - 1)].color
    }

    /// From the menu: a highlighted message loses its glow, another one asks for a color.
    func toggle(_ eventID: String) {
        if colorIndices[eventID] != nil {
            set(nil, for: eventID)
        } else {
            pendingEventID = eventID
        }
    }

    func set(_ index: Int?, for eventID: String) {
        colorIndices[eventID] = index
        UserDefaults.standard.set(colorIndices, forKey: key)
        UserDefaults.standard.removeObject(forKey: "tema_highlights")
    }
}

/// TEMA: the highlight color picker.
struct TemaHighlightPicker: View {
    let eventID: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 18) {
            Text("Подсветить сообщение")
                .font(.compound.headingSMSemibold)
                .foregroundStyle(.compound.textPrimary)
            HStack(spacing: 14) {
                ForEach(TemaHighlights.colors.indices, id: \.self) { index in
                    Button {
                        TemaHighlights.shared.set(index, for: eventID)
                        dismiss()
                    } label: {
                        Circle()
                            .fill(TemaHighlights.colors[index].color)
                            .frame(width: 38, height: 38)
                            .shadow(color: TemaHighlights.colors[index].color.opacity(0.7), radius: 6)
                    }
                    .accessibilityLabel(TemaHighlights.colors[index].name)
                }
            }
        }
        .padding(24)
        .presentationDetents([.height(160)])
    }
}

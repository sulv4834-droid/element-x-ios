//
// Copyright 2026 TEMA.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Compound
import SwiftUI

/// TEMA: the app icon, one of 13 as on Android (the first is the standard one).
struct TemaAppIconPicker: View {
    @State private var selected = UIApplication.shared.alternateIconName

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 5)

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Иконка приложения")
                .font(.compound.bodyLG)
                .foregroundStyle(.compound.textPrimary)
            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(0..<13, id: \.self) { index in
                    let name: String? = index == 0 ? nil : "TemaIcon\(index)"
                    Button { choose(name) } label: {
                        preview(index)
                            .frame(width: 50, height: 50)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .padding(3)
                            .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous)
                                .stroke(selected == name ? Color.accentColor : .clear, lineWidth: 2.5))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Иконка \(index + 1)")
                }
            }
        }
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private func preview(_ index: Int) -> some View {
        if index == 0 {
            ZStack {
                Color(red: 0x0B / 255, green: 0x0D / 255, blue: 0x14 / 255)
                Image(asset: Asset.Images.appLogo).resizable().scaledToFit()
            }
        } else {
            Image("tema-icon-\(index)").resizable().scaledToFill()
        }
    }

    private func choose(_ name: String?) {
        guard UIApplication.shared.supportsAlternateIcons, name != selected else { return }
        selected = name
        Task {
            do {
                try await UIApplication.shared.setAlternateIconName(name)
            } catch {
                selected = UIApplication.shared.alternateIconName
            }
        }
    }
}

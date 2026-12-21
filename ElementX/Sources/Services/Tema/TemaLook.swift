//
// Copyright 2026 TEMA.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Compound
import SwiftUI

/// TEMA look chosen on this phone, as on Android: the color of my bubbles, the chat wallpaper and the glow strength.
@Observable final class TemaLook {
    struct Accent {
        let name: String
        let strong: Color
        let bubble: Color
    }

    struct Wallpaper {
        let name: String
        let colors: [Color]?
    }

    static let shared = TemaLook()

    static let accents: [Accent] = [.init(name: "Фиолетовый", strong: .init(hex: 0x8B5CF6), bubble: .init(hex: 0x6D3FE0)),
                                    .init(name: "Синий", strong: .init(hex: 0x60A5FA), bubble: .init(hex: 0x1E3A6E)),
                                    .init(name: "Оранжевый", strong: .init(hex: 0xFB923C), bubble: .init(hex: 0x6E3410)),
                                    .init(name: "Розовый", strong: .init(hex: 0xF472B6), bubble: .init(hex: 0x6E1F48)),
                                    .init(name: "Бирюзовый", strong: .init(hex: 0x2DD4BF), bubble: .init(hex: 0x0F5A52))]

    static let wallpapers: [Wallpaper] = [.init(name: "Без обоев", colors: nil),
                                          .init(name: "TEMA", colors: [.init(hex: 0x1A1426), .init(hex: 0x14141C), .init(hex: 0x0B0B10)]),
                                          .init(name: "Ночь", colors: [.init(hex: 0x0B0D14), .init(hex: 0x1B1F3A)]),
                                          .init(name: "Закат", colors: [.init(hex: 0x1A0F1F), .init(hex: 0x3A1A2A), .init(hex: 0x4A2A1A)]),
                                          .init(name: "Океан", colors: [.init(hex: 0x061A24), .init(hex: 0x0B2E3D)]),
                                          .init(name: "Лес", colors: [.init(hex: 0x0B140D), .init(hex: 0x16301C)]),
                                          .init(name: "Аврора", colors: [.init(hex: 0x0B0D14), .init(hex: 0x17304A), .init(hex: 0x2A1A4A)])]

    static let glows: [(name: String, strength: Double)] = [("Слабая", 0.55), ("Средняя", 1), ("Сильная", 1.5)]

    var accentIndex: Int { didSet { save() } }
    var wallpaperIndex: Int { didSet { save() } }
    var glowIndex: Int { didSet { save() } }

    private init() {
        let defaults = UserDefaults.standard
        // Purple and the TEMA wallpaper are the defaults, as on Android.
        accentIndex = min(defaults.integer(forKey: "tema_look_accent"), Self.accents.count - 1)
        wallpaperIndex = defaults.object(forKey: "tema_look_wallpaper") as? Int ?? 1
        glowIndex = defaults.object(forKey: "tema_look_glow") as? Int ?? 1
    }

    var bubble: Color { Self.accents[accentIndex].bubble }
    var wallpaperColors: [Color]? { Self.wallpapers[min(max(wallpaperIndex, 0), Self.wallpapers.count - 1)].colors }
    var glowStrength: Double { Self.glows[min(max(glowIndex, 0), Self.glows.count - 1)].strength }

    private func save() {
        UserDefaults.standard.set(accentIndex, forKey: "tema_look_accent")
        UserDefaults.standard.set(wallpaperIndex, forKey: "tema_look_wallpaper")
        UserDefaults.standard.set(glowIndex, forKey: "tema_look_glow")
    }
}

/// TEMA: the chat wallpaper behind the timeline.
struct TemaWallpaperView: View {
    @State private var look = TemaLook.shared

    var body: some View {
        if let colors = look.wallpaperColors {
            LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing).ignoresSafeArea()
        } else {
            Color.compound.bgCanvasDefault.ignoresSafeArea()
        }
    }
}

/// TEMA: «Оформление» in the settings.
struct TemaLookRow: View {
    @State private var isPresented = false

    var body: some View {
        ListRow(label: .default(title: "Оформление чатов", icon: \.image),
                kind: .navigationLink { isPresented = true })
            .sheet(isPresented: $isPresented) { TemaLookScreen() }
    }
}

struct TemaLookScreen: View {
    @Environment(\.dismiss) private var dismiss
    @State private var look = TemaLook.shared

    var body: some View {
        ElementNavigationStack {
            Form {
                Section("Цвет моих сообщений") {
                    HStack(spacing: 14) {
                        ForEach(TemaLook.accents.indices, id: \.self) { index in
                            Button { look.accentIndex = index } label: {
                                Circle()
                                    .fill(TemaLook.accents[index].bubble)
                                    .frame(width: 36, height: 36)
                                    .overlay(Circle().stroke(look.accentIndex == index ? Color.white : .clear, lineWidth: 2.5))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(TemaLook.accents[index].name)
                        }
                    }
                    .padding(.vertical, 6)
                }
                Section("Обои чата") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(TemaLook.wallpapers.indices, id: \.self) { index in
                                Button { look.wallpaperIndex = index } label: {
                                    VStack(spacing: 4) {
                                        RoundedRectangle(cornerRadius: 10)
                                            .fill(LinearGradient(colors: TemaLook.wallpapers[index].colors ?? [.compound.bgCanvasDefault, .compound.bgCanvasDefault],
                                                                 startPoint: .topLeading, endPoint: .bottomTrailing))
                                            .frame(width: 58, height: 84)
                                            .overlay(RoundedRectangle(cornerRadius: 10)
                                                .stroke(look.wallpaperIndex == index ? Color.accentColor : Color.compound.borderInteractivePrimary, lineWidth: look.wallpaperIndex == index ? 2.5 : 1))
                                        Text(TemaLook.wallpapers[index].name)
                                            .font(.compound.bodyXS)
                                            .foregroundStyle(.compound.textSecondary)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 6)
                    }
                }
                Section("Яркость подсветки") {
                    Picker("Яркость подсветки", selection: $look.glowIndex) {
                        ForEach(TemaLook.glows.indices, id: \.self) { Text(TemaLook.glows[$0].name).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
            }
            .compoundList()
            .navigationTitle("Оформление чатов")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") { dismiss() }
                }
            }
        }
    }
}

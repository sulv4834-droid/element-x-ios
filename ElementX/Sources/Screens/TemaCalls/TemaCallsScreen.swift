//
// Copyright 2026 TEMA.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Compound
import SwiftUI

/// The «Звонки» tab: the calls made and received on this phone.
struct TemaCallsScreen: View {
    @State private var entries: [TemaCallHistory.Entry] = TemaCallHistory.shared.entriesSubject.value
    @State private var confirmClear = false

    private static let avatarColors: [Color] = [.init(hex: 0x5B7CFA), .init(hex: 0xF2994A), .init(hex: 0x2DBE8C),
                                                .init(hex: 0xE0607E), .init(hex: 0x8E6CF0), .init(hex: 0x20A4C9)]

    var body: some View {
        Group {
            if entries.isEmpty {
                Text("Здесь будут ваши звонки")
                    .font(.compound.bodyLG)
                    .foregroundStyle(.compound.textSecondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(entries) { entry in
                        row(entry)
                    }
                    Button(role: .destructive) { confirmClear = true } label: {
                        Label("Очистить историю", icon: \.delete)
                    }
                }
                .listStyle(.plain)
            }
        }
        .navigationTitle("Звонки")
        .onReceive(TemaCallHistory.shared.entriesSubject.receive(on: DispatchQueue.main)) { entries = $0 }
        .confirmationDialog("Очистить историю звонков?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Очистить", role: .destructive) { TemaCallHistory.shared.clear() }
        }
    }

    private func row(_ entry: TemaCallHistory.Entry) -> some View {
        let name = entry.roomName ?? entry.roomID
        let isMissed = entry.kind == .missed || entry.kind == .declined
        return HStack(spacing: 12) {
            Text(String(name.trimmingCharacters(in: CharacterSet(charactersIn: "@!#")).prefix(1)).uppercased())
                .font(.compound.bodyLGSemibold)
                .foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(Self.avatarColors[abs(entry.roomID.hashValue) % Self.avatarColors.count], in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .font(.compound.bodyLG)
                    .foregroundStyle(isMissed ? .compound.textCriticalPrimary : .compound.textPrimary)
                Text(details(entry))
                    .font(.compound.bodySM)
                    .foregroundStyle(.compound.textSecondary)
            }
            Spacer(minLength: 0)
            CompoundIcon(entry.isAudioOnly ? \.voiceCall : \.videoCall)
                .foregroundStyle(.compound.iconSecondary)
        }
    }

    private func details(_ entry: TemaCallHistory.Entry) -> String {
        let kind = switch entry.kind {
        case .outgoing: "Исходящий"
        case .answered: "Входящий"
        case .declined: "Отклонён"
        case .missed: "Пропущенный"
        }
        let type = entry.isAudioOnly ? "аудио" : "видео"
        let duration = entry.duration.map { " · " + Duration.seconds(Int($0)).formatted(.time(pattern: .minuteSecond)) } ?? ""
        let time = entry.startedAt.formatted(.dateTime.day().month(.abbreviated).hour().minute())
        return "\(kind) · \(type)\(duration) · \(time)"
    }
}

private extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

/// Hosts the call history in the «Звонки» tab.
final class TemaCallsCoordinator: CoordinatorProtocol {
    func toPresentable() -> AnyView {
        AnyView(TemaCallsScreen())
    }
}

//
// Copyright 2026 TEMA.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Compound
import CryptoKit
import SwiftUI

/// TEMA: a 4-digit PIN asked before a chat opens, as on Android. Only a hash of each PIN is kept.
@Observable final class TemaRoomPins {
    static let shared = TemaRoomPins()

    private(set) var hashes: [String: String]

    private init() {
        hashes = UserDefaults.standard.dictionary(forKey: "tema_room_pins") as? [String: String] ?? [:]
    }

    nonisolated static func isLocked(_ roomID: String) -> Bool {
        (UserDefaults.standard.dictionary(forKey: "tema_room_pins") as? [String: String])?[roomID] != nil
    }

    func isLocked(_ roomID: String) -> Bool { hashes[roomID] != nil }

    func setPIN(_ pin: String, for roomID: String) {
        hashes[roomID] = Self.hash(pin, roomID)
        persist()
    }

    func removePIN(for roomID: String) {
        hashes[roomID] = nil
        persist()
    }

    func check(_ pin: String, for roomID: String) -> Bool {
        hashes[roomID] == Self.hash(pin, roomID)
    }

    private func persist() {
        UserDefaults.standard.set(hashes, forKey: "tema_room_pins")
        NotificationCenter.default.post(name: TemaHiddenChats.changedNotification, object: nil)
    }

    private static func hash(_ pin: String, _ roomID: String) -> String {
        SHA256.hash(data: Data("tema-room-pin:\(roomID):\(pin)".utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

/// TEMA: covers a locked chat until its PIN is typed.
struct TemaRoomPinGate: View {
    let roomID: String
    let onUnlock: () -> Void
    @State private var pin = ""
    @State private var isWrong = false
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(spacing: 20) {
            CompoundIcon(\.lock, size: .custom(40), relativeTo: .compound.headingLG)
                .foregroundStyle(Color.accentColor)
            Text("Чат защищён PIN-кодом")
                .font(.compound.headingMDBold)
                .foregroundStyle(.compound.textPrimary)
            HStack(spacing: 14) {
                ForEach(0..<4, id: \.self) { index in
                    Circle()
                        .fill(index < pin.count ? Color.accentColor : Color.compound.bgSubtlePrimary)
                        .frame(width: 16, height: 16)
                }
            }
            .modifier(TemaShake(trigger: isWrong))
            Text(isWrong ? "Неверный PIN" : " ")
                .font(.compound.bodySM)
                .foregroundStyle(.compound.textCriticalPrimary)
            TextField("", text: $pin)
                .keyboardType(.numberPad)
                .textContentType(.oneTimeCode)
                .focused($isFocused)
                .frame(width: 1, height: 1)
                .opacity(0.01)
                .onChange(of: pin) { _, value in
                    let digits = String(value.filter(\.isNumber).prefix(4))
                    if digits != value { pin = digits }
                    guard digits.count == 4 else { return }
                    if TemaRoomPins.shared.check(digits, for: roomID) {
                        onUnlock()
                    } else {
                        isWrong.toggle()
                        pin = ""
                    }
                }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.compound.bgCanvasDefault.ignoresSafeArea())
        .contentShape(Rectangle())
        .onTapGesture { isFocused = true }
        .onAppear { isFocused = true }
    }
}

private struct TemaShake: ViewModifier {
    let trigger: Bool
    @State private var offset: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .offset(x: offset)
            .onChange(of: trigger) {
                withAnimation(.linear(duration: 0.06).repeatCount(5, autoreverses: true)) { offset = 8 }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.32) { offset = 0 }
            }
    }
}

/// TEMA: «PIN-код чата» in the chat's details.
struct TemaRoomPinRow: View {
    let roomID: String
    @State private var store = TemaRoomPins.shared
    @State private var isEditing = false
    @State private var pin = ""

    var body: some View {
        ListRow(label: .default(title: "PIN-код чата",
                                description: store.isLocked(roomID) ? "Включён" : "Спрашивать PIN при открытии чата",
                                icon: \.lock),
                kind: .button { isEditing = true })
            .alert("PIN-код чата", isPresented: $isEditing) {
                SecureField("4 цифры", text: $pin)
                    .keyboardType(.numberPad)
                Button("Сохранить") {
                    let digits = pin.filter(\.isNumber)
                    if digits.count == 4 { store.setPIN(digits, for: roomID) }
                    pin = ""
                }
                if store.isLocked(roomID) {
                    Button("Убрать PIN", role: .destructive) { store.removePIN(for: roomID) }
                }
                Button("Отмена", role: .cancel) { pin = "" }
            } message: {
                Text("Чат откроется только после ввода этих 4 цифр, а в списке чатов не будет видно его сообщений.")
            }
    }
}

//
// Copyright 2026 TEMA.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Compound
import PhotosUI
import SwiftUI

/// TEMA: appeals to the makers («Написать создателям»), the same as on Android.
///
/// Each appeal is a private, encrypted room between the user and @support, with the topic `tema-appeal` and its kind,
/// status and device in the state event `kg.tema.appeal`. The text and screenshot are ordinary messages. These rooms
/// never show in the chat list: the user sees them in «Мои обращения», the support account in «Обращения пользователей».
enum TemaAppeals {
    static let topic = "tema-appeal"
    static let roomName = "Обращение в TEMA"
    static let stateType = "kg.tema.appeal"

    enum Kind: String, CaseIterable {
        case bug, idea
        var title: String { self == .bug ? "Проблема" : "Идея" }
    }

    enum Status: String, CaseIterable {
        case new, work, done
        var title: String {
            switch self {
            case .new: "Новое"
            case .work: "В работе"
            case .done: "Решено"
            }
        }
    }

    struct Appeal: Identifiable {
        let id: String
        let kind: Kind
        let status: Status
        let device: String
        let createdAt: Date
        let otherName: String
        let unread: Bool
    }

    static var client: ClientProxyProtocol? { TemaPeople.shared.client }

    static var isSupport: Bool { client?.userID.hasPrefix("@support:") == true }

    static var device: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        var system = utsname()
        uname(&system)
        let model = withUnsafeBytes(of: &system.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return "\(model), iOS \(UIDevice.current.systemVersion), TEMA \(version)"
    }

    static func list() async -> [Appeal] {
        guard let client else { return [] }
        var appeals: [Appeal] = []
        for summary in client.staticRoomSummaryProvider.roomListPublisher.value where summary.name == roomName && summary.isJoined {
            let state = await readState(summary.id)
            let other = summary.heroes.first { $0.id != client.userID }
            appeals.append(Appeal(id: summary.id,
                                  kind: Kind(rawValue: state["type"] as? String ?? "") ?? .bug,
                                  status: Status(rawValue: state["status"] as? String ?? "") ?? .new,
                                  device: state["device"] as? String ?? "",
                                  createdAt: Date(timeIntervalSince1970: ((state["createdAt"] as? NSNumber)?.doubleValue ?? 0) / 1000),
                                  otherName: other?.displayName ?? other?.id ?? "",
                                  unread: summary.unreadMessagesCount > 0 || summary.unreadNotificationsCount > 0))
        }
        return appeals.sorted { $0.createdAt > $1.createdAt }
    }

    /// Opens a new appeal and sends its text (and screenshot); returns its room.
    static func create(kind: Kind, text: String, screenshot: Data?) async throws -> String {
        guard let client, let serverName = client.userIDServerName else { throw TemaPeopleError.failed }
        let body: [String: Any] = ["preset": "private_chat", "name": roomName, "topic": topic, "invite": ["@support:\(serverName)"],
                                   "initial_state": [["type": "m.room.encryption", "state_key": "", "content": ["algorithm": "m.megolm.v1.aes-sha2"]],
                                                     ["type": stateType, "state_key": "",
                                                      "content": ["type": kind.rawValue, "status": Status.new.rawValue, "device": device,
                                                                  "createdAt": Int64(Date.now.timeIntervalSince1970 * 1000)]]],
                                   "power_level_content_override": ["events": [stateType: 0]]]
        let json = try await TemaHTTP.request(client, "POST", "/_matrix/client/v3/createRoom", json: body) as? [String: Any]
        guard let roomID = json?["room_id"] as? String else { throw TemaPeopleError.failed }
        var joined: JoinedRoomProxyProtocol?
        for _ in 0..<40 {
            if case let .joined(room) = await client.roomForIdentifier(roomID) {
                joined = room
                break
            }
            try? await Task.sleep(for: .milliseconds(500))
        }
        guard let joined else { throw TemaPeopleError.failed }
        let header = (kind == .bug ? "🐞 Проблема" : "💡 Идея") + "\n" + text + "\n\n📱 " + device
        _ = await joined.timeline.sendMessage(header, html: nil, inReplyToEventID: nil, intentionalMentions: .empty)
        if let screenshot { _ = await TemaStories.shared.sendPhoto(screenshot, to: roomID) }
        return roomID
    }

    static func setStatus(_ status: Status, roomID: String) async {
        var state = await readState(roomID)
        state["status"] = status.rawValue
        _ = try? await TemaHTTP.request(client, "PUT", "/_matrix/client/v3/rooms/\(TemaHTTP.enc(roomID))/state/\(stateType)/", json: state)
    }

    private static func readState(_ roomID: String) async -> [String: Any] {
        (try? await TemaHTTP.request(client, "GET", "/_matrix/client/v3/rooms/\(TemaHTTP.enc(roomID))/state/\(stateType)/", allowMissing: true)) as? [String: Any] ?? [:]
    }
}

/// TEMA: «Написать создателям» and «Мои обращения» (or «Обращения пользователей» on @support), under «Помощь».
struct TemaAppealsRows: View {
    @State private var isWriting = false
    @State private var isListing = false

    var body: some View {
        if !TemaAppeals.isSupport {
            ListRow(label: .default(title: "Написать создателям", icon: \.chat),
                    kind: .navigationLink { isWriting = true })
                .sheet(isPresented: $isWriting) { TemaAppealForm() }
        }
        ListRow(label: .default(title: TemaAppeals.isSupport ? "Обращения пользователей" : "Мои обращения", icon: \.listBulleted),
                kind: .navigationLink { isListing = true })
            .sheet(isPresented: $isListing) { TemaAppealsList() }
    }
}

struct TemaAppealForm: View {
    @Environment(\.dismiss) private var dismiss
    @State private var kind = TemaAppeals.Kind.bug
    @State private var text = ""
    @State private var pick: PhotosPickerItem?
    @State private var screenshot: Data?
    @State private var isSending = false
    @State private var errorText: String?

    var body: some View {
        ElementNavigationStack {
            Form {
                Section {
                    Picker("Тип", selection: $kind) {
                        ForEach(TemaAppeals.Kind.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                Section {
                    TextField(kind == .bug ? "Что случилось?" : "Что можно улучшить?", text: $text, axis: .vertical)
                        .lineLimit(4...10)
                }
                Section {
                    PhotosPicker(selection: $pick, matching: .images) {
                        HStack(spacing: 12) {
                            CompoundIcon(\.image)
                            Text(screenshot == nil ? "Приложить скриншот" : "Скриншот приложен ✓")
                        }
                    }
                } footer: {
                    Text("К обращению добавятся модель телефона и версия: \(TemaAppeals.device)")
                }
            }
            .compoundList()
            .navigationTitle("Написать создателям")
            .navigationBarTitleDisplayMode(.inline)
            .disabled(isSending)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Отправить") { send() }
                        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onChange(of: pick) {
                Task { screenshot = try? await pick?.loadTransferable(type: Data.self) }
            }
            .alert(errorText ?? "", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
                Button("OK", role: .cancel) { }
            }
        }
    }

    private func send() {
        isSending = true
        Task {
            do {
                _ = try await TemaAppeals.create(kind: kind, text: text.trimmingCharacters(in: .whitespacesAndNewlines), screenshot: screenshot)
                dismiss()
            } catch {
                errorText = "Не удалось отправить. Проверьте интернет."
            }
            isSending = false
        }
    }
}

struct TemaAppealsList: View {
    @Environment(\.dismiss) private var dismiss
    @State private var appeals: [TemaAppeals.Appeal] = []
    @State private var isLoading = true

    var body: some View {
        ElementNavigationStack {
            List {
                if appeals.isEmpty, !isLoading {
                    Text("Обращений пока нет").foregroundStyle(.compound.textSecondary)
                }
                ForEach(appeals) { appeal in
                    HStack {
                        Button {
                            dismiss()
                            TemaPeople.shared.openRoom?(appeal.id)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text((appeal.kind == .bug ? "🐞 " : "💡 ") + appeal.kind.title + (appeal.unread ? " •" : ""))
                                    .font(.compound.bodyLGSemibold)
                                    .foregroundStyle(.compound.textPrimary)
                                Text([TemaAppeals.isSupport ? appeal.otherName : nil,
                                      appeal.createdAt.formatted(date: .abbreviated, time: .shortened)].compactMap(\.self).joined(separator: " · "))
                                    .font(.compound.bodySM)
                                    .foregroundStyle(.compound.textSecondary)
                            }
                        }
                        Spacer()
                        if TemaAppeals.isSupport {
                            Menu(appeal.status.title) {
                                ForEach(TemaAppeals.Status.allCases, id: \.self) { status in
                                    Button(status.title) {
                                        Task {
                                            await TemaAppeals.setStatus(status, roomID: appeal.id)
                                            appeals = await TemaAppeals.list()
                                        }
                                    }
                                }
                            }
                        } else {
                            Text(appeal.status.title)
                                .font(.compound.bodySMSemibold)
                                .foregroundStyle(appeal.status == .done ? .compound.textSuccessPrimary : Color.accentColor)
                        }
                    }
                }
            }
            .navigationTitle(TemaAppeals.isSupport ? "Обращения пользователей" : "Мои обращения")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
            }
            .task {
                appeals = await TemaAppeals.list()
                isLoading = false
            }
            .refreshable { appeals = await TemaAppeals.list() }
        }
    }
}

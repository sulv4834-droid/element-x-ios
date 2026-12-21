//
// Copyright 2026 TEMA.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Compound
import SwiftUI
import UserNotifications

/// TEMA: a message or 🔔 reminder to send in a chat later, kept on this phone.
nonisolated struct TemaScheduledItem: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var roomID: String
    var text: String
    var at: Date
    /// A 🔔 reminder (sent with the reminder mark) rather than an ordinary message.
    var isReminder: Bool
    /// A reminder only I see.
    var onlyMe: Bool
}

/// TEMA: a scheduled item being created or opened.
struct TemaScheduledEditing: Identifiable {
    let id = UUID()
    let roomID: String
    let isReminder: Bool
    let item: TemaScheduledItem?
}

/// TEMA: scheduled messages and reminders, sent from this iPhone when they are due, as on Android.
///
/// iOS does not let an app wake on the minute, so a due item goes out as soon as TEMA is open;
/// a notification at its time says so.
@Observable final class TemaScheduled {
    static let shared = TemaScheduled()

    private(set) var items: [TemaScheduledItem]
    var editing: TemaScheduledEditing?
    @ObservationIgnored private var clientProxy: ClientProxyProtocol?
    @ObservationIgnored private var isSending = false
    @ObservationIgnored private var loop: Task<Void, Never>?

    private init() {
        items = UserDefaults.standard.data(forKey: "tema_scheduled").flatMap { try? JSONDecoder().decode([TemaScheduledItem].self, from: $0) } ?? []
    }

    func attach(_ clientProxy: ClientProxyProtocol) {
        self.clientProxy = clientProxy
        loop?.cancel()
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.sendDue()
                try? await Task.sleep(for: .seconds(15))
            }
        }
    }

    func pending(in roomID: String) -> [TemaScheduledItem] {
        items.filter { $0.roomID == roomID }.sorted { $0.at < $1.at }
    }

    func save(_ item: TemaScheduledItem) {
        items = items.filter { $0.id != item.id } + [item]
        persist()
        Task { await sendDue() }
    }

    func cancel(id: String) {
        items.removeAll { $0.id == id }
        persist()
    }

    /// Sends a message right away (stickers, hidden text).
    func sendNow(roomID: String, body: String, html: String?) async {
        guard case let .joined(room) = await clientProxy?.roomForIdentifier(roomID) else { return }
        _ = await room.timeline.sendMessage(body, html: html, inReplyToEventID: nil, intentionalMentions: .empty)
    }

    /// Sends what is due; a failure stays and is tried again.
    func sendDue() async {
        guard !isSending, let clientProxy else { return }
        isSending = true
        defer { isSending = false }
        for item in items where item.at <= .now {
            guard case let .joined(room) = await clientProxy.roomForIdentifier(item.roomID) else {
                cancel(id: item.id)
                continue
            }
            let escaped = item.text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\n", with: "<br>")
            let result = if item.isReminder {
                await room.timeline.sendMessage("🔔 " + item.text,
                                                html: TemaMarks.mark("reminder", item.onlyMe ? "me" : "all") + escaped,
                                                inReplyToEventID: nil,
                                                intentionalMentions: .empty)
            } else {
                await room.timeline.sendMessage(item.text, html: nil, inReplyToEventID: nil, intentionalMentions: .empty)
            }
            if case .success = result { cancel(id: item.id) }
        }
    }

    private func persist() {
        UserDefaults.standard.set(try? JSONEncoder().encode(items), forKey: "tema_scheduled")
        TemaScheduledNotifications.schedule(items)
    }
}

/// TEMA: the notification at each item's time: the reminder itself, or a nudge to open TEMA so a message goes out.
nonisolated enum TemaScheduledNotifications {
    private static let prefix = "tema-scheduled-"

    static func schedule(_ items: [TemaScheduledItem]) {
        let center = UNUserNotificationCenter.current()
        center.getPendingNotificationRequests { pending in
            center.removePendingNotificationRequests(withIdentifiers: pending.map(\.identifier).filter { $0.hasPrefix(prefix) })
            for item in items where item.at > .now {
                let content = UNMutableNotificationContent()
                content.title = item.isReminder ? "🔔 Напоминание" : "⏰ Отложенное сообщение"
                content.body = item.isReminder ? item.text : "Откройте TEMA, чтобы оно ушло: " + item.text
                content.sound = UNNotificationSound(named: UNNotificationSoundName("tema_reminder.wav"))
                content.userInfo = ["room_id": item.roomID]
                let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: item.at)
                center.add(UNNotificationRequest(identifier: prefix + item.id,
                                                 content: content,
                                                 trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)))
            }
        }
    }
}

/// TEMA: the thin orange strip of pending reminders and messages under the chat header.
struct TemaScheduledStrip: View {
    let roomID: String
    @State private var store = TemaScheduled.shared
    @State private var isExpanded = false

    private static let orange = Color(red: 1, green: 0.71, blue: 0.28)

    var body: some View {
        let items = store.pending(in: roomID)
        if !items.isEmpty {
            VStack(spacing: 0) {
                ForEach(Array((isExpanded ? items : Array(items.prefix(1))).enumerated()), id: \.element.id) { index, item in
                    row(item, extra: index == 0 && items.count > 1 ? items.count - 1 : nil)
                }
            }
            .background(Self.orange.opacity(0.12))
        }
    }

    private func row(_ item: TemaScheduledItem, extra: Int?) -> some View {
        HStack(spacing: 6) {
            Text(item.isReminder ? "🔔" : "⏰").font(.compound.bodyXS)
            Text(item.at.formatted(.dateTime.day().month(.abbreviated).hour().minute().locale(Locale(identifier: "ru_RU"))))
                .font(.compound.bodySMSemibold)
                .foregroundStyle(Self.orange)
            Text(item.text)
                .font(.compound.bodySM)
                .foregroundStyle(.compound.textPrimary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            if item.onlyMe {
                CompoundIcon(\.visibilityOff, size: .xSmall, relativeTo: .compound.bodySM).foregroundStyle(Self.orange)
            }
            if let extra {
                Button("+\(extra) " + (isExpanded ? "⌃" : "⌄")) { withAnimation { isExpanded.toggle() } }
                    .font(.compound.bodyXSSemibold)
                    .foregroundStyle(Self.orange)
            }
            Button { store.cancel(id: item.id) } label: {
                CompoundIcon(\.close, size: .xSmall, relativeTo: .compound.bodySM).foregroundStyle(.compound.iconSecondary)
            }
            .accessibilityLabel("Отменить")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .contentShape(Rectangle())
        .onTapGesture { store.editing = .init(roomID: roomID, isReminder: item.isReminder, item: item) }
    }
}

/// TEMA: «Напоминание» / «Отложенное сообщение»: text, when, and for a reminder who sees it.
struct TemaScheduledSheet: View {
    let editing: TemaScheduledEditing
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var at = Date.now.addingTimeInterval(3600)
    @State private var onlyMe = true
    @State private var errorText: String?

    var body: some View {
        ElementNavigationStack {
            Form {
                Section {
                    TextField(editing.isReminder ? "Текст напоминания" : "Текст сообщения", text: $text, axis: .vertical)
                        .lineLimit(3...8)
                }
                Section("Когда") {
                    HStack {
                        quick("Через 10 мин", .now.addingTimeInterval(600))
                        quick("Через час", .now.addingTimeInterval(3600))
                        quick("Завтра 9:00", tomorrowNine)
                    }
                    DatePicker("Дата и время", selection: $at, in: Date.now..., displayedComponents: [.date, .hourAndMinute])
                        .environment(\.locale, Locale(identifier: "ru_RU"))
                }
                if editing.isReminder {
                    Section {
                        Picker("Кто увидит", selection: $onlyMe) {
                            Text("Только я").tag(true)
                            Text("Все в чате").tag(false)
                        }
                        .pickerStyle(.segmented)
                    }
                }
                Section {
                    EmptyView()
                } footer: {
                    Text("iPhone не даёт приложениям просыпаться точно в срок: в это время придёт уведомление, а сообщение уйдёт, как только TEMA будет открыта.")
                }
            }
            .compoundList()
            .navigationTitle(editing.isReminder ? "Напоминание" : "Отложенное сообщение")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(editing.item == nil ? "Добавить" : "Сохранить") { save() }
                }
            }
            .alert(errorText ?? "", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
                Button("OK", role: .cancel) { }
            }
            .onAppear {
                if let item = editing.item {
                    text = item.text
                    at = item.at
                    onlyMe = item.onlyMe
                } else {
                    at = editing.isReminder ? tomorrowNine : .now.addingTimeInterval(3600)
                }
            }
        }
    }

    private var tomorrowNine: Date {
        let calendar = Calendar.current
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: .now) ?? .now
        return calendar.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow) ?? tomorrow
    }

    private func quick(_ title: String, _ date: Date) -> some View {
        Button(title) { at = date }
            .buttonStyle(.bordered)
            .font(.compound.bodyXS)
    }

    private func save() {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            errorText = "Введите текст"
            return
        }
        guard at > .now else {
            errorText = "Это время уже прошло"
            return
        }
        TemaScheduled.shared.save(.init(id: editing.item?.id ?? UUID().uuidString,
                                        roomID: editing.roomID,
                                        text: trimmed,
                                        at: at,
                                        isReminder: editing.isReminder,
                                        onlyMe: editing.isReminder && onlyMe))
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
        dismiss()
    }
}

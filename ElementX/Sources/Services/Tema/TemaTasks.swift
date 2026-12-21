//
// Copyright 2026 TEMA.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import SwiftUI
import UserNotifications

/// TEMA: a task set in a 1:1 chat, the same as on Android.
///
/// It lives in the room state (type `kg.tema.task`, one state key per task), so both phones see it:
/// pinned at the top of the chat for both, and either can tick it.
nonisolated struct TemaTask: Equatable, Identifiable, Sendable {
    var id: String
    var roomID: String
    var from: String
    var to: String
    var fromName: String?
    var title: String
    /// The description as HTML (b / i / del / br).
    var descHTML: String
    /// "yyyy-MM-dd", or nil.
    var date: String?
    /// "HH:mm", or nil.
    var time: String?
    /// Minutes before the time for «ВЫПОЛНИТЕ ЗАДАЧУ:», or nil.
    var remindMinutes: Int?
    var hot: Bool
    var done: Bool
    var pinned: Bool
    var updatedAt: Int64

    /// The date and time, or the end of the day when it has no time.
    var dueAt: Date? {
        guard let date else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.date(from: "\(date) \(time ?? "23:59")")
    }

    var remindAt: Date? {
        guard let remindMinutes, time != nil, let dueAt else { return nil }
        return dueAt.addingTimeInterval(TimeInterval(-remindMinutes * 60))
    }

    var isOverdue: Bool {
        guard let dueAt else { return false }
        return !done && dueAt < .now
    }

    /// The description with its markup taken out, for the planner and the card.
    var descPlain: String {
        descHTML
            .replacingOccurrences(of: "<br>", with: "\n")
            .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    var json: [String: Any] {
        ["from": from, "to": to, "title": title, "desc": descHTML, "date": date ?? "", "time": time ?? "",
         "rem": remindMinutes ?? -1, "hot": hot, "done": done, "pin": pinned, "ts": updatedAt]
    }

    init(id: String, roomID: String, from: String, to: String, fromName: String? = nil, title: String, descHTML: String = "",
         date: String? = nil, time: String? = nil, remindMinutes: Int? = nil, hot: Bool = false, done: Bool = false,
         pinned: Bool = true, updatedAt: Int64 = Int64(Date.now.timeIntervalSince1970 * 1000)) {
        self.id = id
        self.roomID = roomID
        self.from = from
        self.to = to
        self.fromName = fromName
        self.title = title
        self.descHTML = descHTML
        self.date = date
        self.time = time
        self.remindMinutes = remindMinutes
        self.hot = hot
        self.done = done
        self.pinned = pinned
        self.updatedAt = updatedAt
    }

    init?(id: String, roomID: String, json: [String: Any], names: [String: String]) {
        let title = json["title"] as? String ?? ""
        guard !id.isEmpty, !title.isEmpty else { return nil }
        let from = json["from"] as? String ?? ""
        let rem = (json["rem"] as? NSNumber)?.intValue ?? -1
        self.init(id: id, roomID: roomID, from: from, to: json["to"] as? String ?? "", fromName: names[from], title: title,
                  descHTML: json["desc"] as? String ?? "",
                  date: (json["date"] as? String).flatMap { $0.isEmpty ? nil : $0 },
                  time: (json["time"] as? String).flatMap { $0.isEmpty ? nil : $0 },
                  remindMinutes: rem >= 0 ? rem : nil,
                  hot: json["hot"] as? Bool ?? false, done: json["done"] as? Bool ?? false, pinned: json["pin"] as? Bool ?? true,
                  updatedAt: (json["ts"] as? NSNumber)?.int64Value ?? 0)
    }
}

/// TEMA: the tasks of my 1:1 chats, read from and saved to the server.
@Observable final class TemaTasks {
    static let shared = TemaTasks()
    static let stateType = "kg.tema.task"

    private(set) var tasks: [TemaTask] = []
    /// Joined members of the chats read so far, room ID → user ID → display name.
    private(set) var members: [String: [String: String]] = [:]
    /// The task card the room screen shows: set by the pinned bar and by «Задача» in the «+» menu.
    var editing: TemaTaskEditing?
    @ObservationIgnored private var clientProxy: ClientProxyProtocol?
    /// Called after the tasks change, so an open planner reloads.
    @ObservationIgnored var onChange: (() -> Void)?

    var me: String { clientProxy?.userID ?? "" }

    private init() { }

    func attach(_ clientProxy: ClientProxyProtocol) {
        self.clientProxy = clientProxy
        Task { await refresh() }
    }

    static func newID() -> String {
        String(UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(16))
    }

    /// The tasks pinned in a chat, not yet done, soonest first.
    func pinned(in roomID: String) -> [TemaTask] {
        tasks.filter { $0.roomID == roomID && $0.pinned && !$0.done }
            .sorted { ($0.dueAt ?? .distantFuture) < ($1.dueAt ?? .distantFuture) }
    }

    /// The other person of a 1:1 chat, once its state has been read.
    func otherMember(in roomID: String) -> (userID: String, name: String)? {
        guard let entry = members[roomID]?.first(where: { $0.key != me }) else { return nil }
        return (entry.key, entry.value)
    }

    /// Reads the tasks of every 1:1 chat again.
    func refresh() async {
        guard let roomIDs = try? await directRoomIDs() else { return }
        var all: [TemaTask] = []
        for roomID in roomIDs {
            if let list = try? await fetchRoom(roomID) {
                all += list
            } else {
                all += tasks.filter { $0.roomID == roomID }
            }
        }
        tasks = all
        changed()
    }

    /// Reads one chat's tasks again, when it is opened.
    func refreshRoom(_ roomID: String) async {
        guard let list = try? await fetchRoom(roomID) else { return }
        tasks = tasks.filter { $0.roomID != roomID } + list
        changed()
    }

    /// Saves a new or changed task in the chat's state. A task ticked now posts «✅ ЗАДАЧА ВЫПОЛНЕНА:» in its chat.
    @discardableResult
    func save(_ task: TemaTask) async -> Bool {
        var saved = task
        saved.updatedAt = Int64(Date.now.timeIntervalSince1970 * 1000)
        let wasDone = (try? await fetchRoom(task.roomID))?.first { $0.id == task.id }?.done ?? false
        guard let body = try? JSONSerialization.data(withJSONObject: saved.json),
              (try? await request("PUT", "/_matrix/client/v3/rooms/\(enc(task.roomID))/state/\(Self.stateType)/\(enc(task.id))", body: body)) != nil else {
            return false
        }
        tasks = tasks.filter { $0.id != saved.id } + [saved]
        changed()
        if saved.done, !wasDone, case let .joined(room) = await clientProxy?.roomForIdentifier(saved.roomID) {
            _ = await room.timeline.sendMessage("✅ ЗАДАЧА ВЫПОЛНЕНА: " + saved.title,
                                               html: "<b>✅ ЗАДАЧА ВЫПОЛНЕНА:</b><br>" + escape(saved.title),
                                               inReplyToEventID: nil,
                                               intentionalMentions: .empty)
        }
        return true
    }

    // MARK: - Server

    private func directRoomIDs() async throws -> Set<String> {
        let data = try await request("GET", "/_matrix/client/v3/user/\(enc(me))/account_data/m.direct", allowMissing: true)
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: [String]] ?? [:]
        return Set(json.values.flatMap { $0 })
    }

    private func fetchRoom(_ roomID: String) async throws -> [TemaTask] {
        let data = try await request("GET", "/_matrix/client/v3/rooms/\(enc(roomID))/state")
        let events = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] ?? []
        var names: [String: String] = [:]
        var joined: [String: String] = [:]
        var raw: [(String, [String: Any])] = []
        for event in events {
            guard let content = event["content"] as? [String: Any], let key = event["state_key"] as? String else { continue }
            switch event["type"] as? String {
            case "m.room.member":
                let name = content["displayname"] as? String ?? key
                names[key] = name
                if content["membership"] as? String == "join" || content["membership"] as? String == "invite" { joined[key] = name }
            case Self.stateType:
                if !content.isEmpty, content["deleted"] as? Bool != true { raw.append((key, content)) }
            default:
                break
            }
        }
        members[roomID] = joined
        return raw.compactMap { TemaTask(id: $0.0, roomID: roomID, json: $0.1, names: names) }
    }

    private func request(_ method: String, _ path: String, body: Data? = nil, allowMissing: Bool = false) async throws -> Data {
        guard let clientProxy, let token = clientProxy.temaAccessToken,
              let url = URL(string: clientProxy.homeserver.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + path) else {
            throw URLError(.userAuthenticationRequired)
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 404, allowMissing { return Data("{}".utf8) }
        guard (200..<300).contains(status) else { throw URLError(.badServerResponse) }
        return data
    }

    private func enc(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~"))) ?? text
    }

    private func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    private func changed() {
        TemaTaskReminders.schedule(tasks.filter { $0.to == me })
        onChange?()
    }
}

/// TEMA: «ВЫПОЛНИТЕ ЗАДАЧУ:» as a notification on this iPhone for tasks set for me.
nonisolated enum TemaTaskReminders {
    private static let prefix = "tema-task-"

    static func schedule(_ tasks: [TemaTask]) {
        let center = UNUserNotificationCenter.current()
        let wanted: [(String, String, Date)] = tasks.compactMap { task in
            // A reminder whose lead has already passed still comes at the task's time.
            guard !task.done, task.time != nil, let at = [task.remindAt, task.dueAt].compactMap(\.self).first(where: { $0 > .now }) else { return nil }
            return (prefix + task.id, task.title, at)
        }
        center.getPendingNotificationRequests { pending in
            let old = pending.map(\.identifier).filter { $0.hasPrefix(prefix) }
            center.removePendingNotificationRequests(withIdentifiers: old)
            for (id, title, at) in wanted {
                let content = UNMutableNotificationContent()
                content.title = "ВЫПОЛНИТЕ ЗАДАЧУ:"
                content.body = title
                content.sound = UNNotificationSound(named: UNNotificationSoundName("tema_reminder.wav"))
                let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: at)
                let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
                center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
            }
        }
    }
}

//
// Copyright 2026 TEMA.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import SwiftUI
import UserNotifications
import WebKit

/// The «Задачи» tab: Temur's planner page, its records kept on this phone for the signed-in account.
struct TemaPlannerView: UIViewRepresentable {
    let userID: String

    func makeCoordinator() -> TemaPlannerBridge {
        TemaPlannerBridge(store: TemaPlannerStore(userID: userID))
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.uiDelegate = context.coordinator
        webView.navigationDelegate = context.coordinator
        webView.isOpaque = false
        webView.backgroundColor = UIColor(red: 0x15 / 255, green: 0x16 / 255, blue: 0x1E / 255, alpha: 1)
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        // Tasks set for me in chats changed: the open planner reads them again.
        TemaTasks.shared.onChange = { [weak webView] in
            webView?.evaluateJavaScript("window.widgetResume&&window.widgetResume()")
        }
        if let url = Bundle.main.url(forResource: "tema_planner", withExtension: "html") {
            webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        }
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) { }
}

/// Answers the planner's `window.prompt(command, data)` calls.
final class TemaPlannerBridge: NSObject, WKUIDelegate, WKNavigationDelegate {
    private let store: TemaPlannerStore

    init(store: TemaPlannerStore) {
        self.store = store
    }

    func webView(_ webView: WKWebView,
                 runJavaScriptTextInputPanelWithPrompt prompt: String,
                 defaultText: String?,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping @MainActor @Sendable (String?) -> Void) {
        if prompt == "hideKeyboard" {
            webView.endEditing(true)
            completionHandler("ok")
            return
        }
        completionHandler(store.handle(command: prompt, data: defaultText ?? ""))
    }

    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
        // Links open in the phone's browser, the page itself stays.
        if let url = navigationAction.request.url, url.scheme == "http" || url.scheme == "https" {
            UIApplication.shared.open(url)
            decisionHandler(.cancel)
        } else {
            decisionHandler(.allow)
        }
    }
}

/// The planner's records (key → JSON text) and its appearance, kept per account, with reminders as local notifications.
final class TemaPlannerStore {
    private let defaults = UserDefaults.standard
    private let dbKey: String
    private let appearanceKey: String
    private let signaturesKey: String
    private var db: [String: String]
    /// Task ID → what the planner last showed of a chat task, to tell which side changed it.
    private var signatures: [String: String]
    private static let chatPrefix = "task-tm"

    init(userID: String) {
        dbKey = "tema_planner_db_\(userID)"
        appearanceKey = "tema_planner_appearance_\(userID)"
        signaturesKey = "tema_planner_sigs_\(userID)"
        db = defaults.dictionary(forKey: dbKey) as? [String: String] ?? [:]
        signatures = defaults.dictionary(forKey: signaturesKey) as? [String: String] ?? [:]
    }

    func handle(command: String, data: String) -> String {
        let result: String
        switch command {
        case "all":
            importChatTasks()
            sendChatChanges()
            result = TemaPlannerStore.text(db)
        case _ where command.hasPrefix("put/"):
            db[String(command.dropFirst(4))] = data
            result = "ok"
        case _ where command.hasPrefix("del/"):
            db[String(command.dropFirst(4))] = nil
            result = "ok"
        case "finishTask", "restoreTask":
            finish(id: data, done: command == "finishTask")
            result = "ok"
        case "reschedule", "movePlan":
            if let change = Self.object(data), let id = change["id"] as? String, let next = change["next"] as? String {
                db[id] = next
            }
            result = "ok"
        case "resolvedTheme":
            result = "dark"
        case "reminderStatus":
            result = #"{"notify":true,"exact":true,"overlay":false}"#
        case "reminderPermission":
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
            result = "ok"
        case "getAppearance":
            result = defaults.string(forKey: appearanceKey) ?? ""
        case "saveAppearance":
            defaults.set(data, forKey: appearanceKey)
            result = "ok"
        case "open":
            if let url = URL(string: data) { UIApplication.shared.open(url) }
            result = ""
        case "copy":
            UIPasteboard.general.string = data
            result = "ok"
        case "widgetRoute", "soundSettings", "doneTone", "soundTitle", "soundImportAvailable":
            result = ""
        default:
            result = "ok"
        }
        if command.hasPrefix("put/") || command.hasPrefix("del/") || ["finishTask", "restoreTask", "reschedule", "movePlan"].contains(command) {
            persist()
            sendChatChanges()
        }
        return result
    }
    
    private func persist() {
        defaults.set(db, forKey: dbKey)
        defaults.set(signatures, forKey: signaturesKey)
        TemaPlannerReminders.reschedule(db: db, storeKey: dbKey)
    }
    
    private static func signature(title: String, date: String?, time: String?, done: Bool, hot: Bool) -> String {
        [title, date ?? "", time ?? "", String(done), String(hot)].joined(separator: "|")
    }
    
    /// Copies the tasks set for me in chats into the planner, as on Android.
    private func importChatTasks() {
        let tasks = TemaTasks.shared
        var changed = false
        for task in tasks.tasks where task.to == tasks.me {
            let key = Self.chatPrefix + task.id
            let signature = Self.signature(title: task.title, date: task.date, time: task.time, done: task.done, hot: task.hot)
            if db[key] != nil, signatures[task.id] == signature { continue }
            var record = db[key].flatMap(Self.object) ?? [
                "created": Int64(Date.now.timeIntervalSince1970 * 1000),
                // The chat already brings «ВЫПОЛНИТЕ ЗАДАЧУ:»; the planner adds no reminder of its own.
                "leads": "off",
                "body": [task.descPlain, "💬 от " + (task.fromName ?? task.from)].filter { !$0.isEmpty }.joined(separator: "\n")
            ]
            record["id"] = key
            record["title"] = task.title
            record["date"] = task.date ?? ""
            record["time"] = task.time ?? ""
            record["done"] = task.done
            record["important"] = task.hot
            db[key] = Self.text(record)
            signatures[task.id] = signature
            changed = true
        }
        if changed { persist() }
    }
    
    /// Chat tasks changed in the planner (title, date, time, tick, 🔥) go back to their chats.
    private func sendChatChanges() {
        var changes: [TemaTask] = []
        for (key, text) in db where key.hasPrefix(Self.chatPrefix) {
            let taskID = String(key.dropFirst(Self.chatPrefix.count))
            guard let record = Self.object(text), let task = TemaTasks.shared.tasks.first(where: { $0.id == taskID }) else { continue }
            let title = record["title"] as? String ?? ""
            let date = (record["date"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let time = (record["time"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let done = record["done"] as? Bool ?? false
            let hot = record["important"] as? Bool ?? false
            let signature = Self.signature(title: title, date: date, time: time, done: done, hot: hot)
            guard signatures[taskID] != signature else { continue }
            signatures[taskID] = signature
            var updated = task
            updated.title = title.isEmpty ? task.title : title
            updated.date = date
            updated.time = time
            updated.done = done
            updated.hot = hot
            if updated != task { changes.append(updated) }
        }
        guard !changes.isEmpty else { return }
        persist()
        Task {
            for task in changes {
                await TemaTasks.shared.save(task)
            }
        }
    }

    /// Ticks a task; a repeating one moves to its next day instead, as in Temur's app.
    private func finish(id: String, done: Bool) {
        guard var task = db[id].flatMap(Self.object) else { return }
        let date = task["date"] as? String ?? ""
        if done, !(task["repeatUnit"] as? String ?? "").isEmpty, !date.isEmpty, let next = TemaPlannerRepeat.nextDate(task: task, after: date) {
            let until = task["repeatUntil"] as? String ?? ""
            if until.isEmpty || next <= until {
                task["date"] = next
                db[id] = Self.text(task)
                return
            }
        }
        task["done"] = done
        db[id] = Self.text(task)
    }

    nonisolated static func object(_ text: String) -> [String: Any]? {
        text.data(using: .utf8).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }

    nonisolated static func text(_ object: [String: Any]) -> String {
        (try? JSONSerialization.data(withJSONObject: object)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }
}

/// The next day of a repeating task: every N days; every N weeks on the chosen weekdays ("024" = пн, ср, пт);
/// every N months or years on the day of its first date.
enum TemaPlannerRepeat {
    static func nextDate(task: [String: Any], after date: String) -> String? {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = 2
        guard let current = formatter.date(from: date) else { return nil }
        let anchor = formatter.date(from: task["repeatAnchor"] as? String ?? "") ?? current
        let every = max(1, (task["repeatEvery"] as? Int) ?? Int(task["repeatEvery"] as? String ?? "") ?? 1)
        func weekday(_ day: Date) -> Int { (calendar.component(.weekday, from: day) + 5) % 7 } // 0 = Monday
        func monday(_ day: Date) -> Date { calendar.date(byAdding: .day, value: -weekday(day), to: calendar.startOfDay(for: day)) ?? day }

        switch task["repeatUnit"] as? String {
        case "day":
            return calendar.date(byAdding: .day, value: every, to: current).map(formatter.string)
        case "week":
            let days = Set((task["repeatDays"] as? String ?? "").compactMap(\.wholeNumberValue))
            let chosen = days.isEmpty ? [weekday(anchor)] : days
            let anchorMonday = monday(anchor)
            var day = current
            for _ in 0..<(7 * every + 7) {
                guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { return nil }
                day = next
                let weeks = Int((monday(day).timeIntervalSince(anchorMonday) / (7 * 86400)).rounded())
                if weeks % every == 0, chosen.contains(weekday(day)) { return formatter.string(from: day) }
            }
            return nil
        case "month", "year":
            let component: Calendar.Component = task["repeatUnit"] as? String == "month" ? .month : .year
            var step = every
            while step < 12000 {
                if let next = calendar.date(byAdding: component, value: step, to: anchor), next > current {
                    return formatter.string(from: next)
                }
                step += every
            }
            return nil
        default:
            return nil
        }
    }
}

/// Local notifications for planner tasks with a time: at each chosen lead, or at the time itself if a lead has passed.
nonisolated enum TemaPlannerReminders {
    static func reschedule(db: [String: String], storeKey: String) {
        let center = UNUserNotificationCenter.current()
        let prefix = "tema-planner-"
        center.getPendingNotificationRequests { requests in
            center.removePendingNotificationRequests(withIdentifiers: requests.map(\.identifier).filter { $0.hasPrefix(prefix) })
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy-MM-dd HH:mm"
            let now = Date()
            for (key, text) in db where key.hasPrefix("task-") {
                guard let task = TemaPlannerStore.object(text), task["done"] as? Bool != true,
                      let date = task["date"] as? String, let time = task["time"] as? String, !date.isEmpty, !time.isEmpty,
                      let due = formatter.date(from: "\(date) \(time)") else { continue }
                var leads = leads(task)
                if due > now, leads.contains(where: { due.addingTimeInterval(TimeInterval(-$0 * 60)) <= now }) { leads.insert(0) }
                for lead in leads {
                    let at = due.addingTimeInterval(TimeInterval(-lead * 60))
                    guard at > now else { continue }
                    let content = UNMutableNotificationContent()
                    content.title = (task["important"] as? Bool == true ? "🔥 " : "") + (task["title"] as? String ?? "")
                    content.body = lead == 0 ? "Сейчас, \(time)" : "В \(time) · \(leadText(lead))"
                    content.sound = UNNotificationSound(named: UNNotificationSoundName("tema_reminder.wav"))
                    content.interruptionLevel = .timeSensitive
                    let trigger = UNCalendarNotificationTrigger(dateMatching: Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: at),
                                                                repeats: false)
                    center.add(UNNotificationRequest(identifier: "\(prefix)\(key)-\(lead)", content: content, trigger: trigger))
                }
            }
        }
    }

    /// Minutes before the time, as the planner stores them: "off", "0,15", or one older "lead".
    private static func leads(_ task: [String: Any]) -> Set<Int> {
        if let leads = task["leads"] as? String {
            return leads == "off" ? [] : Set(leads.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) })
        }
        return [(task["lead"] as? Int) ?? 0]
    }

    private static func leadText(_ minutes: Int) -> String {
        switch minutes {
        case ..<60: "через \(minutes) мин"
        case ..<1440: "через \(minutes / 60) ч"
        case ..<10080: "через \(minutes / 1440) дн"
        default: "через неделю"
        }
    }
}

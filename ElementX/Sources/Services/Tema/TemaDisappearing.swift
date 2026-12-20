//
// Copyright 2026 TEMA.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Compound
import SwiftUI

/// Chat-wide disappearing messages, as on Android: every message carries the setting invisibly
/// (`vanish` = seconds@changedAt, 0 = off), each app follows the latest one it sees, and a message that must
/// disappear carries `expires` = when it is gone (ms since 1970).
enum TemaDisappearing {
    struct Setting: Codable, Equatable {
        let seconds: Int64
        let changedAt: Int64
    }

    /// The lifetimes offered, in seconds: 5 min, 15 min, 1 h, 3 h, 24 h.
    static let lifetimes: [Int64] = [300, 900, 3600, 10800, 86400]

    private static func key(_ roomID: String) -> String { "tema_vanish_\(roomID)" }

    /// The setting this phone chose for the room, if any.
    static func localSetting(roomID: String) -> Setting? {
        UserDefaults.standard.data(forKey: key(roomID)).flatMap { try? JSONDecoder().decode(Setting.self, from: $0) }
    }

    static func setLocal(roomID: String, seconds: Int64) {
        let setting = Setting(seconds: seconds, changedAt: Int64(Date().timeIntervalSince1970 * 1000))
        if let data = try? JSONEncoder().encode(setting) { UserDefaults.standard.set(data, forKey: key(roomID)) }
    }

    /// The latest setting: this phone's or one carried by a message in the timeline.
    static func currentSetting(roomID: String, items: [RoomTimelineItemProtocol]) -> Setting? {
        var latest = localSetting(roomID: roomID)
        for item in items {
            guard let text = item as? TextRoomTimelineItem,
                  let parts = TemaMarks.read(text.content.formattedBodyHTMLString, "vanish")?.split(separator: "@"),
                  parts.count == 2, let seconds = Int64(parts[0]), let changedAt = Int64(parts[1]) else { continue }
            if changedAt > latest?.changedAt ?? 0 { latest = Setting(seconds: seconds, changedAt: changedAt) }
        }
        return latest
    }

    /// The HTML to send: the message, its expiry when the chat's messages disappear, and the setting.
    static func html(for message: String, html: String?, setting: Setting?) -> String? {
        guard let setting else { return html }
        var result = html ?? escape(message).replacingOccurrences(of: "\n", with: "<br>")
        if setting.seconds > 0 {
            result += TemaMarks.mark("expires", "\(Int64(Date().timeIntervalSince1970 * 1000) + setting.seconds * 1000)")
        }
        result += TemaMarks.mark("vanish", "\(setting.seconds)@\(setting.changedAt)")
        return result
    }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }
}

/// TEMA: the chat's disappearing messages setting, a row of the chat's details.
struct TemaDisappearingRow: View {
    let roomID: String
    @State private var seconds: Int64

    init(roomID: String) {
        self.roomID = roomID
        _seconds = State(initialValue: TemaDisappearing.localSetting(roomID: roomID)?.seconds ?? 0)
    }

    var body: some View {
        ListRow(label: .default(title: "Исчезающие сообщения", icon: \.history),
                kind: .picker(selection: $seconds,
                              items: [(title: "Выкл", tag: Int64(0))] + TemaDisappearing.lifetimes.map { (title: Self.label($0), tag: $0) }))
            .onChange(of: seconds) { _, newValue in
                TemaDisappearing.setLocal(roomID: roomID, seconds: newValue)
            }
    }

    static func label(_ seconds: Int64) -> String {
        seconds < 3600 ? "\(seconds / 60) мин" : "\(seconds / 3600) ч"
    }
}

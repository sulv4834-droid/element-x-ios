//
// Copyright 2026 TEMA.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import MatrixRustSDK
import SwiftUI

/// Invisible TEMA marks inside a message's HTML, shared with the Android app.
///
/// A mark is `<span data-tema-<name>="<value>" data-mx-maths="tema:<name>=<value>"></span>`; the SDK's HTML cleaning
/// keeps only `data-mx-maths`, so both forms are read.
enum TemaMarks {
    /// The value of the mark `name` in `html`, or nil.
    nonisolated static func read(_ html: String?, _ name: String) -> String? {
        guard let html, html.contains(name),
              let regex = try? NSRegularExpression(pattern: "(?:data-tema-\(name)=\"|tema:\(name)=)([^\"&<]*)"),
              let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
              let range = Range(match.range(at: 1), in: html) else { return nil }
        return String(html[range])
    }

    /// The mark to put at the end of a message's HTML.
    nonisolated static func mark(_ name: String, _ value: String) -> String {
        "<span data-tema-\(name)=\"\(value)\" data-mx-maths=\"tema:\(name)=\(value)\"></span>"
    }

    nonisolated static func html(of content: MessageContent) -> String? {
        switch content.msgType {
        case .text(let text): text.formatted?.body
        case .notice(let notice): notice.formatted?.body
        case .emote(let emote): emote.formatted?.body
        default: nil
        }
    }

    /// When a disappearing message is gone, in milliseconds since 1970.
    nonisolated static func expiresAt(_ content: MessageContent) -> Double? {
        read(html(of: content), "expires").flatMap(Double.init)
    }

    /// Messages a TEMA app never shows: gone disappearing messages of others, the old timer announcements, hidden-mode messages and
    /// «only me» reminders of the other person, and the «ВЫПОЛНИТЕ ЗАДАЧУ» note to its own sender.
    nonisolated static func isHidden(_ content: MessageContent, isOutgoing: Bool) -> Bool {
        if case .text(let text) = content.msgType {
            let body = text.body.trimmingCharacters(in: .whitespaces)
            if body.hasPrefix("⏱ Исчезающие сообщения в") || body.hasPrefix("⏱ Disappearing messages are o") { return true }
        }
        let html = html(of: content)
        // Own gone messages stay until this phone has deleted them for everyone.
        if !isOutgoing, let expiresAt = read(html, "expires").flatMap(Double.init), expiresAt <= Date().timeIntervalSince1970 * 1000 { return true }
        if read(html, "timer") != nil { return true }
        if isOutgoing, read(html, "tasknote") != nil { return true }
        return !isOutgoing && (read(html, "reminder") == "me" || read(html, "hidden") != nil)
    }
}

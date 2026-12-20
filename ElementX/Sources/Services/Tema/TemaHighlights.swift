//
// Copyright 2026 TEMA.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Observation
import SwiftUI

/// Highlighted messages: an orange glow around the bubble, kept on this phone, as on Android.
@Observable
final class TemaHighlights {
    static let shared = TemaHighlights()

    /// The glow, the warm orange of the Android app.
    static let glowColor = Color(red: 1, green: 0.55, blue: 0.15)

    private(set) var eventIDs: Set<String>
    @ObservationIgnored private let key = "tema_highlights"

    private init() {
        eventIDs = Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
    }

    func contains(_ eventID: String?) -> Bool {
        eventID.map(eventIDs.contains) ?? false
    }

    func toggle(_ eventID: String) {
        if eventIDs.contains(eventID) { eventIDs.remove(eventID) } else { eventIDs.insert(eventID) }
        UserDefaults.standard.set(Array(eventIDs), forKey: key)
    }
}

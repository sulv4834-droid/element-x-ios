//
// Copyright 2026 TEMA.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import SwiftUI
import UserNotifications

/// TEMA: «Экстренная очистка», as on Android: everything TEMA keeps on this iPhone goes, then the session signs out,
/// which deletes the chats, keys and caches.
enum TemaEmergencyWipe {
    static func clearLocalData() {
        let defaults = UserDefaults.standard
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix("tema_") {
            defaults.removeObject(forKey: key)
        }
        UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
        UNUserNotificationCenter.current().removeAllDeliveredNotifications()
        TemaQuickStart.clearCredentials()
    }
}

//
// Copyright 2026 TEMA.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import SwiftUI

/// Hosts the planner page in the «Задачи» tab.
final class TemaPlannerCoordinator: CoordinatorProtocol {
    private let userID: String

    init(userID: String) {
        self.userID = userID
    }

    func toPresentable() -> AnyView {
        AnyView(TemaPlannerView(userID: userID)
            .ignoresSafeArea(.container, edges: .bottom)
            .background(Color(red: 0x15 / 255, green: 0x16 / 255, blue: 0x1E / 255))
            .toolbar(.hidden, for: .navigationBar))
    }
}

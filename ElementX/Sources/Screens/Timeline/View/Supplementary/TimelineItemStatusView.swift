//
// Copyright 2025 Element Creations Ltd.
// Copyright 2023-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Compound
import SwiftUI

struct TimelineItemStatusView: View {
    let timelineItem: EventBasedTimelineItemProtocol
    let adjustedDeliveryStatus: TimelineItemDeliveryStatus?
    @EnvironmentObject private var context: TimelineViewModel.Context
    
    private var isLastOutgoingMessage: Bool {
        timelineItem.isOutgoing && context.viewState.timelineState.uniqueIDs.last == timelineItem.id.uniqueID
    }
    
    var body: some View {
        mainContent
    }
    
    @ViewBuilder
    private var mainContent: some View {
        if context.viewState.timelineKind == .pinned {
            // Do not display any status when is a pinned events timeline
            EmptyView()
        } else if timelineItem.isOutgoing {
            temaTicks
        } else {
            EmptyView()
        }
    }
    
    /// TEMA: ✓ sent, ✓✓ read by the other side, as on Android.
    @ViewBuilder
    private var temaTicks: some View {
        switch adjustedDeliveryStatus {
        case .sending:
            TimelineDeliveryStatusView(deliveryStatus: .sending)
        case .sendingFailed:
            EmptyView()
        case .sent, .none:
            let isRead = isReadByOthers
            Text(isRead ? "✓✓" : "✓")
                .font(.compound.bodyXSSemibold)
                .foregroundStyle(isRead ? Color.accentColor : .compound.textSecondary)
                .accessibilityLabel(isRead ? "Прочитано" : "Отправлено")
        }
    }
    
    /// Read when this message or any later one carries someone's read receipt.
    private var isReadByOthers: Bool {
        let states = context.viewState.timelineState.itemsDictionary
        guard let index = states.index(forKey: timelineItem.id.uniqueID) else { return false }
        return states.values[index...].contains { Self.hasReceipts($0.type) }
    }
    
    private static func hasReceipts(_ type: RoomTimelineItemType) -> Bool {
        let item: EventBasedTimelineItemProtocol? = switch type {
        case .text(let item): item
        case .image(let item): item
        case .video(let item): item
        case .audio(let item): item
        case .voice(let item): item
        case .file(let item): item
        case .sticker(let item): item
        case .emote(let item): item
        case .notice(let item): item
        case .location(let item): item
        case .poll(let item): item
        default: nil
        }
        return item?.properties.orderedReadReceipts.isEmpty == false
    }
    
    @ViewBuilder
    var deliveryStatusBadge: some View {
        switch adjustedDeliveryStatus {
        case .sending:
            TimelineDeliveryStatusView(deliveryStatus: .sending)
        case .sent, .none:
            if isLastOutgoingMessage {
                // We only display the sent icon for the latest outgoing message
                TimelineDeliveryStatusView(deliveryStatus: .sent)
            }
        case .sendingFailed:
            // Bubbles handle the case internally
            EmptyView()
        }
    }
    
    var readReceipts: some View {
        TimelineReadReceiptsView(timelineItem: timelineItem)
            .environmentObject(context)
    }
}

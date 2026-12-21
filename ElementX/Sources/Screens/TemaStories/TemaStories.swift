//
// Copyright 2026 TEMA.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Compound
import PhotosUI
import SwiftUI

/// TEMA stories, the same as on Android.
///
/// Every user who posts owns one private, encrypted room named «TEMA Stories» with the topic `tema-stories`. Their
/// contacts (people they have a direct chat with) are invited and join on their own. A story is a photo sent there,
/// shown for 24 hours and then deleted for everyone by its author's app. These rooms never show in the chat list.
@Observable final class TemaStories {
    struct Story: Identifiable {
        let id: String
        let roomID: String
        let senderID: String
        let senderName: String
        let source: MediaSourceProxy
        let date: Date
        let isMine: Bool
    }

    struct Author: Identifiable {
        let id: String
        let name: String
        let stories: [Story]
    }

    static let shared = TemaStories()
    static let roomName = "TEMA Stories"
    static let topic = "tema-stories"
    static let lifetime: TimeInterval = 24 * 60 * 60

    private(set) var authors: [Author] = []
    private(set) var isLoading = false
    private(set) var isPosting = false
    @ObservationIgnored private(set) var mediaProvider: MediaProviderProtocol?
    @ObservationIgnored private var userSession: UserSessionProtocol?

    private init() { }

    func attach(_ userSession: UserSessionProtocol) {
        self.userSession = userSession
        mediaProvider = userSession.mediaProvider
    }

    private var clientProxy: ClientProxyProtocol? { userSession?.clientProxy }

    /// Reads the photos of the last 24 hours from every stories room; my own expired ones are deleted on the way.
    func load() async {
        guard let userSession, let clientProxy, !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        let factory = RoomTimelineItemFactory(userID: clientProxy.userID,
                                              attributedStringBuilder: AttributedStringBuilder(mentionBuilder: MentionBuilder(),
                                                                                               permalinkBuilder: PermalinkBuilder(userSettings: userSession.userSettings)),
                                              stateEventStringBuilder: RoomStateEventStringBuilder(userID: clientProxy.userID))
        let since = Date.now.addingTimeInterval(-Self.lifetime)
        var stories: [Story] = []
        for summary in clientProxy.staticRoomSummaryProvider.roomListPublisher.value where summary.name == Self.roomName && summary.isJoined {
            guard case let .joined(room) = await clientProxy.roomForIdentifier(summary.id) else { continue }
            let timeline = room.timeline
            await timeline.subscribeForUpdates()
            _ = await timeline.paginateBackwards(requestSize: 40)
            for case let .event(proxy) in timeline.timelineItemProvider.itemProxies {
                guard let item = factory.buildTimelineItem(for: proxy, isDM: false) as? ImageRoomTimelineItem,
                      let eventID = item.id.eventID else { continue }
                if item.timestamp < since {
                    if item.isOutgoing { _ = await timeline.redact(.eventID(eventID), reason: nil) }
                    continue
                }
                stories.append(Story(id: eventID, roomID: summary.id, senderID: item.sender.id,
                                     senderName: item.sender.displayName ?? item.sender.id,
                                     source: item.content.source, date: item.timestamp, isMine: item.isOutgoing))
            }
        }
        let grouped = Dictionary(grouping: stories, by: \.senderID)
        authors = grouped.map { Author(id: $0.key, name: $0.value.first?.senderName ?? $0.key, stories: $0.value.sorted { $0.date < $1.date }) }
            .sorted { lhs, rhs in
                if lhs.id == clientProxy.userID { return true }
                if rhs.id == clientProxy.userID { return false }
                return (lhs.stories.last?.date ?? .distantPast) > (rhs.stories.last?.date ?? .distantPast)
            }
    }

    /// Posts a photo as a new story, visible to all my contacts for 24 hours.
    func post(_ data: Data) async -> Bool {
        guard let userSession, let clientProxy, !isPosting else { return false }
        isPosting = true
        defer { isPosting = false }
        let url = URL.temporaryDirectory.appending(path: "tema-story-\(UUID().uuidString).jpg")
        guard (try? data.write(to: url)) != nil,
              case let .success(maxUploadSize) = await clientProxy.maxMediaUploadSize,
              case let .success(mediaInfo) = await MediaUploadingPreprocessor(userSettings: userSession.userSettings).processMedia(at: url, maxUploadSize: maxUploadSize),
              let roomID = try? await ownRoom(),
              case let .joined(room) = await clientProxy.roomForIdentifier(roomID) else { return false }
        let result = await room.timeline.sendMedia([mediaInfo], caption: nil, galleryEnabled: false)
        guard case .success = result else { return false }
        try? await Task.sleep(for: .seconds(2))
        await load()
        return true
    }

    /// Sends a photo to any room (an appeal's screenshot too).
    func sendPhoto(_ data: Data, to roomID: String) async -> Bool {
        guard let userSession, let clientProxy else { return false }
        let url = URL.temporaryDirectory.appending(path: "tema-photo-\(UUID().uuidString).jpg")
        guard (try? data.write(to: url)) != nil,
              case let .success(maxUploadSize) = await clientProxy.maxMediaUploadSize,
              case let .success(mediaInfo) = await MediaUploadingPreprocessor(userSettings: userSession.userSettings).processMedia(at: url, maxUploadSize: maxUploadSize),
              case let .joined(room) = await clientProxy.roomForIdentifier(roomID),
              case .success = await room.timeline.sendMedia([mediaInfo], caption: nil, galleryEnabled: false) else { return false }
        return true
    }

    /// My stories room, created the first time; contacts are invited every time.
    private func ownRoom() async throws -> String {
        guard let clientProxy else { throw TemaPeopleError.failed }
        let me = clientProxy.userID
        let directPath = "/_matrix/client/v3/user/\(TemaHTTP.enc(me))/account_data/m.direct"
        let direct = (try? await TemaHTTP.request(clientProxy, "GET", directPath, allowMissing: true)) as? [String: Any] ?? [:]
        let contacts = direct.keys.filter { $0 != me }
        let saved = UserDefaults.standard.string(forKey: "tema_stories_room_\(me)")
        let joined = clientProxy.staticRoomSummaryProvider.roomListPublisher.value.filter { $0.name == Self.roomName && $0.isJoined }.map(\.id)
        var roomID = saved.flatMap { joined.contains($0) ? $0 : nil }
        if roomID == nil {
            for candidate in joined where await creator(of: candidate) == me {
                roomID = candidate
                break
            }
        }
        if let roomID {
            for userID in contacts {
                _ = try? await TemaHTTP.request(clientProxy, "POST", "/_matrix/client/v3/rooms/\(TemaHTTP.enc(roomID))/invite", json: ["user_id": userID])
            }
            UserDefaults.standard.set(roomID, forKey: "tema_stories_room_\(me)")
            return roomID
        }
        let body: [String: Any] = ["name": Self.roomName, "topic": Self.topic, "preset": "private_chat", "invite": Array(contacts),
                                   "initial_state": [["type": "m.room.encryption", "state_key": "", "content": ["algorithm": "m.megolm.v1.aes-sha2"]],
                                                     ["type": "m.room.history_visibility", "state_key": "", "content": ["history_visibility": "shared"]]]]
        let json = try await TemaHTTP.request(clientProxy, "POST", "/_matrix/client/v3/createRoom", json: body) as? [String: Any]
        guard let created = json?["room_id"] as? String else { throw TemaPeopleError.failed }
        UserDefaults.standard.set(created, forKey: "tema_stories_room_\(me)")
        // The new room reaches the SDK with the next sync.
        for _ in 0..<20 {
            if case .joined = await clientProxy.roomForIdentifier(created) { break }
            try? await Task.sleep(for: .milliseconds(500))
        }
        return created
    }

    private func creator(of roomID: String) async -> String? {
        let events = (try? await TemaHTTP.request(clientProxy, "GET", "/_matrix/client/v3/rooms/\(TemaHTTP.enc(roomID))/state")) as? [[String: Any]]
        return events?.first { $0["type"] as? String == "m.room.create" }?["sender"] as? String
    }
}

/// The «Истории» tab: my story first, then my contacts', newest first.
struct TemaStoriesScreen: View {
    @State private var store = TemaStories.shared
    @State private var pick: PhotosPickerItem?
    @State private var viewing: TemaStories.Author?
    @State private var errorText: String?

    var body: some View {
        List {
            Section {
                PhotosPicker(selection: $pick, matching: .images) {
                    HStack(spacing: 12) {
                        ZStack {
                            Circle().fill(Color.accentColor.opacity(0.2))
                            if store.isPosting { ProgressView() } else { CompoundIcon(\.plus).foregroundStyle(Color.accentColor) }
                        }
                        .frame(width: 52, height: 52)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Добавить историю").font(.compound.bodyLGSemibold).foregroundStyle(.compound.textPrimary)
                            Text("Фото увидят ваши контакты в течение 24 часов").font(.compound.bodySM).foregroundStyle(.compound.textSecondary)
                        }
                    }
                }
                .disabled(store.isPosting)
            }
            if store.authors.isEmpty, !store.isLoading {
                Text("Пока нет историй").foregroundStyle(.compound.textSecondary)
            }
            ForEach(store.authors) { author in
                Button { viewing = author } label: { row(author) }
            }
        }
        .navigationTitle("Истории")
        .refreshable { await store.load() }
        .task { await store.load() }
        .onChange(of: pick) {
            guard let pick else { return }
            Task {
                if let data = try? await pick.loadTransferable(type: Data.self), await store.post(data) {
                    self.pick = nil
                } else {
                    errorText = "Не удалось опубликовать историю"
                    self.pick = nil
                }
            }
        }
        .fullScreenCover(item: $viewing) { author in
            TemaStoryViewer(author: author)
        }
        .alert(errorText ?? "", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
            Button("OK", role: .cancel) { }
        }
    }

    private func row(_ author: TemaStories.Author) -> some View {
        HStack(spacing: 12) {
            TemaStoryImage(source: author.stories.last?.source)
                .frame(width: 52, height: 52)
                .clipShape(Circle())
                .overlay(Circle().stroke(Color.accentColor, lineWidth: 2.5).padding(-3))
            VStack(alignment: .leading, spacing: 2) {
                Text(author.id == TemaPeople.shared.me ? "Моя история" : author.name)
                    .font(.compound.bodyLGSemibold)
                    .foregroundStyle(.compound.textPrimary)
                Text((author.stories.last?.date ?? .now).formatted(.relative(presentation: .named).locale(Locale(identifier: "ru_RU"))))
                    .font(.compound.bodySM)
                    .foregroundStyle(.compound.textSecondary)
            }
        }
        .padding(.vertical, 4)
    }
}

/// A story photo, loaded through the session's media provider.
struct TemaStoryImage: View {
    let source: MediaSourceProxy?
    var contentMode: ContentMode = .fill
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Color.compound.bgSubtleSecondary
            if let image {
                Image(uiImage: image).resizable().aspectRatio(contentMode: contentMode)
            }
        }
        .task(id: source?.url) {
            guard let source, let provider = TemaStories.shared.mediaProvider else { return }
            image = try? await provider.loadImageRetryingOnReconnection(source, size: nil).value
        }
    }
}

/// Full-screen viewer: each photo for 5 seconds, a tap goes to the next.
struct TemaStoryViewer: View {
    let author: TemaStories.Author
    @Environment(\.dismiss) private var dismiss
    @State private var index = 0

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()
            if author.stories.indices.contains(index) {
                TemaStoryImage(source: author.stories[index].source, contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .ignoresSafeArea()
            }
            VStack(spacing: 10) {
                HStack(spacing: 4) {
                    ForEach(author.stories.indices, id: \.self) { position in
                        Capsule().fill(position <= index ? Color.white : Color.white.opacity(0.35)).frame(height: 3)
                    }
                }
                HStack {
                    Text(author.id == TemaPeople.shared.me ? "Моя история" : author.name)
                        .font(.compound.bodyLGSemibold)
                    Spacer()
                    Button { dismiss() } label: { CompoundIcon(\.close) }
                }
                .foregroundStyle(.white)
            }
            .padding()
        }
        .contentShape(Rectangle())
        .onTapGesture { next() }
        .task(id: index) {
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled { next() }
        }
    }

    private func next() {
        if index + 1 < author.stories.count { index += 1 } else { dismiss() }
    }
}

final class TemaStoriesCoordinator: CoordinatorProtocol {
    func toPresentable() -> AnyView {
        AnyView(TemaStoriesScreen())
    }
}

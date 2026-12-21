//
// Copyright 2025 Element Creations Ltd.
// Copyright 2023-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Compound
import SwiftUI
import WysiwygComposer

struct RoomAttachmentPicker: View {
    @ObservedObject var context: ComposerToolbarViewModel.Context
    @State private var isShowingTemaQuickReplies = false
    
    var body: some View {
        // Use a menu instead of the popover/sheet shown in Figma because overriding the colour scheme
        // results in a rendering bug on 17.1: https://github.com/element-hq/element-x-ios/issues/2157
        Menu {
            menuContent
        } label: {
            CompoundIcon(\.plus,
                         size: Compound.supportsGlass ? .medium : .small,
                         relativeTo: .compound.headingLG)
        }
        .buttonStyle(ComposerToolbarButtonStyle())
        .accessibilityLabel(L10n.actionAddToTimeline)
        .accessibilityRemoveTraits(.isButton)
        .accessibilityIdentifier(A11yIdentifiers.roomScreen.composerToolbar.openComposeOptions)
        .sheet(isPresented: $isShowingTemaQuickReplies) { TemaQuickRepliesScreen() }
    }
    
    var menuContent: some View {
        VStack(alignment: .leading, spacing: 0.0) {
            if context.viewState.temaIsDM {
                Button {
                    TemaTasks.shared.editing = .init(roomID: context.viewState.temaRoomID, task: nil)
                } label: {
                    Label("Задача", icon: \.checkCircle)
                }
            }
            
            Button {
                TemaNotes.shared.openRoomID = context.viewState.temaRoomID
            } label: {
                Label("Заметка для себя", icon: \.compose)
            }
            
            Button {
                TemaChatExtras.shared.open(.stickers, roomID: context.viewState.temaRoomID)
            } label: {
                Label("Стикеры", icon: \.reaction)
            }
            
            Button {
                TemaChatExtras.shared.open(.hiddenText, roomID: context.viewState.temaRoomID)
            } label: {
                Label("Скрытый текст", icon: \.visibilityOff)
            }
            
            Button {
                TemaScheduled.shared.editing = .init(roomID: context.viewState.temaRoomID, isReminder: true, item: nil)
            } label: {
                Label("Напоминание", icon: \.notifications)
            }
            
            Button {
                TemaScheduled.shared.editing = .init(roomID: context.viewState.temaRoomID, isReminder: false, item: nil)
            } label: {
                Label("Отложенное сообщение", icon: \.time)
            }
            
            Button {
                isShowingTemaQuickReplies = true
            } label: {
                Label("Быстрые ответы", icon: \.chat)
            }
            
            Button {
                context.send(viewAction: .enableTextFormatting)
            } label: {
                Label(L10n.screenRoomAttachmentTextFormatting, icon: \.textFormatting)
            }
            .accessibilityIdentifier(A11yIdentifiers.roomScreen.attachmentPickerTextFormatting)
            
            Button {
                context.send(viewAction: .attach(.poll))
            } label: {
                Label(L10n.screenRoomAttachmentSourcePoll, icon: \.polls)
            }
            .accessibilityIdentifier(A11yIdentifiers.roomScreen.attachmentPickerPoll)
            
            if context.viewState.hasStickerPacks {
                Button {
                    context.send(viewAction: .attach(.sticker))
                } label: {
                    Label(L10n.commonSticker, icon: \.sticker)
                }
                .accessibilityIdentifier(A11yIdentifiers.roomScreen.attachmentPickerSticker)
            }
            
            if context.viewState.isLocationSharingEnabled {
                Button {
                    context.send(viewAction: .attach(.location))
                } label: {
                    Label(L10n.screenRoomAttachmentSourceLocation, icon: \.locationPin)
                }
                .accessibilityIdentifier(A11yIdentifiers.roomScreen.attachmentPickerLocation)
            }
            
            Button {
                context.send(viewAction: .attach(.file))
            } label: {
                Label(L10n.screenRoomAttachmentSourceFiles, icon: \.attachment)
            }
            .accessibilityIdentifier(A11yIdentifiers.roomScreen.attachmentPickerDocuments)
            
            Button {
                context.send(viewAction: .attach(.photoLibrary))
            } label: {
                Label(L10n.screenRoomAttachmentSourceGallery, icon: \.image)
            }
            .accessibilityIdentifier(A11yIdentifiers.roomScreen.attachmentPickerPhotoLibrary)
            
            Button {
                context.send(viewAction: .attach(.camera))
            } label: {
                Label(L10n.screenRoomAttachmentSourceCamera, icon: \.takePhoto)
            }
            .accessibilityIdentifier(A11yIdentifiers.roomScreen.attachmentPickerCamera)
        }
    }
}

struct RoomAttachmentPicker_Previews: PreviewProvider, TestablePreview {
    static let viewModel = makeViewModel()
    
    static func makeViewModel() -> ComposerToolbarViewModel {
        let userSettings = UserSettings.mock()
        
        return ComposerToolbarViewModel(roomProxy: JoinedRoomProxyMock(.init()),
                                        wysiwygViewModel: WysiwygComposerViewModel(),
                                        completionSuggestionService: CompletionSuggestionServiceMock(configuration: .init()),
                                        mediaProvider: MediaProviderMock(.init()),
                                        mentionDisplayHelper: ComposerMentionDisplayHelper.mock,
                                        userSettings: userSettings,
                                        analyticsService: AnalyticsServiceMock(.init()),
                                        composerDraftService: ComposerDraftServiceMock(.init()))
    }
    
    static var previews: some View {
        RoomAttachmentPicker(context: viewModel.context)
    }
}

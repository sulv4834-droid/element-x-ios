//
// Copyright 2026 TEMA.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Compound
import SwiftUI

/// TEMA: «Поиск людей» in the settings: my @username, phone and QR code, and finding others.
struct TemaPeopleRow: View {
    @State private var isPresented = false
    @State private var people = TemaPeople.shared

    var body: some View {
        ListRow(label: .default(title: "Поиск людей",
                                description: people.settings.username.map { "@" + $0 } ?? "@юзернейм, телефон, QR-код",
                                icon: \.search),
                kind: .navigationLink { isPresented = true })
            .sheet(isPresented: $isPresented) { TemaPeopleScreen() }
    }
}

struct TemaPeopleScreen: View {
    @Environment(\.dismiss) private var dismiss
    @State private var people = TemaPeople.shared
    @State private var username = ""
    @State private var phone = ""
    @State private var discoverable = true
    @State private var check: TemaPeople.UsernameCheck?
    @State private var isSaving = false
    @State private var message: String?
    @State private var inviteLink: String?

    var body: some View {
        ElementNavigationStack {
            Form {
                Section {
                    NavigationLink {
                        TemaFindPeopleScreen { dismiss() }
                    } label: {
                        Label("Найти людей", icon: \.search)
                    }
                }
                Section {
                    if let inviteLink {
                        ShareLink(item: inviteLink) { Label("Отправить ссылку", icon: \.shareIos) }
                    } else {
                        Button { createLink() } label: { Label("Создать одноразовую ссылку", icon: \.link) }
                    }
                    Button { openPastedLink() } label: { Label("Открыть ссылку из буфера", icon: \.copy) }
                } header: {
                    Text("Одноразовая ссылка")
                } footer: {
                    Text("По ссылке с вами сможет начать чат только один человек, и только один раз.")
                }
                Section {
                    TextField("@юзернейм", text: $username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onChange(of: username) { checkUsername() }
                    TextField("Телефон, например +996 555 123456", text: $phone)
                        .keyboardType(.phonePad)
                    Toggle("Меня можно найти", isOn: $discoverable)
                } header: {
                    Text("Как вас найти")
                } footer: {
                    Text(footer)
                }
                if let qr = people.qrContent, let image = UIImage(qrCodeData: Data(qr.utf8)) {
                    Section("Мой QR-код") {
                        Image(uiImage: image)
                            .interpolation(.none)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: 220)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                        ShareLink(item: qr) { Label("Поделиться", icon: \.shareIos) }
                    }
                }
            }
            .compoundList()
            .navigationTitle("Поиск людей")
            .navigationBarTitleDisplayMode(.inline)
            .disabled(isSaving)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Сохранить") { save() }
                        .disabled(check == .invalid || check == .taken)
                }
            }
            .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("OK", role: .cancel) { }
            }
            .task {
                let settings = await people.load()
                username = settings.username ?? ""
                phone = settings.phone ?? ""
                discoverable = settings.discoverable
            }
        }
    }

    private var footer: String {
        switch check {
        case .some(.invalid): "От 5 до 32 символов: латинские буквы, цифры и «_»."
        case .some(.taken): "Этот @юзернейм уже занят."
        default: "Если «Меня можно найти» выключено, вас найдут только по QR-коду."
        }
    }

    private func checkUsername() {
        let name = TemaPeople.normalizeUsername(username)
        guard !name.isEmpty else {
            check = nil
            return
        }
        Task {
            let result = await people.checkUsername(name)
            if TemaPeople.normalizeUsername(username) == name { check = result }
        }
    }

    private func createLink() {
        Task {
            do {
                inviteLink = try await TemaInvites.createLink(people.client)
            } catch {
                message = "Не удалось создать ссылку. Проверьте интернет."
            }
        }
    }

    private func openPastedLink() {
        let text = UIPasteboard.general.string ?? ""
        Task {
            if await people.openInviteLink(text) {
                dismiss()
            } else {
                message = "В буфере нет ссылки TEMA"
            }
        }
    }

    private func save() {
        isSaving = true
        Task {
            do {
                try await people.save(username: username, phone: phone, discoverable: discoverable)
                message = "Сохранено"
            } catch TemaPeopleError.usernameTaken {
                check = .taken
                message = "Этот @юзернейм уже занят"
            } catch {
                message = "Не удалось сохранить. Проверьте интернет."
            }
            isSaving = false
        }
    }
}

struct TemaFindPeopleScreen: View {
    let onOpen: () -> Void
    @State private var query = ""
    @State private var results: [TemaPeople.Person] = []
    @State private var isSearching = false
    @State private var errorText: String?

    var body: some View {
        List {
            if isSearching {
                ProgressView().frame(maxWidth: .infinity)
            } else if results.isEmpty, !query.isEmpty {
                Text("Никого не нашли")
                    .foregroundStyle(.compound.textSecondary)
            }
            ForEach(results) { person in
                Button { open(person) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(person.username.map { "@" + $0 } ?? person.userID)
                            .font(.compound.bodyLGSemibold)
                            .foregroundStyle(.compound.textPrimary)
                        Text(person.userID)
                            .font(.compound.bodySM)
                            .foregroundStyle(.compound.textSecondary)
                    }
                }
            }
        }
        .compoundList()
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "@юзернейм или телефон")
        .textInputAutocapitalization(.never)
        .navigationTitle("Найти людей")
        .task(id: query) {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            isSearching = true
            results = await TemaPeople.shared.search(query)
            isSearching = false
        }
        .alert(errorText ?? "", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
            Button("OK", role: .cancel) { }
        }
    }

    private func open(_ person: TemaPeople.Person) {
        Task {
            do {
                onOpen()
                try await TemaPeople.shared.startChat(with: person.userID)
            } catch {
                errorText = "Не удалось начать чат"
            }
        }
    }
}

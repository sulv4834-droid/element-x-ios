//
// Copyright 2026 TEMA.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import AVFoundation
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
    @State private var isScanning = false
    @State private var contacts: [(person: TemaPeople.Person, contactName: String)] = []
    @State private var didLoadContacts = false

    var body: some View {
        List {
            if query.isEmpty {
                Section {
                    Button { isScanning = true } label: { Label("Сканировать QR-код", icon: \.qrCode) }
                    if !didLoadContacts {
                        Button {
                            Task {
                                contacts = await TemaPeople.shared.contactsOnTema()
                                didLoadContacts = true
                            }
                        } label: {
                            Label("Найти в контактах телефона", icon: \.userProfile)
                        }
                    }
                }
                if didLoadContacts {
                    Section("Контакты в TEMA") {
                        if contacts.isEmpty {
                            Text("Никого из контактов пока нет в TEMA").foregroundStyle(.compound.textSecondary)
                        }
                        ForEach(contacts, id: \.person.id) { entry in
                            Button { open(entry.person) } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(entry.contactName.isEmpty ? (entry.person.username.map { "@" + $0 } ?? entry.person.userID) : entry.contactName)
                                        .font(.compound.bodyLGSemibold)
                                        .foregroundStyle(.compound.textPrimary)
                                    Text(entry.person.username.map { "@" + $0 } ?? entry.person.userID)
                                        .font(.compound.bodySM)
                                        .foregroundStyle(.compound.textSecondary)
                                }
                            }
                        }
                    }
                }
            }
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
        .sheet(isPresented: $isScanning) {
            TemaQRScanner { code in
                isScanning = false
                Task {
                    if await TemaPeople.shared.openScannedCode(code) {
                        onOpen()
                    } else {
                        errorText = "Это не QR-код TEMA"
                    }
                }
            }
            .ignoresSafeArea()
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

/// TEMA: a camera QR reader for TEMA codes (a profile code or a one-time link).
struct TemaQRScanner: UIViewControllerRepresentable {
    let onCode: (String) -> Void

    func makeUIViewController(context: Context) -> TemaQRScannerController {
        let controller = TemaQRScannerController()
        controller.onCode = onCode
        return controller
    }

    func updateUIViewController(_ controller: TemaQRScannerController, context: Context) { }
}

final class TemaQRScannerController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var onCode: ((String) -> Void)?
    private let session = AVCaptureSession()
    private var didFind = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) else { return }
        session.addInput(input)
        let output = AVCaptureMetadataOutput()
        guard session.canAddOutput(output) else { return }
        session.addOutput(output)
        output.setMetadataObjectsDelegate(self, queue: .main)
        output.metadataObjectTypes = [.qr]
        let preview = AVCaptureVideoPreviewLayer(session: session)
        preview.videoGravity = .resizeAspectFill
        preview.frame = view.layer.bounds
        view.layer.addSublayer(preview)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        view.layer.sublayers?.first?.frame = view.layer.bounds
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        let session = session
        DispatchQueue.global(qos: .userInitiated).async { session.startRunning() }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        session.stopRunning()
    }

    nonisolated func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject], from connection: AVCaptureConnection) {
        guard let text = (metadataObjects.first as? AVMetadataMachineReadableCodeObject)?.stringValue else { return }
        MainActor.assumeIsolated {
            guard !didFind else { return }
            didFind = true
            onCode?(text)
        }
    }
}

extension TemaPeople {
    /// Opens what a scanned TEMA code points to; false if it is not one.
    func openScannedCode(_ text: String) async -> Bool {
        if text.contains("/tema/add#") { return await openInviteLink(text) }
        guard let range = text.range(of: "/tema/u/"), let hash = text.firstIndex(of: "#"), hash > range.upperBound else { return false }
        let localpart = String(text[text.index(after: hash)...])
        guard !localpart.isEmpty, let host = URL(string: text)?.host() else { return false }
        do {
            try await startChat(with: "@\(localpart):\(host)")
            return true
        } catch {
            return false
        }
    }
}

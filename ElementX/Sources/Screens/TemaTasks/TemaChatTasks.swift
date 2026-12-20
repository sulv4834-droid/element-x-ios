//
// Copyright 2026 TEMA.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Compound
import SwiftUI

/// TEMA: a task being created or opened in a chat.
struct TemaTaskEditing: Identifiable {
    let id = UUID()
    let roomID: String
    let task: TemaTask?
}

/// TEMA: the chat's pinned tasks under its header, as on Android.
struct TemaChatTasksBar: View {
    let roomID: String
    @Binding var editing: TemaTaskEditing?
    @State private var store = TemaTasks.shared

    var body: some View {
        let tasks = store.pinned(in: roomID)
        VStack(spacing: 6) {
            ForEach(tasks) { task in
                row(task)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, tasks.isEmpty ? 0 : 6)
        .task(id: roomID) {
            while !Task.isCancelled {
                await store.refreshRoom(roomID)
                try? await Task.sleep(for: .seconds(20))
            }
        }
    }

    private func row(_ task: TemaTask) -> some View {
        HStack(spacing: 10) {
            Button {
                var ticked = task
                ticked.done = true
                Task { await store.save(ticked) }
            } label: {
                Image(systemName: "circle")
                    .font(.system(size: 22))
                    .foregroundStyle(Color.accentColor)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Выполнено")

            Button {
                editing = .init(roomID: roomID, task: task)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text((task.hot ? "🔥 " : "") + task.title)
                        .font(.compound.bodyMDSemibold)
                        .foregroundStyle(.compound.textPrimary)
                        .lineLimit(1)
                    Text(TemaTaskFormat.subtitle(task, me: store.me, otherName: store.otherMember(in: roomID)?.name))
                        .font(.compound.bodyXS)
                        .foregroundStyle(task.isOverdue ? .compound.textCriticalPrimary : .compound.textSecondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)

            CompoundIcon(\.pin, size: .xSmall, relativeTo: .compound.bodyXS)
                .foregroundStyle(.compound.iconSecondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.compound.bgSubtleSecondary, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.accentColor.opacity(0.35), lineWidth: 1))
    }
}

enum TemaTaskFormat {
    static func day(_ date: String?) -> String {
        guard let date else { return "Без даты" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.dateFormat = "yyyy-MM-dd"
        guard let day = formatter.date(from: date) else { return date }
        let calendar = Calendar.current
        if calendar.isDateInToday(day) { return "Сегодня" }
        if calendar.isDateInTomorrow(day) { return "Завтра" }
        if calendar.isDateInYesterday(day) { return "Вчера" }
        formatter.dateFormat = "d MMMM"
        return formatter.string(from: day)
    }

    static func subtitle(_ task: TemaTask, me: String, otherName: String?) -> String {
        var parts = [day(task.date) + (task.time.map { " " + $0 } ?? "")]
        parts.append(task.to == me ? "для вас" : "для " + (otherName ?? "собеседника"))
        if task.remindMinutes != nil { parts.append("🔔") }
        return parts.joined(separator: " · ")
    }
}

/// TEMA: the task card — create, edit, tick, pin.
struct TemaTaskSheet: View {
    let editing: TemaTaskEditing
    @Environment(\.dismiss) private var dismiss
    @State private var store = TemaTasks.shared
    @State private var title = ""
    @State private var desc = ""
    @State private var hasDate = true
    @State private var date = Date.now
    @State private var hasTime = false
    @State private var time = Date.now.addingTimeInterval(3600)
    @State private var remind = -1
    @State private var hot = false
    @State private var isSaving = false
    @State private var errorText: String?

    private static let reminders: [(Int, String)] = [(-1, "Без напоминания"), (0, "Вовремя"), (15, "За 15 минут"), (60, "За 1 час"), (1440, "За 1 день")]

    var body: some View {
        ElementNavigationStack {
            Form {
                Section {
                    Text(subtitle)
                        .font(.compound.bodySM)
                        .foregroundStyle(.compound.textSecondary)
                }
                Section {
                    TextField("Название", text: $title)
                    TextField("Описание", text: $desc, axis: .vertical)
                        .lineLimit(2...6)
                    Toggle("🔥 Срочно", isOn: $hot)
                }
                Section {
                    Toggle("Дата", isOn: $hasDate.animation())
                    if hasDate {
                        DatePicker("День", selection: $date, displayedComponents: .date)
                            .environment(\.locale, Locale(identifier: "ru_RU"))
                        Toggle("Время", isOn: $hasTime.animation())
                        if hasTime {
                            DatePicker("Время", selection: $time, displayedComponents: .hourAndMinute)
                                .environment(\.locale, Locale(identifier: "ru_RU"))
                            Picker("Напоминание", selection: $remind) {
                                ForEach(Self.reminders, id: \.0) { Text($0.1).tag($0.0) }
                            }
                        }
                    }
                } footer: {
                    Text("«ВЫПОЛНИТЕ ЗАДАЧУ:» приходит только тому, для кого задача.")
                }
                if let task = editing.task {
                    Section {
                        Button(task.done ? "Вернуть в работу" : "✓ Выполнено") { update { $0.done.toggle() } }
                        Button(task.pinned ? "Открепить из чата" : "Закрепить в чате") { update { $0.pinned.toggle() } }
                    }
                }
            }
            .compoundList()
            .navigationTitle(editing.task == nil ? "Новая задача" : "Задача")
            .navigationBarTitleDisplayMode(.inline)
            .disabled(isSaving)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(editing.task == nil ? "Создать" : "Сохранить") { save() }
                }
            }
            .alert(errorText ?? "", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
                Button("OK", role: .cancel) { }
            }
            .onAppear(perform: load)
        }
    }

    private var subtitle: String {
        let other = store.otherMember(in: editing.roomID)?.name ?? "собеседника"
        guard let task = editing.task else { return "Для: \(other) · закрепится в чате" }
        return task.from == store.me ? "Вы поставили для \(other)" : "Поставил(а) \(task.fromName ?? other) · для вас"
    }

    private func load() {
        guard let task = editing.task else { return }
        title = task.title
        desc = task.descPlain
        hot = task.hot
        hasDate = task.date != nil
        hasTime = task.time != nil
        if let due = task.dueAt {
            date = due
            time = due
        }
        remind = task.remindMinutes ?? -1
    }

    private func draft(from base: TemaTask) -> TemaTask {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        var task = base
        task.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        task.descHTML = desc.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\n", with: "<br>")
        task.hot = hot
        formatter.dateFormat = "yyyy-MM-dd"
        task.date = hasDate ? formatter.string(from: date) : nil
        formatter.dateFormat = "HH:mm"
        task.time = hasDate && hasTime ? formatter.string(from: time) : nil
        task.remindMinutes = task.time != nil && remind >= 0 ? remind : nil
        return task
    }

    private func save() {
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            errorText = "Введите название задачи"
            return
        }
        let base: TemaTask
        if let task = editing.task {
            base = task
        } else {
            guard let other = store.otherMember(in: editing.roomID) else {
                errorText = "Не удалось сохранить задачу. Проверьте интернет."
                return
            }
            base = TemaTask(id: TemaTasks.newID(), roomID: editing.roomID, from: store.me, to: other.userID, title: "")
        }
        let task = draft(from: base)
        if editing.task == nil, task.time != nil, let due = task.dueAt, due < .now {
            errorText = "Это время уже прошло"
            return
        }
        send(task)
    }

    private func update(_ change: (inout TemaTask) -> Void) {
        guard let task = editing.task else { return }
        var changed = task
        change(&changed)
        send(changed)
    }

    private func send(_ task: TemaTask) {
        isSaving = true
        Task {
            if await store.save(task) {
                dismiss()
            } else {
                errorText = "Не удалось сохранить задачу. Проверьте интернет."
            }
            isSaving = false
        }
    }
}

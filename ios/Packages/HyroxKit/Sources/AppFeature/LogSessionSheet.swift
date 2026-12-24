import DesignSystem
import HyroxCore
import SwiftUI

/// Log a planned session: whether it's done, how long, how it felt, and any
/// pain (pain fires safety rule S1 on the server). A note is optional.
struct LogSessionSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let session: PlannedSession

    @State private var status: LogStatus = .completed
    @State private var minutes: Int
    @State private var feel = Feel.justRight
    @State private var pain = false
    @State private var notes = ""
    @State private var saving = false
    @State private var saved = 0

    init(session: PlannedSession, minutes: Int? = nil) {
        self.session = session
        _minutes = State(initialValue: minutes ?? max(session.targetMinutes, 5))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: Metrics.space3) {
                        KindBadge(session.kind, size: 40)
                        VStack(alignment: .leading) {
                            Text(session.title).font(Typo.headline)
                            Text("Planned \(session.targetMinutes) minutes\(session.targetRpe.map { ", \(Effort.label($0).lowercased())" } ?? "")")
                                .font(Typo.caption).foregroundStyle(Palette.textSecondary)
                        }
                    }
                }
                Section("How did it go?") {
                    Picker("Status", selection: $status) {
                        ForEach(LogStatus.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                if status != .skipped {
                    Section { Stepper(counted(minutes, "minute"), value: $minutes, in: 1...300, step: 5) }
                    Section("How did it feel?") {
                        FeelPicker(feel: $feel)
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                    }
                }
                Section {
                    Toggle("Pain or an injury flared up", isOn: $pain)
                    TextField("Notes (optional)", text: $notes, axis: .vertical)
                        .lineLimit(2...5)
                } footer: {
                    if pain {
                        Text("Thanks for flagging it. We'll ease the next sessions and suggest changes for you to review.")
                    }
                }
                if let message = app.plans.errorMessage, saving == false {
                    Section { Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Palette.danger) }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Palette.background.ignoresSafeArea())
            .tint(Palette.accent)
            .navigationTitle("Log Session")
            .sensoryFeedback(.success, trigger: saved)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }.fontWeight(.semibold).disabled(saving)
                }
            }
        }
    }

    private func save() {
        saving = true
        let request = CreateLogRequest(sessionId: session.id, status: status, durationMinutes: minutes,
                                       rpe: feel.effort, painFlag: pain, notes: notes)
        Task {
            let ok = await app.plans.log(request)
            saving = false
            if ok {
                saved += 1
                dismiss()
            }
        }
    }
}

import AuthKit
import DesignSystem
import HyroxCore
import PhotosUI
import SwiftUI

/// Edit Profile: account photo, the name friends see (a name, the username
/// tag or the phone's name) and the username. Email is shown locked: it
/// comes from Apple or Google and can't be changed.
struct EditProfileSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var username = ""
    @State private var choice: NameChoice = .custom
    @State private var pickedPhoto: PhotosPickerItem?
    @State private var photoProblem: String?

    var body: some View {
        let profile = app.profile
        let hasPhoto = profile.photo != nil
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Spacer()
                        VStack(spacing: 10) {
                            UserAvatar(user: app.auth.state.user, size: 96, photo: profile.photo)
                            PhotosPicker(selection: $pickedPhoto, matching: .images) {
                                Text(hasPhoto ? "Change Photo" : "Add Photo").font(.headline)
                            }
                            if profile.photo != nil {
                                Button("Remove Photo", role: .destructive) {
                                    Task { _ = await profile.removePhoto() }
                                }
                                .font(Typo.caption)
                            }
                            if let photoProblem {
                                Text(photoProblem).font(Typo.caption).foregroundStyle(Palette.warning)
                            }
                        }
                        Spacer()
                    }
                    .listRowBackground(Color.clear)
                }

                Section {
                    Picker("Show me as", selection: $choice) {
                        ForEach(NameChoice.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    switch choice {
                    case .custom:
                        TextField("Your name", text: $name)
                            .nameField()
                    case .username:
                        Text(username.isEmpty ? "Pick a username below" : "@\(username)")
                            .foregroundStyle(Palette.textSecondary)
                    case .device:
                        Text(ProfileModel.deviceName).foregroundStyle(Palette.textSecondary)
                    }
                } header: {
                    Text("Name friends see")
                }

                Section {
                    HStack(spacing: 2) {
                        Text("@").foregroundStyle(Palette.textSecondary)
                        TextField("username", text: $username)
                            .usernameField()
                    }
                } header: {
                    Text("Username")
                } footer: {
                    Text("3 to 20 letters, numbers or _. Friends can find you by it.")
                }

                if let email = app.auth.state.user?.email ?? profile.me?.email {
                    Section {
                        LabeledContent("Email") {
                            Label(email, systemImage: "lock.fill").labelStyle(.titleAndIcon)
                                .foregroundStyle(Palette.textSecondary)
                        }
                        .accessibilityHint("Email comes from your sign-in provider and can't be changed")
                    } footer: {
                        Text("Your email comes from Apple or Google and can't be changed.")
                    }
                }

                if let message = profile.errorMessage {
                    Section {
                        Label(message, systemImage: "exclamationmark.circle.fill")
                            .font(Typo.caption).foregroundStyle(Palette.warning)
                    }
                }
            }
            .navigationTitle("Edit Profile")
            .navigationBarTitleDisplayModeInlineIfAvailable()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        Task {
                            if await profile.save(name: name, username: username, choice: choice) { dismiss() }
                        }
                    }
                    .disabled(profile.isWorking || ProfileModel.problem(name: name, username: username, choice: choice) != nil)
                }
            }
            .disabled(profile.isWorking)
            .overlay { if profile.isWorking { ProgressView() } }
        }
        .onAppear(perform: fill)
        .onChange(of: pickedPhoto) { _, item in
            guard let item else { return }
            Task { await upload(item) }
        }
    }

    private func fill() {
        let profile = app.profile
        app.profile.errorMessage = nil
        username = profile.me?.username ?? ""
        choice = profile.nameChoice
        name = profile.nameChoice == .custom
            ? (profile.displayName ?? app.auth.state.user?.name ?? "")
            : (app.auth.state.user?.name ?? "")
    }

    private func upload(_ item: PhotosPickerItem) async {
        photoProblem = nil
        guard let data = try? await item.loadTransferable(type: Data.self),
              let jpeg = ProfileModel.squareJPEG(from: data) else {
            photoProblem = "That photo couldn't be used. Try another one."
            return
        }
        _ = await app.profile.setPhoto(jpeg)
        pickedPhoto = nil
    }
}

private extension View {
    @ViewBuilder func nameField() -> some View {
        #if os(iOS)
        textContentType(.name)
        #else
        self
        #endif
    }

    @ViewBuilder func usernameField() -> some View {
        #if os(iOS)
        textInputAutocapitalization(.never).autocorrectionDisabled().textContentType(.username)
        #else
        autocorrectionDisabled()
        #endif
    }
}

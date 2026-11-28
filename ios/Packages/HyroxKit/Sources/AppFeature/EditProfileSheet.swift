import AuthKit
import DesignSystem
import HyroxCore
#if os(iOS)
import PhotosUI
#if canImport(_PhotosUI_SwiftUI)
import _PhotosUI_SwiftUI
#endif
#endif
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
                            PhotoPickerButton(title: hasPhoto ? "Change Photo" : "Add Photo") { data in
                                await upload(data)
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

    private func upload(_ data: Data?) async {
        photoProblem = nil
        guard let data, let jpeg = ProfileModel.squareJPEG(from: data) else {
            photoProblem = "That photo couldn't be used. Try another one."
            return
        }
        _ = await app.profile.setPhoto(jpeg)
    }
}

/// "Add Photo": the system photo picker on iOS. The package's unit tests
/// build for macOS, where there is no picker, so nothing shows there.
private struct PhotoPickerButton: View {
    let title: String
    let onPicked: @MainActor (Data?) async -> Void

    #if os(iOS)
    @State private var item: PhotosPickerItem?

    var body: some View {
        PhotosPicker(selection: $item, matching: .images) {
            Text(title).font(.headline)
        }
        .onChange(of: item) { _, picked in
            guard let picked else { return }
            Task {
                let data = try? await picked.loadTransferable(type: Data.self)
                await onPicked(data)
                item = nil
            }
        }
    }
    #else
    var body: some View { EmptyView() }
    #endif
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

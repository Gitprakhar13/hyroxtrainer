import Foundation
import HyroxCore
import Observation
#if canImport(UIKit)
import UIKit
#endif

/// How the person is shown to friends: a name they type, their username
/// tag, or the phone's name. Email is never editable (it comes from Apple
/// or Google).
public enum NameChoice: String, CaseIterable, Identifiable, Sendable {
    case custom, username, device
    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .custom: "My name"
        case .username: "Username"
        case .device: "Phone name"
        }
    }
}

/// The signed-in person's profile on the server: edit, photo and Delete
/// Account (App Store guideline 5.1.1(v)).
@MainActor
@Observable
public final class ProfileModel {
    public private(set) var me: Me?
    /// The account photo the person picked, if any.
    public private(set) var photo: Data?
    public private(set) var isWorking = false
    public var errorMessage: String?

    private let api: (any CoreAPI)?

    public init(api: (any CoreAPI)?) {
        self.api = api
    }

    public var isAvailable: Bool { api != nil }

    /// The name to show, when the person has set one on the server.
    public var displayName: String? { me?.displayName.flatMap { $0.isEmpty ? nil : $0 } }

    public var nameChoice: NameChoice {
        switch me?.nameSource {
        case "username": .username
        case "device": .device
        default: .custom
        }
    }

    public func load() async {
        guard let api else { return }
        do {
            let me = try await api.me()
            self.me = me
            photo = me.photoUpdatedAt == nil ? nil : try await api.photo()
        } catch {
            // Profile extras are optional; the rest of the screen still works.
        }
    }

    /// 3 to 20 letters, numbers or underscores, like the server checks.
    public static func isValidUsername(_ tag: String) -> Bool {
        tag.range(of: "^[A-Za-z0-9_]{3,20}$", options: .regularExpression) != nil
    }

    /// The problem with these answers, or nil when they can be saved.
    public static func problem(name: String, username: String, choice: NameChoice) -> String? {
        let tag = username.trimmingCharacters(in: .whitespaces)
        if !tag.isEmpty, !isValidUsername(tag) { return "Usernames are 3 to 20 letters, numbers or _." }
        if choice == .username, tag.isEmpty { return "Pick a username to show it." }
        if choice == .custom, name.trimmingCharacters(in: .whitespaces).isEmpty { return "Type the name to show." }
        return nil
    }

    /// The patch for these answers. The shown name follows the choice.
    public static func patch(name: String, username: String, choice: NameChoice, deviceName: String, current: Me?) -> ProfilePatch {
        let tag = username.trimmingCharacters(in: .whitespaces)
        let shown: String = switch choice {
        case .custom: name.trimmingCharacters(in: .whitespaces)
        case .username: tag
        case .device: deviceName
        }
        var patch = ProfilePatch(displayName: String(shown.prefix(50)), nameSource: choice.rawValue)
        if tag.isEmpty {
            patch.clearUsername = current?.username != nil
        } else if tag != current?.username {
            patch.username = tag
        }
        return patch
    }

    /// Save the edit. Returns false and sets errorMessage when it fails.
    public func save(name: String, username: String, choice: NameChoice, deviceName: String? = nil) async -> Bool {
        if let problem = Self.problem(name: name, username: username, choice: choice) {
            errorMessage = problem
            return false
        }
        let patch = Self.patch(name: name, username: username, choice: choice, deviceName: deviceName ?? Self.deviceName, current: me)
        return await run { api in
            let updated = try await api.updateProfile(patch)
            self.me = updated
        }
    }

    /// Private account (followers need approval). Off by default: profiles are public.
    public var isPrivate: Bool { me?.isPrivate ?? false }

    /// Whether followers see this (goal, predictedTime, adherence, workouts).
    public func shares(_ field: KeyPath<PrivacySettings, String?>) -> Bool {
        PrivacySettings.shows(me?.privacy?[keyPath: field])
    }

    /// Whether followers see workouts imported from Apple Health. Off
    /// unless turned on.
    public var sharesImports: Bool { me?.privacy?.imports == PrivacySettings.value(true) }

    /// Signed up without having picked a public or private profile yet.
    public var needsVisibilityChoice: Bool { me?.isGuest == false && me?.visibilityChosen == false }

    /// Save social privacy. Only the fields given change.
    public func savePrivacy(isPrivate: Bool? = nil, privacy: PrivacySettings? = nil) async -> Bool {
        await run { api in
            self.me = try await api.updateProfile(ProfilePatch(isPrivate: isPrivate, privacy: privacy))
        }
    }

    /// Upload a photo the phone has already made small (see `squareJPEG`).
    public func setPhoto(_ jpeg: Data) async -> Bool {
        await run { api in
            try await api.uploadPhoto(jpeg)
            self.photo = jpeg
            if let fresh = try? await api.me() { self.me = fresh }
        }
    }

    /// The playful avatar friends see when there is no photo.
    public var avatarArt: AvatarArt? { me?.avatarSeed.map(AvatarArt.init(seed:)) }

    /// "Shuffle": a new mascot and colors, saved on the server so friends
    /// see the same one. A photo, if any, still shows over it.
    public func shuffleAvatar() async -> Bool {
        let seed = AvatarArt.shuffled(from: me?.avatarSeed)
        return await run { api in
            self.me = try await api.updateProfile(ProfilePatch(avatarSeed: seed))
        }
    }

    public func removePhoto() async -> Bool {
        await run { api in
            try await api.deletePhoto()
            self.photo = nil
            self.me?.photoUpdatedAt = nil
        }
    }

    /// Delete the account and all of its data on the server. The caller
    /// then forgets the session on the phone. A problem disconnecting Apple
    /// never stands in the way.
    public func deleteAccount(appleCode: String? = nil) async -> Bool {
        let ok = await run { api in
            if let appleCode { try? await api.revokeApple(authorizationCode: appleCode) }
            try await api.deleteAccount()
        }
        if ok { reset() }
        return ok
    }

    /// "Download My Data": everything the server has, in a file to save or
    /// share. The caller removes the file afterwards.
    public func exportData() async throws -> URL {
        guard let api else { throw CoreAPIError.notConfigured }
        let data = try await api.exportData()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("HyroxTrainer data.json")
        #if os(iOS)
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        #else
        try data.write(to: url, options: .atomic)
        #endif
        return url
    }

    public func reset() {
        me = nil
        photo = nil
        errorMessage = nil
    }

    private func run(_ body: @MainActor (any CoreAPI) async throws -> Void) async -> Bool {
        guard let api else {
            errorMessage = CoreAPIError.notConfigured.message
            return false
        }
        isWorking = true
        errorMessage = nil
        defer { isWorking = false }
        do {
            try await body(api)
            return true
        } catch {
            errorMessage = (error as? CoreAPIError)?.message ?? error.localizedDescription
            return false
        }
    }

    /// The phone's name, for "show me as my phone name".
    public static var deviceName: String {
        #if canImport(UIKit)
        UIDevice.current.name
        #else
        Host.current().localizedName ?? "My phone"
        #endif
    }

    /// A centred square crop, 512 px, as JPEG: well under the server's 256 KB.
    public static func squareJPEG(from data: Data, side: CGFloat = 512) -> Data? {
        #if canImport(UIKit)
        guard let image = UIImage(data: data), image.size.width > 0, image.size.height > 0 else { return nil }
        let scale = side / min(image.size.width, image.size.height)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let out = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { _ in
            image.draw(in: CGRect(x: (side - size.width) / 2, y: (side - size.height) / 2, width: size.width, height: size.height))
        }
        for quality in [0.8, 0.6, 0.4] as [CGFloat] {
            if let jpeg = out.jpegData(compressionQuality: quality), jpeg.count < 250_000 { return jpeg }
        }
        return nil
        #else
        return data.count < 250_000 ? data : nil
        #endif
    }
}

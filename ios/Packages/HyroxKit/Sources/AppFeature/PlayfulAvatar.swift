import DesignSystem
import HyroxCore
import SwiftUI
#if os(iOS) && canImport(ImagePlayground)
import ImagePlayground
import UIKit
#endif

/// The avatar drawn from someone's avatar seed (see AvatarArt): a bright
/// gradient, two soft bubbles and a tilted mascot. Every phone draws the
/// same one for a person because the seed comes from the server.
struct PlayfulAvatar: View {
    let art: AvatarArt
    var size: CGFloat = 44

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(hex: art.gradient.top), Color(hex: art.gradient.bottom)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            ForEach(Array(art.bubbles.enumerated()), id: \.offset) { _, bubble in
                Circle()
                    .fill(Color.white.opacity(0.22))
                    .frame(width: size * bubble.size, height: size * bubble.size)
                    .position(x: size * bubble.x, y: size * bubble.y)
            }
            Text(art.mascot.emoji)
                .font(.system(size: size * 0.56)) // fixed art: scales with the avatar
                .rotationEffect(.degrees(art.tilt))
                .shadow(color: .black.opacity(0.18), radius: size * 0.03, y: size * 0.03)
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }
}

#if os(iOS) && canImport(ImagePlayground)
/// "Create with Apple Intelligence": four cartoon takes on the person's
/// mascot, made on the phone with Image Playground. The one they pick is
/// saved as their account photo, so friends see it too.
@available(iOS 18.4, *)
struct AIAvatarSheet: View {
    let art: AvatarArt
    let onPick: @MainActor (Data) async -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var images: [UIImage] = []
    @State private var problem: String?
    @State private var working = true
    @State private var saving = false
    @State private var attempt = 0

    var body: some View {
        NavigationStack {
            VStack(spacing: Metrics.space5) {
                Text("Pick your look. It's made on your iPhone and shared with friends as your avatar.")
                    .font(Typo.subhead).foregroundStyle(Palette.textSecondary).multilineTextAlignment(.center)
                LazyVGrid(columns: [GridItem(.flexible(), spacing: Metrics.space4), GridItem(.flexible(), spacing: Metrics.space4)], spacing: Metrics.space4) {
                    ForEach(Array(images.enumerated()), id: \.offset) { i, image in
                        Button {
                            Task { await pick(image) }
                        } label: {
                            Image(uiImage: image).resizable().scaledToFill()
                                .frame(width: 130, height: 130).clipShape(Circle())
                                .overlay(Circle().stroke(Palette.accent.opacity(0.4), lineWidth: 2))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Avatar option \(i + 1)")
                        .popIn(delay: Double(i) * 0.08)
                    }
                    if working {
                        ForEach(images.count..<4, id: \.self) { _ in
                            Circle().fill(Palette.fill).frame(width: 130, height: 130)
                                .overlay(ProgressView())
                        }
                    }
                }
                if let problem {
                    Label(problem, systemImage: "exclamationmark.circle.fill")
                        .font(Typo.caption).foregroundStyle(Palette.danger).multilineTextAlignment(.center)
                }
                if !working {
                    Button("Make New Ones") { attempt += 1 }
                        .font(Typo.headline)
                }
                Spacer(minLength: 0)
            }
            .padding(Metrics.space5)
            .navigationTitle("Create Avatar")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .disabled(saving)
            .overlay { if saving { ProgressView() } }
        }
        .task(id: attempt) { await generate() }
    }

    private func generate() async {
        working = true
        problem = nil
        images = []
        defer { working = false }
        do {
            let creator = try await ImageCreator()
            let style: ImagePlaygroundStyle = creator.availableStyles.contains(.animation) ? .animation
                : (creator.availableStyles.first ?? .animation)
            for try await created in creator.images(for: [.text(art.aiPrompt)], style: style, limit: 4) {
                images.append(UIImage(cgImage: created.cgImage))
            }
        } catch {
            problem = Self.message(for: error)
        }
    }

    private func pick(_ image: UIImage) async {
        guard let png = image.pngData(), let jpeg = ProfileModel.squareJPEG(from: png) else {
            problem = "That one couldn't be saved. Try another."
            return
        }
        saving = true
        await onPick(jpeg)
        saving = false
        dismiss()
    }

    private static func message(for error: Error) -> String {
        if let error = error as? ImageCreator.Error {
            switch error {
            case .notSupported: return "This iPhone can't make images with Apple Intelligence."
            case .unavailable: return "Turn on Apple Intelligence in Settings, then try again."
            case .creationCancelled: return "Stopped before the images were ready."
            default: break
            }
        }
        return "Apple Intelligence couldn't make images right now. Try again in a moment."
    }
}

/// "Create with Apple Intelligence", only on phones that can make images
/// (iOS 18.4 or later with Apple Intelligence available).
@available(iOS 18.4, *)
private struct AIAvatarButton: View {
    let art: AvatarArt
    let onPick: @MainActor (Data) async -> Void
    @Environment(\.supportsImagePlayground) private var supported
    @State private var showing = false

    var body: some View {
        if supported {
            Button { showing = true } label: {
                Label("Create with Apple Intelligence", systemImage: "photo.badge.plus").font(Typo.headline)
            }
            .buttonStyle(.borderless)
            .sheet(isPresented: $showing) { AIAvatarSheet(art: art, onPick: onPick) }
        }
    }
}
#endif

/// The Apple Intelligence avatar button where the phone supports it;
/// nothing elsewhere (older iOS, the macOS unit tests).
struct AIAvatarButtonIfSupported: View {
    let art: AvatarArt
    let onPick: @MainActor (Data) async -> Void

    var body: some View {
        #if os(iOS) && canImport(ImagePlayground)
        if #available(iOS 18.4, *) {
            AIAvatarButton(art: art, onPick: onPick)
        }
        #endif
    }
}

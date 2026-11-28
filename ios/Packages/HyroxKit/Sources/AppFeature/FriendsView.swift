import AuthKit
import DesignSystem
import SwiftUI

struct FriendsView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        Screen(title: "Friends") {
            Card(background: Palette.blueTint) {
                VStack(alignment: .leading, spacing: 12) {
                    Image(systemName: "person.2.fill")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(Palette.blue)
                        .frame(width: 48, height: 48)
                        .background(.white, in: RoundedRectangle(cornerRadius: 14))
                    Text("Train together").font(Typo.title)
                    Text("Share goals, send kudos and set up Doubles or Relay teams with friends.")
                        .font(Typo.body).foregroundStyle(Palette.textSecondary)
                    if case .signedIn = app.auth.state {
                        Text("Invites arrive in a coming build.").font(Typo.caption).fontWeight(.bold)
                    } else {
                        Button("Sign in to add friends") { app.showSignIn = true }
                            .buttonStyle(PrimaryButtonStyle(background: Palette.blue, foreground: .white))
                    }
                }
                .foregroundStyle(Palette.ink)
            }
        }
    }
}

import DesignSystem
import HyroxCore
import SwiftUI

/// Friends for a signed-up person: search, follow requests, train-together
/// invites, this week's rings for the people you follow, and the feed.
struct LiveFriendsView: View {
    @Environment(AppModel.self) private var app
    @State private var query = ""
    @FocusState private var searching: Bool
    /// The people list picked from the header menu.
    @State private var openList: PeopleList?

    private var social: SocialModel { app.social }
    private var isSearching: Bool { SocialModel.searchable(query) != nil || searching }

    var body: some View {
        Screen(title: "Friends") {
            HStack(spacing: 4) {
                shareButton
                peopleMenu
            }
        } content: {
            searchField.riseIn()
            if isSearching {
                searchResults
            } else {
                if !social.following.isEmpty { followingCarousel }
                if social.requests.count > 0 { requestsBanner.popIn() }
                if !social.upcoming.isEmpty {
                    SectionTitle(title: "Train together")
                    ForEach(Array(social.upcoming.enumerated()), id: \.element.id) { i, invite in
                        InviteCard(invite: invite).riseIn(i, delay: 0.1)
                    }
                }
                if social.feed.isEmpty {
                    if !social.hasLoaded {
                        ProgressView().frame(maxWidth: .infinity, minHeight: 120)
                    } else if social.feedFailed {
                        retryCard.riseIn(delay: 0.1)
                    } else {
                        emptyState.riseIn(delay: 0.2)
                    }
                } else {
                    if social.feedFailed { retryCard }
                    SectionTitle(title: "Activity")
                    LazyVStack(spacing: 8) {
                        ForEach(Array(social.feed.enumerated()), id: \.element.id) { i, item in
                            FeedCard(item: item)
                                .riseIn(min(i, 6), delay: 0.2)
                                .onAppear { if item.id == social.feed.last?.id { Task { await social.loadMore() } } }
                        }
                    }
                }
            }
            if let message = social.errorMessage {
                Label(message, systemImage: "exclamationmark.triangle.fill").font(Typo.caption).foregroundStyle(Palette.warning)
            }
        }
        .refreshable { await social.refresh() }
        .task { if !social.hasLoaded { await social.refresh() } }
        .task(id: query) {
            guard SocialModel.searchable(query) != nil else { social.clearSearch(); return }
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            await social.search(query)
        }
        .navigationDestination(for: Person.self) { PersonView(person: $0) }
        .navigationDestination(for: PeopleList.self) { PeopleListView(list: $0) }
        .navigationDestination(item: $openList) { PeopleListView(list: $0) }
    }

    // MARK: Search

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").font(.system(size: 15, weight: .bold)).foregroundStyle(Palette.textSecondary)
            TextField("Find people by name or @username", text: $query)
                .font(.system(.callout, weight: .semibold))
                .focused($searching)
                .submitLabel(.search)
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
                .autocorrectionDisabled()
            if !query.isEmpty || searching {
                Button("Cancel") {
                    query = ""
                    searching = false
                }
                .font(.system(.subheadline, weight: .semibold))
                .foregroundStyle(Palette.accentText)
                .frame(minHeight: 44)
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 50)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: Metrics.rowRadius, style: .continuous))
        .animation(.easeOut(duration: 0.2), value: searching)
    }

    @ViewBuilder
    private var searchResults: some View {
        if SocialModel.searchable(query) == nil {
            Text("Type at least 2 letters of a name or @username.")
                .font(Typo.caption).foregroundStyle(Palette.textSecondary).frame(maxWidth: .infinity)
                .padding(.top, 8)
        } else if social.results.isEmpty {
            VStack(spacing: 6) {
                Image(systemName: "person.crop.circle.badge.questionmark").font(.system(size: 34)).foregroundStyle(Palette.textSecondary)
                Text("No one found for \u{201C}\(query)\u{201D}").font(Typo.headline)
                Text("People appear here once they've signed up and set a name or username.")
                    .font(Typo.caption).foregroundStyle(Palette.textSecondary).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 24)
        } else {
            VStack(spacing: 8) {
                ForEach(Array(social.results.enumerated()), id: \.element.id) { i, person in
                    PersonRow(person: person) { FollowButton(person: person) }
                        .riseIn(min(i, 6))
                }
            }
        }
    }

    // MARK: Requests, rings, links

    private var requestsBanner: some View {
        NavigationLink(value: PeopleList.requests) {
            HStack(spacing: 12) {
                HStack(spacing: -10) {
                    ForEach(social.requests.prefix(3)) { PersonAvatar(person: $0, size: 34).overlay(Circle().stroke(Palette.card, lineWidth: 2)) }
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(social.requests.count == 1 ? "1 follow request" : "\(social.requests.count) follow requests")
                        .font(.system(.subheadline, weight: .bold))
                    Text("Approve who sees your training").font(Typo.caption).foregroundStyle(Palette.textSecondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold)).foregroundStyle(Palette.separator)
            }
            .padding(12)
            .background(Palette.blueTint, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    /// Everyone you follow as small round thumbnails, each with this week's
    /// ring (sessions done of planned) when they share it. Tap for their
    /// profile; the last bubble finds more people.
    private var followingCarousel: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 14) {
                ForEach(Array(social.following.enumerated()), id: \.element.id) { i, person in
                    NavigationLink(value: person) {
                        FollowingThumb(person: person, week: social.weeks[person.id], index: i)
                    }
                    .buttonStyle(BouncyPress())
                    .popIn(delay: 0.05 + Double(min(i, 8)) * 0.05)
                }
                Button { searching = true } label: {
                    VStack(spacing: 6) {
                        Image(systemName: "plus").font(.system(size: 20, weight: .bold))
                            .foregroundStyle(Palette.accentText)
                            .frame(width: 58, height: 58)
                            .background(Palette.blueTint, in: Circle())
                            .overlay(Circle().strokeBorder(Palette.accent.opacity(0.5), style: StrokeStyle(lineWidth: 2, dash: [4, 4])))
                        Text("Find").font(.system(.caption, weight: .bold)).foregroundStyle(Palette.accentText)
                    }
                    .frame(width: 64)
                }
                .buttonStyle(BouncyPress())
                .accessibilityLabel("Find people to follow")
                .popIn(delay: 0.05 + Double(min(social.following.count, 8)) * 0.05)
            }
            .padding(.vertical, 4)
        }
        .scrollClipDisabled()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("People you follow")
    }

    private var emptyState: some View {
        GradientCard {
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: "person.2.wave.2.fill").font(.system(size: 30, weight: .bold))
                Text("Find your training crew").font(.system(.title3, weight: .heavy))
                Text("Search for friends by name or @username and follow them. Their finished workouts show up here, and people who follow you back can train together with you.")
                    .font(Typo.subhead).foregroundStyle(Palette.onGradientSecondary)
                Button("Search People") { searching = true }
                    .buttonStyle(.onGradient)
            }
        }
    }

    @ViewBuilder
    private var shareButton: some View {
        if let tag = app.profile.me?.username {
            ShareLink(item: "Train with me on HyroxTrainer. Search for @\(tag) in the Friends tab.") {
                headerIcon("square.and.arrow.up")
            }
            .accessibilityLabel("Share my profile")
        }
    }

    /// Following, Followers, Follow requests and Blocked, tucked into one
    /// header menu so the feed gets the room.
    private var peopleMenu: some View {
        Menu {
            Button { openList = .following } label: {
                Label(social.following.isEmpty ? "Following" : "Following (\(social.following.count))", systemImage: "person.2.fill")
            }
            Button { openList = .followers } label: { Label("Followers", systemImage: "person.3.fill") }
            if social.requests.count > 0 {
                Button { openList = .requests } label: {
                    Label("Follow Requests (\(social.requests.count))", systemImage: "person.badge.plus")
                }
            }
            Divider()
            Button { openList = .blocked } label: { Label("Blocked", systemImage: "hand.raised.fill") }
        } label: {
            headerIcon("ellipsis")
                .overlay(alignment: .topTrailing) {
                    if social.requests.count > 0 {
                        Circle().fill(Palette.warning).frame(width: 10, height: 10).offset(x: -4, y: 4)
                    }
                }
        }
        .accessibilityLabel("Following, followers and blocked")
    }

    private func headerIcon(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.system(size: 16, weight: .bold))
            .frame(width: 36, height: 36)
            .foregroundStyle(Palette.onAccent)
            .background(Palette.accent, in: Circle())
            .frame(minWidth: 44, minHeight: 44)
    }

    /// Shown when the feed didn't load, in place of an endless spinner.
    private var retryCard: some View {
        VStack(spacing: 10) {
            Image(systemName: "wifi.exclamationmark").font(.system(size: 28, weight: .bold)).foregroundStyle(Palette.textSecondary)
            Text("Activity didn't load").font(Typo.headline)
            Text("Your friends' workouts will show here. Check your connection and try again.")
                .font(Typo.caption).foregroundStyle(Palette.textSecondary).multilineTextAlignment(.center)
            Button {
                Task { await social.refresh() }
            } label: {
                if social.isLoading { ProgressView() } else { Text("Try Again").font(.system(.subheadline, weight: .bold)) }
            }
            .buttonStyle(.borderedProminent)
            .tint(Palette.accent)
            .disabled(social.isLoading)
        }
        .frame(maxWidth: .infinity)
        .padding(18)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

/// The people lists behind the Friends tab's links.
enum PeopleList: String, Hashable {
    case requests, followers, following, blocked

    var title: String {
        switch self {
        case .requests: "Follow Requests"
        case .followers: "Followers"
        case .following: "Following"
        case .blocked: "Blocked"
        }
    }

    var empty: String {
        switch self {
        case .requests: "No requests right now."
        case .followers: "No followers yet. Share your @username so friends can find you."
        case .following: "You're not following anyone yet. Search for people on the Friends tab."
        case .blocked: "You haven't blocked anyone."
        }
    }
}

struct PeopleListView: View {
    @Environment(AppModel.self) private var app
    let list: PeopleList
    @State private var people: [Person] = []
    @State private var loaded = false

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                if loaded && shown.isEmpty {
                    Text(list.empty).font(Typo.subhead).foregroundStyle(Palette.textSecondary)
                        .multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.top, 40)
                }
                ForEach(shown) { person in
                    row(person)
                }
            }
            .padding(.horizontal, Metrics.gutter)
            .padding(.vertical, 12)
        }
        .foregroundStyle(Palette.textPrimary)
        .background(Palette.background.ignoresSafeArea())
        .navigationTitle(list.title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task { await load() }
        .refreshable { await load() }
    }

    /// Requests come from the model so answering one updates the tab too.
    private var shown: [Person] { list == .requests ? app.social.requests : people }

    @ViewBuilder
    private func row(_ person: Person) -> some View {
        switch list {
        case .requests:
            PersonRow(person: person) {
                HStack(spacing: 6) {
                    Button { Task { await app.social.answer(request: person, accept: true) } } label: {
                        Text("Approve").font(.system(.subheadline, weight: .bold)).padding(.horizontal, 12).frame(minHeight: 36)
                            .foregroundStyle(Palette.onAccent).background(Palette.accent, in: Capsule())
                    }
                    Button { Task { await app.social.answer(request: person, accept: false) } } label: {
                        Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).frame(width: 36, height: 36)
                            .foregroundStyle(Palette.textSecondary).background(Palette.fill, in: Circle())
                    }
                    .accessibilityLabel("Decline \(person.name)")
                }
                .buttonStyle(.plain)
                .frame(minHeight: 44)
            }
        case .followers:
            PersonRow(person: person) {
                Menu {
                    Button("Remove Follower", role: .destructive) {
                        Task {
                            await app.social.removeFollower(person)
                            people.removeAll { $0.id == person.id }
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 15, weight: .bold)).frame(width: 44, height: 44)
                        .foregroundStyle(Palette.textSecondary)
                }
                .accessibilityLabel("Options for \(person.name)")
            }
        case .following:
            let now = current(person)
            PersonRow(person: now) {
                HStack(spacing: 2) {
                    // Bell: workout pushes from them on or off.
                    if now.following == .accepted { MuteButton(person: now) }
                    FollowButton(person: now)
                }
            }
        case .blocked:
            HStack(spacing: 12) {
                PersonAvatar(person: person, size: 44)
                Text(person.name).font(.system(.subheadline, weight: .bold))
                Spacer()
                Button("Unblock") {
                    Task {
                        if await app.social.unblock(person) { people.removeAll { $0.id == person.id } }
                    }
                }
                .font(.system(.subheadline, weight: .semibold)).foregroundStyle(Palette.accentText).frame(minHeight: 44)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(Palette.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
    }

    /// Following changes made on this screen show at once.
    private func current(_ person: Person) -> Person {
        app.social.following.first { $0.id == person.id } ?? { var p = person; p.following = .none; return p }()
    }

    private func load() async {
        defer { loaded = true }
        switch list {
        case .requests: await app.social.refresh()
        case .followers: people = await app.social.followersList() ?? people
        case .following:
            await app.social.refreshFollowing()
            people = app.social.following
        case .blocked: people = await app.social.blockedList() ?? people
        }
    }
}

/// One person in the Following carousel: their avatar inside this week's
/// ring, and their first name.
private struct FollowingThumb: View {
    let person: Person
    let week: PersonProfile.Week?
    let index: Int

    private var fraction: Double {
        guard let week, week.planned > 0 else { return 0 }
        return min(1, Double(week.done) / Double(week.planned))
    }

    private var done: Bool { week.map { $0.planned > 0 && $0.done >= $0.planned } ?? false }

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                Circle().stroke(Palette.fill, lineWidth: 3)
                if week != nil {
                    DrawnArc(fraction: fraction, color: done ? Palette.green : Palette.accent, lineWidth: 3,
                             delay: 0.2 + Double(min(index, 8)) * 0.05)
                }
                PersonAvatar(person: person, size: 50)
            }
            .frame(width: 58, height: 58)
            .overlay(alignment: .bottomTrailing) {
                if done {
                    Image(systemName: "checkmark").font(.system(size: 9, weight: .heavy)).foregroundStyle(.white)
                        .frame(width: 18, height: 18)
                        .background(Palette.green, in: Circle())
                        .overlay(Circle().stroke(Palette.background, lineWidth: 2))
                }
            }
            Text(person.displayName?.split(separator: " ").first.map(String.init) ?? person.name)
                .font(.system(.caption, weight: .bold)).lineLimit(1)
                .foregroundStyle(Palette.textPrimary)
        }
        .frame(width: 64)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityAddTraits(.isButton)
    }

    private var label: String {
        guard let week else { return person.name }
        return "\(person.name), \(week.done) of \(week.planned) sessions this week"
    }
}

/// Squish on press, spring back: the V4 playful bounce.
private struct BouncyPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.9 : 1)
            .animation(Motion.pop, value: configuration.isPressed)
    }
}

import DesignSystem
import HyroxCore
import SwiftUI

/// Friends for a signed-up person: search, follow requests, train-together
/// invites, this week's rings for the people you follow, and the feed.
struct LiveFriendsView: View {
    @Environment(AppModel.self) private var app
    @State private var query = ""
    @FocusState private var searching: Bool

    private var social: SocialModel { app.social }
    private var isSearching: Bool { SocialModel.searchable(query) != nil || searching }

    var body: some View {
        Screen(title: "Friends") {
            if let tag = app.profile.me?.username {
                ShareLink(item: "Train with me on HyroxTrainer. Search for @\(tag) in the Friends tab.") {
                    Image(systemName: "square.and.arrow.up").font(.system(size: 16, weight: .bold))
                        .frame(width: 36, height: 36)
                        .foregroundStyle(Palette.onAccent)
                        .background(Palette.accent, in: Circle())
                        .frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityLabel("Share my profile")
            }
        } content: {
            searchField.riseIn()
            if isSearching {
                searchResults
            } else {
                if social.requests.count > 0 { requestsBanner.popIn() }
                if !social.upcoming.isEmpty {
                    SectionTitle(title: "Train together")
                    ForEach(Array(social.upcoming.enumerated()), id: \.element.id) { i, invite in
                        InviteCard(invite: invite).riseIn(i, delay: 0.1)
                    }
                }
                if !rings.isEmpty {
                    SectionTitle(title: "This week", detail: "sessions done")
                    ringRow
                }
                if social.feed.isEmpty {
                    if social.hasLoaded { emptyState.riseIn(delay: 0.2) } else { ProgressView().frame(maxWidth: .infinity, minHeight: 120) }
                } else {
                    SectionTitle(title: "Activity")
                    LazyVStack(spacing: 8) {
                        ForEach(Array(social.feed.enumerated()), id: \.element.id) { i, item in
                            FeedCard(item: item)
                                .riseIn(min(i, 6), delay: 0.2)
                                .onAppear { if item.id == social.feed.last?.id { Task { await social.loadMore() } } }
                        }
                    }
                }
                links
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

    private var rings: [(Person, PersonProfile.Week)] {
        social.following.compactMap { p in social.weeks[p.id].map { (p, $0) } }
    }

    private var ringRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Array(rings.enumerated()), id: \.element.0.id) { i, pair in
                    let (person, week) = pair
                    NavigationLink(value: person) {
                        VStack(spacing: 6) {
                            ZStack {
                                Circle().stroke(Palette.fill, lineWidth: 4)
                                DrawnArc(fraction: week.planned > 0 ? min(1, Double(week.done) / Double(week.planned)) : 0,
                                         color: week.done >= week.planned ? Palette.green : Palette.accent,
                                         delay: 0.16 + Double(i) * 0.06)
                                PersonAvatar(person: person, size: 36)
                            }
                            .frame(width: 52, height: 52)
                            Text(person.displayName?.split(separator: " ").first.map(String.init) ?? person.name)
                                .font(.system(.footnote, weight: .bold)).lineLimit(1)
                            Text("\(week.done) of \(week.planned)").font(.system(.caption, weight: .semibold))
                                .foregroundStyle(week.done >= week.planned ? Palette.greenText : Palette.accentText)
                        }
                        .frame(width: 84)
                        .padding(.vertical, 12)
                        .background(Palette.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(person.name), \(week.done) of \(week.planned) sessions this week")
                    .popIn(delay: 0.16 + Double(i) * 0.06)
                }
            }
        }
        .scrollClipDisabled()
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

    private var links: some View {
        VStack(spacing: Metrics.rowSpacing) {
            NavigationLink(value: PeopleList.following) { linkRow("Following", count: social.following.count, symbol: "person.2.fill", color: Palette.accent) }
            NavigationLink(value: PeopleList.followers) { linkRow("Followers", count: nil, symbol: "person.3.fill", color: Palette.teal) }
            NavigationLink(value: PeopleList.blocked) { linkRow("Blocked", count: nil, symbol: "hand.raised.fill", color: Palette.rest) }
        }
        .buttonStyle(.plain)
        .padding(.top, 6)
    }

    private func linkRow(_ title: String, count: Int?, symbol: String, color: Color) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 34, height: 34).background(color, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            Text(title).font(.system(.callout, weight: .semibold))
            Spacer()
            if let count { Text("\(count)").font(Typo.subhead).foregroundStyle(Palette.textSecondary) }
            Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold)).foregroundStyle(Palette.separator)
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 52)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: Metrics.rowRadius, style: .continuous))
        .contentShape(Rectangle())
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

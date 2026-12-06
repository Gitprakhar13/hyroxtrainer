import Foundation
import HyroxCore
import Observation

/// Friends tab state: the feed, follow requests, people you follow,
/// train-together invites and search. Guests and builds without the Core
/// API see the preview instead (FriendsView).
@MainActor
@Observable
public final class SocialModel {
    public private(set) var feed: [FeedItem] = []
    public private(set) var nextBefore: Date?
    public private(set) var requests: [Person] = []
    public private(set) var following: [Person] = []
    public private(set) var partners: [Person] = []
    public private(set) var invites: [TrainInvite] = []
    /// This week's sessions done and planned, for the people you follow (rings).
    public private(set) var weeks: [UUID: PersonProfile.Week] = [:]
    public private(set) var results: [Person] = []
    public private(set) var photos: [UUID: Data] = [:]
    public private(set) var isLoading = false
    public private(set) var hasLoaded = false
    /// The last feed load failed; the tab shows a retry card instead.
    public private(set) var feedFailed = false
    public var errorMessage: String?

    private let api: (any CoreAPI)?
    private var photoRequests: Set<UUID> = []
    /// How many followed people get a ring (one profile call each).
    static let ringLimit = 6

    public init(api: (any CoreAPI)?) {
        self.api = api
    }

    public var isAvailable: Bool { api != nil }

    /// Invites still to answer, then upcoming accepted ones.
    public var upcoming: [TrainInvite] {
        invites.filter { $0.status == .pending || $0.status == .accepted }
            .sorted { ($0.needsMyAnswer ? 0 : 1, $0.startsAt) < ($1.needsMyAnswer ? 0 : 1, $1.startsAt) }
    }

    /// For Today: sessions on with a partner that day, then invites to answer.
    public func forToday(_ day: LocalDay) -> [TrainInvite] {
        joint(on: day) + upcoming.filter(\.needsMyAnswer)
    }

    /// An upcoming training session, and someone to invite to it.
    public func canInvite(to session: PlannedSession, today: LocalDay = .today) -> Bool {
        !partners.isEmpty && session.kind != .rest && session.status == .planned && session.scheduledOn >= today
    }

    /// Accepted sessions with a partner on this day (Today shows them).
    public func joint(on day: LocalDay) -> [TrainInvite] {
        invites.filter { $0.status == .accepted && LocalDay($0.startsAt) == day }
    }

    // MARK: Loading

    /// Each part loads on its own, so one failing call (say the feed, while
    /// the server is mid-update) doesn't blank the rest of the tab or leave
    /// the feed spinning. `feedFailed` drives the retry card.
    public func refresh() async {
        guard let api else { return }
        isLoading = true
        defer { isLoading = false }
        async let page = Self.attempt { try await api.feed(before: nil) }
        async let requests = Self.attempt { try await api.followRequests() }
        async let following = Self.attempt { try await api.following() }
        async let partners = Self.attempt { try await api.partners() }
        async let invites = Self.attempt { try await api.trainInvites() }
        let (p, r, f, pa, i) = await (page, requests, following, partners, invites)
        switch p {
        case .success(let p):
            feed = p.items
            nextBefore = p.nextBefore
            feedFailed = false
        case .failure:
            feedFailed = true
        }
        var others: [Error] = []
        switch r { case .success(let v): self.requests = v; case .failure(let e): others.append(e) }
        switch f { case .success(let v): self.following = v; case .failure(let e): others.append(e) }
        switch pa { case .success(let v): self.partners = v; case .failure(let e): others.append(e) }
        switch i { case .success(let v): self.invites = v; case .failure(let e): others.append(e) }
        hasLoaded = true
        // The feed's retry card covers a feed failure; this line is for the rest.
        errorMessage = others.first.map(Self.loadMessage)
        await loadWeeks()
    }

    private static func attempt<T: Sendable>(_ work: @Sendable () async throws -> T) async -> Result<T, Error> {
        do { return .success(try await work()) } catch { return .failure(error) }
    }

    /// What to say when loading fails: offline stays as is, anything from the
    /// server becomes a calm "try again" instead of a bare error.
    static func loadMessage(_ error: Error) -> String {
        if case .offline = error as? CoreAPIError { return CoreAPIError.offline.message }
        return "Some friend updates didn't load. Pull down to try again."
    }

    /// The next page of the feed, when there is one.
    public func loadMore() async {
        guard let api, let before = nextBefore, !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let page = try await api.feed(before: before)
            let known = Set(feed.map(\.id))
            feed += page.items.filter { !known.contains($0.id) }
            nextBefore = page.nextBefore
        } catch {
            errorMessage = Self.message(error)
        }
    }

    private func loadWeeks() async {
        guard let api else { return }
        var out: [UUID: PersonProfile.Week] = [:]
        await withTaskGroup(of: (UUID, PersonProfile.Week?).self) { group in
            for person in following.prefix(Self.ringLimit) {
                group.addTask { (person.id, try? await api.person(person.id).week) }
            }
            for await (id, week) in group { if let week { out[id] = week } }
        }
        weeks = out
    }

    /// Their photo, fetched once and kept for this session.
    public func loadPhoto(for person: Person) async {
        guard let api, person.photoUpdatedAt != nil, photos[person.id] == nil, !photoRequests.contains(person.id) else { return }
        photoRequests.insert(person.id)
        if let data = try? await api.personPhoto(person.id) { photos[person.id] = data }
    }

    public func profile(_ id: UUID) async -> PersonProfile? {
        guard let api else { return nil }
        do {
            return try await api.person(id)
        } catch {
            errorMessage = Self.message(error)
            return nil
        }
    }

    // MARK: Search

    /// 2 or more characters; a leading @ is fine.
    public static func searchable(_ query: String) -> String? {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let bare = q.hasPrefix("@") ? String(q.dropFirst()) : q
        return bare.count >= 2 ? String(q.prefix(50)) : nil
    }

    public func search(_ query: String) async {
        guard let api, let q = Self.searchable(query) else {
            results = []
            return
        }
        do {
            results = try await api.searchPeople(q)
        } catch is CancellationError {
        } catch {
            errorMessage = Self.message(error)
        }
    }

    public func clearSearch() { results = [] }

    // MARK: Following

    @discardableResult
    public func follow(_ person: Person) async -> Person? {
        await act { api in
            let updated = try await api.follow(person.id)
            self.replace(updated)
            if updated.following == .accepted {
                self.following.removeAll { $0.id == updated.id }
                self.following.append(updated)
                if updated.isPartner, !self.partners.contains(where: { $0.id == updated.id }) { self.partners.append(updated) }
            }
            return updated
        }
    }

    /// Unfollow, or take back a request.
    public func unfollow(_ person: Person) async {
        _ = await act { api in
            try await api.unfollow(person.id)
            var p = person
            p.following = .none
            self.replace(p)
            self.following.removeAll { $0.id == person.id }
            self.partners.removeAll { $0.id == person.id }
            self.feed.removeAll { $0.user.id == person.id }
            self.weeks[person.id] = nil
            return p
        }
    }

    public func answer(request person: Person, accept: Bool) async {
        _ = await act { api in
            try await api.answerFollowRequest(person.id, accept: accept)
            self.requests.removeAll { $0.id == person.id }
            var p = person
            p.followsMe = accept ? .accepted : .none
            self.replace(p)
            return p
        }
    }

    public func removeFollower(_ person: Person) async {
        _ = await act { api in
            try await api.removeFollower(person.id)
            var p = person
            p.followsMe = .none
            self.replace(p)
            self.partners.removeAll { $0.id == person.id }
            return p
        }
    }

    /// Followers or blocked people, for their lists.
    public func followersList() async -> [Person]? {
        guard let api else { return nil }
        return try? await api.followers()
    }

    public func blockedList() async -> [Person]? {
        guard let api else { return nil }
        return try? await api.blocked()
    }

    public func refreshFollowing() async {
        guard let api, let list = try? await api.following() else { return }
        following = list
    }

    public func unblock(_ person: Person) async -> Bool {
        await act { api in try await api.unblock(person.id); return person } != nil
    }

    // MARK: Blocking and reports

    public func block(_ person: Person) async -> Bool {
        let ok = await act { api in try await api.block(person.id); return person } != nil
        if ok {
            feed.removeAll { $0.user.id == person.id }
            requests.removeAll { $0.id == person.id }
            following.removeAll { $0.id == person.id }
            partners.removeAll { $0.id == person.id }
            results.removeAll { $0.id == person.id }
            invites.removeAll { $0.with?.id == person.id }
            weeks[person.id] = nil
        }
        return ok
    }

    public func report(_ person: Person, reason: ReportReason, details: String?) async -> Bool {
        let text = details?.trimmingCharacters(in: .whitespacesAndNewlines)
        return await act { api in
            try await api.report(person.id, reason: reason, details: text?.isEmpty == false ? String(text!.prefix(500)) : nil)
            return person
        } != nil
    }

    // MARK: Reactions and muting

    /// React to a workout with an emoji, or take yours back (nil).
    /// Optimistic: the emoji shows at once and goes back if the call fails.
    public func react(_ item: FeedItem, _ reaction: Reaction?) async {
        guard let api, let i = feed.firstIndex(where: { $0.id == item.id }) else { return }
        let before = feed[i].reactions
        feed[i].reactions = before.setting(reaction)
        do {
            let state = try await api.react(item.id, with: reaction)
            if let j = feed.firstIndex(where: { $0.id == item.id }) { feed[j].reactions = state }
            errorMessage = nil
        } catch {
            if let j = feed.firstIndex(where: { $0.id == item.id }) { feed[j].reactions = before }
            errorMessage = Self.message(error)
        }
    }

    /// Mute or unmute the pushes about someone's finished workouts. Shows
    /// at once and goes back if the call fails.
    public func setMuted(_ person: Person, _ on: Bool) async {
        guard let api else { return }
        var flipped = person
        flipped.muted = on
        replace(flipped)
        do {
            replace(try await api.mute(person.id, on: on))
            errorMessage = nil
        } catch {
            var back = person
            back.muted = !on
            replace(back)
            errorMessage = Self.message(error)
        }
    }

    // MARK: Train together

    public func send(_ invite: NewTrainInvite) async -> Bool {
        guard let api else {
            errorMessage = CoreAPIError.notConfigured.message
            return false
        }
        do {
            invites.append(try await api.sendTrainInvite(invite))
            errorMessage = nil
            return true
        } catch {
            errorMessage = Self.message(error)
            return false
        }
    }

    public func answer(_ invite: TrainInvite, _ answer: InviteAnswer) async {
        guard let api else { return }
        do {
            let updated = try await api.answer(invite: invite.id, answer)
            if let i = invites.firstIndex(where: { $0.id == invite.id }) { invites[i] = updated }
            errorMessage = nil
        } catch {
            errorMessage = Self.message(error)
        }
    }

    public func reset() {
        feed = []
        nextBefore = nil
        requests = []
        following = []
        partners = []
        invites = []
        weeks = [:]
        results = []
        photos = [:]
        photoRequests = []
        errorMessage = nil
        hasLoaded = false
        feedFailed = false
    }

    // MARK: Helpers

    /// The newest state of a person, everywhere they show.
    private func replace(_ person: Person) {
        for i in results.indices where results[i].id == person.id { results[i] = person }
        for i in following.indices where following[i].id == person.id { following[i] = person }
        for i in partners.indices where partners[i].id == person.id { partners[i] = person }
        for i in feed.indices where feed[i].user.id == person.id { feed[i].user = person }
    }

    private func act(_ body: @MainActor (any CoreAPI) async throws -> Person?) async -> Person? {
        guard let api else {
            errorMessage = CoreAPIError.notConfigured.message
            return nil
        }
        do {
            let out = try await body(api)
            errorMessage = nil
            return out
        } catch {
            errorMessage = Self.message(error)
            return nil
        }
    }

    static func message(_ error: Error) -> String {
        (error as? CoreAPIError)?.message ?? error.localizedDescription
    }
}

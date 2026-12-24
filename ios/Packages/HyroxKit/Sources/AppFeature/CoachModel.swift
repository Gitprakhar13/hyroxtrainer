import Foundation
import HyroxCore
import Observation

/// The coach on the phone: the health-sharing consent, the daily summary
/// upload, today's readiness, and the coach's suggestions with Accept and
/// Decline. Every plan change waits for the athlete's tap.
@MainActor
@Observable
public final class CoachModel {
    public private(set) var suggestions: [Suggestion] = []
    /// From the server when it has one, otherwise worked out on the phone.
    public private(set) var localReadiness: Readiness?
    public private(set) var isSharing: Bool
    /// Sharing was turned off here but the server hasn't confirmed yet, so
    /// it still has the uploads. Nothing new is sent; each refresh retries.
    public private(set) var isStopping: Bool
    /// Shared under older terms: paused here until the person agrees to the
    /// new ones or stops, which also deletes what the server has.
    public private(set) var termsChanged = false
    /// The suggestion being accepted or declined.
    public private(set) var working: UUID?
    public var errorMessage: String?
    public var showConsent = false
    /// Suggestions the server says are already decided or expired. Today's
    /// saved copy can still hold one until it reloads, so hide them here.
    private var gone: Set<UUID> = []
    private var account: UUID?
    /// Goes up with each change to sharing on this phone, so an older answer
    /// from the server can't undo it.
    private var sharingChanges = 0

    private let api: (any CoreAPI)?
    private let health: HealthModel
    private let plans: PlanStore
    private let notifications: NotificationModel?
    private let defaults: UserDefaults
    /// How long to wait for the coach to read a new upload before
    /// refreshing Today (its readiness and any suggestion).
    var uploadWait: Duration = .seconds(15)
    var uploadPoll: Duration = .seconds(1)
    private static let notificationsOfferedKey = "coachNotificationsOffered"
    private static let sharingKey = "coachSharing"
    private static let sharingVersionKey = "coachSharingTermsVersion"
    private static let lastUploadKey = "coachLastUpload"
    /// The account whose sharing still has to be stopped on the server.
    private static let stoppingKey = "coachStopPending"

    public init(api: (any CoreAPI)?, health: HealthModel, plans: PlanStore, notifications: NotificationModel? = nil,
                defaults: UserDefaults = .standard) {
        self.api = api
        self.health = health
        self.plans = plans
        self.notifications = notifications
        self.defaults = defaults
        // Agreed to an older version of the terms: ask again before sharing.
        isSharing = defaults.bool(forKey: Self.sharingKey)
            && defaults.string(forKey: Self.sharingVersionKey) == CoachTerms.version
        isStopping = defaults.string(forKey: Self.stoppingKey) == ""
    }

    /// Sharing belongs to the account, not the phone. Signing out or
    /// switching forgets it here; the next refresh asks the server.
    func accountChanged(to id: UUID?) {
        if id == nil || (account != nil && account != id) {
            setSharing(false)
            termsChanged = false
            suggestions = []
            localReadiness = nil
            gone = []
        }
        account = id
        isStopping = id != nil && defaults.string(forKey: Self.stoppingKey) == accountKey
    }

    private var accountKey: String { account?.apiString ?? "" }

    private func setSharing(_ on: Bool) {
        sharingChanges += 1
        isSharing = on
        defaults.set(on, forKey: Self.sharingKey)
        if on {
            defaults.set(CoachTerms.version, forKey: Self.sharingVersionKey)
        } else {
            defaults.removeObject(forKey: Self.lastUploadKey)
        }
    }

    private func clearStopping() {
        isStopping = false
        defaults.removeObject(forKey: Self.stoppingKey)
    }

    /// Today's readiness: the server's, or the phone's estimate.
    public var readiness: Readiness? { plans.today?.readiness ?? localReadiness }

    /// Pending suggestions, the newest first, including the one on Today.
    public var pending: [Suggestion] {
        let now = Date()
        var all = suggestions.filter { $0.status == .pending }
        if let s = plans.today?.suggestion, s.status == .pending, !suggestions.contains(where: { $0.id == s.id }) {
            all.insert(s, at: 0)
        }
        let planId = plans.activePlan?.id
        return all
            .filter { !gone.contains($0.id) }
            .filter { $0.expiresAt.map { $0 > now } ?? true }
            .filter { s in s.planId == nil || planId == nil || s.planId == planId }
            .sorted { $0.createdAt > $1.createdAt }
    }

    /// Offer sharing once Health is connected and there's a plan to coach.
    public var canOffer: Bool { !isSharing && !isStopping && health.isConnected && plans.hasOwnPlan && api != nil }

    // MARK: Consent

    /// The athlete agreed to the health data terms.
    public func agree() async {
        guard let api else { return }
        do {
            try await api.grantConsent(CoachTerms.scope, policyVersion: CoachTerms.version)
            clearStopping()
            termsChanged = false
            setSharing(true)
            showConsent = false
            await health.requestCoachAccess()
            // The coach's suggestions and "great work" notes come as notifications.
            defaults.set(true, forKey: Self.notificationsOfferedKey)
            await notifications?.requestPermission()
            await upload(force: true)
        } catch {
            errorMessage = (error as? CoreAPIError)?.message ?? error.localizedDescription
        }
    }

    /// Stop sharing: uploads stop at once, and the server deletes what it
    /// has. If it can't be reached, that is retried until it confirms.
    public func stopSharing() async {
        setSharing(false)
        termsChanged = false
        isStopping = true
        defaults.set(accountKey, forKey: Self.stoppingKey)
        await finishStopping()
    }

    func finishStopping() async {
        guard isStopping, let api else { return }
        let change = sharingChanges
        do {
            try await api.revokeConsent(CoachTerms.scope)
            if change == sharingChanges { clearStopping() }
        } catch {
            // Offline: the next refresh tries again.
        }
    }

    /// The server knows whether this account shares: a new phone, or one
    /// that signed out and in again, shows what is really happening.
    private func syncSharing() async {
        guard let api, !isStopping else { return }
        let change = sharingChanges
        guard let consents = try? await api.activeConsents(), change == sharingChanges else { return }
        let version = consents.first { $0.scope == CoachTerms.scope }?.policyVersion
        let agreed = version == CoachTerms.version
        termsChanged = version != nil && !agreed
        if agreed != isSharing { setSharing(agreed) }
    }

    // MARK: Refresh

    /// On launch and each return to the app: upload the summary at most
    /// once a day, then fetch suggestions.
    public func refresh(today: LocalDay = .today) async {
        let days = await health.dailyMetrics(days: 35, today: today)
        localReadiness = FitnessMath.readiness(days, today: today)
        await finishStopping()
        await syncSharing()
        if isSharing {
            // Sharing from before notifications existed: offer them once.
            if !defaults.bool(forKey: Self.notificationsOfferedKey) {
                defaults.set(true, forKey: Self.notificationsOfferedKey)
                await notifications?.requestPermission()
            }
            await upload(days: days, today: today)
        }
        await loadSuggestions()
    }

    func upload(force: Bool = false, today: LocalDay = .today) async {
        await upload(days: await health.dailyMetrics(days: 60, today: today), today: today, force: force)
    }

    private func upload(days: [DailyMetrics], today: LocalDay, force: Bool = false) async {
        guard let api, isSharing else { return }
        let last = defaults.string(forKey: Self.lastUploadKey).flatMap(LocalDay.init(iso:))
        if !force, last == today { return }
        // First upload sends up to 60 days; after that, the days since the last one plus two for late Watch syncs.
        let from = last.map { $0.adding(days: -2) } ?? today.adding(days: -59)
        let batch = days.filter { $0.date >= from && $0.date <= today }
        guard !batch.isEmpty else { return }
        do {
            let stored = try await api.uploadDailyMetrics(Array(batch.suffix(60)))
            defaults.set(today.iso, forKey: Self.lastUploadKey)
            if let job = stored.jobId { await waitForCoach(job) }
        } catch CoreAPIError.server(let status, let code, _) where status == 403 && code == "consent_required" {
            // The server lost the consent (revoked on another phone): ask again.
            setSharing(false)
        } catch {
            // Offline, or a server without the coach yet: try next time.
        }
    }

    /// The server works out readiness and today's suggestion from the
    /// upload in a few seconds: wait for it, then refresh Today so the card
    /// shows the coach's view instead of the phone's estimate.
    private func waitForCoach(_ jobId: UUID) async {
        guard let api else { return }
        let clock = ContinuousClock()
        let deadline = clock.now + uploadWait
        while clock.now < deadline {
            guard let job = try? await api.job(jobId) else { return }
            if job.isFinished {
                await plans.refresh()
                return
            }
            try? await Task.sleep(for: uploadPoll)
        }
    }

    private func loadSuggestions() async {
        guard let api, plans.hasOwnPlan else { suggestions = []; return }
        if let list = try? await api.suggestions() { suggestions = list }
    }

    // MARK: Decisions

    /// Accept: the server applies the change, then the plan reloads.
    public func accept(_ suggestion: Suggestion, pollEvery: Duration = .seconds(1), timeout: Duration = .seconds(60)) async {
        guard let api, working == nil else { return }
        working = suggestion.id
        errorMessage = nil
        defer { working = nil }
        do {
            let accepted = try await api.accept(suggestion: suggestion.id, idempotencyKey: "accept-\(suggestion.id.apiString)")
            replace(accepted.suggestion)
            let clock = ContinuousClock()
            let deadline = clock.now + timeout
            while clock.now < deadline {
                let job = try await api.job(accepted.jobId)
                if job.isFinished {
                    if !job.succeeded { errorMessage = "Your coach couldn't apply that change. Your plan is unchanged." }
                    break
                }
                try await Task.sleep(for: pollEvery)
            }
            await plans.refresh()
            await loadSuggestions()
        } catch CoreAPIError.server(let status, _, _) where status == 409 {
            await dropStale(suggestion)
        } catch {
            errorMessage = (error as? CoreAPIError)?.message ?? error.localizedDescription
        }
    }

    /// Dismiss (swipe right): the card goes at once, the server catches up.
    /// If the server can't be reached the card comes back with the error.
    public func decline(_ suggestion: Suggestion, reason: String? = nil) async {
        guard let api, working == nil else { return }
        working = suggestion.id
        errorMessage = nil
        gone.insert(suggestion.id)
        defer { working = nil }
        do {
            replace(try await api.decline(suggestion: suggestion.id, reason: reason))
            await plans.refresh()
        } catch CoreAPIError.server(let status, _, _) where status == 409 {
            await dropStale(suggestion)
        } catch {
            gone.remove(suggestion.id)
            errorMessage = (error as? CoreAPIError)?.message ?? error.localizedDescription
        }
    }

    /// Already decided (on another phone) or expired: take the card away
    /// quietly and reload Today so its saved copy goes too.
    private func dropStale(_ suggestion: Suggestion) async {
        gone.insert(suggestion.id)
        await loadSuggestions()
        await plans.refresh()
    }

    private func replace(_ s: Suggestion) {
        if let i = suggestions.firstIndex(where: { $0.id == s.id }) { suggestions[i] = s } else { suggestions.append(s) }
    }
}

extension UUID {
    var apiString: String { uuidString.lowercased() }
}

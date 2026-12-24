import Foundation
import HyroxCore
import Observation

/// Whether the person lets Google Gemini write and review their plan. The
/// server checks the same consent before every use, so without a yes nothing
/// is sent and the rules build the plan.
@MainActor
@Observable
public final class AIConsentModel {
    /// The person's answer to the current terms, or nil when not asked yet.
    public private(set) var isAllowed: Bool?
    /// Turned off here but not confirmed by the server yet; each refresh
    /// tries again.
    public private(set) var isTurningOff = false
    public private(set) var isWorking = false
    public var errorMessage: String?
    /// The agreement as a sheet: once for people who already have a plan,
    /// and when turning AI on in Profile. New people see it at sign-up.
    public var showQuestion = false

    private let api: (any CoreAPI)?
    private let defaults: UserDefaults
    private var account: UUID?
    /// The server has answered, so a missing answer really is one.
    private var checked = false
    /// Goes up with each answer on this phone, so an older reply from the
    /// server can't undo it.
    private var changes = 0
    private var asked = false
    /// "<terms version>:yes" or ":no".
    private static let answerKey = "aiAnswer"
    /// The account whose AI still has to be turned off on the server.
    private static let turningOffKey = "aiTurnOffPending"

    public init(api: (any CoreAPI)?, defaults: UserDefaults = .standard) {
        self.api = api
        self.defaults = defaults
        switch defaults.string(forKey: Self.answerKey) {
        case "\(AITerms.version):yes": isAllowed = true
        case "\(AITerms.version):no": isAllowed = false
        default: isAllowed = nil
        }
    }

    /// The answer belongs to the account, not the phone.
    func accountChanged(to id: UUID?) {
        if id == nil || (account != nil && account != id) {
            set(nil)
            checked = false
            asked = false
            showQuestion = false
            errorMessage = nil
        }
        account = id
        isTurningOff = id != nil && defaults.string(forKey: Self.turningOffKey) == id?.apiString
    }

    /// Yes: recorded on the server first. Returns false (with errorMessage
    /// set) when it can't be, and then nothing is sent to the AI.
    @discardableResult
    public func allow() async -> Bool {
        guard let api else { return false }
        isWorking = true
        errorMessage = nil
        defer { isWorking = false }
        do {
            try await api.grantConsent(AITerms.scope, policyVersion: AITerms.version)
            clearTurningOff()
            set(true)
            return true
        } catch {
            errorMessage = (error as? CoreAPIError)?.message ?? error.localizedDescription
            return false
        }
    }

    /// No, or turned off later.
    public func decline() async {
        errorMessage = nil
        set(false)
        if let account {
            isTurningOff = true
            defaults.set(account.apiString, forKey: Self.turningOffKey)
        }
        await finishTurningOff()
    }

    func finishTurningOff() async {
        guard isTurningOff, let api else { return }
        let change = changes
        do {
            try await api.revokeConsent(AITerms.scope)
            if change == changes { clearTurningOff() }
        } catch {
            // Offline: the next refresh tries again.
        }
    }

    /// Match the server: a new phone, or another one that changed the answer.
    public func refresh() async {
        guard let api, account != nil else { return }
        await finishTurningOff()
        guard !isTurningOff else { return }
        let change = changes
        guard let consents = try? await api.activeConsents(), change == changes else { return }
        checked = true
        let version = consents.first { $0.scope == AITerms.scope }?.policyVersion
        if version == AITerms.version {
            if isAllowed != true { set(true) }
        } else if version != nil {
            set(nil) // Agreed to older terms: ask again.
        } else if isAllowed == true {
            set(false) // Turned off on another phone.
        }
    }

    /// Ask someone who already has a plan, at most once per launch.
    func askIfNeeded(hasPlan: Bool) {
        guard hasPlan, checked, isAllowed == nil, !asked else { return }
        asked = true
        showQuestion = true
    }

    private func set(_ answer: Bool?) {
        changes += 1
        isAllowed = answer
        if let answer {
            defaults.set("\(AITerms.version):\(answer ? "yes" : "no")", forKey: Self.answerKey)
        } else {
            defaults.removeObject(forKey: Self.answerKey)
        }
    }

    private func clearTurningOff() {
        isTurningOff = false
        defaults.removeObject(forKey: Self.turningOffKey)
    }
}

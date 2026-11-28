import Foundation
import SwiftData

/// The account as last seen, so the app opens offline straight into the
/// right state. Plans, sessions and logs join this store in build step 2.
@Model
public final class CachedAccount {
    @Attribute(.unique) public var userID: UUID
    public var isGuest: Bool
    public var email: String?
    public var updatedAt: Date

    public init(userID: UUID, isGuest: Bool, email: String?, updatedAt: Date = .now) {
        self.userID = userID
        self.isGuest = isGuest
        self.email = email
        self.updatedAt = updatedAt
    }
}

/// Offline-first local store (SwiftData). Every screen will read from here,
/// and a sync engine moves changes to and from the API.
@MainActor
public final class LocalStore {
    public let container: ModelContainer

    public init(inMemory: Bool = false) {
        let schema = Schema([CachedAccount.self])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: inMemory)
        do {
            container = try ModelContainer(for: schema, configurations: [config])
        } catch {
            // A store that cannot open (for example after a bad migration)
            // must not brick the app: fall back to memory and resync.
            container = try! ModelContainer(
                for: schema,
                configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)]
            )
        }
    }

    public var cachedAccount: CachedAccount? {
        try? container.mainContext.fetch(FetchDescriptor<CachedAccount>()).first
    }

    public func saveAccount(userID: UUID, isGuest: Bool, email: String?) {
        let context = container.mainContext
        let existing = (try? context.fetch(FetchDescriptor<CachedAccount>())) ?? []
        for account in existing where account.userID != userID {
            context.delete(account)
        }
        if let account = existing.first(where: { $0.userID == userID }) {
            account.isGuest = isGuest
            account.email = email
            account.updatedAt = .now
        } else {
            context.insert(CachedAccount(userID: userID, isGuest: isGuest, email: email))
        }
        try? context.save()
    }

    public func clearAccount() {
        let context = container.mainContext
        try? context.delete(model: CachedAccount.self)
        try? context.save()
    }
}

import Foundation

/// Only the save stores use an account suite. The original bundle domain remains the guest save.
enum AccountSaveStorage {
    static private(set) var account: UUID?
    static private(set) var defaults = UserDefaults.standard

    static func suite(for account: UUID) -> UserDefaults? {
        let bundle = Bundle.main.bundleIdentifier ?? "local.kanshan.pet"
        return UserDefaults(suiteName: bundle + ".account." + account.uuidString.lowercased())
    }

    static func select(_ account: UUID?, defaults: UserDefaults = .standard) {
        self.account = account
        self.defaults = defaults
    }

    static let economyKey = "kanshan.economy.v1"
    static let collectionKey = "kanshan.collection.v1"
    static let focusKey = "focus.ledger.v2"
    static let layoutKey = "kanshan.room.placements.v1"
    static let pinsKey = "co-study.pinned-friends"
}

struct AccountSaveSnapshot: Codable, Equatable {
    let version: Int
    let economy: Data
    let collection: Data
    let focus: Data?
    let layout: Data?
    let theme: String?
    let pinnedFriends: [String]?

    init?(defaults: UserDefaults, legacyPins: [String]? = nil) {
        self.init(valueForKey: defaults.object(forKey:), legacyPins: legacyPins)
    }

    init?(values: [String: Any], legacyPins: [String]? = nil) {
        self.init(valueForKey: { values[$0] }, legacyPins: legacyPins)
    }

    private init?(valueForKey: (String) -> Any?, legacyPins: [String]?) {
        guard let economy = valueForKey(AccountSaveStorage.economyKey) as? Data,
              let collection = valueForKey(AccountSaveStorage.collectionKey) as? Data else { return nil }
        version = 1
        self.economy = economy
        self.collection = collection
        focus = valueForKey(AccountSaveStorage.focusKey) as? Data
        layout = valueForKey(AccountSaveStorage.layoutKey) as? Data
        theme = valueForKey("theme") as? String
        pinnedFriends = (valueForKey(AccountSaveStorage.pinsKey) as? [String]) ?? legacyPins
    }

    func install(in defaults: UserDefaults) {
        defaults.set(economy, forKey: AccountSaveStorage.economyKey)
        defaults.set(collection, forKey: AccountSaveStorage.collectionKey)
        defaults.set(focus, forKey: AccountSaveStorage.focusKey)
        defaults.set(layout, forKey: AccountSaveStorage.layoutKey)
        defaults.set(theme, forKey: "theme")
        defaults.set(pinnedFriends, forKey: AccountSaveStorage.pinsKey)
        defaults.synchronize()
    }
}

struct AccountSaveError: LocalizedError {
    let code: String
    var errorDescription: String? {
        switch code {
        case "SAVE_IN_USE": return "同一知乎账号正在另一台 Mac 上使用。请在那台 Mac 退出后重试。"
        case "SAVE_CONFLICT": return "另一台 Mac 保存了更新的进度，本机有未同步的改动。两份进度均已保留。"
        case "SAVE_LEASE_EXPIRED": return "暂时无法同步账号进度，请恢复网络后重试。"
        default: return "暂时无法读取或保存账号进度。请稍后重试。"
        }
    }
}

@MainActor
final class AccountCloudSave {
    struct LegacySource {
        let id: String
        let label: String
        let snapshot: AccountSaveSnapshot
    }

    struct Reply: Decodable {
        let revision: Int
        let snapshot: AccountSaveSnapshot?
    }

    private struct Pending: Codable {
        let id: UUID
        let snapshot: AccountSaveSnapshot
    }

    private struct Journal: Codable {
        var revision = 0
        var baseline: AccountSaveSnapshot?
        var pending: Pending?
    }

    typealias Exchange = (String, UUID, Int?, UUID?, AccountSaveSnapshot?) async throws -> Reply
    private let exchange: Exchange
    private let signedInAccount: () -> String
    private let suiteForAccount: (UUID) -> UserDefaults?
    private let isValid: (AccountSaveSnapshot) -> Bool
    private let standard: UserDefaults
    private let journalKey = "account-save-journal.v1"
    private let claimKey = "account-save-legacy-owner.v1"
    private let clock = ContinuousClock()
    private var nextRenewal: ContinuousClock.Instant?
    private var safeUntil: ContinuousClock.Instant?
    private var usable = false
    private var hasConflict = false
    private var worker: Task<Void, Never>?
    private var flight: Task<Void, Error>?
    private var defaults: UserDefaults?
    private var account: UUID?
    private var journal = Journal()
    var onAvailability: ((Bool) -> Void)?

    init(standard: UserDefaults = .standard, suiteForAccount: @escaping (UUID) -> UserDefaults? = AccountSaveStorage.suite,
         signedInAccount: @escaping () -> String, isValid: @escaping (AccountSaveSnapshot) -> Bool = { $0.version == 1 },
         exchange: @escaping Exchange) {
        self.standard = standard
        self.suiteForAccount = suiteForAccount
        self.signedInAccount = signedInAccount
        self.isValid = isValid
        self.exchange = exchange
    }

    private lazy var device: UUID = {
        let key = "account-save-device.v1"
        if let raw = standard.string(forKey: key), let existing = UUID(uuidString: raw) { return existing }
        let id = UUID()
        standard.set(id.uuidString, forKey: key)
        standard.synchronize()
        return id
    }()

    var canWrite: Bool { usable && safeUntil.map { clock.now < $0 } == true }

    func open(account id: UUID, hasTrialSave: Bool, chooseLegacy: ([LegacySource]) -> LegacySource?,
              useCloudAfterConflict: () -> Bool, initialize: () -> Void) async throws {
        if account == id, canWrite { return }
        guard account == nil, let suite = suiteForAccount(id) else { throw AccountSaveError(code: "SAVE_CONFLICT") }
        let requested = clock.now
        let remote = try await exchange("acquire", device, nil, nil, nil)
        do {
            guard remote.revision >= 0,
                  remote.snapshot.map(isValid) ?? (remote.revision == 0) else {
                throw AccountSaveError(code: "INVALID_INPUT")
            }
            try Task.checkCancellation()
            guard UUID(uuidString: signedInAccount()) == id else { throw CancellationError() }
            account = id
            defaults = suite
            if let data = suite.data(forKey: journalKey) {
                journal = try JSONDecoder().decode(Journal.self, from: data)
            }
            let local = AccountSaveSnapshot(defaults: suite)
            if remote.revision != journal.revision || (local.map { !isValid($0) } ?? false) {
                if let pending = journal.pending, remote.revision == journal.revision + 1, pending.snapshot == remote.snapshot {
                    journal.revision = remote.revision
                    journal.baseline = pending.snapshot
                    journal.pending = nil
                } else {
                    guard let snapshot = remote.snapshot, snapshot.version == 1 else { throw AccountSaveError(code: "SAVE_CONFLICT") }
                    let hasLocalChanges = local != nil && (local != journal.baseline || journal.pending != nil)
                    if hasLocalChanges {
                        guard useCloudAfterConflict(), let local else { throw AccountSaveError(code: "SAVE_CONFLICT") }
                        let backup = try JSONEncoder().encode(local)
                        suite.set(backup, forKey: "account-save-preserved." + UUID().uuidString)
                        guard suite.synchronize() else { throw AccountSaveError(code: "LOCAL_SAVE_FAILED") }
                    }
                    snapshot.install(in: suite)
                    journal = Journal(revision: remote.revision, baseline: snapshot)
                }
            } else if remote.revision == 0, local == nil {
                let pins = standard.stringArray(forKey: "co-study.v07.pinned-friends." + signedInAccount())
                let selected: LegacySource?
                let owner = standard.string(forKey: claimKey)
                if owner == nil || owner == id.uuidString {
                    let candidates = legacySources(hasTrialSave: hasTrialSave, pins: pins)
                    if owner == id.uuidString {
                        let claimedSource = standard.string(forKey: claimKey + ".source") ?? "v07-trial"
                        selected = candidates.first { $0.id == claimedSource }
                    } else {
                        selected = candidates.isEmpty ? nil : chooseLegacy(candidates)
                    }
                } else {
                    selected = nil
                }
                if let selected {
                    standard.set(id.uuidString, forKey: claimKey)
                    standard.set(selected.id, forKey: claimKey + ".source")
                    standard.synchronize()
                    selected.snapshot.install(in: suite)
                } else if let pins {
                    suite.set(pins, forKey: AccountSaveStorage.pinsKey)
                }
            }
            try persistJournal()
            AccountSaveStorage.select(id, defaults: suite)
            initialize()
            refreshLease(from: requested)
            setUsable(true, notify: false)
            try await flush()
            try Task.checkCancellation()
            worker?.cancel()
            worker = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(2))
                    guard !Task.isCancelled, let self else { return }
                    if !self.canWrite { self.setUsable(false) }
                    try? await self.flush()
                    if self.hasConflict { return }
                }
            }
        } catch {
            if UUID(uuidString: signedInAccount()) == id { _ = try? await exchange("release", device, nil, nil, nil) }
            reset()
            throw error
        }
    }

    private func legacySources(hasTrialSave: Bool, pins: [String]?) -> [LegacySource] {
        var sources: [LegacySource] = []
        if Bundle.main.bundleIdentifier == "local.kanshan.pet.v07.trial",
           let values = standard.persistentDomain(forName: "local.kanshan.pet"),
           let snapshot = AccountSaveSnapshot(values: values, legacyPins: pins), isValid(snapshot) {
            sources.append(LegacySource(id: "v06", label: "导入 V0.6 正式版进度", snapshot: snapshot))
        }
        if hasTrialSave, let snapshot = AccountSaveSnapshot(defaults: standard, legacyPins: pins), isValid(snapshot) {
            sources.append(LegacySource(id: "v07-trial", label: "导入本地体验版进度", snapshot: snapshot))
        }
        return sources
    }

    func flush() async throws {
        guard let account, let defaults else { return }
        guard !hasConflict else { throw AccountSaveError(code: "SAVE_CONFLICT") }
        if let flight { return try await flight.value }
        let task = Task {
            guard UUID(uuidString: signedInAccount()) == account else { throw CancellationError() }
            if nextRenewal.map({ clock.now >= $0 }) != false || !canWrite {
                let requested = clock.now
                let remote = try await exchange("acquire", device, nil, nil, nil)
                try Task.checkCancellation()
                if remote.revision != journal.revision {
                    guard let pending = journal.pending, remote.revision == journal.revision + 1,
                          pending.snapshot == remote.snapshot else { throw AccountSaveError(code: "SAVE_CONFLICT") }
                    acknowledge(pending, revision: remote.revision)
                    try persistJournal()
                }
                refreshLease(from: requested)
            }
            // Flush the queued write first, then any changes made while it was in flight.
            while let current = AccountSaveSnapshot(defaults: defaults), journal.pending != nil || current != journal.baseline {
                let pending = journal.pending ?? Pending(id: UUID(), snapshot: current)
                guard isValid(pending.snapshot) else { throw AccountSaveError(code: "INVALID_INPUT") }
                journal.pending = pending
                try persistJournal()
                let requested = clock.now
                let reply = try await exchange("write", device, journal.revision, pending.id, pending.snapshot)
                try Task.checkCancellation()
                guard reply.revision == journal.revision + 1 else { throw AccountSaveError(code: "SAVE_CONFLICT") }
                acknowledge(pending, revision: reply.revision)
                refreshLease(from: requested)
                try persistJournal()
            }
            setUsable(true)
        }
        flight = task
        defer { flight = nil }
        do { try await task.value }
        catch {
            // Read the server again before retrying a write whose response might have been lost.
            nextRenewal = nil
            if let saveError = error as? AccountSaveError {
                if saveError.code == "SAVE_CONFLICT" {
                    hasConflict = true
                    _ = try? await exchange("release", device, nil, nil, nil)
                }
                if ["SAVE_CONFLICT", "SAVE_IN_USE", "SAVE_LEASE_EXPIRED", "UNAUTHENTICATED", "INVALID_INPUT"].contains(saveError.code) {
                    setUsable(false)
                }
            }
            throw error
        }
    }

    func close(keepPending: Bool = false) async throws {
        guard let account else { return }
        if keepPending {
            if let flight { _ = try? await flight.value }
            try persistJournal()
        } else {
            try await flush()
        }
        worker?.cancel()
        worker = nil
        if UUID(uuidString: signedInAccount()) == account {
            _ = try? await exchange("release", device, nil, nil, nil)
        }
        reset()
    }

    func reset() {
        worker?.cancel()
        worker = nil
        flight?.cancel()
        safeUntil = nil
        hasConflict = false
        nextRenewal = nil
        setUsable(false, notify: false)
        defaults = nil
        account = nil
        journal = Journal()
        AccountSaveStorage.select(nil)
    }

    private func setUsable(_ value: Bool, notify: Bool = true) {
        guard usable != value else { return }
        usable = value
        if notify { onAvailability?(value) }
    }

    private func acknowledge(_ pending: Pending, revision: Int) {
        journal = Journal(revision: revision, baseline: pending.snapshot)
    }

    private func persistJournal() throws {
        defaults?.set(try JSONEncoder().encode(journal), forKey: journalKey)
        defaults?.synchronize()
    }

    private func refreshLease(from start: ContinuousClock.Instant) {
        nextRenewal = start.advanced(by: .seconds(25))
        safeUntil = start.advanced(by: .seconds(65))
    }
}

import CloudKit
import CoreData
import Foundation
import Network
import os

/// Turns CloudKit's technical signals into one plain statement: backed up, or not.
///
/// Apple provides no "everything has been uploaded" signal for NSPersistentCloudKitContainer,
/// only the result of each individual export. So this compares two times: when something was
/// last saved on this device, and when the last successful upload started. If that upload
/// started after the save, the data is backed up. Both times survive app restarts.
@MainActor
final class SyncMonitor: ObservableObject {
    enum Problem: Equatable {
        case signedOut
        case restricted
        case accountUnavailable
        case storageFull
        case offline
        case failing
    }

    enum Status: Equatable {
        case checking
        case backedUp
        /// Saved on this device, upload under way or about to start.
        case backingUp
        case notBackedUp(Problem)
    }

    @Published private(set) var status: Status = .checking
    /// True once iCloud has finished its first download on this device (or cannot run at all).
    @Published private(set) var initialDownloadFinished = false
    @Published private(set) var accountStatus: CKAccountStatus = .couldNotDetermine

    private let containerIdentifier: String
    private let defaults: UserDefaults
    private let pathMonitor = NWPathMonitor()
    private var observers: [NSObjectProtocol] = []
    private var isOnline = true
    private var exportInProgress = false
    private var lastExportProblem: Problem?
    private var graceTimer: Task<Void, Never>?

    private static let lastLocalChangeKey = "sync.lastLocalChange"
    private static let lastExportKey = "sync.lastSuccessfulExport"
    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "George", category: "sync")

    /// How long "Backing up…" may show before it becomes "Not backed up".
    private let grace: Duration = .seconds(90)

    init(containerIdentifier: String, defaults: UserDefaults = .standard) {
        self.containerIdentifier = containerIdentifier
        self.defaults = defaults
    }

    #if DEBUG
    /// Screenshot mode only (see ScreenshotSample): no iCloud runs, so show the everyday state.
    func showBackedUpForScreenshots() {
        status = .backedUp
        initialDownloadFinished = true
    }
    #endif

    func start() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: NSPersistentCloudKitContainer.eventChangedNotification, object: nil, queue: .main
        ) { [weak self] notification in
            guard let event = notification.userInfo?[NSPersistentCloudKitContainer.eventNotificationUserInfoKey]
                    as? NSPersistentCloudKitContainer.Event else { return }
            let type = event.type
            let started = event.startDate
            let finished = event.endDate
            let succeeded = event.succeeded
            let error = event.error
            MainActor.assumeIsolated {
                self?.handle(type: type, started: started, finished: finished, succeeded: succeeded, error: error)
            }
        })
        observers.append(center.addObserver(forName: .CKAccountChanged, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.refreshAccount() }
        })
        pathMonitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            Task { @MainActor in
                self?.isOnline = online
                self?.recompute()
            }
        }
        pathMonitor.start(queue: DispatchQueue(label: "george.network-path"))
        Task { await refreshAccount() }
    }

    deinit {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        pathMonitor.cancel()
    }

    /// Call when the app comes to the front.
    func refreshAccount() async {
        do {
            accountStatus = try await CKContainer(identifier: containerIdentifier).accountStatus()
        } catch {
            accountStatus = .couldNotDetermine
        }
        if accountStatus != .available { initialDownloadFinished = true }
        recompute()
    }

    /// Called by the store after every local save.
    func noteLocalChange(at date: Date = Date()) {
        defaults.set(date.timeIntervalSince1970, forKey: Self.lastLocalChangeKey)
        recompute()
        graceTimer?.cancel()
        graceTimer = Task { [weak self, grace] in
            try? await Task.sleep(for: grace)
            guard !Task.isCancelled else { return }
            self?.recompute()
        }
    }

    /// Internal, not private, so tests can feed it events.
    func handle(type: NSPersistentCloudKitContainer.EventType, started: Date, finished: Date?, succeeded: Bool, error: Error?) {
        // Event kinds and outcomes only. Never log record contents.
        switch type {
        case .setup:
            if finished != nil, !succeeded, let problem = Self.problem(from: error) { lastExportProblem = problem }
        case .import:
            if finished != nil { initialDownloadFinished = true }
        case .export:
            if let finished {
                exportInProgress = false
                if succeeded {
                    lastExportProblem = nil
                    // An upload carries only what was saved before it STARTED. Something saved while it
                    // was running goes in a follow-up upload, so it must not count as backed up yet.
                    defaults.set(started.timeIntervalSince1970, forKey: Self.lastExportKey)
                } else {
                    lastExportProblem = Self.problem(from: error) ?? .failing
                    Self.log.error("An iCloud upload did not finish.")
                }
            } else {
                exportInProgress = true
            }
        @unknown default:
            break
        }
        recompute()
    }

    private func recompute() {
        status = Self.evaluate(
            account: accountStatus,
            isOnline: isOnline,
            exportInProgress: exportInProgress,
            lastExportProblem: lastExportProblem,
            lastLocalChange: date(forKey: Self.lastLocalChangeKey),
            lastSuccessfulExport: date(forKey: Self.lastExportKey),
            now: Date(),
            grace: 90
        )
    }

    /// Pure decision, separated out so it can be unit tested. `nonisolated`:
    /// it reads only its arguments, so callers needn't be on the main actor.
    nonisolated static func evaluate(
        account: CKAccountStatus,
        isOnline: Bool,
        exportInProgress: Bool,
        lastExportProblem: Problem?,
        lastLocalChange: Date?,
        lastSuccessfulExport: Date?,
        now: Date,
        grace: TimeInterval
    ) -> Status {
        switch account {
        case .available:
            break
        case .noAccount:
            return .notBackedUp(.signedOut)
        case .restricted:
            return .notBackedUp(.restricted)
        case .temporarilyUnavailable:
            return .notBackedUp(.accountUnavailable)
        case .couldNotDetermine:
            return isOnline ? .checking : .notBackedUp(.offline)
        @unknown default:
            return .notBackedUp(.accountUnavailable)
        }

        if lastExportProblem == .storageFull { return .notBackedUp(.storageFull) }

        guard let lastLocalChange else {
            // Nothing has ever been saved on this device, so there is nothing waiting to upload.
            return .backedUp
        }
        if let lastSuccessfulExport, lastSuccessfulExport >= lastLocalChange {
            return .backedUp
        }
        // Something is waiting to upload.
        if !isOnline { return .notBackedUp(.offline) }
        if let lastExportProblem, !exportInProgress { return .notBackedUp(lastExportProblem) }
        if now.timeIntervalSince(lastLocalChange) < grace || exportInProgress { return .backingUp }
        return .notBackedUp(.failing)
    }

    /// Pure, like `evaluate`, so `nonisolated` too.
    nonisolated static func problem(from error: Error?) -> Problem? {
        guard let error else { return nil }
        let nsError = error as NSError
        guard nsError.domain == CKErrorDomain, let code = CKError.Code(rawValue: nsError.code) else { return .failing }
        switch code {
        case .quotaExceeded:
            return .storageFull
        case .notAuthenticated:
            return .signedOut
        case .networkUnavailable, .networkFailure:
            return .offline
        case .accountTemporarilyUnavailable:
            return .accountUnavailable
        case .partialFailure:
            // "Storage full" is often wrapped inside a partial failure, one error per record.
            let inner = (nsError.userInfo[CKPartialErrorsByItemIDKey] as? [AnyHashable: Error]) ?? [:]
            let problems = inner.values.compactMap { problem(from: $0) }
            if problems.contains(.storageFull) { return .storageFull }
            return problems.first ?? .failing
        default:
            return .failing
        }
    }

    private func date(forKey key: String) -> Date? {
        let value = defaults.double(forKey: key)
        return value > 0 ? Date(timeIntervalSince1970: value) : nil
    }
}

// MARK: - Plain words

extension SyncMonitor.Status {
    var headline: String {
        switch self {
        case .checking: return "Checking iCloud…"
        case .backedUp: return "Backed up"
        case .backingUp: return "Backing up…"
        case .notBackedUp: return "Not backed up - check iCloud"
        }
    }

    var isWarning: Bool {
        if case .notBackedUp = self { return true }
        return false
    }

    var explanation: String {
        switch self {
        case .checking:
            return "George is checking that iCloud is working."
        case .backedUp:
            return "Every reading on this device has been saved to your iCloud. If this device is lost or replaced, your readings will come back when you sign in to iCloud and install George."
        case .backingUp:
            return "Your latest reading is saved on this device and is being copied to your iCloud now."
        case .notBackedUp(let problem):
            switch problem {
            case .signedOut:
                return "This device is not signed in to iCloud. Your readings are saved on this device only and are not backed up yet. To fix this, open the Settings app, tap \"Sign in\" at the top, and sign in with your Apple Account."
            case .restricted:
                return "iCloud is restricted on this device, so George cannot back up. Your readings are saved on this device only. Check Screen Time or device management settings."
            case .accountUnavailable:
                return "iCloud needs your attention. Your readings are saved on this device only for now. Open the Settings app and look for a message under your name at the top."
            case .storageFull:
                return "Your iCloud storage is full, so new readings cannot be backed up. They are saved on this device only. To fix this, open the Settings app, tap your name, tap iCloud, and free up space or get more storage."
            case .offline:
                return "There is no internet connection right now. Your readings are saved on this device and will back up by themselves when the internet is back."
            case .failing:
                return "George has not been able to reach iCloud for a while. Your readings are saved on this device. Check that the internet is working and that iCloud Drive is turned on in the Settings app under your name."
            }
        }
    }
}

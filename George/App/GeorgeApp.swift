import Combine
import SwiftUI

@main
struct GeorgeApp: App {
    @StateObject private var services = AppServices()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(services)
                .environmentObject(services.store)
                .environmentObject(services.sync)
                .environmentObject(services.identity)
                .environmentObject(services.backup)
        }
    }
}

/// Builds the long-lived objects once and wires them together.
@MainActor
final class AppServices: ObservableObject {
    let persistence: PersistenceController
    let identity: Identity
    let store: Store
    let sync: SyncMonitor
    let backup: CSVBackupService
    private var downloadWatch: AnyCancellable?

    /// True while unit tests are running inside the app: use a throwaway in-memory
    /// database and never talk to iCloud.
    static let isRunningTests = NSClassFromString("XCTestCase") != nil

    init() {
        let testing = Self.isRunningTests
        persistence = PersistenceController(inMemory: testing)
        identity = Identity()
        store = Store(persistence: persistence, identity: identity)
        sync = SyncMonitor(containerIdentifier: PersistenceController.cloudContainerIdentifier)
        backup = CSVBackupService(containerIdentifier: PersistenceController.cloudContainerIdentifier)

        guard !testing else { return }
        store.onLocalChange = { [weak sync] in sync?.noteLocalChange() }
        sync.start()
        // The CSV backup waits for iCloud's first download on this launch (see backUpIfReady).
        downloadWatch = sync.$initialDownloadFinished
            .removeDuplicates()
            .filter { $0 }
            .sink { [weak self] _ in
                Task { @MainActor in await self?.backUpIfReady() }
            }
    }

    /// Runs each time the app comes to the front.
    func becameActive() async {
        guard !Self.isRunningTests else { return }
        await sync.refreshAccount()
        await identity.refreshCloudUserID(containerIdentifier: PersistenceController.cloudContainerIdentifier)
        store.reload()
        await backUpIfReady()
    }

    /// The monthly CSV file is shared by every device, so it is only refreshed once iCloud has
    /// had its chance to bring this device up to date. The backup service also refuses to
    /// replace a file that holds anything this device lacks (offline, or a slow download).
    private func backUpIfReady() async {
        guard sync.initialDownloadFinished else { return }
        store.reload()
        await backup.runIfDue(records: store.allRecords())
    }
}

struct RootView: View {
    @EnvironmentObject private var services: AppServices
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("onboardingComplete") private var onboardingComplete = false

    var body: some View {
        Group {
            if services.persistence.loadError != nil {
                DataProblemView()
            } else if !onboardingComplete {
                OnboardingFlow { onboardingComplete = true }
            } else {
                MainTabs()
            }
        }
        .task(id: scenePhase) {
            if scenePhase == .active { await services.becameActive() }
        }
    }
}

struct MainTabs: View {
    var body: some View {
        TabView {
            Tab("Add", systemImage: "plus.circle.fill") {
                NavigationStack { EntryScreen() }
            }
            Tab("History", systemImage: "list.bullet") {
                NavigationStack { HistoryScreen() }
            }
            Tab("Export", systemImage: "doc.text") {
                NavigationStack { ExportScreen() }
            }
            Tab("Settings", systemImage: "gearshape") {
                NavigationStack { SettingsScreen() }
            }
        }
        // iPhone: bottom tab bar. iPad: the system's top bar / sidebar, not a stretched phone layout.
        .tabViewStyle(.sidebarAdaptable)
    }
}

/// Shown if the database file cannot be opened. Deliberately does nothing destructive.
struct DataProblemView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.largeTitle)
                    .foregroundStyle(.orange)
                    .accessibilityHidden(true)
                Text("George could not open its readings")
                    .font(.title.bold())
                Text("Nothing has been deleted. Please do not remove the app.")
                Text("Try restarting this device. If this message comes back, your readings are still in iCloud, and CSV copies are in the George folder in the Files app under iCloud Drive.")
            }
            .font(.title3)
            .padding(24)
            .readableWidth()
        }
    }
}

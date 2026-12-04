import CoreData
import CloudKit
import os

/// Owns the Core Data stack. Core Data + NSPersistentCloudKitContainer was chosen because it
/// is Apple's only full-stack option that supports CloudKit sharing: phase 2 adds a second
/// store with `databaseScope = .shared` next to this one, with no model migration.
final class PersistenceController {
    /// The iCloud container, read from Info.plist so the identifier lives in one place.
    static var cloudContainerIdentifier: String {
        (Bundle.main.object(forInfoDictionaryKey: "GeorgeCloudContainer") as? String) ?? "iCloud.com.dianakuskowski.George"
    }

    let container: NSPersistentCloudKitContainer
    /// Set when the database could not be opened. The app shows a plain message and touches nothing.
    private(set) var loadError: Error?
    let usesCloud: Bool

    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "George", category: "persistence")

    /// - Parameter inMemory: used by unit tests; nothing is written to disk and nothing syncs.
    init(inMemory: Bool = false) {
        usesCloud = !inMemory
        container = NSPersistentCloudKitContainer(name: "George", managedObjectModel: Schema.model)

        let description: NSPersistentStoreDescription
        if inMemory {
            description = NSPersistentStoreDescription(url: URL(fileURLWithPath: "/dev/null"))
            description.cloudKitContainerOptions = nil
        } else {
            let folder = NSPersistentContainer.defaultDirectoryURL()
            description = NSPersistentStoreDescription(url: folder.appendingPathComponent("George.sqlite"))
            // Private database only in phase 1.
            let options = NSPersistentCloudKitContainerOptions(containerIdentifier: Self.cloudContainerIdentifier)
            options.databaseScope = .private
            description.cloudKitContainerOptions = options
            description.setOption(true as NSNumber, forKey: NSPersistentHistoryTrackingKey)
            description.setOption(true as NSNumber, forKey: NSPersistentStoreRemoteChangeNotificationPostOptionKey)
        }
        description.shouldMigrateStoreAutomatically = true
        description.shouldInferMappingModelAutomatically = true
        container.persistentStoreDescriptions = [description]

        var failure: Error?
        container.loadPersistentStores { _, error in
            failure = error
        }
        loadError = failure
        if failure != nil {
            // Never delete or recreate the store here: the readings may still be in the file.
            Self.log.error("The data store could not be opened.")
        }

        let context = container.viewContext
        context.automaticallyMergesChangesFromParent = true
        // Last writer wins, property by property.
        context.mergePolicy = NSMergePolicy.mergeByPropertyObjectTrump
        context.transactionAuthor = "app"
        context.undoManager = nil

        #if DEBUG
        if usesCloud, ProcessInfo.processInfo.arguments.contains("-initCloudKitSchema") {
            // Pushes the model to the CloudKit DEVELOPMENT schema. Debug builds only.
            do {
                try container.initializeCloudKitSchema(options: [])
                Self.log.info("CloudKit development schema initialised.")
            } catch {
                Self.log.error("CloudKit schema initialisation failed.")
            }
        }
        #endif
    }
}

import CloudKit
import Foundation

/// Who is using this device. Stored on the device only (not synced), because each
/// device may belong to a different person once sharing arrives in phase 2.
@MainActor
final class Identity: ObservableObject {
    private let defaults: UserDefaults
    private static let nameKey = "userDisplayName"
    private static let userIDKey = "cloudUserRecordName"

    /// The name written into "created by" and "last edited by".
    @Published var displayName: String {
        didSet { defaults.set(displayName, forKey: Self.nameKey) }
    }

    /// The CloudKit user record name: an opaque id, not an email or Apple ID.
    /// Stored next to the name so phase 2 can tell people apart even if two share a name.
    private(set) var cloudUserID: String?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        displayName = defaults.string(forKey: Self.nameKey) ?? ""
        cloudUserID = defaults.string(forKey: Self.userIDKey)
    }

    func refreshCloudUserID(containerIdentifier: String) async {
        do {
            let recordID = try await CKContainer(identifier: containerIdentifier).userRecordID()
            cloudUserID = recordID.recordName
            defaults.set(recordID.recordName, forKey: Self.userIDKey)
        } catch {
            // Signed out or offline: keep whatever was known before.
        }
    }
}

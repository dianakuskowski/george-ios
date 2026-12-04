#if DEBUG
import Foundation
import GeorgeCore

/// Debug builds only: `-screenshots` launches George with invented sample readings in a
/// throwaway in-memory database (nothing on disk, no iCloud), for App Store screenshots.
/// `-tab history|export|settings` opens that tab.
enum ScreenshotSample {
    static var isOn: Bool { ProcessInfo.processInfo.arguments.contains("-screenshots") }

    static var tab: String? {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-tab"), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    @MainActor
    static func fill(store: Store, identity: Identity, sync: SyncMonitor) {
        UserDefaults.standard.set(true, forKey: "onboardingComplete")
        identity.displayName = "Alex"
        try? store.savePatient(name: "Sam Rivera", dateOfBirth: DateOfBirth(year: 1951, month: 6, day: 14))
        store.seedPresetTagsIfNeeded()
        store.reload()
        let tagIDs = Dictionary(store.tags.map { ($0.name, $0.id) }, uniquingKeysWith: { a, _ in a })

        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        // Invented readings: two weeks of mornings, a few evenings, gently varying.
        let systolic = [128, 131, 126, 134, 129, 125, 132, 127, 130, 124, 133, 128, 126, 129]
        let diastolic = [78, 80, 76, 82, 79, 75, 81, 77, 80, 74, 82, 78, 76, 79]
        let pulse = [64, 66, 62, 70, 65, 61, 68, 63, 67, 60, 69, 64, 62, 65]
        let weight = [184.2, 184.0, 183.8, 184.1, 183.6, 183.4, 183.5, 183.1, 183.0, 182.8, 183.0, 182.6, 182.4, 182.2]
        let glucose = [104, 98, 101, 110, 96, 99, 103, 95, 100, 97, 108, 94, 99, 96]
        for day in 0..<14 {
            let i = 13 - day
            guard let date = calendar.date(byAdding: .day, value: -day, to: today),
                  let morning = calendar.date(bySettingHour: 7, minute: 30 + (i % 3) * 5, second: 0, of: date)
            else { continue }
            if day == 0 { continue } // today stays empty so the Add screen invites a reading
            var tags: Set<UUID> = []
            if let id = tagIDs["Morning"] { tags.insert(id) }
            let readings = Readings(bloodPressure: BloodPressure(systolic: systolic[i], diastolic: diastolic[i]),
                                    pulse: pulse[i], weight: weight[i], glucose: glucose[i])
            _ = try? store.save(EntryDraft(id: nil, timestamp: morning, readings: readings, tagIDs: tags,
                                           note: day == 3 ? "After a short walk" : ""))
            if day % 4 == 1, let evening = calendar.date(bySettingHour: 19, minute: 10, second: 0, of: date) {
                var eveningTags: Set<UUID> = []
                if let id = tagIDs["Evening"] { eveningTags.insert(id) }
                _ = try? store.save(EntryDraft(id: nil, timestamp: evening,
                                               readings: Readings(bloodPressure: BloodPressure(systolic: systolic[i] - 4, diastolic: diastolic[i] - 3), pulse: pulse[i] + 2),
                                               tagIDs: eveningTags, note: ""))
            }
        }
        store.reload()
        sync.showBackedUpForScreenshots()
    }
}
#endif

# George

Daily health readings for one patient, logged by one person, exported as PDFs for the cardiologist's portal.
SwiftUI, iOS/iPadOS 18+, Core Data + CloudKit (private database). No third-party code, no network calls except Apple's iCloud.

## Status of this code

Written without a compiler. Nothing here has been built or run yet. The first job on a Mac is:

```
brew install xcodegen
cd George && xcodegen generate && open George.xcodeproj
```

then Product > Test (Cmd-U) and fix whatever the compiler reports.

## One-time setup

1. `project.yml`: set `DEVELOPMENT_TEAM` and `PRODUCT_BUNDLE_IDENTIFIER`.
2. Replace `iCloud.com.example.George` with `iCloud.<your bundle id>` in **four** places:
   `George/Resources/Info.plist` (two) and `George/Resources/George.entitlements` (two).
3. In Xcode > Signing & Capabilities, confirm iCloud (CloudKit + iCloud Documents), Push Notifications and
   Background Modes > Remote notifications are present, and that the container exists.
4. Run once in Debug on a device signed in to iCloud with the launch argument `-initCloudKitSchema`
   (Scheme > Run > Arguments). This creates the record types in the CloudKit **Development** environment.

## Before every build you upload (TestFlight or App Store)

**Deploy the CloudKit schema to Production first.** A TestFlight or App Store build talks to the Production
environment. If the schema is not there, sync silently fails while everything looks fine in Debug.

1. If `Schema.swift` changed since the last upload: run in Debug with `-initCloudKitSchema`.
2. CloudKit Console > your container > Development > **Deploy Schema Changes…** > review > Deploy.
3. Confirm in Production that `CD_Patient`, `CD_Entry`, `CD_Measurement`, `CD_Tag` exist with the expected fields.
4. Bump `CURRENT_PROJECT_VERSION`, archive, upload.

The Release build prints a warning with this reminder, and `testSchemaHasNotChangedByAccident` fails whenever
the schema changes, so a change cannot slip through unnoticed.

### Schema rules (permanent once deployed to Production)

Additive only: new entities and new optional attributes are fine. Never rename, delete or retype anything, and
never change an attribute's `encrypted:` flag. The rules are repeated at the top of `Schema.swift`.

## Where things are

| Folder | What |
| --- | --- |
| `GeorgeCore/` | Foundation-only package: validation, period maths, CSV, duplicate detection, report text. All logic tests live here. |
| `George/Persistence/` | Core Data schema (in code), store API, sync status. Only this folder touches Core Data. |
| `George/Features/Entry/` | Entry form. `EntryFormLayout.swift` is the single place that decides fields and order. |
| `George/Export/`, `George/Backup/` | PDF drawing, CSV backup to iCloud Drive. |
| `GeorgeTests/` | PDF rendering, database behaviour, sync-status wording. |

## Tests that need a person and real devices

Automated tests cannot cover iCloud. Do these on TestFlight builds, with real iCloud accounts, before trusting the app.

- [ ] **Reinstall restores everything.** Add 5 entries, wait for "Backed up", delete the app, reinstall. Setup should say readings were found; History should show all 5 with tags and notes.
- [ ] **New device restores everything.** Same, on the second device signed in to the same Apple Account.
- [ ] **Two-device sync.** Add on iPhone, appears on iPad within about a minute; edit on iPad, appears on iPhone; delete on one, gone on the other and present in Recently Deleted on both.
- [ ] **Both devices set up before syncing.** Fresh install on both, tap Skip on both, finish setup on both. Afterwards: one patient, six tags, no duplicates.
- [ ] **Offline.** Airplane mode: add an entry, status says not backed up with the no-internet explanation; turn airplane mode off, status returns to "Backed up".
- [ ] **Signed out.** Sign out of iCloud: first-run and the status bar both say so in plain words. Note what happens to existing readings on the device (see "Known risks").
- [ ] **Storage full.** On an account at its iCloud quota: status shows the storage-full explanation.
- [ ] **CSV backup.** After opening the app, Files > iCloud Drive > George contains `George backup YYYY-MM.csv`, and it opens in Numbers.
- [ ] **Largest text.** Settings > Accessibility > Larger Text at maximum: every screen usable on iPhone and iPad, nothing clipped, Save reachable.
- [ ] **VoiceOver.** Log a full entry and export a PDF with VoiceOver on, screen curtain enabled.
- [ ] **Speed.** Time a full five-field entry from app launch. Target under 15 seconds.
- [ ] **PDF.** Upload a real export to the patient portal and open it there.

## Known risks

- **Signing out of iCloud removes the local copy.** NSPersistentCloudKitContainer clears its local store when the
  iCloud account changes; the data returns on sign-in. The monthly CSV in iCloud Drive is the safety net.
- **"Reset End-to-End Encrypted Data".** Fields marked encrypted are unrecoverable on the server if she ever
  performs this Apple Account recovery step. Devices that still hold the data re-upload it; the CSV backups are unaffected.
- **"Backed up" is inferred.** Apple offers no "everything uploaded" signal. The status compares the last local
  save with the last successful upload.
- **Developer membership.** If the Apple Developer Program membership lapses, the App Store listing is removed.
  Keep it renewed.

## App Store

- Privacy label: **Data Not Collected**. Accurate while the app contains no third-party SDKs and makes no network
  calls of its own; data in the user's own iCloud is not "collected" under Apple's definition.
- `PrivacyInfo.xcprivacy` declares UserDefaults (reason CA92.1) and nothing else.
- Unlisted distribution: submit for App Review as normal, state in Review Notes that unlisted distribution will
  be requested, then file Apple's unlisted distribution request form. The app must be final, not a beta.

## Phase 2 (not built)

Sharing adds a second persistent store with `databaseScope = .shared`, `CKSharingSupported` in Info.plist, and a
share of the `Patient` object (which carries all entries, measurements and tags with it). No model migration.
Keep `publicPermission = .none`, offer only `[.allowPrivate, .allowReadWrite]`, and leave `allowsAccessRequests` off.

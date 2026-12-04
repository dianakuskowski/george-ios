# George: original brief

Verbatim from the product owner, 4 December 2026. This is the source of truth for scope.
Decisions made after this brief are in [DECISIONS.md](DECISIONS.md).

---

Build "George", a universal iOS/iPadOS app (SwiftUI, iOS 18+)
for one non-technical older user to log her husband's daily
health readings and export PDFs for his cardiologist's
patient portal. Home-screen label: George.

PRIORITIES, IN ORDER
1. Data can never be lost, and must always be recoverable
   without this app.
2. Logging a reading takes under 15 seconds.
3. Simple PDF export for any period.

DATA AND SYNC
- Core Data with NSPersistentCloudKitContainer, chosen so
  CloudKit sharing can be added without a migration. Verify
  current Apple documentation before committing, and tell me
  if a better share-capable option exists.
- Every entry belongs to a patient record. Phase 1 has one
  patient and no UI to add another.
- Store tags against each individual measurement, not the
  entry.
- Include created-by and last-edited-by fields from phase 1.
- Store timestamps in UTC, display in local time. Day and
  period boundaries use the device's local calendar.
- Treat the schema as additive-only once deployed to
  CloudKit production. Flag any change that is not.
- Deletes are soft (recoverable for 30 days) with undo.
- The app must work fully offline and sync when it can.

PHASE 1
- Private database, syncing between her iPhone and iPad on
  one Apple ID.

PHASE 2 (do not build until I say so)
- Share via CKShare with two other Apple IDs (husband,
  daughter). Private, invite-only. Never allow public or
  anyone-with-link access.
- Participants get read/write at the CloudKit level, but for
  non-owners the app opens in view-only mode on every launch.
  Editing requires a deliberate "Unlock editing" action with
  confirmation, and relocks when the app closes. The owner
  is always in edit mode.
- Conflicts resolve last-writer-wins. Entry detail shows who
  created and last edited it.

FIRST-RUN SETUP
- Patient name and date of birth, editable in Settings.
- If iCloud is signed out or unavailable, say so in plain
  words and explain that readings are not backed up yet.
- One privacy screen: data stays on her devices and her
  iCloud, only people she invites can see it, exported PDFs
  are regular files she controls.

READINGS
- Blood pressure (systolic/diastolic, mmHg)
- Pulse (bpm)
- Weight (lb)
- Glucose (mg/dL)
Units are fixed; no unit switching. Each entry: date and
time stamp (defaults to now, editable at entry and
afterward), any subset of the four fields, optional tags,
optional note. Usually one entry per day; multiple per day
must work.

TAGS
- Optional, zero or more, chosen by tapping chips. Never
  required to save. In phase 1 the UI applies chosen tags
  to every measurement in the entry.
- Presets: Fasting, Before meal, After meal, Morning,
  Evening, After exercise.
- She can add, rename, and hide tags in Settings. Renaming
  updates past entries; hiding keeps them on past entries.

ENTRY SCREEN
- App opens directly to entry. Large numeric fields, large
  type. Full Dynamic Type and VoiceOver support; test at the
  largest accessibility sizes.
- Number pad only; auto-advance between fields.
- Out-of-range values trigger a "did you mean?"
  confirmation, never a hard block. Also confirm if
  systolic is not greater than diastolic.
- If an entry already exists for that day, say so before
  adding another; allow it anyway.
- Clear saved confirmation after each entry.
- Layout adapts to iPad; no stretched iPhone UI.

HISTORY
- List by day, newest first. Tap to edit any field,
  including date and time. Swipe to delete with undo.
- Recently Deleted view to restore entries.

PDF EXPORT
- Period options: day, week, month, custom date range
  (inclusive). Defaults to last full month.
- Header on every page: patient name, date of birth, period
  covered, date generated, page number.
- Body: a plain table only, one row per entry, columns for
  date, time, BP, pulse, weight, glucose, tags, note. Long
  notes wrap. No averages, summaries, or charts.
- Show a preview before saving. If the period has no
  entries, say so instead of exporting a blank file.
- Primary action is "Save to Files", default name
  "George 2026-11.pdf" (or the date range). Share sheet is
  secondary. Keep file size small; text, not images.

RELIABILITY AND BACKUP
- Main screen shows sync status in plain words ("Backed up"
  or "Not backed up - check iCloud"). Warn clearly if the
  iCloud account is unavailable or storage is full.
- Automatically save a full CSV backup to Files monthly,
  and offer manual CSV export any time.
- CSV import for backfill, with a preview and duplicate
  detection so re-importing does not double entries.
- Reinstalling the app or setting up a new device restores
  all data from iCloud. Test this.

PRIVACY
- Data lives only on device and in the user's iCloud.
  Nothing goes to the developer or any third party. No
  analytics, crash SDKs, or network calls beyond CloudKit.
- Mark health and patient fields for CloudKit encryption
  (allowsCloudEncryption) if compatible with phase 2
  sharing. Verify and tell me if there is a conflict.
- No health data in logs, notifications, or widgets.
- No in-app lock; iOS "Require Face ID" covers it.
- App Store privacy label: Data Not Collected. Confirm this
  is accurate for the final build.

OUT OF SCOPE
- No medical interpretation, alerts, or advice.
- No accounts, login, or third-party SDKs.

PROCESS
- Ask me before making assumptions on anything not specified.
- Entry flow will change after real-world use. Keep the
  entry screen's layout and field order isolated from the
  data layer.
- Unit tests for PDF generation, period math including
  daylight saving changes, validation, and CSV round trip.
- Remind me to deploy the CloudKit schema to production
  before every TestFlight or App Store build.
- TestFlight for testing, then unlisted App Store
  distribution so builds do not expire.

(An image of feet on a bathroom scale was attached; the owner chose it as the app icon.)

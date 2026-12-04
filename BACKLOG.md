# George — backlog

Spec: `docs/BRIEF.md` (the owner's brief) and `docs/DECISIONS.md` (decided since, assumptions, Apple findings, open items). Rules for Claude: `CLAUDE.md` (ask before any change to `Schema.swift`). Device checklist: `README.md` › "Tests that need a person and real devices".


## 1.0 (1) on TestFlight, 2026-12-04
- First build: 99 tests and the first-launch check passed; CloudKit schema in Production (her deploy). Not seen: anything with iCloud, a real device, the 15-second timing.

## In 1 (2026-12-04): first build, getting ready for TestFlight
- **First compile and test run:** one fix (`SyncMonitor`'s pure helpers `nonisolated`); 71 tests pass (GeorgeTests 27, GeorgeCoreTests 44). Branch `first-build-fixes`, merged.
- **App icon:** her image as-is (the mirrored scale display "looks fine", 12-04); dark and tinted versions added at her request.
- **One-time setup:** team QZZQ22JF3J, `com.dianakuskowski.George`, `iCloud.com.dianakuskowski.George`; bundle ID registered with App Store Connect (12-04) for the New App menu.
- **Upload bridge:** `LogicTests/run.sh` runs the George scheme's tests on a throwaway simulator, so `Tools/upload.sh` runs them before every upload; `upload.sh` runs `xcodegen generate` for an app with a `project.yml`, and `next-build.py` writes the build number into `project.yml` too.
- **Before the first upload (in order):** the iCloud and push capabilities registered (Xcode › George target › Signing & Capabilities, once); the App Store Connect record (hers); the TestFlight Internal group (Claude, by API) with her added (hers); the CloudKit schema in Development (`-initCloudKitSchema`, signed build, an iCloud account); **her confirmation of the encrypted fields** (permanent); **the schema deployed to Production (hers)**.
- **Open with her:** the encrypted-field list (DECISIONS.md "Assumed"); where `-initCloudKitSchema` runs (README says a device in Debug; her rule is no Debug build on her phone); whether George goes to the App Store (unlisted) or stays on TestFlight.

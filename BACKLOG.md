# George — backlog

Spec: `docs/BRIEF.md` (the owner's brief) and `docs/DECISIONS.md` (decided since, assumptions, Apple findings, open items). Rules for Claude: `CLAUDE.md` (ask before any change to `Schema.swift`). Device checklist: `README.md` › "Tests that need a person and real devices".


## 1.0 (2) on TestFlight, 2026-12-04 — submitted for App Review the same day (Waiting for Review)
- **In 2:** Edit asks "Changed on another device" before saving over a newer save, and an edit never deletes a reading the form didn't show (`EntryDraft.shownKinds`); Settings › Privacy links to the policy (https://claude.ai/artifact/SEuQdUL4GRtoGezyPeZuPy, source `docs/privacy-policy.html`); privacy wording no longer promises invites; Debug-only `-screenshots [-tab history|export|settings]` sample-data mode. 103 tests pass; upload-reviewer: two wording issues, fixed.
- **Not seen working:** the new question and link on a screen (tests only); anything with iCloud between two real devices (phone check "Editing on two devices").
- **App Store (her ask 12-04, unlisted per the brief):** 1.0 (2) Waiting for Review, release after approval; US and Canada only; App Privacy "Data Not Collected" and Regulated Medical Device "No" set by her. **Hers next:** the unlisted request form, developer.apple.com/contact/request/unlisted-app/. Risk told to her: Guideline 5.1.3(ii) (health data in iCloud).
- **Open with her:** the remaining owner questions in DECISIONS.md › Open.

## 1.0 (1) on TestFlight, 2026-12-04
- First build: 99 tests and the first-launch check passed; CloudKit schema in Production (her deploy). She answered the four build-1 phone checks: all looked right.

## In 1 (2026-12-04): first build, getting ready for TestFlight
- **First compile and test run:** one fix (`SyncMonitor`'s pure helpers `nonisolated`); 71 tests pass (GeorgeTests 27, GeorgeCoreTests 44). Branch `first-build-fixes`, merged.
- **App icon:** her image as-is (the mirrored scale display "looks fine", 12-04); dark and tinted versions added at her request.
- **One-time setup:** team QZZQ22JF3J, `com.dianakuskowski.George`, `iCloud.com.dianakuskowski.George`; bundle ID registered with App Store Connect (12-04) for the New App menu.
- **Upload bridge:** `LogicTests/run.sh` runs the George scheme's tests on a throwaway simulator, so `Tools/upload.sh` runs them before every upload; `upload.sh` runs `xcodegen generate` for an app with a `project.yml`, and `next-build.py` writes the build number into `project.yml` too.
- **Before the first upload (in order):** the iCloud and push capabilities registered (Xcode › George target › Signing & Capabilities, once); the App Store Connect record (hers); the TestFlight Internal group (Claude, by API) with her added (hers); the CloudKit schema in Development (`-initCloudKitSchema`, signed build, an iCloud account); **her confirmation of the encrypted fields** (permanent); **the schema deployed to Production (hers)**.
- **Settled 12-04:** encrypted fields deployed to Production by her; `-initCloudKitSchema` ran on her iPad; George goes to the App Store, unlisted.

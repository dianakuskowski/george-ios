# George: instructions for Claude

Read `docs/BRIEF.md` (the owner's spec) and `docs/DECISIONS.md` (what was decided since) before changing behaviour.

- Priority order: 1) data is never lost and is recoverable without the app, 2) logging takes under 15 seconds, 3) simple PDF export.
- Ask the owner before assuming anything the brief and DECISIONS.md do not cover. Record each new decision in DECISIONS.md.
- **Schema is additive-only once deployed to CloudKit Production.** Never rename, delete or retype an attribute, entity or relationship, and never change an attribute's encryption flag. Ask before any change to `George/Persistence/Schema.swift`. Never edit the expected list in `testSchemaHasNotChangedByAccident` to make it pass without the owner's approval.
- Never hard-delete entries. Soft delete only.
- Remind the owner to deploy the CloudKit schema to Production before every TestFlight or App Store build.
- No third-party SDKs, analytics, or network calls beyond CloudKit. No health data in logs.
- Keep entry-screen layout and field order in `George/Features/Entry/EntryFormLayout.swift`, separate from the data layer.
- Phase 2 (sharing) is not to be built until the owner says so.
- Pure logic belongs in `GeorgeCore/` (Foundation only) with tests there.

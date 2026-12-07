# Native iPhone app (accelerated M4)

The first native client: strength logging on a durable on-device mutation log.
Why it looks the way it does: `docs/decisions.md` 2026-12-07 and
`docs/superpowers/specs/2026-12-06-native-local-first-design.md` §§3, 4, 7, 8.

| Path | What |
| --- | --- |
| `project.yml` | XcodeGen spec. `StrengthApp.xcodeproj` is generated and gitignored. |
| `Packages/` | SwiftPM: `StrengthStore` (mutation log, read cache, session writes, receipts), `StrengthSync` (upload worker, `MutationTransport`, PostgREST writes, `StrengthSync` reads), `StrengthCoreShim` (TEMPORARY load rules until `native/StrengthCore` lands). |
| `App/` | SwiftUI app: sign-in, Today, Session, Fix last, Finish, History, queue, settings. |
| `Widgets/`, `Shared/` | Rest timer Live Activity. |
| `UITests/` | XCUITest smoke: log a set offline, fix it, finish. |
| `scripts/` | `write-secrets.sh`, `build.sh`, `archive.sh`, `make-icon.swift`. |

## Build and test

```bash
brew install xcodegen
native/scripts/write-secrets.sh        # public Supabase URL + anon key from the deployed PWA
cd native/Packages && swift test       # store, worker, ~4,000 shared vectors
native/scripts/build.sh test           # also the XCUITest smoke on a simulator
```

## TestFlight

```bash
BUILD_NUMBER=2 native/scripts/archive.sh upload
```

Uses Xcode automatic signing with the Apple ID signed in to Xcode (team
`N95CJYGNM7`). With an App Store Connect API key, set `ASC_KEY_ID`,
`ASC_ISSUER_ID` and `ASC_KEY_PATH` first. Without `upload` it stops at a signed
`build/export/StrengthApp.ipa`.

## Rules that are easy to break here

- A set is shown as logged only after its `log_set` row commits to the log.
  Receipts claim only what is proven; "Saved" needs the server's answer for
  that exact UUID.
- A correction is a replacement plus a void of the original in one
  transaction, the void depending on the replacement. Never reorder them.
- The log file belongs to one account. The worker sends nothing unless the
  live identity is that account; unknown identity holds.
- Sign-out never deletes the log.
- Every set passes `isAcceptedAuthoredLoad` before it is appended;
  `load_kg` is always the total, derived only by `buildSetLoad`.

## Before any write moves to `apply_mutation`

Nothing here calls it yet. When a `MutationName` case flips to the server
mutation function (`feat/mutation-contract`, catalogue ST-88), first:

- map local names to the server's (`insert_session` -> `start_session`, …), or
  rename them with an upcaster for rows already in a log;
- re-shape the args the server's STRICT schema wants (`SessionInsert.id` is
  `session_id` there), versioned per mutation, not the hardcoded `version: 1`;
- treat a 200 carrying `{"status":"rejected"}` as rejected, not acked, in
  `PostgRESTTransport.perform`;
- keep the PostgREST path for every case not yet flipped.

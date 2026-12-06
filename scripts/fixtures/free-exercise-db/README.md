# Pinned exercise input

The seed builder reads this checked-in fixture and verifies its SHA-256 against
`source.json`. It makes no network request and emits deterministic SQL. The
upstream license is included in `LICENSE.md`. This pin is input to the builder,
not proof that a seed has been applied to a database.

An upstream refresh is a separate reviewed change. Choose a full upstream commit
SHA, download `dist/exercises.json` and `LICENSE.md` from that immutable revision
to a temporary directory, compare IDs, names, image paths and other fields with
this fixture, and review additions/removals. Only then replace the fixture and
update the revision, immutable URL, SHA-256 and row count in `source.json` together.
Run `node --test scripts/build-exercise-seed.test.mjs`, the builder, and
`node scripts/validate-db.mjs` before committing. Never update the pin during CI.

The generated SQL only updates rows still tagged `free-exercise-db`. It preserves
human edits, curated rows and private custom exercises. Seed application remains
an explicit release operation.

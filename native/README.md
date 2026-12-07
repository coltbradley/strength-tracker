# native/

The native iPhone and Mac apps (approved 2026-12-06). The design is
`docs/superpowers/specs/2026-12-06-native-local-first-design.md`; this
directory follows its section 3 ("Swift packages") and section 12 ("Moving
what exists to Swift").

Branch of origin: `feat/strengthcore-swift`.

## Layout

| Path | Package | Holds | State |
| --- | --- | --- | --- |
| `StrengthCore/` | `StrengthCore` | Domain types and the pure rules: load maths, display formatting, correction rules, round and rest maths, RPE scale. Foundation only, no I/O, builds on Linux. | Started (this directory) |
| `StrengthStore/` | `StrengthStore` | Local SQLite schema (GRDB), mutation log, overlay projection, local views, per-account database files, export and repair. | Not started |
| `StrengthSync/` | `StrengthSync` | Download engine adapter and the upload worker. | Not started |
| `StrengthUI/` | `StrengthUI` | SwiftUI screens shared by iPhone and Mac. | Not started |
| app targets | | iPhone app, Mac app, widgets, controls, Live Activity. | Not started |
| `parity-ledger.md` | | Every TypeScript module and test file being moved, and its Swift status. | Stub |

## StrengthCore

```
StrengthCore/
  Package.swift                 swift-tools 6.0, Swift 6 language mode
  Sources/StrengthCore/
    JSNumber.swift              JavaScript number semantics (Math.round, String(n), Math.min/max)
    ExactDecimal.swift          exact decimals, Postgres numeric rounding (setLoad.ts's Dec)
    Units.swift                 units.ts
    SetLoad.swift               setLoad.ts
    DisplayLoad.swift           displayLoad.ts
    LoadEntry.swift             loadEntry.ts
    Plates.swift                plates.ts
    Format.swift                format.ts (the load formatters)
    Corrections.swift           corrections.ts (isNoopCorrection)
    SessionFocus.swift          sessionFocus.ts (round and rest maths)
    E1rm.swift                  e1rm.ts
    Rpe.swift                   rpe.ts
  Tests/StrengthCoreTests/
    SharedVectorTests.swift     replays every file in /vectors
    VectorCodec.swift           the vector encoding (JSON + undefined/NaN/Infinity/-0 tags)
    VectorAdapters.swift        one adapter per vectored function, named as in registry.ts
    JSNumberTests.swift         the number-semantics edge cases by name
```

Each Swift module is a caseless `enum` used as a namespace, named after the
TypeScript module (`SetLoad.buildSetLoad`, `DisplayLoad.formatLoad`,
`Plates.split`). Functions keep their TypeScript names so the registry in
`pwa/src/lib/vectors/registry.ts` reads across.

### The rules this package is held to

- **The vectors are the spec.** `vectors/*.json` is generated from the
  TypeScript and never edited here (`vectors/README.md`). The Swift suite
  reads every file unmodified and runs every vector; a function with no
  adapter fails, it is not skipped. A vector that looks wrong is reported,
  not changed.
- **JavaScript semantics, not Swift defaults.** The rules round with
  `Math.round` (halves toward +Infinity, `-0` kept), print with `String(n)`,
  and compare strings by UTF-16 code unit. `JSNumber` implements those
  definitions; outside it, nothing in `Sources` rounds with `.rounded()`,
  prints with `"\(double)"`, takes `min`/`max` of doubles, or matches with
  Swift `Regex` (whose word boundaries are not JavaScript's; see
  `LoadEntry.isUnilateralName`).
- **Exact decimals where the TypeScript uses them.** `buildSetLoad`,
  `isAcceptedAuthoredLoad`, `provenanceForTotal` and the repair use
  `ExactDecimal`: unbounded decimal digits, half-away-from-zero rounding, the
  same arithmetic as the database's `validate_entered_load_consistency`
  trigger. Never compute a stored total with floating-point maths.
- **The load and display hard rules in `AGENTS.md` apply unchanged.**
  `load_kg` is always the total; a typed number is shown as typed; a
  converted one at one decimal through `DisplayLoad.formatLoad`.

## Running the tests

Swift Testing, which ships with the Swift 6 toolchain (Xcode 16 or later on
macOS; the swift.org toolchain on Linux).

```bash
cd native/StrengthCore && swift test
```

The suite finds `/vectors` from its own source path. To point it elsewhere
(a CI checkout layout, or a mutated copy when checking that the suite
catches a divergence):

```bash
STRENGTHCORE_VECTORS_DIR=/path/to/vectors swift test
```

Without a local toolchain, the official Docker image works (mount the
repository root so `/vectors` is reachable):

```bash
docker run --rm -v "$PWD":/repo -w /repo/native/StrengthCore swift:6.0-noble swift test
```

If a build fails with "PCH was compiled with module cache path", the
`.build` directory came from a different mount path: delete
`native/StrengthCore/.build` and rerun.

### When a vector fails

The failure prints the function, the vector's index and tag, the input, and
the expected and actual canonical text. Fix the Swift. If the TypeScript
itself is what should change, that is a behaviour change: regenerate the
vectors (`npm --prefix pwa run vectors`) with a `docs/decisions.md` entry, as
`vectors/README.md` requires, and change both implementations in the same
change.

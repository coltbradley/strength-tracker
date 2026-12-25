# Native focus and Garmin frames (2026-12-08)

These are the design frames for ST-175 (one app, led by the block's focus) and
ST-176 (Garmin views). They are a draft for owner approval. The rules, the
owner decisions and the acceptance mapping are in
[the spec](../../superpowers/specs/2026-12-08-native-focus-and-garmin-frames.md).

`coach-plan.html` (ST-53, P1 to P4) was added on 2026-12-25 and approved
by the owner the same day; its rules are in
[its own spec](../../superpowers/specs/2026-12-09-protected-plan-and-cross-modality-dashboard.md) §3.5.

- `sheets/*.png` are the contact sheets, one per board, in light and dark.
- `*.html` are the boards. Each is self-contained: inline CSS, with tokens
  copied from `pwa/src/styles.css` at build time. Open `index.html` from a
  checkout so the self-hosted fonts in `pwa/public/fonts` resolve.
- `src/*.mjs` are the frame sources. Edit these, not the HTML.

## Commands

All commands run from the repo root.

Rebuild the boards after changing `src/` or `pwa/src/styles.css`:

```bash
node docs/design-log/2026-12-08-native-frames/build.mjs
```

Render per-frame PNGs to a directory that is not committed:

```bash
node docs/design-log/2026-12-08-native-frames/render.mjs /tmp/frames
```

Regenerate the committed contact sheets. This needs python3 with Pillow:

```bash
node docs/design-log/2026-12-08-native-frames/sheets.mjs
```

Run the self-review checks, which fail on any violation: text at least 11 px,
controls at least 44 px, WCAG AA contrast.

```bash
node docs/design-log/2026-12-08-native-frames/check.mjs
```

The data in the frames is illustrative.

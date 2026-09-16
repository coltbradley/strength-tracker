# Strength Log visual language

## Decision

Extend the existing Warm Precision system with a restrained, monochrome visual
grammar. It must make the installed app and the equipment-selection surfaces
feel authored without making workout logging less direct.

The installed icon is an Aubergine field (`#57417f`) with a white (`#fcfbfd`)
barbell. It is the brand mark, not a plate inventory or a compact illustration.

## Boundaries

The interface stays light-only, flat, typographic, and predominantly square.
The existing 2px radius remains the single component radius. Circles are only
used for actual plate forms, status dots, and the operating system's masking of
the home-screen icon.

App chrome is monochrome: paper, ink, and Aubergine. Competition-plate colours
remain an information channel inside plate diagrams only. They do not move into
the app icon, action controls, charts, or general decoration.

No gradients, shadows, floating artwork, animated icons, or generic workout
illustrations are introduced.

## Where symbols belong

| Surface | Treatment | Reason |
| --- | --- | --- |
| Installed PWA icon | White barbell on Aubergine | Identifies the product at home-screen scale. |
| Top bar | Matching geometric SVG icons for Coach, Report, and Settings | Persistent utilities need compact, recognizable controls. |
| Exercise picker and new-exercise chooser | Small equipment symbol plus the existing written equipment label | Helps scan a long exercise library without making a symbol carry meaning alone. |
| PlateBar and PlateSheet | Preserve exact, inventory-derived geometry and factual plate colours | They answer what to load on the bar. |
| Exercise demo sheet | Keep source photos and instructions; give photos only the existing paper frame | These are reference evidence, not branded art. |
| Check-in grid and charts | Preserve their data-led marks and current visual hierarchy | A record is clearer without an unrelated icon overlay. |

No equipment symbols appear in session titles, bottom navigation, workout rows,
chart labels, or general empty states. The session already names the movement,
and adding a symbol there would compete with the entering and logging task.

## Equipment vocabulary

The current data model supplies eight broad equipment values: barbell,
dumbbell, machine, cable, kettlebells, bands, body only, and other. The initial
icon set maps only to those categories. It does not attempt to depict a specific
machine, cable attachment, or exercise variation.

Each equipment symbol is a 24px viewBox SVG with a 1.75px geometric stroke. It
always appears alongside its label. `Other` stays text-only rather than
claiming a false category.

## Motion

Motion confirms an action or describes real time; it does not decorate.

- Keep the existing active-state opacity response.
- Keep the current 200ms sheet transition and its reduced-motion fallback.
- Keep the rest bar's linear motion because it represents elapsed time.
- Use no looping icon animation, staggered list entry, spring bounce, or
  artificial plate movement.

The existing `prefers-reduced-motion` behavior remains the authoritative opt-out
for every new transition.

## Delivery slices

1. Regenerate the two PWA icon assets from the existing deterministic generator,
   preserving `any` and `maskable` manifest entries.
2. Add one shared SVG icon component and replace the three top-bar utility
   symbols without changing labels, accessible names, or targets.
3. Add category glyphs beside written equipment labels only in the exercise
   picker and new-exercise chooser.
4. Recheck PlateBar, PlateSheet, demos, charts, Train, Program, Record, and
   focus mode at 390 x 844 and 320px wide. No data visual is restyled unless its
   semantic content remains independently readable.

## Verification

- Unit or render tests pin the PWA manifest icon paths and the accessible names
  of Coach, Report, Settings, and equipment-labeled rows.
- `npm test`, `npm run typecheck`, and `npm run build` pass.
- Browser review confirms the installed-icon assets build, the picker retains
  written labels, 44px utility targets remain intact, plate colours stay
  confined to factual plate views, and reduced motion disables all new motion.
- Screenshots cover Train, Program, Record, a picker, PlateSheet, and one focus
  state at a narrow phone viewport.

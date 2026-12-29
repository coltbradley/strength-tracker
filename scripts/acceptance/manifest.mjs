// Acceptance manifest for the 212 completed_code items in
// docs/roadmaps/issue-register.json (ST-76).
//
// The register says WHAT must be true (each item's `acceptance` list). This
// file says HOW each item gets proven after deploy, through one or more
// channels:
//
//   phone     a step in the generated phone checklist, done by a person on
//             the installed PWA with a TEST account
//   receipt   one or more checks in scripts/acceptance/receipts.mjs
//   operator  a one-off readback by whoever runs the deployment (CI run,
//             Sentry, tunnel, docs); no phone step
//   lab       needs fault injection or volume a person cannot produce by
//             hand (storage failure mid-write, >1000 rows, a killed worker).
//             Listed so it stays visible; the kit cannot close it alone.
//
// An item is accepted only when EVERY channel listed for it has passed.
// generate.test.mjs fails if a completed_code item has no channel here, so a
// newly completed item cannot silently drop out of acceptance.
//
// Phone steps are written against the seeded test plan described in
// SETUP below. Expected results restate the register's acceptance in plain
// words; the register text is printed beside them as the authority.

export const SETUP = [
  "Use TEST accounts only, never a real lifter's data. Account A runs everything; account B is a second test account for the privacy checks.",
  "Have a second device or a desktop browser signed in to account A (the two-device checks).",
  "Install the PWA to the home screen from the deployed URL. Note the build SHA from Settings (it is recorded with your results).",
  "Account A needs today's planned day shaped like this (build it in the Plan editor, or have Claude write it over MCP with A's token and confirm it):",
  "  - Section \"Activations\": one done-tick item (e.g. Band pull-apart).",
  "  - Back Squat: 2 warmups + 3 working sets (barbell, plates).",
  "  - Dumbbell Bench Press: 3 x 10, entered per hand.",
  "  - Superset A: A1 Face Pull / A2 Triceps Pushdown, 3 rounds each.",
  "  - Circuit B: B1/B2/B3, B1 and B2 three rounds, B3 two rounds (unequal tail).",
  "  - Farmers Walk: 2 timed sets of 45 s with a load.",
  "Also: one future dated day, one saved template, and a second confirmed program (for the Program checks).",
  "No seeding script exists for this yet; building it by hand once is part of the first pass.",
];

// Order is the order a lifter meets these screens. `pass` groups stations
// into the three walk-throughs; data-integrity items are pulled forward into
// pass 1 regardless of station, keeping this station order inside it.
export const STATIONS = [
  { id: "boot", title: "Opening the app", pass: 2 },
  { id: "train", title: "Train: today and the week", pass: 2 },
  { id: "log", title: "Logging sets", pass: 2 },
  { id: "correct", title: "Fixing a set, and notes", pass: 2 },
  { id: "rest", title: "Rest, supersets and circuits", pass: 2 },
  { id: "offline", title: "Offline mid-workout, and the queue", pass: 2 },
  { id: "finish", title: "Finish", pass: 2 },
  { id: "record", title: "Record, after the workout", pass: 2 },
  { id: "layout", title: "Layout and assistive technology (VoiceOver on)", pass: 2 },
  { id: "checkin", title: "Check-in, bodyweight and notifications", pass: 2 },
  { id: "plan", title: "Program and the plan editor", pass: 3 },
  { id: "coach", title: "Coach", pass: 3 },
  { id: "settings", title: "Settings, export, report, sign-out", pass: 3 },
  { id: "accounts", title: "Second device and second account", pass: 3 },
];

export const PASSES = {
  1: "Pass 1: data integrity (do this first)",
  2: "Pass 2: the rest of one workout",
  3: "Pass 3: one planning session",
};

// --- phone ----------------------------------------------------------------
// integrity: true means a wrong result loses, misfiles or misattributes
// training data (or another person's data). Those go first.
export const PHONE = {
  // boot
  "PLATFORM-AUTH-OFFLINE": {
    station: "boot", integrity: true,
    do: ["The evening before: open the app, start nothing, then turn on airplane mode and leave the phone for over an hour (the session token expires).", "Cold-start the app (swipe it away first) while still offline.", "Turn airplane mode off."],
    expect: "The app opens promptly on Train with cached data, never on Login. Online again, it refreshes as account A with nothing lost.",
  },
  "PLATFORM-CALENDAR-WAKE": {
    station: "boot", integrity: true,
    do: ["Leave the app open on Train late in the evening and lock the phone.", "Next morning, unlock and return to the app without reloading."],
    expect: "Train shows the new day and offers today's workout, not yesterday's.",
  },
  "PL-LOGIN-PASTE": {
    station: "boot",
    do: ["Sign out (or use a fresh browser), request a sign-in code, and paste it with a space in the middle (\"123 456\")."],
    expect: "The code is accepted exactly as if typed without the space.",
  },
  "UI-SUBPATH-ICONS": {
    station: "boot",
    do: ["Look at the home-screen icon and the Safari tab icon."],
    expect: "The real app icon shows in both, not a blank or default icon.",
  },
  "UI-UNKNOWN-ROUTE": {
    station: "boot",
    do: ["In Safari, open the app URL with a nonsense path after it (e.g. /does-not-exist)."],
    expect: "You get an explicit not-found state or land on a real screen with the tab bar working, not a silent Train that ignores the URL.",
  },

  // train
  "SS-START-DURABLE": {
    station: "train", integrity: true,
    do: ["In airplane mode, tap Start on today's workout.", "Swipe the app away and reopen it, still offline."],
    expect: "The same workout is open (RESUME), with no second, ghost session. Online again, one session reaches the server.",
  },
  "UI-TRAIN-DATE": {
    station: "train",
    do: ["On Train, tap a day other than today in the week strip."],
    expect: "Program opens on that date. No session starts.",
  },
  "FB-DONE-SUMMARY": {
    station: "train",
    do: ["After Finish (pass 2), look at today on Train. Also look while a session is still open."],
    expect: "A finished day reads DONE with set count and duration. An open session never reads DONE.",
  },

  // log
  "SS-WARMUP": {
    station: "log", integrity: true,
    do: ["On Back Squat, tap Already warm.", "Log two working sets.", "Switch to another exercise and back, then swipe the app away and reopen it."],
    expect: "Warmups stay skipped through all of it, working-set progress is right, no fake sets appear. A warmup can still be logged by hand and Undo restores warmups.",
  },
  "SS-LOAD-DISPLAY": {
    station: "log", integrity: true,
    do: ["In kg, log a set at 21.25 kg.", "Switch this session to lb and log 135 lb.", "Open the plate view for 135, 145, 225 and 315 lb.", "On a stack machine, check no plates are suggested."],
    expect: "21.25 kg and 135 lb read back exactly as typed everywhere (card, Fix last, Record). Converted numbers show at most one decimal. Plate breakdowns are exact; a stack shows no plates.",
  },
  "SS-TIMED": {
    station: "log", integrity: true,
    do: ["Log Farmers Walk as 45 s with a load.", "Fix last and change it to 50 s."],
    expect: "The set is admitted, and after the fix Record shows the load and 50 s (never x0 reps, never 45 s).",
  },
  "SS-EXTRA-ADMISSION": {
    station: "log",
    do: ["Add an exercise to the session and tap Save twice quickly.", "Then try adding an exercise that is already in today's plan."],
    expect: "Exactly one exercise is added. Choosing an existing one jumps to it rather than duplicating it.",
  },
  "SS-EXTRA-SET": {
    station: "log",
    do: ["Finish all prescribed sets of an exercise, wait out the rest."],
    expect: "An extra set is offered on purpose, the plan target does not change, and Next/Finish stay reachable.",
  },
  "SS-FOCUS-CUES": {
    station: "log",
    do: ["With a set staged (reps typed, not logged), expand and collapse the coach cue."],
    expect: "One session header only. The cue opens and closes and the staged draft survives.",
  },
  "FB-HOWTO": {
    station: "log",
    do: ["On a seeded exercise, open How to from the focus card."],
    expect: "The how-to steps show, reachable from Focus.",
  },
  "BE-116": {
    station: "log",
    do: ["Start an exercise you have logged before. Check the last-time quote and prefilled load."],
    expect: "It quotes the latest session where that exercise was actually logged, not an older one.",
  },
  "PLATFORM-SW-ACTIVE-DRAFT": {
    station: "log", integrity: true,
    do: ["Needs a new build deployed while a workout is open (coordinate a no-op deploy).", "With a set staged (not logged), lock the phone, wait, unlock and return."],
    expect: "No reload mid-workout: the staged reps and load are still there. The update applies after Finish.",
  },

  // correct
  "SS-INTEGRITY": {
    station: "correct", integrity: true,
    do: ["Log a set, tap Fix last, change the reps and save.", "Tap Fix last again."],
    expect: "Fix last always targets the newest live set, never the voided one. Record shows one set at that position with the corrected values, and LAST SET reaches Saved.",
  },
  "SS-SAVED-QUOTE": {
    station: "correct", integrity: true,
    do: ["In superset A, log A1 at 25, then Fix last to 27.5 and save."],
    expect: "The done card and Fix last both quote 27.5. A2's staged draft is unchanged. The Saved receipt belongs to the new set.",
  },
  "FB-NOTES": {
    station: "correct", integrity: true,
    do: ["Add a note to the set you just logged from Focus.", "During the next rest, add a note to the previous set.", "Close and reopen the session."],
    expect: "Both notes are on the right sets (the live ones, not voided copies) and survive reopening.",
  },

  // rest
  "SS-FINAL-REST": {
    station: "rest", integrity: true,
    do: ["Run superset A for all three rounds.", "Run circuit B to its unequal tail (B3 has one round fewer)."],
    expect: "No rest is counted between members of a round. After the last member of the last round, rest is real. When only B1/B2 remain, B2 after B1 counts a real rest.",
  },
  "SS-CIRCUIT": {
    station: "rest", integrity: true,
    do: ["In circuit B, log B1 then B2 and watch the dock."],
    expect: "Rest starts only after the round's unfinished members are all done.",
  },
  "SS-ACTIVE-NAME": {
    station: "rest",
    do: ["During superset A, read the rest dock and the working dock."],
    expect: "They name the next exercise (\"A1 Face Pull\" / \"A2 Triceps Pushdown\"). NOW is clear without relying on colour; long names wrap without hiding buttons.",
  },
  "SS-REST-SILENT": {
    station: "rest",
    do: ["Turn on airplane mode and log a set that starts a rest."],
    expect: "LOG works, rest runs, and no error toast blocks the next set.",
  },
  "SS-REST-DISABLE": {
    station: "rest",
    do: ["During a running rest, turn auto-rest off in settings."],
    expect: "The rest disappears with its alert, and the next superset member shows no false countdown.",
  },
  "SS-WAKELOCK-RACE": {
    station: "rest",
    do: ["During a rest, lock and unlock the phone twice quickly, then leave it on the table."],
    expect: "The screen stays awake while the workout is open, and sleeps normally after you leave the session.",
  },

  // offline
  "SS-PENDING-VOID-RECOVERY": {
    station: "offline", integrity: true,
    do: ["In airplane mode, Fix last on a set.", "Swipe the app away and reopen it, still offline."],
    expect: "The old value never reappears and the set count is unchanged.",
  },
  "SS-NEW-WRITE-ACCEPTANCE": {
    station: "offline", integrity: true,
    do: ["In airplane mode, log a set, then Fix last on it.", "Swipe the app away. Turn airplane mode off and reopen it.", "As soon as it starts syncing, swipe it away again, then reopen it.", "Open Record for that exercise on a second device."],
    expect: "Nothing is left waiting or failed. The second device shows one set at that position with the corrected values, and no other copy of it.",
  },
  "PLATFORM-SESSION-STALE-FALLBACK": {
    station: "offline", integrity: true,
    do: ["In airplane mode, reopen the open session (it is cached on this phone)."],
    expect: "It shows the cached sets labelled offline. It never shows an empty log and never restarts set numbering.",
  },
  "RECORD-UNSENT-SETS": {
    station: "offline", integrity: true,
    do: ["In airplane mode, log a set, then open Record for that exercise."],
    expect: "The set appears marked On phone. Nothing from another account appears.",
  },
  "RECORD-UNSENT-NOTES": {
    station: "offline", integrity: true,
    do: ["In airplane mode, add a set note. Finish later and open Record."],
    expect: "The note is visible with pending provenance; once sent, it does not flip back to an older text.",
  },

  // finish
  "SS-FINISH-DRAFT": {
    station: "finish", integrity: true,
    do: ["Stage a set (type load and reps, don't log), then tap Finish."],
    expect: "You are warned that the staged set will be discarded before anything closes.",
  },
  "SS-BODYWEIGHT": {
    station: "finish", integrity: true,
    do: ["At Finish, type bodyweight 81.4 kg (or 179.6 lb)."],
    expect: "Record and the coach read it back exactly as typed, in the unit typed.",
  },
  "SS-SKIPS-CAPTURE": {
    station: "finish", integrity: true,
    do: ["Skip one exercise with a reason. Skip another and then un-skip it. Finish."],
    expect: "Exactly one skip is recorded (with its reason) for the exercise still skipped, none for the un-skipped one. Check with the coach (get_session_diff).",
  },
  "SS-FINISH-IDEMPOTENCY": {
    station: "finish", integrity: true,
    do: ["With one exercise skipped, turn on airplane mode, tap Finish, then swipe the app away.", "Reopen, Finish again if offered, then go online."],
    expect: "The session closes once with one skip row per skipped entry, no duplicates.",
  },
  "SS-TERMINAL-LOCK": {
    station: "finish", integrity: true,
    do: ["On a throwaway session with no sets, tap Finish and Discard as close together as you can (two fingers)."],
    expect: "Only one action happens; the other has no effect.",
  },
  "UI-UNIVERSAL-INJURY-CHIP": {
    station: "finish",
    do: ["Open the note suggestions at Finish."],
    expect: "No suggestion names someone else's injury (no \"Left shoulder\").",
  },

  // record
  "UI-ALTERNATE-TRACKING": {
    station: "record", integrity: true,
    do: ["Open the session in Record and look at Farmers Walk and the done-tick activation."],
    expect: "The carry shows seconds and load; the tick shows completion. Nothing shows x0.",
  },
  "UI-DISCARD-RECEIPT": {
    station: "record", integrity: true,
    do: ["Discard an empty throwaway session from Record, once online and once offline."],
    expect: "Online it says discarded; offline it says queued. A refused discard keeps the session and says so.",
  },
  "PL-HISTORY-SELECTION": {
    station: "record",
    do: ["Log one set of a rarely used exercise, void it with Fix last (remove), then open that exercise's detail in Record."],
    expect: "The detail says there is no live data for that exercise (or returns to Record). No stale set appears and it never switches to a different exercise.",
  },
  "UI-RECORD-E1RM": {
    station: "record",
    do: ["Read the recent-lift quote on Record."],
    expect: "It says the number is an estimated 1RM and from which session; with none, it says so.",
  },
  "UI-LIBRARY-QUERY": {
    station: "record",
    do: ["Search Record for \"press\" and open the full library."],
    expect: "The library opens with \"press\" already applied.",
  },
  "UI-VOLUME-WEEK": {
    station: "record",
    do: ["Read the volume labels for this week, last week and older weeks."],
    expect: "Each label names its real calendar week; no two buckets share a label.",
  },

  // layout and assistive technology
  "SS-SHORT-LAYOUT": {
    station: "layout",
    do: ["During a rest, rotate to landscape. Then enlarge text (Settings > Display > Text Size) and open the keyboard on a set."],
    expect: "Nothing hides under the dock: every button and the receipt stay reachable, targets are large, text is legible.",
  },
  "UI-TOAST-ANNOUNCEMENTS": {
    station: "layout",
    do: ["With VoiceOver on, trigger an info toast (log offline) and an error toast."],
    expect: "Each is announced once, errors more urgently; no duplicate speech.",
  },
  "UI-ROUTE-FOCUS": {
    station: "layout",
    do: ["With VoiceOver on, switch tabs."],
    expect: "Each tab announces its page title and focus lands sensibly, without interrupting a set being entered.",
  },
  "UI-GLOBAL-MODAL-ROUTE": {
    station: "layout",
    do: ["Open a sheet (e.g. Check in), then use the back gesture."],
    expect: "The route changes and the sheet closes together; focus lands on a real control.",
  },
  "UI-NESTED-SHEETS": {
    station: "layout",
    do: ["With VoiceOver on, open a sheet from inside another sheet, then close it."],
    expect: "Only the top sheet is readable; closing it returns to the sheet beneath.",
  },
  "UI-PRIMARY-FIELD-LABELS": {
    station: "layout",
    do: ["With VoiceOver on, visit the report form, Finish fields, a Plan field and the Coach message box."],
    expect: "Each field is read with a clear name after you type in it.",
  },
  "UI-FIELD-LABELS": {
    station: "layout",
    do: ["With VoiceOver on, visit Check in, Report a problem, Login and the set-scheme sheet fields."],
    expect: "Each field has a stable spoken name.",
  },
  "UI-STEPPER-VALUE": {
    station: "layout",
    do: ["With VoiceOver on, change a stepper (sets or reps)."],
    expect: "The spoken description includes the current value and updates as it changes.",
  },
  "UI-NUMBERPAD-DISABLED-DECIMAL": {
    station: "layout",
    do: ["On a pad where the decimal is unavailable (reps), tap it and reach it with VoiceOver."],
    expect: "It is announced as unavailable and does nothing.",
  },
  "UI-CHART-NONVISUAL-DATA": {
    station: "layout",
    do: ["With VoiceOver on, open an exercise chart in Record."],
    expect: "Every plotted point and week value can be read with its date and unit.",
  },
  "BE-054": {
    station: "layout",
    do: ["With VoiceOver on, send a coach message and wait for the answer."],
    expect: "Thinking, tool wait, completion and errors are each announced once.",
  },

  // check-in, bodyweight, notifications
  "RECORD-BODYWEIGHT-CORRECTION": {
    station: "checkin", integrity: true,
    do: ["Log a standalone weigh-in, then edit it, then remove another one.", "Look at a session weigh-in."],
    expect: "Edits and removal show the same in Record and the trend. A session weigh-in offers no edit/remove.",
  },
  "HEALTH-REDESIGN-SUPERSEDES-READINESS": {
    station: "checkin",
    do: ["Check in twice today with a note, a mood chip and energy."],
    expect: "Both check-ins are kept with their own history.",
  },
  "PL-CHECKIN-CAPTURE": {
    station: "checkin",
    do: ["Open your check-in history by day and time."],
    expect: "Today's check-ins appear in the right time buckets.",
  },
  "HEALTH-CHECKIN-SUBMIT": {
    station: "checkin",
    do: ["Tap Check in several times quickly."],
    expect: "Exactly one check-in is saved.",
  },
  "HEALTH-CHECKIN-NOTE-LIMIT": {
    station: "checkin",
    do: ["Paste a very long text (several thousand characters) into the check-in note."],
    expect: "The note is bounded before saving and the app never claims the server accepted a note it can't.",
  },
  "RECORD-CHECKIN-GRID": {
    station: "checkin",
    do: ["In airplane mode, check in with and without energy at two different times of day. Go online."],
    expect: "Grid, count and details agree offline and after sync, with no duplicates.",
  },
  "PL-CHECKIN-CLOSED": {
    station: "checkin",
    do: ["Report pain on one side, clear that episode, then in the same sheet report new pain on the same side."],
    expect: "The new pain opens a new episode; it never attaches to the one just cleared.",
  },
  "BE-122": {
    station: "checkin",
    do: ["With a set staged in a workout, tap a health/check-in notification.", "Check the app badge with two unread notifications, open one, then bring the app forward."],
    expect: "The check-in sheet opens and the staged set survives. The badge equals unread notifications: opening one clears one, foreground clears all.",
  },

  // plan
  "PL-COPY-FIELDS": {
    station: "plan", integrity: true,
    do: ["Duplicate today's seeded day to a future date. Save it as a template and apply the template to another date."],
    expect: "Both copies keep warmups, ramp order, sections, supersets, timed/done tracking, per-hand entry and units, read back after reopening.",
  },
  "PL-TEMPLATE-FIRST": {
    station: "plan", integrity: true,
    do: ["On an account with no program yet (account B), apply a template for the first time."],
    expect: "Only the intended dated day is created; no extra empty day appears.",
  },
  "PL-SECTION-ATOMIC": {
    station: "plan", integrity: true,
    do: ["On the future day, rename a section, move it, then dissolve it."],
    expect: "Each change lands whole: ramps and supersets never split.",
  },
  "UI-PLAN-DRAFT": {
    station: "plan", integrity: true,
    do: ["Change an exercise from 4 to 5 sets and tap Done planning immediately. Reopen the day."],
    expect: "It shows 5 sets. If the save is refused, the draft stays visible.",
  },
  "UI-PLAN-LOCK": {
    station: "plan", integrity: true,
    do: ["Open a day you trained on in the plan editor."],
    expect: "It explains the day is locked before you type, and offers duplicating to a future day.",
  },
  "PL-ALL-PROGRAMS": {
    station: "plan",
    do: ["Open Program."],
    expect: "Both confirmed programs are reachable; any undated program is identified and navigable.",
  },
  "UI-PROGRAM-PAST": {
    station: "plan",
    do: ["Look at a week with past days in Program."],
    expect: "Past days don't count toward TO GO; earlier work appears under EARLIER.",
  },
  "UI-EXERCISE-COUNT": {
    station: "plan",
    do: ["Compare the exercise count in the day header with the day's contents."],
    expect: "A ramp counts once, each superset member counts, header and section labels agree.",
  },
  "PL-EXERCISE-EQUIPMENT": {
    station: "plan",
    do: ["Create a new custom exercise from the picker."],
    expect: "You must choose equipment; nothing silently becomes dumbbell. The chosen equipment reads back.",
  },
  "PL-EXIT-ROUTE": {
    station: "plan",
    do: ["Open the editor from Program and complete it. Then open it from Train and complete it. Use Back after each."],
    expect: "You return to where you came from (Program on the same date, or Train). Back never reopens the completed editor.",
  },
  "PL-TM-CLOSE": {
    station: "plan",
    do: ["Open Training maxes, change one and close the sheet."],
    expect: "The plan updates without a page reload, and anything staged in an open session survives.",
  },

  // coach
  "PL-COACH-RETRY": {
    station: "coach",
    do: ["Send a coach question, turn on airplane mode before it answers, then tap Retry once online."],
    expect: "The question is sent once (no duplicate turn). An attachment has to be re-attached.",
  },
  "PL-COACH-RECOVERY": {
    station: "coach",
    do: ["Send a question and lock the phone straight away. Reopen the coach after a minute."],
    expect: "It does not say interrupted or invite a paid retry; the answer arrives on the original turn.",
  },
  "PL-COACH-SPEND-DAY": {
    station: "coach",
    do: ["After 17:00 Pacific (UTC rollover), check today's coach spend."],
    expect: "It shows today's spend for your local day, not tomorrow's empty UTC day.",
  },
  "PL-COACH-INVALIDATION": {
    station: "coach",
    do: ["Ask the coach to set a training max and a goal, with the TM sheet and goal list mounted."],
    expect: "Both refresh without a reload; read-only answers don't trigger a refresh; an open session's staged input stays.",
  },
  "PL-MARKDOWN-DELIMITERS": {
    station: "coach",
    do: ["Ask the coach to repeat exactly: goblet_squat_set, 3*5 and 4*6, plus one word in *italics*."],
    expect: "The literal underscores and asterisks show as typed; the italic word is italic.",
  },
  "FB-RESCHEDULE-BULK": {
    station: "coach",
    do: ["Ask the coach to move the unused future day to another date."],
    expect: "The same day moves (no copy). A day you trained on stays locked.",
  },
  "BE-045": {
    station: "coach",
    do: ["Stop a long answer, reopen the coach and send a new question while the old answer finishes."],
    expect: "The new question's placeholder is not replaced by the old answer.",
  },
  "BE-046": {
    station: "coach",
    do: ["Stop an answer, close and reopen the coach."],
    expect: "The completed answer can be fetched without paying again, or discarded on purpose.",
  },
  "BE-047": {
    station: "coach",
    do: ["Watch the spinner after any answer ends."],
    expect: "The spinner stops when the answer ends; it never hangs busy.",
  },
  "BE-053": {
    station: "coach",
    do: ["Send a message with a file attached that fails, reload the app and retry."],
    expect: "The retry asks you to re-attach the file by its original name; it never sends an empty file.",
  },
  "COACH-STREAM-OWNER": {
    station: "coach",
    do: ["Stop question A and immediately send question B."],
    expect: "Late text from A never appears in B's answer; B stays busy until its own answer finishes.",
  },

  // settings
  "PLATFORM-EXPORT-SEMANTICS": {
    station: "settings", integrity: true,
    do: ["Export JSON and CSV. Open them and find today's sets."],
    expect: "Per-hand entry, unit, prescription, RPE, duration and notes match what was logged. A table that fails to export is named, never shown as empty.",
  },
  "PLATFORM-SIGNOUT-ERROR": {
    station: "settings", integrity: true,
    do: ["With a write queued (offline), sign out. Sign back in as A."],
    expect: "The queued write is still there and sends as A. The copy describes what sign-out actually clears.",
  },
  "PLATFORM-BUG-REPORT-DISCLOSURE": {
    station: "settings",
    do: ["Open Report a problem and read the diagnostics disclosure before sending."],
    expect: "It names the workout/account identifiers and error text it includes, and what is sent equals what is shown.",
  },
  "UI-REPORT-COPY": {
    station: "settings",
    do: ["Read the Report a problem instructions."],
    expect: "They describe the current controls (nothing about dragging header buttons).",
  },
  "FEEDBACK-INTAKE-TEST": {
    station: "settings",
    do: ["Send one report titled \"acceptance test\" from Report a problem."],
    expect: "It reaches the feedback list as a test, distinct from real bugs.",
  },
  "UI-NOTIFICATION-PERMISSION": {
    station: "settings",
    do: ["Turn notifications off for the app in iOS Settings, then reopen the app's Settings."],
    expect: "The app shows the real state (OFF or BLOCKED), matching the actual subscription.",
  },
  "BE-125": {
    station: "settings",
    do: ["In airplane mode, turn push OFF in the app. Go online."],
    expect: "It says off locally with the server change pending, then settles once online.",
  },
  "BE-084": {
    station: "settings",
    do: ["Read the build SHA in Settings/About."],
    expect: "It matches the commit that was deployed (compare with the deploy run).",
  },
  "BE-088": {
    station: "settings",
    do: ["Read build version and time in About and in a report preview."],
    expect: "Both name the real source commit and build time.",
  },

  // accounts and devices
  "PLATFORM-CACHE-CLAIM": {
    station: "accounts", integrity: true,
    do: ["Sign out of A and sign in as B on the same phone."],
    expect: "B never sees any of A's plan, sets or notes, even briefly.",
  },
  "PLATFORM-HELD-PRIVACY": {
    station: "accounts", integrity: true,
    do: ["As A in airplane mode, log a set. Sign out and sign in as B (online). Open the queue and export."],
    expect: "A's held row shows as held with names, text and IDs hidden, is absent from B's export, and later sends as A only.",
  },
  "PLATFORM-MULTI-FLUSH-RESURRECT": {
    station: "accounts", integrity: true,
    do: ["Edit the same set note on the phone and on the second device, phone first, both online.", "Reload both."],
    expect: "The newer note wins on both; the older never comes back.",
  },
  "SS-NOTE-FRESHNESS": {
    station: "accounts", integrity: true,
    do: ["Edit a set note on the second device, then reopen the session on the phone."],
    expect: "The phone shows the newer note from the server.",
  },
  "SS-NOTES-MOUNT": {
    station: "accounts", integrity: true,
    do: ["With the session open on the phone, edit a note there, then edit the same note on the second device. Bring the phone forward."],
    expect: "A pending local note is kept; once confirmed, the newer note from the other device shows. Nothing is silently overwritten.",
  },
  "BE-104": {
    station: "accounts", integrity: true,
    do: ["Start a throwaway session on the phone, go to airplane mode and log one set.", "On the second device, discard that session (it looks empty there).", "Bring the phone online."],
    expect: "The session reappears in Record with the set; nothing is lost.",
  },
  "SS-FAILED-READ": {
    station: "accounts", integrity: true,
    do: ["On the second device, which has never opened today's session, go offline and open it."],
    expect: "LOG is disabled with a reason; it never starts numbering sets from zero over sets it could not read.",
  },
  "PL-HISTORY-FAIL": {
    station: "accounts",
    do: ["On the second device offline, expand a history session it has never opened."],
    expect: "It says unavailable with Retry; it never claims no training, and the spinner ends.",
  },
  "PL-FAILED-READ": {
    station: "accounts",
    do: ["On the second device offline, open a plan day it has never opened, then go online and Retry."],
    expect: "Loading ends with unavailable and Retry; Retry loads the right day.",
  },
};

// --- receipts ---------------------------------------------------------------
// Check names are defined in receipts.mjs. A check proves the server-side
// half; where the register asks for more, the item also has another channel.
export const RECEIPT = {
  "BE-001": ["history-guards"],
  "BE-002": ["history-guards"],
  "BE-003": ["definer-functions-closed"],
  "BE-005": ["owner-scoped-parent-fks"],
  "BE-006": ["owner-scoped-parent-fks"],
  "BE-007": ["finite-goal-activity"],
  "BE-008": ["custom-exercise-atomic"],
  "BE-009": ["mcp-health"],
  "BE-040": ["feedback-contract"],
  "BE-041": ["feedback-contract"],
  "BE-042": ["observation-resolution-guard"],
  "BE-049": ["extraction-functions-service-only"],
  "BE-050": ["extraction-functions-service-only"],
  "BE-063": ["sweep-requires-secret"],
  "BE-065": ["push-delivery-private"],
  "BE-066": ["push-delivery-private"],
  "BE-068": ["push-delivery-private"],
  "BE-082": ["definer-functions-closed", "integration-credentials-private"],
  "BE-084": ["served-build"],
  "BE-088": ["served-build"],
  "BE-090": ["coach-unlisted-refused"],
  "BE-098": ["user-timezone-validated"],
  "BE-103": ["history-guards"],
  "BE-104": ["history-guards"],
  "BE-108": ["exercise-actor-stamp"],
  "BE-111": ["extraction-functions-service-only"],
  "BE-018": ["plan-creation-atomic"],
  "PL-CREATE-ATOMIC": ["plan-creation-atomic"],
  "PL-SECTION-ATOMIC": ["plan-edit-atomic"],
  "PL-COACH-SPEND-DAY": ["coach-spend-clock"],
  "PLATFORM-MULTI-FLUSH-RESURRECT": ["set-notes-lww", "session-patch-rpc"],
};

// --- operator ---------------------------------------------------------------
const CI = "A green CI run on main for this revision (the job that covers it), linked as the evidence.";
const DOCS = "Read the named docs against the deployed config; record the doc revision checked.";
const MCP = "From Claude Desktop with the TEST account's MCP token, exercise the tool named in the register acceptance and read the result back.";
const DEPLOYED = "Read back the deployed function's behaviour (Supabase function logs or a direct request with test credentials).";
export const OPERATOR = {
  "SS-TEST-ISOLATION": CI,
  "SS-NODE-PIN": CI,
  "FEEDBACK-INTAKE-TEST": "Read the test report back from the live feedback list (MCP list_feedback) and confirm it is distinguishable from bugs.",
  "PLATFORM-CONSENT-START": "Connect a client through /oauth/consent with pending writes queued on that browser; confirm the stated contract.",
  "PLATFORM-CONSENT-DISCLOSURE": "Connect a client through /oauth/consent and read the copy before Allow.",
  "PLATFORM-SENTRY-CONTEXT": "Trigger a reported error on the test account; read the Sentry event and confirm operation context without private text.",
  "BE-119": "Same Sentry readback as PLATFORM-SENTRY-CONTEXT.",
  "BE-120": "Send one test report from the phone, then compare what Sentry received with what the sheet said it would.",
  "DOCS-CURRENT-CONTRACT-DRIFT": DOCS,
  "BE-085": DOCS,
  "BE-110": DOCS,
  "BE-059": DOCS,
  "BE-106": CI,
  "BE-105": CI,
  "BE-101": "Read the deploy workflow run for a PWA-only push after a failed schema deploy (or the workflow's gating step) and confirm it retried the backend first.",
  "BE-102": CI,
  "BE-087": "Read the first deploy workflow run after the pinning change: `what changed` and `migrations + edge functions` succeed on a contents: read token, `publish PWA`'s gh-pages push succeeds on contents: write, and the receipt line has served_sha equal to sha. Link the run.",
  "BE-089": "Read the first ci workflow runs after the change: the deno.lock frozen step, the coach-eval tests and every `lockfiles unchanged` step pass; a superseded pull-request run shows cancelled while push runs on main do not. Link the runs.",
  "BE-090": CI,
  "BE-056": "Run scripts/coach-eval/fetch-turns.mjs with a malformed user id and confirm it refuses before any query.",
  "BE-013": "On the Mac running the tunnel: confirm the supervisor restarts cleanly after the child writes heavily to stderr (launchd logs).",
  "BE-014": "On the Mac running the relay: disconnect a client mid-stream and confirm the upstream request is cancelled (relay log).",
  "BE-086": "Send a raw POST // to the relay; it answers and the next valid request succeeds.",
  "BE-011": DEPLOYED + " An oversized body to mcp-server (with an MCP token) returns 413.",
  "BE-117": DEPLOYED + " An oversized body to coach from an allowlisted test user returns 413 before any spend.",
  "BE-015": "Read Supabase function logs for one health, one preflight and one discovery request: one correlated event each, no bearer or user content.",
  "BE-017": MCP,
  "BE-018": MCP,
  "BE-019": MCP,
  "BE-021": MCP,
  "BE-023": MCP,
  "BE-024": MCP,
  "BE-025": "List the deployed MCP tools from a client and read the confirmation/live-addition hints.",
  "BE-026": MCP,
  "BE-027": MCP,
  "BE-028": MCP,
  "BE-029": MCP,
  "BE-030": MCP,
  "BE-031": MCP,
  "BE-032": MCP,
  "BE-033": MCP,
  "BE-034": MCP,
  "BE-035": MCP,
  "BE-037": "Change the TEST account's time zone (user_config.tz), then make one MCP call that reports a date; it uses the new zone. Account B's dates stay in B's zone.",
  "BE-043": "From Claude Desktop with the TEST account's MCP token, send submit_feedback twice with the same operation_id: one feedback row, the same id both times, the second marked replayed.",
  "BE-074": "Read the ST-144 Garmin backfill log: every pass reports list_pages and listed, none stalls at the page cap, and the imported activity count matches Garmin Connect for the range.",
  "BE-075": "Read integration_status after a Garmin pull that met a malformed reply (or the backfill log): it is a retryable error and activities_pending_from did not advance.",
  "BE-076": "Read the endurance-sync function log (or the Mac pull log) for a run that met a slow or failed Garmin: the failure names its deadline (\"did not answer ... within\"), the run ends inside its budget, and in a sweep the other athletes' results are present.",
  "BE-077": "Read integration_status after any run whose last_error begins \"Status bookkeeping failed\": last_success_at was not stamped by it, and the next run cleared the error without a second copy of any activity.",
  "BE-078": "With a TEST account's JWT against the deployed function: POST the function root and an unknown path (404), a /backfill with a malformed body (400) and one over 4 KiB (413); a bodyless /poll still answers 200.",
  "BE-079": "With a TEST account's JWT against the deployed function: a /backfill since older than 400 days is 400, and two /poll calls sent at once give one 200 and one 429 with Retry-After.",
  "BE-055": "In the deployed in-app coach (TEST account), ask something that needs a read tool and ask it to draft a program; both work as before. Ask it to forget a memory or delete a program; it says it cannot, because the tool is not offered.",
  "BE-100": "After the migration deploys, run the read-only has_function_privilege query in docs/superpowers/archive/plans/2026-12-09-coach-allowlist-and-grant.md against production: anon false, authenticated and service_role true.",
  "BE-036": "With an ephemeral coach token (the in-app coach), ask it to confirm or delete a confirmed plan or edit an exercise; it is refused.",
  "BE-022": "From Claude Desktop with the TEST account's MCP token (an account not in LIBRARY_EDITORS), ask for update_exercise to rename a shared library row such as Barbell_Squat: it is refused, says nothing was changed, and search_exercises still shows the old name. Renaming one of the TEST account's own custom exercises still works.",
  "BE-038": MCP,
  "BE-039": MCP,
  "BE-042": MCP,
  "BE-092": MCP,
  "BE-094": MCP,
  "BE-008": MCP,
  "BE-048": DEPLOYED + " Coach usage after a failed generation shows the counted estimate.",
  "BE-051": DEPLOYED,
  "BE-052": "Ask the in-app coach a question while memory cannot be read (or read the coach_usage response) and confirm it does not assert no constraints.",
  "BE-057": "Read a stored coach thread (COACH_LOG_CONTENT on) and confirm replay holds the lifter's own words.",
  "BE-058": DEPLOYED + " A long stored conversation still accepts a new turn.",
  "BE-060": DEPLOYED + " Registering a private or loopback push endpoint is refused.",
  "BE-061": DEPLOYED,
  "BE-062": DEPLOYED,
  "BE-069": DEPLOYED,
  "BE-071": "At endurance acceptance (Phase 5): import a provider activity with a bare local timestamp and read back its UTC start.",
  "BE-072": "At endurance acceptance (Phase 5): refresh a corrected provider activity and confirm one row with the owner's name kept.",
  "BE-073": "At endurance acceptance (Phase 5): a new provider backfills independently.",
  "BE-095": DEPLOYED + " A saved set note is picked up by extraction without blocking the save.",
  "BE-115": "Attempt to convert a referenced dated day to a template on the deployed schema (test account); it is refused.",
  "HEALTH-CHECKIN-MEMORY-RETRY": DEPLOYED + " A check-in note extraction that hit 429/503 is retried later without a new check-in.",
};

// --- lab --------------------------------------------------------------------
const STORAGE = "Needs an IndexedDB/storage fault injected at a specific moment; covered by local fault-injection tests only.";
const VOLUME = "Needs more rows than the PostgREST response cap; needs a seeded high-volume test account.";
const RACE = "Needs two writers or reads interleaved at a chosen moment; covered by controlled tests only.";
export const LAB = {
  "SS-SESSION-PAGINATION": VOLUME,
  "PLATFORM-ANON-EMPTY": "Needs auth refresh down while REST is up (partial connectivity).",
  "PLATFORM-CACHE-EPOCH": RACE,
  "PLATFORM-IDB-RECOVERY": "Needs the browser to terminate IndexedDB mid-session.",
  "PLATFORM-POISON-4XX": "Needs a request the server answers 413/415 queued ahead of a normal set.",
  "PLATFORM-PROXY-4XX": "Needs a gateway that answers a direct write with an empty 404; outbox.gateway404.test.ts does it with the real client.",
  "PLATFORM-FLUSH-COALESCE": "Needs a failing transport while ten writes queue; covered by controlled transport tests.",
  "PLATFORM-SETTINGS-CROSS-TAB": "Needs two same-origin contexts sharing localStorage; an installed iOS PWA and Safari do not share it. Use a desktop browser with two tabs.",
  "PLATFORM-GETSESSION-REJECT": "Needs the auth library's initial getSession to reject (storage lock failure).",
  "PLATFORM-NEW-UNKNOWN-OWNER": "Needs a write queued in the window where identity is unknown at boot.",
  "PLATFORM-AUTH-BOOT-ORDER": RACE,
  "PLATFORM-PERSISTED-PROJECT": "Needs two Supabase projects' sessions stored on one device.",
  "PLATFORM-FOREIGN-DEAD-PRIVACY": "Needs another account's dead (refused) rows on the device.",
  "PLATFORM-SESSION-ZERO-UPDATE": "Needs the server to answer a session close with zero affected rows.",
  "PLATFORM-CACHE-POST-FETCH": STORAGE,
  "PLATFORM-ENQUEUE-POST-COMMIT": STORAGE,
  "SS-NEW-WRITE-ACCEPTANCE": "Needs a fault at one chosen request (lost answer, 401, sign-out, IndexedDB abort); write-fault-matrix.test.mjs does it with the real queue and schema.",
  "PLATFORM-RECONCILE-DISCARD": RACE,
  "PLATFORM-OUTBOX-BACKOFF": "Needs a transient failure that recovers with no online event or new write.",
  "PLATFORM-BODYWEIGHT-CACHE-COMMIT": STORAGE,
  "PLATFORM-CROSS-DEVICE-NOTE-TELEMETRY": "Needs the cross-device note read to fail on demand.",
  "PLATFORM-SESSION-CACHE-RETENTION": "Needs inspecting IndexedDB contents after manual and automatic close.",
  "PLATFORM-SETTINGS-PERSIST-RESULT": STORAGE,
  "RECORD-LOG-DISCARD-FILL": VOLUME,
  "RECORD-LOG-SET-COUNT": VOLUME,
  "RECORD-CACHE-SCOPE": RACE,
  "UI-READ-ORDER": RACE,
  "UI-RATING-BEFORE-COMMIT": STORAGE,
  "PL-HISTORY-CACHE": "Needs a server refusal (PGRST) on a warm-cache history read.",
  "PL-ROUTE-RACE": RACE,
  "PL-CREATE-ATOMIC": "The concurrent-create and fault-after-parent halves need real concurrent Postgres callers.",
  "BE-004": "Needs users either side of UTC with boundary-time data on the deployed views.",
  "BE-018": "The concurrency half needs synchronized writers against hosted Postgres.",
  "BE-049": "The concurrent-batch half needs synchronized extraction workers.",
  "BE-050": "Needs a worker killed after claiming a source.",
  "BE-065": "The synchronized-sweep half needs concurrent workers.",
  "BE-066": "The synchronized arm/schedule half needs concurrent callers.",
  "BE-099": "Needs two owner writes to one plan interleaved; plan-confirm-race.test.mjs does it on a throwaway Postgres.",
  "BE-107": "Needs two imports of one activity interleaved; plan-confirm-race.test.mjs does it on a throwaway Postgres.",
  "BE-111": "Needs a crash between fact insert and processed stamp.",
  "BE-113": "Needs a provider activity with contradictory measurements, which cannot be produced on demand; validate-db covers it.",
  "BE-114": "No client writes the referral times yet; validate-db covers both write paths of the table.",
};

// --- diagnostics --------------------------------------------------------------
// Not register items: open Linear issues to observe during the same pass.
// Their result lines are copied to Linear by hand; record.mjs reports them
// but writes nothing to the register.
export const DIAGNOSTICS = [
  {
    id: "ST-113",
    station: "rest",
    title: "AbortError on receipt-evidence reads and rest-alert calls during rest",
    do: [
      "Before pass 1, connect the phone to a Mac and open Safari Web Inspector on the PWA (Develop menu), Console and Network tabs.",
      "During rests in pass 1, watch for \"Fetch is aborted\" on rest-alert schedule/cancel and on \"read exact set receipt evidence\".",
      "For each one note: did it fire about 10 s after the request started (timeoutFetch), when the screen locked or app was hidden (page hide), or when a newer request for the same thing started (superseded)?",
      "After each, check what LAST SET says for that set.",
    ],
    expect: "Write down which of the three causes you saw and whether LAST SET ever stayed ambiguous (not Saved, not Sending, not Needs review) after an aborted read. This may explain SS-CORRECTION-INCIDENT (ST-27).",
  },
  {
    id: "ST-114",
    station: "boot",
    title: "Clock skew: \"JWT issued at future\" after a token refresh",
    do: [
      "In iOS Settings > General > Date & Time, turn off Set Automatically and move the clock about 2 minutes ahead.",
      "Force a token refresh: leave the app over an hour (or sign out and in), then open it and go to a workout so exercise settings load.",
      "Watch Web Inspector for a 401 with \"JWT issued at future\" on \"load exercise settings\" or other reads.",
      "Put the clock back to automatic afterwards.",
    ],
    expect: "Record whether the read failed, whether the app showed \"couldn't refresh\" or a dead/empty read, and whether a retry succeeded. Desired: refresh, retry once, never a dead read.",
  },
];

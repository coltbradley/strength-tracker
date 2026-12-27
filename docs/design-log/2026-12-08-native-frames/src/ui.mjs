// Design-frame primitives for ST-175 / ST-176. Not app code: these build the
// static HTML boards in this folder (`node build.mjs`). Every colour in a
// frame is a PWA role token, lifted verbatim from pwa/src/styles.css at build
// time (build.mjs), so the frames cannot drift from the shipped palette.
//
// Two role aliases are PROPOSED here (spec, owner decision 9): --mod-strength
// and --mod-endurance. They name existing roles (--accent, --info); they add
// no colour. They appear only in charts and in the small modality marks.

export const esc = (s) =>
  String(s).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");

// ---------------------------------------------------------------- CSS ----

export const frameCss = String.raw`
@font-face { font-family: "Chivo"; font-weight: 400 800; font-display: block;
  src: url("../../../pwa/public/fonts/chivo-latin.woff2") format("woff2"); }
@font-face { font-family: "Chivo"; font-weight: 400 800; font-display: block;
  src: url("../../../pwa/public/fonts/chivo-latin-ext.woff2") format("woff2");
  unicode-range: U+0100-02BA, U+1E00-1E9F, U+2113, U+A720-A7FF; }
@font-face { font-family: "Chivo Mono"; font-weight: 400 700; font-display: block;
  src: url("../../../pwa/public/fonts/chivo-mono-latin.woff2") format("woff2"); }

.t-light, .t-dark {
  --mod-strength: var(--accent);
  --mod-endurance: var(--info);
  --mod-other: var(--control-border-color);
}

/* ---- board chrome (documentation, not app UI) ---- */
* { box-sizing: border-box; margin: 0; padding: 0; }
body.board { background: #d4d0db; color: #1c1922; font-family: Chivo, system-ui, sans-serif;
  padding: 40px 48px 64px; -webkit-font-smoothing: antialiased; }
.board > header { max-width: 1500px; margin-bottom: 28px; }
.board h1 { font-size: 30px; font-weight: 800; letter-spacing: -0.02em; }
.board h1 small { font-family: "Chivo Mono", monospace; font-size: 14px; font-weight: 600;
  letter-spacing: 0.12em; text-transform: uppercase; color: #4a4552; margin-left: 12px; }
.board header p { font-size: 15px; line-height: 1.5; margin-top: 8px; color: #2b2731; max-width: 1200px; }
.board h2 { font-size: 20px; font-weight: 800; margin: 40px 0 16px; letter-spacing: -0.01em; }
.rowf { display: flex; flex-wrap: wrap; gap: 44px 44px; align-items: flex-start; }
.frame { display: flex; flex-direction: column; gap: 10px; }
.cap { max-width: 802px; }
.cap b { font-family: "Chivo Mono", monospace; font-size: 14px; letter-spacing: 0.08em;
  background: #1c1922; color: #f3f1f6; padding: 2px 7px; margin-right: 8px; }
.cap .ttl { font-size: 17px; font-weight: 800; }
.cap p { font-size: 14px; line-height: 1.45; color: #2b2731; margin-top: 4px; }
.pair { display: flex; gap: 16px; }
.mac-pair { display: flex; flex-direction: column; gap: 16px; }

/* ---- device: iPhone 393 x 852 ---- */
.ph { width: 393px; height: 852px; border-radius: 46px; overflow: hidden; position: relative;
  background: var(--bg); color: var(--text); font-family: var(--font-sans);
  display: flex; flex-direction: column; box-shadow: 0 0 0 1px rgb(0 0 0 / 0.25);
  -webkit-font-smoothing: antialiased; flex: none; }
.sb { height: 54px; flex: none; display: flex; align-items: center; justify-content: space-between;
  padding: 0 30px 0 44px; font-weight: 700; font-size: 16px; position: relative; }
.sb .isl { position: absolute; left: 50%; top: 11px; transform: translateX(-50%);
  width: 124px; height: 36px; border-radius: 20px; background: #000; }
.sb svg { display: block; }
.sb .ic { display: flex; gap: 6px; align-items: center; }
.ab { height: 56px; flex: none; display: flex; align-items: center; justify-content: space-between;
  padding: 0 var(--gutter); border-bottom: var(--rule-strong); }
.ab .wm { font-family: var(--font-mono); font-weight: 700; font-size: 15px; letter-spacing: var(--track-3); }
.ab .rt { display: flex; align-items: center; gap: 4px; }
.ab .hb { min-width: 44px; min-height: 44px; display: inline-flex; align-items: center;
  justify-content: center; gap: 5px; color: var(--text-dim); font-family: var(--font-mono);
  font-size: 11px; font-weight: 700; letter-spacing: var(--track-2); text-transform: uppercase; }
.ab .sync { width: 34px; height: 34px; border-radius: 50%; border: var(--bw-hair) solid var(--control-border-color);
  display: inline-flex; align-items: center; justify-content: center; }
.ab .back { justify-content: flex-start; color: var(--text); gap: 2px; font-size: 11px; }
.ab .back span { font-size: 20px; line-height: 1; }
.tb { flex: none; display: flex; border-top: var(--rule-strong); padding-bottom: 34px; position: relative; }
.tb a { flex: 1; text-align: center; min-height: 52px; padding: 18px 0 10px; color: var(--text-dim);
  font-family: var(--font-mono); font-size: 11px; font-weight: 700; letter-spacing: var(--track-2);
  text-transform: uppercase; position: relative; text-decoration: none; }
.tb a.on { color: var(--text); }
.tb a.on::before { content: ""; position: absolute; top: 7px; left: 50%; transform: translateX(-50%);
  width: 5px; height: 5px; border-radius: 99px; background: var(--accent); }
.tb .hi, .ph .hi { position: absolute; bottom: 8px; left: 50%; transform: translateX(-50%);
  width: 134px; height: 5px; border-radius: 3px; background: var(--text); }
.sc { flex: 1; min-height: 0; overflow: hidden; padding: 14px var(--gutter) 24px;
  display: flex; flex-direction: column; gap: 12px; position: relative; }
.sc.tight { gap: 10px; }
.sc > *, .main > *, .card > *, .sheet > * { flex-shrink: 0; }
.scrolled { position: absolute; right: 8px; top: 6px; font-family: var(--font-mono); font-size: 11px;
  color: var(--text-dim); letter-spacing: var(--track-1); }

/* ---- type ---- */
.eb { font-family: var(--font-mono); font-size: 11px; font-weight: 600; letter-spacing: var(--track-3);
  text-transform: uppercase; color: var(--text-dim); display: flex; align-items: center; gap: 6px; }
.eb.acc { color: var(--accent-dim); }
.eb.ink { color: var(--text); }
.ttl1 { font-size: 25px; font-weight: 800; letter-spacing: var(--track-tight); line-height: 1.12; }
.ttl2 { font-size: 21px; font-weight: 800; letter-spacing: var(--track-tight); line-height: 1.15; }
.ttl3 { font-size: 16px; font-weight: 700; line-height: 1.25; }
.body { font-size: 14px; line-height: 1.45; }
.sm { font-size: 13px; line-height: 1.45; }
.dim { color: var(--text-dim); }
.mono { font-family: var(--font-mono); }
.meta { font-family: var(--font-mono); font-size: 11px; letter-spacing: var(--track-1); color: var(--text-dim); line-height: 1.5; }
.num { font-family: var(--font-mono); font-weight: 700; }
.cap12 { font-size: 12px; line-height: 1.4; }

/* ---- verdict + focus ---- */
.vd { font-size: 20px; font-weight: 700; letter-spacing: -0.01em; line-height: 1.25; }
.vd .ptr { font-family: var(--font-mono); font-size: 11px; font-weight: 700; letter-spacing: var(--track-2);
  color: var(--text-dim); margin-left: 6px; white-space: nowrap; vertical-align: 2px; }
.vd.safety .g { color: var(--danger); margin-right: 6px; }
.fl { display: flex; flex-direction: column; gap: 3px; }
.fl .l1 { font-family: var(--font-mono); font-size: 11px; font-weight: 700; letter-spacing: var(--track-3);
  text-transform: uppercase; color: var(--accent-dim); }
.fl .l2 { font-size: 13px; color: var(--text-dim); line-height: 1.4; }

/* ---- week strip (PWA port; glyph = modality, fill = done) ---- */
.wk { display: grid; grid-template-columns: repeat(7, 1fr); gap: 2px; }
.wk .c { min-height: 56px; display: flex; flex-direction: column; align-items: center; justify-content: center;
  gap: 4px; border-radius: var(--radius); }
.wk .c.today { background: var(--surface-key); }
.wk .c .d { font-family: var(--font-mono); font-size: 11px; font-weight: 700; color: var(--text-dim); }
.wk .c.today .d { color: var(--text); }
.wk .c .gl { display: flex; gap: 4px; height: 10px; align-items: center; }
.wk .c .n { font-family: var(--font-mono); font-size: 11px; color: var(--text-dim); }
.wk .c .n.rest { letter-spacing: var(--track-1); }

/* modality marks: shape carries the meaning, colour only repeats it */
.mk { display: inline-block; width: 9px; height: 9px; flex: none; }
.mk.s { background: var(--mod-strength); border: 1.5px solid var(--mod-strength); }
.mk.e { background: var(--mod-endurance); border: 1.5px solid var(--mod-endurance); border-radius: 50%; }
.mk.o { background: transparent; }
.mk.s.o { border-color: var(--mod-strength); }
.mk.e.o { border-color: var(--mod-endurance); }

/* ---- cards ---- */
.card { background: var(--surface-card); border: var(--rule-hair); border-radius: var(--radius-card);
  padding: 14px 16px; display: flex; flex-direction: column; gap: 8px; position: relative; }
.card.rail { box-shadow: var(--rail-accent); }
.card.rail-d { box-shadow: inset 3px 0 0 var(--danger); }
.card.flat { background: transparent; }
.row { display: flex; align-items: center; gap: 10px; }
.row.sp { justify-content: space-between; }
.row.top { align-items: flex-start; }
.grow { flex: 1; min-width: 0; }
.cue { display: flex; gap: 8px; font-size: 13px; line-height: 1.45; }
.cue b { font-weight: 700; }
.rc { display: inline-flex; align-items: center; gap: 6px; font-family: var(--font-mono); font-size: 11px;
  font-weight: 700; letter-spacing: var(--track-2); text-transform: uppercase; color: var(--text); }
.rc .ck { width: 16px; height: 16px; border-radius: 50%; border: 1.5px solid var(--text); display: inline-flex;
  align-items: center; justify-content: center; font-size: 11px; }
.rc.dimr { color: var(--text-dim); }
.rc.dimr .ck { border-color: var(--text-dim); }
.steps { font-size: 13px; line-height: 1.5; }
.steps .st { display: flex; gap: 8px; }
.steps .st .k { font-family: var(--font-mono); font-size: 11px; color: var(--text-dim); width: 80px; flex: none;
  letter-spacing: var(--track-1); padding-top: 2px; text-transform: uppercase; }

/* ---- buttons (>= 44 px) ---- */
.bp { min-height: 52px; border-radius: var(--r-card); background: var(--accent); color: var(--text-on-accent);
  font-size: 16px; font-weight: 700; display: flex; align-items: center; justify-content: center; width: 100%; }
.bo { min-height: 48px; border-radius: var(--r-card); border: var(--bw) solid var(--control-border-color);
  color: var(--text); font-size: 15px; font-weight: 700; display: flex; align-items: center; justify-content: center;
  width: 100%; background: transparent; }
.bo.inl, .bp.inl { width: auto; padding: 0 18px; display: inline-flex; }
.bg { min-height: 44px; min-width: 44px; justify-content: center; display: inline-flex; align-items: center; color: var(--text-dim);
  font-family: var(--font-mono); font-size: 11px; font-weight: 700; letter-spacing: var(--track-2); text-transform: uppercase; }
.bg.ink { color: var(--text); }
.chev { min-width: 44px; min-height: 44px; display: inline-flex; align-items: center; justify-content: flex-end;
  color: var(--text-dim); font-size: 22px; line-height: 1; flex: none; }

/* ---- the maintained-modality line ---- */
.ml { background: var(--surface-card); border: var(--rule-hair); border-radius: var(--radius-card);
  padding: 10px 6px 10px 16px; display: flex; align-items: center; gap: 10px; min-height: 64px; position: relative; }
.ml.rail { box-shadow: var(--rail-accent); }
.ml.rail-d { box-shadow: inset 3px 0 0 var(--danger); }
.ml .t { font-size: 15px; font-weight: 700; line-height: 1.3; }
.ml .s { font-size: 13px; color: var(--text-dim); line-height: 1.4; }

/* ---- training-picture panel ---- */
.pic { display: flex; flex-direction: column; }
.pic .r { display: flex; gap: 10px; min-height: 44px; padding: 8px 0; border-top: var(--rule-hair); align-items: baseline; }
.pic .r:last-child { border-bottom: var(--rule-hair); }
.pic .r.rail { box-shadow: var(--rail-accent); padding-left: 10px; }
.pic .r.rail-d { box-shadow: inset 3px 0 0 var(--danger); padding-left: 10px; }
.pic .k { width: 64px; flex: none; font-family: var(--font-mono); font-size: 11px; font-weight: 700;
  letter-spacing: var(--track-2); text-transform: uppercase; color: var(--text-dim); }
.pic .v { font-size: 14px; line-height: 1.4; flex: 1; }
.pic .v .s { display: block; font-size: 12px; color: var(--text-dim); }
.hatch-chip { display: inline-block; width: 18px; height: 10px; vertical-align: -1px;
  background: repeating-linear-gradient(135deg, var(--text-dim) 0 1.5px, transparent 1.5px 4px);
  border: 1px solid var(--text-dim); }

/* ---- segmented ---- */
.segc { display: flex; border: var(--bw-hair) solid var(--control-border-color); border-radius: 10px; overflow: hidden; }
.segc span { flex: 1; min-height: 44px; display: flex; align-items: center; justify-content: center; gap: 6px;
  font-family: var(--font-mono); font-size: 11px; font-weight: 700; letter-spacing: var(--track-2);
  text-transform: uppercase; color: var(--text-dim); }
.segc span + span { border-left: var(--bw-hair) solid var(--control-border-color); }
.segc span.on { background: var(--text); color: var(--bg); }

/* ---- lists ---- */
.lst { display: flex; flex-direction: column; }
.lst .wh { display: flex; justify-content: space-between; gap: 8px; padding: 12px 0 6px; flex-wrap: wrap; }
.ar { display: flex; gap: 10px; padding: 10px 0; min-height: 60px; border-top: var(--rule-hair); align-items: center; }
.ar .dt { width: 40px; flex: none; font-family: var(--font-mono); font-size: 11px; font-weight: 700;
  color: var(--text-dim); text-align: left; line-height: 1.35; letter-spacing: var(--track-1); }
.ar .m { flex: 1; min-width: 0; }
.ar .m .t { font-size: 15px; font-weight: 700; display: flex; align-items: center; gap: 7px; flex-wrap: wrap; }
.ar .m .s { font-family: var(--font-mono); font-size: 11px; color: var(--text-dim); margin-top: 3px; line-height: 1.5; letter-spacing: 0.02em; }
.ar .m .s b { color: var(--text); font-weight: 700; }
.tag { display: inline-flex; align-items: center; font-family: var(--font-mono); font-size: 11px; font-weight: 700;
  letter-spacing: var(--track-1); padding: 1px 6px; border: var(--bw-hair) solid var(--control-border-color);
  border-radius: 4px; color: var(--text-dim); text-transform: uppercase; white-space: nowrap; }
.tag.ink { color: var(--text); border-color: var(--text); }

/* ---- week view rows (TP 3.2) ---- */
.wv { display: flex; flex-direction: column; }
.wv .d { display: grid; grid-template-columns: 34px 1fr; gap: 8px; padding: 7px 0; border-top: var(--rule-hair); min-height: 44px; }
.wv .d .dn { font-family: var(--font-mono); font-size: 11px; font-weight: 700; color: var(--text-dim); padding-top: 3px; letter-spacing: var(--track-1); }
.wv .d.today .dn { color: var(--accent-dim); }
.wv .it { display: flex; align-items: baseline; gap: 6px; font-size: 13px; line-height: 1.5; flex-wrap: wrap; }
.wv .it .k { font-weight: 700; }
.wv .it .q { font-family: var(--font-mono); font-size: 11px; color: var(--text-dim); letter-spacing: 0.02em; }
.wv .it .au { margin-left: auto; font-family: var(--font-mono); font-size: 11px; font-weight: 700; white-space: nowrap; }
.wv .it .au.est { color: var(--text-dim); font-weight: 600; }
.wv .it.plan { color: var(--text-dim); }
.tot { display: flex; flex-direction: column; gap: 0; }
.tot .r { display: grid; grid-template-columns: 64px 1fr; gap: 10px; padding: 8px 0; border-top: var(--rule-hair); min-height: 44px; }
.tot .r .k { font-family: var(--font-mono); font-size: 11px; font-weight: 700; letter-spacing: var(--track-2); text-transform: uppercase; color: var(--text-dim); padding-top: 2px; }
.tot .r .v { font-size: 13px; line-height: 1.5; }
.tot .r .v .s { color: var(--text-dim); font-size: 12px; display: block; }

/* ---- sheet ---- */
.scrim { position: absolute; inset: 0; background: var(--scrim); }
.sheet { position: absolute; left: 0; right: 0; bottom: 0; background: var(--bg-raised); border-radius: var(--r-dock) var(--r-dock) 0 0;
  padding: 10px var(--gutter) 46px; display: flex; flex-direction: column; gap: 12px; }
.sheet .grab { width: 40px; height: 5px; border-radius: 3px; background: var(--rule-strong-color); align-self: center; margin-bottom: 4px; }
.sheet ul { list-style: none; display: flex; flex-direction: column; gap: 6px; }
.sheet li { font-size: 13px; line-height: 1.45; display: flex; gap: 8px; }
.sheet li::before { content: "–"; color: var(--text-dim); flex: none; }

/* ---- RPE keys (0-10 session scale, whole points) ---- */
.rpe { display: grid; grid-template-columns: repeat(6, 1fr); gap: 6px; }
.rpe span { min-height: 44px; border-radius: 10px; background: var(--surface-key); display: flex; align-items: center;
  justify-content: center; font-family: var(--font-mono); font-weight: 700; font-size: 15px; }
.rpe span.on { background: var(--text); color: var(--bg); }

/* ---- summary grid (activity detail) ---- */
.sg { display: grid; grid-template-columns: 1fr 1fr; gap: 0; border-top: var(--rule-hair); }
.sg > div { padding: 9px 0; border-bottom: var(--rule-hair); min-height: 58px; }
.sg > div:nth-child(odd) { padding-right: 10px; border-right: var(--rule-hair); }
.sg > div:nth-child(even) { padding-left: 12px; }
.sg.sg4 { grid-template-columns: repeat(4, 1fr); }
.sg.sg4 > div { padding: 8px 10px; border-right: var(--rule-hair); }
.sg.sg4 > div:nth-child(4n) { border-right: 0; }
.sg .k { font-family: var(--font-mono); font-size: 11px; font-weight: 700; letter-spacing: var(--track-2); text-transform: uppercase; color: var(--text-dim); }
.sg .v { font-size: 19px; font-weight: 800; letter-spacing: var(--track-tight); margin-top: 1px; }
.sg .v small { font-size: 13px; font-weight: 600; color: var(--text-dim); letter-spacing: 0; }
.sg .s { font-size: 12px; color: var(--text-dim); line-height: 1.35; }

/* ---- tables ---- */
table.tb2 { width: 100%; border-collapse: collapse; font-family: var(--font-mono); font-size: 12px; }
table.tb2 th { text-align: right; font-size: 11px; font-weight: 700; color: var(--text-dim); letter-spacing: var(--track-1);
  padding: 6px 4px; border-bottom: var(--rule); text-transform: uppercase; }
table.tb2 td { text-align: right; padding: 7px 4px; border-bottom: var(--rule-hair); }
table.tb2 th:first-child, table.tb2 td:first-child { text-align: left; }

/* ---- charts (SVG reads the role tokens) ---- */
svg.ch { display: block; width: 100%; height: auto; overflow: visible; }
svg.ch text { font-family: var(--font-mono); font-size: 11px; fill: var(--text-dim); }
svg.ch .ax { stroke: var(--rule-strong-color); stroke-width: 1; }
svg.ch .grid { stroke: var(--rule-hair-color); stroke-width: 1; }
svg.ch .l6 { fill: none; stroke: var(--text); stroke-width: 2; }
svg.ch .l7 { fill: none; stroke: var(--text-dim); stroke-width: 1.25; stroke-dasharray: 2 3; }
svg.ch .ln { fill: none; stroke: var(--text); stroke-width: 1.5; stroke-linejoin: round; }
svg.ch .lnd { fill: none; stroke: var(--text-dim); stroke-width: 1.25; }
svg.ch .bs { fill: var(--mod-strength); }
svg.ch .be { fill: var(--mod-endurance); }
svg.ch .bo2 { fill: var(--mod-other); }
svg.ch .band { fill: var(--rule-hair-color); }
svg.ch .band2 { fill: var(--rule-color); opacity: 0.55; }
svg.ch .gap { fill: var(--surface-key); }
svg.ch .area { fill: var(--rule-color); }
svg.ch .xh { stroke: var(--text); stroke-width: 1; stroke-dasharray: 3 3; }
svg.ch .dot { fill: var(--text); }
svg.ch .doto { fill: var(--bg); stroke: var(--text); stroke-width: 1.5; }
svg.ch .zb { fill: var(--control-border-color); }
svg.ch .route { fill: none; stroke: var(--text); stroke-width: 3.5; stroke-linejoin: round; stroke-linecap: round; }
svg.ch .contour { fill: none; stroke: var(--rule-color); stroke-width: 1; }
svg.ch .mapbg { fill: var(--surface-key); }
svg.ch .pin { fill: var(--bg); stroke: var(--text); stroke-width: 2.5; }
svg.ch .pinf { fill: var(--text); }
svg.ch text.ink { fill: var(--text); font-weight: 700; }

/* ---- notes, banners ---- */
.note { border: var(--bw-hair) solid var(--control-border-color); border-radius: var(--radius-card); padding: 10px 6px 10px 14px;
  display: flex; gap: 8px; align-items: flex-start; background: var(--bg-raised); }
.note .x { min-width: 44px; min-height: 44px; display: inline-flex; align-items: center; justify-content: center;
  color: var(--text-dim); font-size: 18px; flex: none; margin-top: -8px; }
.ban { border-top: var(--rule); border-bottom: var(--rule); padding: 9px 0; display: flex; gap: 10px; align-items: flex-start; }
.ban .sp { width: 16px; height: 16px; border-radius: 50%; border: 2px solid var(--text-dim); border-top-color: var(--text); flex: none; margin-top: 2px; }
.attr { font-family: var(--font-mono); font-size: 11px; color: var(--text-dim); letter-spacing: 0.02em; line-height: 1.5; }
.legend { display: flex; flex-wrap: wrap; gap: 4px 12px; font-family: var(--font-mono); font-size: 11px; color: var(--text-dim); }
.legend span { display: inline-flex; align-items: center; gap: 5px; }
.sw { display: inline-block; width: 10px; height: 10px; }
.sw.s { background: var(--mod-strength); } .sw.e { background: var(--mod-endurance); border-radius: 50%; }
.sw.band { background: var(--rule-color); width: 14px; }
.sw.l6 { width: 14px; height: 2px; background: var(--text); } .sw.l7 { width: 14px; height: 0; border-top: 1.5px dotted var(--text-dim); }

/* ---- Mac (desk) ---- */
.mac { width: 1440px; height: 900px; border-radius: 12px; overflow: hidden; background: var(--bg); color: var(--text);
  font-family: var(--font-sans); display: grid; grid-template-columns: 232px 1fr; grid-template-rows: 52px 1fr;
  box-shadow: 0 0 0 1px rgb(0 0 0 / 0.3); position: relative; -webkit-font-smoothing: antialiased; flex: none; }
.mac .tbar { grid-column: 1 / 3; display: flex; align-items: center; gap: 14px; padding: 0 18px; border-bottom: var(--rule-strong); }
.mac .tl { display: flex; gap: 8px; } .mac .tl i { width: 12px; height: 12px; border-radius: 50%; background: var(--rule-strong-color); display: block; }
.mac .tbar .wm { font-family: var(--font-mono); font-weight: 700; font-size: 13px; letter-spacing: var(--track-3); margin-left: 70px; }
.mac .tbar .rt { margin-left: auto; display: flex; gap: 6px; align-items: center; }
.mac .side { border-right: var(--rule-strong); padding: 14px 10px; display: flex; flex-direction: column; gap: 2px; background: var(--surface-dock); }
.mac .side a { min-height: 44px; display: flex; align-items: center; gap: 10px; padding: 0 12px; border-radius: 8px;
  font-size: 14px; font-weight: 600; color: var(--text); text-decoration: none; }
.mac .side a.on { background: var(--surface-key); font-weight: 800; }
.mac .side a .sub { margin-left: auto; font-family: var(--font-mono); font-size: 11px; color: var(--text-dim); }
.mac .side .gh { font-family: var(--font-mono); font-size: 11px; font-weight: 700; letter-spacing: var(--track-3);
  text-transform: uppercase; color: var(--text-dim); padding: 14px 12px 6px; }
.mac .side .foot { margin-top: auto; padding: 10px 12px; font-family: var(--font-mono); font-size: 11px; color: var(--text-dim); line-height: 1.6; }
.mac .main { overflow: hidden; padding: 22px 28px; display: flex; flex-direction: column; gap: 16px; position: relative; }
.mgrid { display: grid; gap: 16px; }
.strip { display: flex; border: var(--rule); border-radius: 10px; overflow: hidden; }
.strip > div { padding: 8px 12px; border-right: var(--rule-hair); font-size: 12px; line-height: 1.4; }
.strip > div:last-child { border-right: none; }
.strip > div.now { background: var(--surface-key); }
.strip .k { font-family: var(--font-mono); font-size: 11px; font-weight: 700; letter-spacing: var(--track-2); text-transform: uppercase; color: var(--text-dim); display: block; }
.strip .now .k { color: var(--accent-dim); }

/* entry-point map */
.emap { display: grid; grid-template-columns: 1fr 64px 1fr; gap: 14px 0; align-items: center; }
.emap .arw { text-align: center; font-family: var(--font-mono); font-size: 20px; color: var(--text-dim); }
.emap .from, .emap .to { min-height: 64px; }
`;

// ----------------------------------------------------------- device ----

const statusIcons = `<span class="ic">
<svg width="18" height="12" viewBox="0 0 18 12" fill="currentColor"><rect x="0" y="8" width="3" height="4" rx="1"/><rect x="5" y="5" width="3" height="7" rx="1"/><rect x="10" y="2.5" width="3" height="9.5" rx="1"/><rect x="15" y="0" width="3" height="12" rx="1"/></svg>
<svg width="16" height="12" viewBox="0 0 16 12" fill="currentColor"><path d="M8 2.2c2.4 0 4.6.9 6.2 2.4l1.3-1.4C13.5 1.3 10.9.2 8 .2S2.5 1.3.5 3.2l1.3 1.4C3.4 3.1 5.6 2.2 8 2.2zm0 3.6c1.4 0 2.7.5 3.7 1.4l1.3-1.4C11.6 4.6 9.9 3.9 8 3.9S4.4 4.6 3 5.8l1.3 1.4c1-.9 2.3-1.4 3.7-1.4zM8 9.4c-.6 0-1.1.2-1.5.6L8 11.8 9.5 10c-.4-.4-.9-.6-1.5-.6z"/></svg>
<svg width="27" height="13" viewBox="0 0 27 13"><rect x="0.5" y="0.5" width="22" height="12" rx="3.5" fill="none" stroke="currentColor" opacity="0.45"/><rect x="2.5" y="2.5" width="16" height="8" rx="2" fill="currentColor"/><rect x="24" y="4.5" width="2" height="4" rx="1" fill="currentColor" opacity="0.45"/></svg>
</span>`;

export function statusBar() {
  return `<div class="sb"><span>9:41</span><span class="isl"></span>${statusIcons}</div>`;
}

const gear = `<svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8"><circle cx="12" cy="12" r="3.2"/><path d="M19.4 15a1.7 1.7 0 0 0 .3 1.8l.1.1a2 2 0 1 1-2.8 2.8l-.1-.1a1.7 1.7 0 0 0-1.8-.3 1.7 1.7 0 0 0-1 1.5V21a2 2 0 1 1-4 0v-.1a1.7 1.7 0 0 0-1.1-1.5 1.7 1.7 0 0 0-1.8.3l-.1.1a2 2 0 1 1-2.8-2.8l.1-.1a1.7 1.7 0 0 0 .3-1.8 1.7 1.7 0 0 0-1.5-1H3a2 2 0 1 1 0-4h.1a1.7 1.7 0 0 0 1.5-1.1 1.7 1.7 0 0 0-.3-1.8l-.1-.1a2 2 0 1 1 2.8-2.8l.1.1a1.7 1.7 0 0 0 1.8.3H9a1.7 1.7 0 0 0 1-1.5V3a2 2 0 1 1 4 0v.1a1.7 1.7 0 0 0 1 1.5 1.7 1.7 0 0 0 1.8-.3l.1-.1a2 2 0 1 1 2.8 2.8l-.1.1a1.7 1.7 0 0 0-.3 1.8V9a1.7 1.7 0 0 0 1.5 1H21a2 2 0 1 1 0 4h-.1a1.7 1.7 0 0 0-1.5 1z"/></svg>`;
const bubble = `<svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><path d="M21 15a2 2 0 0 1-2 2H7l-4 4V5a2 2 0 0 1 2-2h14a2 2 0 0 1 2 2z"/></svg>`;

export function appBar({ back } = {}) {
  if (back) {
    return `<header class="ab"><span class="hb back"><span>‹</span>${esc(back)}</span>
      <span class="rt"><span class="hb">${bubble}Coach</span><span class="hb">${gear}</span></span></header>`;
  }
  return `<header class="ab"><span class="wm">SET</span>
    <span class="rt"><span class="hb"><span class="sync"><svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4"><path d="M5 12.5l4.5 4.5L19 7.5"/></svg></span></span>
    <span class="hb">${bubble}Coach</span><span class="hb">${gear}</span></span></header>`;
}

export const TABS = ["Train", "Program", "Record", "Trends"];

export function tabBar(active) {
  return `<nav class="tb">${TABS.map((t) => `<a class="${t === active ? "on" : ""}">${t}</a>`).join("")}<span class="hi"></span></nav>`;
}

/** iPhone 393 x 852. `tab` null hides the tab bar (pushed screens keep it in
 *  iOS; we keep it except under sheets and onboarding). */
export function phone({ id, theme, tab = "Train", back, body, overlay = "", scClass = "", noBar = false, scrolled = "" }) {
  return `<div class="ph t-${theme}" id="${id}-${theme}">
${statusBar()}
${noBar ? "" : appBar({ back })}
<main class="sc ${scClass}">${scrolled ? `<span class="scrolled">${esc(scrolled)}</span>` : ""}${body}</main>
${tab ? tabBar(tab) : `<span class="hi"></span>`}
${overlay}
</div>`;
}

export const MAC_NAV = [
  ["Today", ""], ["Week", ""], ["Program", ""], ["Record", ""], ["Trends", ""], ["Season", ""], ["Coach", ""],
];

export function mac({ id, theme, nav = "Today", body, overlay = "", recordSub = "" }) {
  const items = MAC_NAV.map(([n]) => `<a class="${n === nav ? "on" : ""}">${n}${n === "Record" && recordSub ? `<span class="sub">${esc(recordSub)}</span>` : ""}</a>`).join("");
  return `<div class="mac t-${theme}" id="${id}-${theme}">
<div class="tbar"><span class="tl"><i></i><i></i><i></i></span><span class="wm">SET</span>
  <span class="rt"><span class="bg">Synced 09:17</span><span class="bg ink">${bubble}&nbsp;Coach</span></span></div>
<aside class="side">${items}
  <div class="foot">Garmin · last pull 09:17<br>via Garmin Connect</div></aside>
<section class="main">${body}</section>
${overlay}
</div>`;
}

// ------------------------------------------------------- components ----

export const mk = (m, filled = true) => `<i class="mk ${m === "lift" ? "s" : "e"}${filled ? "" : " o"}" aria-hidden="true"></i>`;

export function verdict({ text, tone = "plain", ptr = "" }) {
  const g = tone === "safety" ? `<span class="g">⚠</span>` : "";
  return `<div class="vd ${tone}">${g}${esc(text)}${ptr ? `<span class="ptr">${esc(ptr)} ↓</span>` : ""}</div>`;
}

export function focusLine(l1, l2) {
  return `<div class="fl"><span class="l1">${esc(l1)}</span>${l2 ? `<span class="l2">${esc(l2)}</span>` : ""}</div>`;
}

/** days: [{d:'M', n:7, lift:'done'|'plan'|null, run:'done'|'plan'|null, today:bool}] */
export function weekStrip(days) {
  return `<div class="wk" role="list">${days
    .map((x) => {
      const gl = [x.lift ? mk("lift", x.lift === "done") : "", x.run ? mk("run", x.run === "done") : ""].join("");
      const empty = !x.lift && !x.run && !x.unread;
      return `<div class="c${x.today ? " today" : ""}"><span class="d">${x.d}</span><span class="gl">${gl || ""}</span><span class="n${empty ? " rest" : ""}">${empty ? "rest" : x.n}</span></div>`;
    })
    .join("")}</div>`;
}

export const btnP = (t) => `<span class="bp">${esc(t)}</span>`;
export const btnO = (t, inl = false) => `<span class="bo${inl ? " inl" : ""}">${esc(t)}</span>`;
export const chev = `<span class="chev">›</span>`;

export function receipt(text, dim = false) {
  return `<span class="rc${dim ? " dimr" : ""}"><span class="ck">${dim ? "·" : "✓"}</span>${esc(text)}</span>`;
}

export function mline({ mod, label, title, sub, rail = "", extra = "" }) {
  return `<div class="ml${rail ? " " + rail : ""}"><div class="grow">
<div class="eb">${mk(mod)}${esc(label)}</div>
<div class="t">${title}</div>${sub ? `<div class="s">${sub}</div>` : ""}${extra}</div>${chev}</div>`;
}

/** rows: [[key, value, sub?, rail?]] */
export function pic(rows) {
  return `<div class="pic">${rows
    .map(([k, v, s, rail]) => `<div class="r${rail ? " " + rail : ""}"><span class="k">${esc(k)}</span><span class="v">${v}${s ? `<span class="s">${s}</span>` : ""}</span></div>`)
    .join("")}</div>`;
}

export function rpeKeys(on = null) {
  return `<div class="rpe">${Array.from({ length: 11 }, (_, i) => `<span class="${i === on ? "on" : ""}">${i}</span>`).join("")}<span class="dim" style="font-size:11px;letter-spacing:.06em">SKIP</span></div>`;
}

export function segc(items, on) {
  return `<div class="segc">${items.map((i) => `<span class="${i === on ? "on" : ""}">${esc(i)}</span>`).join("")}</div>`;
}

// ------------------------------------------------------------ charts ----

const r1 = (x) => Math.round(x * 10) / 10;
const fmt = (n) => n.toLocaleString("en-GB");

/** Weekly load: stacked lift/run/other, hatched estimate, usual band, two
 *  EWMA lines. Nothing else: no gap-between-lines number, no ratio, no zone
 *  colours (training-picture spec 3.4 "Not drawn"). */
export function loadChart({ id, weeks, w = 323, h = 168, gapFrom = -1, gapTo = -1, gapLabel = "" }) {
  const max = 2600;
  const top = 8, bottom = h - 22, left = 30, right = w;
  const bw = (right - left) / weeks.length;
  const y = (v) => bottom - (v / max) * (bottom - top);
  let s = `<svg class="ch" viewBox="0 0 ${w} ${h}" role="img" aria-label="Weekly load, 26 weeks"><defs>
<pattern id="${id}h" width="4" height="4" patternUnits="userSpaceOnUse" patternTransform="rotate(45)"><rect width="4" height="4" fill="none"/><line x1="0" y1="0" x2="0" y2="4" style="stroke:var(--text-dim)" stroke-width="1.6"/></pattern></defs>`;
  for (const v of [0, 1000, 2000]) s += `<line class="grid" x1="${left}" x2="${right}" y1="${y(v)}" y2="${y(v)}"/><text x="${left - 4}" y="${y(v) + 4}" text-anchor="end">${v === 0 ? "0" : v / 1000 + "k"}</text>`;
  if (gapFrom >= 0) {
    const x0 = left + gapFrom * bw, x1 = left + (gapTo + 1) * bw;
    s += `<rect class="gap" x="${x0}" y="${top}" width="${x1 - x0}" height="${bottom - top}"/><text x="${(x0 + x1) / 2}" y="${top + 12}" text-anchor="middle">${esc(gapLabel)}</text>`;
  }
  weeks.forEach((wk, i) => {
    const x = left + i * bw + bw * 0.18, bwi = bw * 0.64;
    if (wk.band) s += `<rect class="band2" x="${left + i * bw}" width="${bw}" y="${y(wk.band[1])}" height="${y(wk.band[0]) - y(wk.band[1])}"/>`;
    let acc = 0;
    for (const [k, cls] of [["lift", "bs"], ["run", "be"], ["other", "bo2"]]) {
      const v = wk[k] || 0;
      if (!v) continue;
      s += `<rect class="${cls}" x="${r1(x)}" width="${r1(bwi)}" y="${r1(y(acc + v))}" height="${r1(y(acc) - y(acc + v))}"/>`;
      acc += v;
    }
    if (wk.est) s += `<rect x="${r1(x)}" width="${r1(bwi)}" y="${r1(y(acc + wk.est))}" height="${r1(y(acc) - y(acc + wk.est))}" fill="url(#${id}h)" style="stroke:var(--text-dim)" stroke-width="0.8"/>`;
  });
  const line = (key, cls, dashFrom = -1, dashTo = -1) => {
    let d = "", d2 = "";
    weeks.forEach((wk, i) => {
      if (wk[key] == null) return;
      const p = `${r1(left + i * bw + bw / 2)},${r1(y(wk[key]))}`;
      const dashed = i >= dashFrom && i <= dashTo;
      d += (d ? "L" : "M") + p;
      if (dashed) d2 += (d2 && i > dashFrom ? "L" : "M") + p;
    });
    return `<path class="${cls}" d="${d}"/>` + (d2 ? `<path class="${cls}" d="${d2}" style="stroke:var(--bg);stroke-dasharray:3 4;stroke-width:2.2"/>` : "");
  };
  s += line("ewma7", "l7") + line("ewma42", "l6", gapFrom, gapTo + 2);
  s += `<line class="ax" x1="${left}" x2="${right}" y1="${bottom}" y2="${bottom}"/>`;
  const months = ["Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
  months.forEach((m, i) => (s += `<text x="${left + (i * 4.33 + 1) * bw}" y="${h - 6}">${m}</text>`));
  s += `<text x="0" y="${top + 2}" style="font-size:11px">AU</text></svg>`;
  return s;
}

export function loadLegend() {
  return `<div class="legend"><span><i class="sw s"></i>lift</span><span><i class="sw e"></i>run</span><span><i class="hatch-chip"></i>estimate</span><span><i class="sw band"></i>usual range</span><span><i class="sw l6"></i>6-week load</span><span><i class="sw l7"></i>7-day load</span></div>`;
}

/** 26 illustrative weeks. lead: 'lift' | 'run' | 'both' */
export function weeksFor(lead) {
  const out = [];
  let e42 = 1300, e7 = 1300;
  for (let i = 0; i < 26; i++) {
    const t = i / 25;
    const wave = Math.sin(i * 0.9) * 120;
    let lift, run, other = i % 5 === 2 ? 90 : 0;
    if (lead === "lift") { lift = 820 + 260 * t + wave; run = 380 - 80 * t + (i % 3) * 30; }
    else if (lead === "run") { lift = 300 + (i % 2) * 60; run = 900 + 700 * t + wave; }
    else { lift = 560 + (i % 3) * 40 + wave * 0.5; run = 700 + 300 * t + wave * 0.6; }
    const gap = i >= 13 && i <= 16;
    if (gap) { lift = i === 13 ? lift * 0.5 : 0; run = i === 16 ? run * 0.3 : 0; other = 0; }
    const est = !gap && i % 4 === 1 ? 180 : !gap && i === 25 ? 210 : 0;
    const total = lift + run + other + est;
    e42 = e42 + (total - e42) / 6; e7 = total * 0.6 + e7 * 0.4;
    const band = i >= 3 && !gap && i !== 17 && i !== 18 ? [Math.round(1150 + 300 * t), Math.round(1650 + 380 * t)] : null;
    out.push({ lift: Math.round(lift), run: Math.round(run), other, est, band, ewma42: Math.round(e42), ewma7: Math.round(e7) });
  }
  return out;
}

/** Small multiples on ONE time axis (activity detail). */
export function multiChart({ w = 357, rows, dur = 160, xh = 72, readout = "", compact = false }) {
  const left = 44, right = w - 4, rowH = compact ? 42 : 58, gapH = 18, pad = 14;
  const H = pad + rows.length * (rowH + gapH) + 8;
  const x = (t) => left + (t / dur) * (right - left);
  let s = `<svg class="ch" viewBox="0 0 ${w} ${H}" role="img" aria-label="Heart rate, pace, elevation and power on one time axis">`;
  rows.forEach((r, i) => {
    const y0 = pad + i * (rowH + gapH), y1 = y0 + rowH;
    s += `<text x="0" y="${y0 + 10}" class="ink">${esc(r.label)}</text><text x="0" y="${y0 + 24}">${esc(r.unit)}</text>`;
    s += `<line class="grid" x1="${left}" x2="${right}" y1="${y0}" y2="${y0}"/><line class="ax" x1="${left}" x2="${right}" y1="${y1}" y2="${y1}"/>`;
    if (r.missing) {
      s += `<text x="${(left + right) / 2}" y="${(y0 + y1) / 2 + 4}" text-anchor="middle" class="ink">${esc(r.missing)}</text>`;
      return;
    }
    const lo = r.lo, hi = r.hi;
    const yv = (v) => (r.invert ? y0 + ((v - lo) / (hi - lo)) * rowH : y1 - ((v - lo) / (hi - lo)) * rowH);
    let d = "";
    r.data.forEach(([t, v], j) => (d += (j ? "L" : "M") + r1(x(t)) + "," + r1(yv(v))));
    if (r.area) s += `<path class="area" d="${d}L${r1(x(r.data.at(-1)[0]))},${y1}L${r1(x(r.data[0][0]))},${y1}Z"/>`;
    s += `<path class="ln" d="${d}"/>`;
    if (r.scale) s += `<text x="${right}" y="${y0 - 4}" text-anchor="end">${esc(r.scale)}</text>`;
  });
  const yb = H - 2;
  for (let t = 0; t <= dur; t += dur / 4) s += `<text x="${x(t)}" y="${yb}" text-anchor="${t === 0 ? "start" : t === dur ? "end" : "middle"}">${Math.floor(t / 60)}:${String(Math.round(t % 60)).padStart(2, "0")}</text>`;
  if (xh != null) s += `<line class="xh" x1="${x(xh)}" x2="${x(xh)}" y1="${pad - 6}" y2="${H - 16}"/>`;
  s += `</svg>`;
  return s + (readout ? `<div class="meta" style="color:var(--text)">${readout}</div>` : "");
}

/** Synthetic trail run, 160 min: three climbs. */
export function trailSeries(dur = 160) {
  const elev = [], hr = [], pace = [], pow = [], pow2 = [];
  for (let t = 0; t <= dur; t += 2) {
    const e = 420 + 260 * Math.max(0, Math.sin((t / dur) * Math.PI * 3 - 0.4)) + 80 * Math.sin(t / 9) + t * 0.9;
    const prev = elev.length ? elev.at(-1)[1] : e;
    const grade = (e - prev) / 2;
    elev.push([t, e]);
    hr.push([t, Math.min(166, Math.max(118, 128 + grade * 1.4 + (t > 10 ? 10 : t) + t * 0.05))]);
    pace.push([t, Math.min(11, Math.max(4.9, 6.2 + grade * 0.09))]);
    const p = Math.max(170, 238 + grade * 2.6);
    pow.push([t, p]); pow2.push([t, p * 1.055]);
  }
  return { elev, hr, pace, pow, pow2 };
}

export function treadSeries(dur = 40) {
  const hr = [], pace = [];
  for (let t = 0; t <= dur; t += 1) {
    hr.push([t, 122 + Math.min(18, t * 1.2) + Math.sin(t / 3) * 2]);
    pace.push([t, t < 5 ? 6.3 : t > 35 ? 6.2 : 5.55 + Math.sin(t / 4) * 0.05]);
  }
  return { hr, pace };
}

/** Time in zone: one neutral fill, minutes printed; no colour zones. */
export function zoneBars({ w = 357, zones, notEvaluable = "" }) {
  if (notEvaluable) return `<div class="card flat" style="padding:12px 14px"><div class="ttl3">Not evaluable</div><div class="sm dim">${notEvaluable}</div></div>`;
  const max = Math.max(...zones.map((z) => z[1]));
  const left = 92, right = w - 58, rowH = 24;
  let s = `<svg class="ch" viewBox="0 0 ${w} ${zones.length * rowH + 4}" role="img" aria-label="Time in heart-rate zone">`;
  zones.forEach(([z, m, rng], i) => {
    const y = i * rowH + 3;
    s += `<text x="0" y="${y + 13}" class="ink">${z}</text><text x="24" y="${y + 13}">${esc(rng)}</text>`;
    s += `<rect class="zb" x="${left}" y="${y + 3}" height="14" width="${Math.max(2, ((right - left) * m) / max)}"/>`;
    s += `<text x="${w}" y="${y + 13}" text-anchor="end">${m} min</text>`;
  });
  return s + `</svg>`;
}

/** Route drawn from an example; storage undecided (ST-177). */
export function routeMap({ w = 357, h = 190, note = true }) {
  let s = `<div style="position:relative"><svg class="ch" viewBox="0 0 ${w} ${h}" role="img" aria-label="Route map (illustrative)" style="border-radius:14px;overflow:hidden">
<rect class="mapbg" x="0" y="0" width="${w}" height="${h}" rx="14"/>`;
  for (let k = 0; k < 7; k++) {
    const cx = w * 0.55, cy = h * 0.5;
    s += `<ellipse class="contour" cx="${cx + k * 6}" cy="${cy - k * 3}" rx="${30 + k * 26}" ry="${18 + k * 14}" transform="rotate(-18 ${cx} ${cy})"/>`;
  }
  const pts = [[40, 150], [62, 128], [70, 100], [96, 86], [128, 92], [150, 70], [178, 52], [214, 46], [246, 62], [270, 88], [296, 104], [312, 132], [286, 156], [248, 160], [204, 150], [170, 160], [130, 166], [88, 162], [52, 158]];
  s += `<path class="route" d="M${pts.map((p) => p.join(",")).join("L")}"/>`;
  s += `<circle class="pin" cx="40" cy="150" r="7"/><circle class="pinf" cx="40" cy="150" r="3"/>`;
  [[96, 86, "5"], [214, 46, "10"], [312, 132, "15"], [170, 160, "20"]].forEach(([x, y, k]) => (s += `<text x="${x + 8}" y="${y - 6}" class="ink">${k}</text>`));
  s += `</svg>`;
  if (note) s += `<div class="tag ink" style="position:absolute;left:10px;top:10px;background:var(--bg-raised);text-transform:none;letter-spacing:0">Illustrative · route storage undecided (ST-177)</div>`;
  return s + `</div>`;
}

/** 28-day trend with the athlete's own band (mean ± 0.5 SD) and the 7-day
 *  mean. Missing days are gaps, never zeros. */
export function bandSpark({ w = 323, h = 74, vals, band, lo, hi, mean7, origins }) {
  const left = 2, right = w - 2, top = 6, bottom = h - 16;
  const x = (i) => left + (i / (vals.length - 1)) * (right - left);
  const y = (v) => bottom - ((v - lo) / (hi - lo)) * (bottom - top);
  let s = `<svg class="ch" viewBox="0 0 ${w} ${h}" role="img">`;
  s += `<rect class="band2" x="${left}" width="${right - left}" y="${y(band[1])}" height="${y(band[0]) - y(band[1])}"/>`;
  let d = "";
  vals.forEach((v, i) => {
    if (v == null) { d += " "; return; }
    d += (d.endsWith(" ") || !d ? "M" : "L") + r1(x(i)) + "," + r1(y(v));
  });
  s += `<path class="lnd" d="${d.replace(/ +/g, " ")}"/>`;
  vals.forEach((v, i) => {
    if (v == null) return;
    const o = origins ? origins[i] : "g";
    s += o === "m" ? `<circle class="doto" cx="${r1(x(i))}" cy="${r1(y(v))}" r="3"/>` : `<circle class="dot" cx="${r1(x(i))}" cy="${r1(y(v))}" r="2.3"/>`;
  });
  if (mean7 != null) s += `<line class="ln" x1="${x(vals.length - 7)}" x2="${x(vals.length - 1)}" y1="${y(mean7)}" y2="${y(mean7)}" style="stroke-width:2.5"/>`;
  s += `<text x="${left}" y="${h - 2}">28 days ago</text><text x="${right}" y="${h - 2}" text-anchor="end">today</text></svg>`;
  return s;
}

/** Simple weekly bars (Legs card etc.), neutral fill + one series. */
export function weeklyBars({ w = 323, h = 92, vals, cls = "be", env = null, max }) {
  const left = 30, right = w, top = 6, bottom = h - 18;
  const m = max || Math.max(...vals.map((v) => v || 0), ...(env || [0])) * 1.1;
  const bw = (right - left) / vals.length;
  const y = (v) => bottom - (v / m) * (bottom - top);
  let s = `<svg class="ch" viewBox="0 0 ${w} ${h}" role="img">`;
  s += `<line class="grid" x1="${left}" x2="${right}" y1="${y(m / 2)}" y2="${y(m / 2)}"/><text x="${left - 4}" y="${y(m / 2) + 4}" text-anchor="end">${fmt(Math.round(m / 2))}</text>`;
  vals.forEach((v, i) => {
    if (v == null) return;
    s += `<rect class="${cls}" x="${r1(left + i * bw + bw * 0.2)}" width="${r1(bw * 0.6)}" y="${r1(y(v))}" height="${r1(bottom - y(v))}"/>`;
  });
  if (env) {
    let d = "";
    env.forEach((v, i) => (d += (i ? "L" : "M") + r1(left + i * bw + bw / 2) + "," + r1(y(v))));
    s += `<path class="l7" d="${d}" style="stroke:var(--text);stroke-dasharray:4 3"/>`;
  }
  s += `<line class="ax" x1="${left}" x2="${right}" y1="${bottom}" y2="${bottom}"/>`;
  s += `<text x="${left}" y="${h - 3}">26 wk ago</text><text x="${right}" y="${h - 3}" text-anchor="end">this wk</text></svg>`;
  return s;
}

/** e1RM line with a ±5% band around a rolling median. */
export function e1rmSpark({ w = 150, h = 46, vals }) {
  const lo = Math.min(...vals) * 0.92, hi = Math.max(...vals) * 1.06;
  const x = (i) => 2 + (i / (vals.length - 1)) * (w - 4);
  const y = (v) => h - 4 - ((v - lo) / (hi - lo)) * (h - 8);
  const med = vals.map((_, i) => { const s = vals.slice(Math.max(0, i - 2), i + 1).sort((a, b) => a - b); return s[Math.floor(s.length / 2)]; });
  let up = "", dn = "";
  med.forEach((m, i) => { up += (i ? "L" : "M") + r1(x(i)) + "," + r1(y(m * 1.05)); });
  [...med].reverse().forEach((m, j) => { const i = med.length - 1 - j; dn += "L" + r1(x(i)) + "," + r1(y(m * 0.95)); });
  let d = "";
  vals.forEach((v, i) => (d += (i ? "L" : "M") + r1(x(i)) + "," + r1(y(v))));
  return `<svg class="ch" viewBox="0 0 ${w} ${h}" style="width:${w}px" role="img"><path class="band2" d="${up}${dn}Z"/><path class="ln" d="${d}"/><circle class="dot" cx="${x(vals.length - 1)}" cy="${y(vals.at(-1))}" r="3"/></svg>`;
}

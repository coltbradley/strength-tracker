-- Running intensity, part 1: the rr stream channel (ST-125, TP-6). Branch:
-- feat/tp6-running-intensity. Spec: docs/superpowers/specs/2026-12-07-
-- training-picture-and-coach-state.md sections 4.3 (AeT by DFA-alpha1 needs
-- an RR channel) and 8 ("activity_streams.channel: widened with rr").
-- Decision: docs/decisions.md 2026-12-08 "Running intensity (TP-6, ST-125)".
--
-- rr is the beat-to-beat interval series a chest strap records (FIT `hrv`
-- messages), in milliseconds. It is a MEASUREMENT like every other channel:
-- the sync writes it from the raw file (endurance-sync/parse.ts) and nobody
-- else does (no insert or update policy, as before).
--
-- It is the one channel NOT index-aligned with 'time': it has one element per
-- heartbeat, not per record, and its own clock is the running sum of the
-- intervals. So it has no stride (stride_s NULL) and its unit is always ms.
-- A beat the strap marked invalid is a NULL element, never zero, and keeps its
-- place in the sequence (dropping it would shift every later interval). At
-- most 20,000 beats are kept, the FIRST 20,000 (about 2 h at 165 bpm): beats
-- cannot be decimated the way samples are, because every DFA window needs
-- consecutive intervals.
--
-- activity_streams is never synced (sync.never_sync: samples are fetched on
-- demand), so no stream shape changes here.

alter table activity_streams drop constraint activity_streams_channel_check;
alter table activity_streams add constraint activity_streams_channel_check check (channel in (
  'time','distance','heart_rate','speed','power','cadence',
  'altitude','gct','gct_balance','vertical_oscillation',
  'vertical_ratio','step_length','temperature','rr'));

alter table activity_streams add constraint activity_streams_rr_shape
  check (channel <> 'rr' or (unit = 'ms' and stride_s is null));

comment on table activity_streams is
  'Per-channel sample arrays decoded from the raw FIT, index-aligned with the '
  '''time'' channel, except rr: beat-to-beat intervals in ms, one per heartbeat, '
  'timed by their own running sum (no stride). Measurements; derived summaries are views.';

-- Native sync: a hidden duplicate activity reaches the device, with its link
-- (ST-167). Branch: feat/sync-duplicate-links.
--
-- A note, a coach's proposed note or a race can name the copy of a run that a
-- better copy later hid. v_activity_annotations, v_activity_annotation_proposals
-- and v_race_debriefs follow duplicate_of from there to the run that counts.
-- The stream left hidden copies out, so a device could not follow it, and a
-- local answer lost the note without saying so.
--
-- The stream now leaves out only what is discarded and links to nothing. A
-- hidden copy arrives as the row it is, duplicate_of included. The device
-- applies v_live_activities' own filter, as the server's views do. The options
-- and why this one: docs/decisions.md, 2026-12-22 "The sync sends hidden
-- duplicates".
--
-- What reaches a device that has synced already, with no new trigger: marking,
-- regrouping, un-hiding and a new canonical row are each an UPDATE of the
-- copy, which writes its change entry (a hard delete of the canonical row
-- does too: the foreign key's `set null` is an UPDATE). A copy discarded
-- while hidden still ships, because the server follows its link as well.
--
-- No table, view, function or grant is added. RLS is unchanged and stays the
-- only read boundary: these are the athlete's own rows, and activity_laps
-- already sent the laps of hidden copies.

select sync.register('activities', 'my_endurance', 'owner', '{id}', '{}',
                     't.discarded_at is null or t.duplicate_of is not null');

-- Re-pull: a copy that was hidden before today has an entry that devices are
-- already past (they were sent a tombstone), and this filter writes no other.
select sync.stream_changed('my_endurance', true,
  'ST-167: activities now includes hidden duplicates; copies hidden before this have entries behind the watermark');

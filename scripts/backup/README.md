# Backups and the restore drill (ST-189)

The database is the only copy of each lifter's training record. Supabase's
own backups live in the same account as the project, so these scripts keep a
second copy outside it, encrypted, and prove it restores. The runbook (what
to do and when, and the recorded drill) is in
[`docs/deploy.md`, "Backups and the restore drill"](../../docs/deploy.md#backups-and-the-restore-drill).

| File | What it does |
| --- | --- |
| `backup.mjs` | One encrypted copy: roles, schema, data, Storage policies, pg_cron jobs and every raw activity file, plus a manifest with row counts. Reads only. |
| `restore-drill.mjs` | Restores a copy into a fresh local `supabase start` stack and checks it against the manifest: counts, schema, grants, invariants, every view and a personal export as a restored lifter. |
| `run.sh` | The Mac mini wrapper: settings from a 0600 file, the two secrets from the Keychain, then `backup.mjs`. |
| `install.sh` | The LaunchAgent: daily at 03:41 and once on wake for a missed night. `--print`, `--uninstall`. |
| `backup.env.example` | The settings file's shape. Placeholders only. |
| `seed-drill-source.mjs` | Seeds the repo's LOCAL stack like production, to drill without production data. |
| `local-stack.mjs` | Local-stack helpers (status, user tokens, Storage); refuses anything not on loopback. |
| `lib.mjs`, `backup.test.mjs` | Shared code and its tests (`node --test scripts/backup/backup.test.mjs`). |

## What a run writes

```
<BACKUP_DEST>/
  strength-backup-2026-12-08T17-15-09Z/
    roles.sql.gz.age             project roles and memberships, no passwords
    schema.sql.gz.age            every app schema (pg_dump --schema-only, platform schemas out)
    data.sql.gz.age              every row (pg_dump --data-only), auth and storage metadata included
    storage-policies.sql.gz.age  the app's policies on storage.objects
    cron-jobs.sql.gz.age         the pg_cron schedules
    manifest.json.age            versions, migrations, fingerprint, row counts, object list
    COMPLETE                     sha256 of each file above; written last
  objects/
    <sha256>.age, <sha256>.sha256   raw activity files, shared across runs
```

Nothing is written in plaintext: pg_dump streams through gzip into age.
`COMPLETE` and the `.sha256` sidecars hold hashes only. Object names are
hashes of bucket, path, etag and size, so the store reveals no user ids or
file names. A folder without `COMPLETE` is an interrupted run: the drill
refuses it, and the next run deletes it after a day.

Not in a copy, on purpose:
- **Vault secrets.** They are encrypted with a key only the original project
  holds. After a restore the owner re-enters them (`docs/deploy.md`).
- **Sessions and refresh tokens.** A copy lives for months. Everyone signs in
  again after a restore, and so do MCP clients.
- **pg_net's queue and responses**, and pg_cron's run history.

## Keys: age

[age](https://age-encryption.org) encrypts to a public key. The machine
taking backups holds only public keys, so a stolen Mac mini or a leaked
destination reveals nothing.

1. Make two identities on a trusted machine (not the Mac mini):
   ```bash
   age-keygen -o strength-backup-primary.key
   ```
   ```bash
   age-keygen -o strength-backup-recovery.key
   ```
   Each prints its public key (`age1...`).
2. Store each identity (`AGE-SECRET-KEY-1...`) in the password manager. Print
   the recovery identity and keep the paper away from the Mac mini. Then
   delete the files.
3. Put both public keys in `BACKUP_AGE_RECIPIENTS`. Either identity decrypts
   a copy, so losing one is not losing the backups.
4. For a drill or a restore, bring an identity onto the machine doing it, in
   a 0600 file. Point `--identity` at it, then delete it afterwards.

Losing both identities makes every copy unreadable. Rotating means a new
identity and new copies: old copies stay readable with the old identity
until they age out.

## Set up the Mac mini

The decision record (`docs/decisions.md`, 2026-12-08) explains why this runs
on the Mac mini and not in GitHub Actions.

1. `brew install age postgresql@17` (pg_dump must be at least the server's
   major version; the project runs Postgres 17).
2. Keychain items, entered at a prompt so they never reach argv or history:
   ```bash
   security add-generic-password -a "$USER" -s strength-tracker-backup-db-url -w
   ```
   ```bash
   security add-generic-password -a "$USER" -s strength-tracker-backup-storage-key -w
   ```
   - The first is the session-pooler connection string from Dashboard >
     Connect, with the database password.
   - The second is a secret key (`sb_secret_...`). It is used only to list
     and download Storage objects.
   - Both are full-access credentials. A dedicated read-only database role
     would be narrower; see `docs/deploy.md` for that follow-up.
3. `cp scripts/backup/backup.env.example "$HOME/Library/Application Support/strength-tracker/backup.env"`,
   `chmod 600` it, and fill in the destination, the public keys and the
   project URL. **OWNER TODO:** where the copy lives (`BACKUP_DEST`); see
   `docs/deploy.md`.
4. Run `scripts/backup/run.sh` by hand once. It prints one JSON line;
   `"status":"ok"` means a complete run.
5. `scripts/backup/install.sh` from the main checkout, not a worktree.

The login keychain must be unlocked, so the Mac stays logged in. A
LaunchAgent runs only in a logged-in session. The log is
`~/Library/Logs/strength-tracker/backup.log`, JSON lines with no secrets.

## The drill

```bash
BACKUP_AGE_IDENTITY=/path/to/identity.key \
  node scripts/backup/restore-drill.mjs --backup <BACKUP_DEST> --report /tmp/drill.json
```

- It needs Docker and the Supabase CLI, and uses ports 55320-55329 (not the
  repo's 543xx).
- It restores the newest complete run, checks it, and removes the drill stack
  (`--keep-stack` leaves it running to look around).
- Exit 0 means every check passed.
- Postgres tools come from `PATH`, `PG_BINDIR`, or a Postgres image via
  `PG_DOCKER_IMAGE` (e.g. `public.ecr.aws/supabase/postgres:17.11.0.006`).

To drill without production data:

```bash
supabase start && supabase db reset
```
```bash
node scripts/backup/seed-drill-source.mjs
```

Then point `backup.mjs` at the local stack (`supabase status` gives the URL
and key) and drill that copy, as `docs/deploy.md` records.

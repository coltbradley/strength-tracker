// Shared pieces of the backup (backup.mjs) and the restore drill
// (restore-drill.mjs), ST-189. No dependencies beyond Node 22: Postgres is
// reached through its own command-line tools (pg_dump, pg_dumpall, psql), run
// either from PG_BINDIR or from a Postgres container image (PG_DOCKER_IMAGE),
// and encryption is age (https://age-encryption.org).
//
// Credentials never travel in argv, where `ps` would show them: a connection
// string is split into PG* environment variables for the child process.
import { spawn } from "node:child_process";
import { createHash } from "node:crypto";
import { Transform } from "node:stream";

export const BACKUP_FORMAT = "strength-tracker-backup";
export const BACKUP_FORMAT_VERSION = 1;

/** Schemas the platform owns and recreates in a new project. The same list
 *  `supabase db dump` excludes from a schema dump (CLI 2.122, --dry-run). */
export const PLATFORM_SCHEMAS = [
  "information_schema", "pg_*", "_analytics", "_realtime", "_supavisor", "auth", "etl", "extensions",
  "pgbouncer", "realtime", "storage", "supabase_functions", "supabase_migrations", "cron", "dbdev",
  "graphql", "graphql_public", "net", "pgmq", "pgsodium", "pgsodium_masks", "pgtle", "repack", "tiger",
  "tiger_data", "timescaledb_*", "_timescaledb_*", "topology", "vault",
];

/** Schemas left out of the DATA dump. `supabase db dump --data-only` keeps
 *  auth, storage, cron and supabase_functions rows (they are the accounts,
 *  file metadata and schedules); so do we. Added here: net (pg_net's request
 *  queue and responses; restoring the queue would replay HTTP calls). Vault is
 *  excluded because its secrets are encrypted with a key only the original
 *  project holds; they are re-entered by hand after a restore (docs/deploy.md). */
export const DATA_EXCLUDED_SCHEMAS = [
  "information_schema", "pg_*", "graphql", "graphql_public", "pgsodium", "pgsodium_masks", "pgtle", "repack",
  "tiger", "tiger_data", "timescaledb_*", "_timescaledb_*", "topology", "vault", "etl", "extensions",
  "pgbouncer", "realtime", "supabase_migrations", "_analytics", "_realtime", "_supavisor", "net",
];

/** Tables left out of the data dump although their schema is in it. The first
 *  three are the platform's own migration ledgers (as the CLI does); the rest
 *  are live credentials and transient state. A backup lives for months, so it
 *  carries no session or refresh token: after a restore everyone signs in
 *  again with an emailed code, and MCP clients sign in again. */
export const DATA_EXCLUDED_TABLES = [
  "auth.schema_migrations", "storage.migrations", "supabase_functions.migrations",
  "auth.sessions", "auth.refresh_tokens", "auth.mfa_amr_claims", "auth.one_time_tokens", "auth.flow_state",
  "auth.mfa_challenges", "auth.saml_relay_states", "auth.oauth_authorizations", "auth.oauth_client_states",
  "auth.webauthn_challenges", "auth.scim_tokens",
  "storage.s3_multipart_uploads", "storage.s3_multipart_uploads_parts", "storage.buckets_vectors",
  "storage.vector_indexes", "cron.job_run_details",
];

/** Roles the platform creates; a roles dump keeps only the project's own. */
const RESERVED_ROLES =
  "anon|authenticated|authenticator|cli_login_.*|dashboard_user|pgbouncer|postgres|service_role|supabase_.*|pgsodium_keyholder|pgsodium_keyiduser|pgsodium_keymaker|pgtle_admin";

const PG_ENV_KEYS = ["PGHOST", "PGPORT", "PGUSER", "PGPASSWORD", "PGDATABASE", "PGSSLMODE", "PGSSLROOTCERT", "PGAPPNAME", "PGOPTIONS"];

export class BackupError extends Error {}

/** Split a postgres:// URL into libpq environment variables. */
export function pgEnvFromUrl(raw) {
  let u;
  try {
    u = new URL(raw);
  } catch {
    throw new BackupError("the database URL is not a URL (expected postgresql://user:password@host:port/db)");
  }
  if (!["postgres:", "postgresql:"].includes(u.protocol)) throw new BackupError("the database URL must start with postgresql://");
  const env = {
    PGHOST: u.hostname.replace(/^\[|\]$/g, ""),
    PGPORT: u.port || "5432",
    PGUSER: decodeURIComponent(u.username || "postgres"),
    PGDATABASE: decodeURIComponent(u.pathname.replace(/^\//, "") || "postgres"),
    PGAPPNAME: "strength-tracker-backup",
  };
  if (u.password) env.PGPASSWORD = decodeURIComponent(u.password);
  const ssl = u.searchParams.get("sslmode");
  if (ssl) env.PGSSLMODE = ssl;
  const root = u.searchParams.get("sslrootcert");
  if (root) env.PGSSLROOTCERT = root;
  return env;
}

export const isLoopback = (host) => ["127.0.0.1", "localhost", "::1"].includes(String(host).replace(/^\[|\]$/g, ""));

/** Describe a connection without its password, for logs and the manifest. */
export const describeConn = (env) => `${env.PGUSER}@${env.PGHOST}:${env.PGPORT}/${env.PGDATABASE}`;

/** How to run a Postgres client tool: from PG_BINDIR, or inside a container
 *  image (host network; the PG* variables are passed by NAME, not value). */
export function pgCommand(tool, args, { bindir, dockerImage } = {}) {
  if (dockerImage) {
    return {
      cmd: "docker",
      argv: ["run", "--rm", "-i", "--network", "host", ...PG_ENV_KEYS.flatMap((k) => ["-e", k]), dockerImage, tool, ...args],
    };
  }
  return { cmd: bindir ? `${bindir.replace(/\/$/, "")}/${tool}` : tool, argv: args };
}

/** Run a command; resolve with its output, reject with stderr on failure. */
export function run(cmd, argv, { env = {}, input, stdout, allowFail = false } = {}) {
  return new Promise((resolve, reject) => {
    const child = spawn(cmd, argv, { env: { ...process.env, ...env }, stdio: ["pipe", "pipe", "pipe"] });
    const out = [];
    const err = [];
    if (stdout) child.stdout.pipe(stdout);
    else child.stdout.on("data", (c) => out.push(c));
    child.stderr.on("data", (c) => err.push(c));
    child.on("error", (e) => reject(new BackupError(`${cmd}: ${e.message}`)));
    child.on("close", (code) => {
      const res = { code, stdout: Buffer.concat(out).toString("utf8"), stderr: Buffer.concat(err).toString("utf8") };
      if (code !== 0 && !allowFail) reject(new BackupError(`${cmd} ${argv.filter((a) => !a.startsWith("-e")).slice(0, 3).join(" ")} exited ${code}: ${res.stderr.trim().slice(-2000)}`));
      else resolve(res);
    });
    if (input !== undefined) child.stdin.end(input);
    else child.stdin.end();
  });
}

/** psql -c, as JSON rows. (The row alias is one no query's column uses: a
 *  column named like the alias would be aggregated instead of the row.) */
export async function queryJson(sql, { env, tools }) {
  const { cmd, argv } = pgCommand("psql", ["-X", "-q", "-A", "-t", "-v", "ON_ERROR_STOP=1", "-c", `select coalesce(json_agg(_query_row), '[]'::json) from (${sql}) _query_row`], tools);
  const r = await run(cmd, argv, { env });
  return JSON.parse(r.stdout.trim() || "[]");
}

// --- dump filters ------------------------------------------------------------

const platformAlt = PLATFORM_SCHEMAS.join("|");

/** The schema dump, made restorable into a new project. Mirrors the line
 *  rewrites `supabase db dump` applies (CLI 2.122, --dry-run), except that
 *  comment lines are kept (they carry pg_dump's object headers). */
export function filterSchemaLine(line) {
  const rules = [
    [/^\\(un)?restrict .*$/, (l) => `-- ${l}`],
    [/^CREATE SCHEMA "/, (l) => l.replace(/^CREATE SCHEMA "/, 'CREATE SCHEMA IF NOT EXISTS "')],
    [/^CREATE TABLE "/, (l) => l.replace(/^CREATE TABLE "/, 'CREATE TABLE IF NOT EXISTS "')],
    [/^CREATE SEQUENCE "/, (l) => l.replace(/^CREATE SEQUENCE "/, 'CREATE SEQUENCE IF NOT EXISTS "')],
    [/^CREATE VIEW "/, (l) => l.replace(/^CREATE VIEW "/, 'CREATE OR REPLACE VIEW "')],
    [/^CREATE FUNCTION "/, (l) => l.replace(/^CREATE FUNCTION "/, 'CREATE OR REPLACE FUNCTION "')],
    [/^CREATE TRIGGER "/, (l) => l.replace(/^CREATE TRIGGER "/, 'CREATE OR REPLACE TRIGGER "')],
    [/^CREATE PUBLICATION "supabase_realtime/, (l) => `-- ${l}`],
    [/^CREATE EVENT TRIGGER /, (l) => `-- ${l}`],
    [/^ {9}WHEN TAG IN /, (l) => `-- ${l}`],
    [/^ {3}EXECUTE FUNCTION /, (l) => `-- ${l}`],
    [/^ALTER EVENT TRIGGER /, (l) => `-- ${l}`],
    [/^ALTER PUBLICATION "supabase_realtime_/, (l) => `-- ${l}`],
    [/^ALTER FOREIGN DATA WRAPPER (.+) OWNER TO /, (l) => `-- ${l}`],
    [/^ALTER DEFAULT PRIVILEGES FOR ROLE "supabase_admin"/, (l) => `-- ${l}`],
    [/^GRANT ALL ON FOREIGN DATA WRAPPER (.+) TO "postgres" WITH GRANT OPTION/, (l) => `-- ${l}`],
    [new RegExp(`^(GRANT|REVOKE) (.+) ON (.+) "(${platformAlt})"`), (l) => `-- ${l}`],
    [/^(CREATE EXTENSION IF NOT EXISTS "(pg_tle|pgsodium|pgmq)").+/, (l) => l.replace(/^(CREATE EXTENSION IF NOT EXISTS "(pg_tle|pgsodium|pgmq)").+/, "$1;")],
    [/^COMMENT ON EXTENSION (.+)/, (l) => `-- ${l}`],
    [/^CREATE POLICY "cron_job_/, (l) => `-- ${l}`],
    [/^ALTER TABLE "cron"/, (l) => `-- ${l}`],
    [/^SET transaction_timeout = 0;/, (l) => `-- ${l}`],
  ];
  for (const [re, fix] of rules) if (re.test(line)) return fix(line);
  return line;
}

/** The roles dump: only the project's own roles, no passwords. Mirrors
 *  `supabase db dump --role-only`. Returns null for a line to drop. */
export function filterRolesLine(line) {
  if (/^\\(un)?restrict /.test(line)) return null;
  if (new RegExp(`^(CREATE|ALTER) ROLE "(${RESERVED_ROLES})"`).test(line)) {
    // Keep the reserved roles' settings the platform lets a project change.
    if (/^ALTER ROLE .* SET "(pgaudit.*|pgrst.*|session_replication_role|statement_timeout|track_io_timing)" /.test(line)) return line;
    return null;
  }
  const reserved = (r) => new RegExp(`^(${RESERVED_ROLES})$`).test(r);
  const membership = line.match(/^GRANT "([^"]+)" TO "([^"]+)"(.*);$/);
  if (membership) {
    const [, granted, grantee, rest] = membership;
    // Between two platform roles: the platform's own.
    if (reserved(granted) && reserved(grantee)) return null;
    // The ADMIN grant CREATE ROLE gives its creator, recorded as granted by
    // the bootstrap superuser: recreated by CREATE ROLE itself, and a project
    // cannot grant as supabase_admin. Note the CLI drops EVERY grant to a
    // platform role, which loses e.g. `grant app_mutator to postgres`
    // (20261207010000) and makes `ALTER ... OWNER TO app_mutator` fail.
    if (/GRANTED BY "supabase_admin"/.test(rest)) return null;
    return line.replace(/ (NOSUPERUSER|NOREPLICATION)/g, "");
  }
  // Any other grant TO a platform role is the platform's, e.g. GRANT SET ON
  // PARAMETER ... TO supabase_realtime_admin (fails where Realtime is off).
  if (new RegExp(`^GRANT .* TO "(${RESERVED_ROLES})"( WITH .*)?( GRANTED BY .*)?;$`).test(line)) return null;
  if (/^--/.test(line)) return null;
  return line.replace(/ (NOSUPERUSER|NOREPLICATION)/g, "");
}

/** A line-by-line Transform: `fn(line)` returns the line to emit or null. */
export function lineTransform(fn) {
  let rest = "";
  return new Transform({
    transform(chunk, _enc, done) {
      const text = rest + chunk.toString("utf8");
      const lines = text.split("\n");
      rest = lines.pop();
      const out = [];
      for (const l of lines) {
        const r = fn(l);
        if (r !== null && r !== undefined) out.push(`${r}\n`);
      }
      done(null, out.join(""));
    },
    flush(done) {
      if (rest) {
        const r = fn(rest);
        done(null, r === null || r === undefined ? "" : `${r}\n`);
      } else done(null, "");
    },
  });
}

/**
 * Counts the rows of every COPY block in a plain-format data dump as it streams
 * past. COPY text format escapes newlines inside values, so one line is one
 * row. These counts describe the dump itself, taken in pg_dump's own snapshot,
 * which is what a restore must reproduce exactly.
 */
export function copyCounter() {
  const counts = {};
  let table = null;
  const t = lineTransform((line) => {
    if (table === null) {
      const m = line.match(/^COPY (.+?) \(.*\) FROM stdin;$/) ?? line.match(/^COPY (\S+) FROM stdin;$/);
      if (m) {
        table = m[1].replace(/"/g, "");
        counts[table] = counts[table] ?? 0;
      }
    } else if (line === "\\.") table = null;
    else counts[table]++;
    return line;
  });
  t.counts = counts;
  return t;
}

/** A pass-through that hashes and measures what flows through it. */
export function hasher() {
  const h = createHash("sha256");
  let bytes = 0;
  const t = new Transform({
    transform(chunk, _enc, done) {
      h.update(chunk);
      bytes += chunk.length;
      done(null, chunk);
    },
  });
  t.result = () => ({ sha256: h.digest("hex"), bytes });
  return t;
}

// --- schema fingerprint ------------------------------------------------------

/** Schemas the app owns: every non-platform schema. */
export const appSchemasSql = `
  select nspname from pg_namespace
   where nspname !~ '^(pg_|_)' and nspname not in (${PLATFORM_SCHEMAS.filter((s) => !s.includes("*")).map((s) => `'${s}'`).join(", ")})
     and nspname <> 'information_schema'`;

/**
 * Names of every object a restore must bring back, in the app's schemas, plus
 * the policies the app put on storage.objects (pg_dump's schema exclusion
 * drops those, so the backup carries them separately). Sorted, so two
 * fingerprints compare as plain arrays.
 */
export const FINGERPRINT_SQL = {
  schemas: `select nspname as k from pg_namespace where nspname in (${appSchemasSql}) order by 1`,
  tables: `select n.nspname || '.' || c.relname || case when c.relrowsecurity then ' rls' else '' end as k
             from pg_class c join pg_namespace n on n.oid = c.relnamespace
            where n.nspname in (${appSchemasSql}) and c.relkind in ('r', 'p') order by 1`,
  views: `select n.nspname || '.' || c.relname
                 || case when coalesce(c.reloptions::text, '') like '%security_invoker=true%' or coalesce(c.reloptions::text, '') like '%security_invoker=on%' then ' invoker' else '' end as k
            from pg_class c join pg_namespace n on n.oid = c.relnamespace
           where n.nspname in (${appSchemasSql}) and c.relkind in ('v', 'm') order by 1`,
  functions: `select n.nspname || '.' || p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')'
                     || case when p.prosecdef then ' definer' else '' end as k
                from pg_proc p join pg_namespace n on n.oid = p.pronamespace
               where n.nspname in (${appSchemasSql}) and p.prokind in ('f', 'p')
                 and not exists (select 1 from pg_depend d where d.objid = p.oid and d.deptype = 'e')
               order by 1`,
  policies: `select schemaname || '.' || tablename || '.' || policyname || ' ' || cmd as k from pg_policies
              where schemaname in (${appSchemasSql}) or (schemaname = 'storage' and tablename = 'objects') order by 1`,
  triggers: `select n.nspname || '.' || c.relname || '.' || t.tgname as k
               from pg_trigger t join pg_class c on c.oid = t.tgrelid join pg_namespace n on n.oid = c.relnamespace
              where not t.tgisinternal and n.nspname in (${appSchemasSql}) order by 1`,
  indexes: `select schemaname || '.' || indexname as k from pg_indexes where schemaname in (${appSchemasSql}) order by 1`,
  constraints: `select n.nspname || '.' || c.relname || '.' || k.conname as k
                  from pg_constraint k join pg_class c on c.oid = k.conrelid join pg_namespace n on n.oid = c.relnamespace
                 where n.nspname in (${appSchemasSql}) order by 1`,
  roles: `select rolname as k from pg_roles
           where rolname !~ '^(pg_|supabase_|cli_login_)' and rolname not in
             ('anon','authenticated','authenticator','dashboard_user','pgbouncer','postgres','service_role',
              'pgsodium_keyholder','pgsodium_keyiduser','pgsodium_keymaker','pgtle_admin')
           order by 1`,
  extensions: `select extname as k from pg_extension order by 1`,
  // Owners and grants, normalised: NULL means the built-in default, and the
  // grantor is dropped (the platform's grants on a new project name a
  // different grantor than the source's, to the same effect).
  acls: `
    select 'schema ' || n.nspname || ' owner=' || pg_get_userbyid(n.nspowner) || ' ' ||
           array_to_string(array(select regexp_replace(x::text, '/.*$', '') from unnest(coalesce(n.nspacl, acldefault('n', n.nspowner))) x order by 1), ',') as k
      from pg_namespace n where n.nspname in (${appSchemasSql})
    union all
    select 'rel ' || n.nspname || '.' || c.relname || ' owner=' || pg_get_userbyid(c.relowner) || ' ' ||
           array_to_string(array(select regexp_replace(x::text, '/.*$', '') from unnest(coalesce(c.relacl, acldefault(case when c.relkind = 'S' then 's'::"char" else 'r'::"char" end, c.relowner))) x order by 1), ',')
      from pg_class c join pg_namespace n on n.oid = c.relnamespace
     where n.nspname in (${appSchemasSql}) and c.relkind in ('r', 'p', 'v', 'm', 'S')
    union all
    select 'func ' || n.nspname || '.' || p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ') owner=' || pg_get_userbyid(p.proowner) || ' ' ||
           array_to_string(array(select regexp_replace(x::text, '/.*$', '') from unnest(coalesce(p.proacl, acldefault('f', p.proowner))) x order by 1), ',')
      from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname in (${appSchemasSql}) and not exists (select 1 from pg_depend d where d.objid = p.oid and d.deptype = 'e')
    union all
    select 'default ' || pg_get_userbyid(d.defaclrole) || ' ' || coalesce(nullif(d.defaclnamespace, 0)::regnamespace::text, '*') || ' ' || d.defaclobjtype::text || ' ' ||
           array_to_string(array(select regexp_replace(x::text, '/.*$', '') from unnest(d.defaclacl) x order by 1), ',')
      from pg_default_acl d
     where d.defaclrole = 'postgres'::regrole and (d.defaclnamespace = 0 or d.defaclnamespace in (select oid from pg_namespace where nspname in (${appSchemasSql})))
    order by 1`,
};

/** Whether the source granted `role` CREATE on `schema` (from fingerprint.acls). */
export function schemaGrantsCreate(acls, schema, role) {
  const line = (acls ?? []).find((l) => l.startsWith(`schema ${schema} owner=`));
  if (!line) return false;
  const owner = line.split(" ")[2].slice("owner=".length);
  if (owner === role) return true;
  const items = line.split(" ").slice(3).join(" ").split(",");
  return items.some((i) => i.startsWith(`${role}=`) && i.slice(role.length + 1).includes("C"));
}

/**
 * SQL run before the schema dump on a restore, and after it.
 *
 * Before: (1) clear the target's default privileges for postgres in the app's
 * schemas. A new project grants every new table and function to anon,
 * authenticated and service_role by default privileges, and pg_dump writes
 * grants relative to the BUILT-IN defaults, so a function whose migration
 * revoked anon (purge_expired_mcp_tokens, export_catalogue) would come back
 * callable by anon. The dump re-creates the source's default privileges at
 * its end. (2) Give each project role CREATE on each app schema for the
 * length of the schema dump: as a non-superuser, postgres can make a role the
 * owner of a function only while that role may create in its schema (what
 * 20261207010000 does by hand for app_mutator).
 *
 * After: take back each temporary CREATE the source did not have.
 */
export function restorePrelude(fp) {
  const schemas = (fp.schemas ?? []).filter((s) => /^[a-z_][a-z0-9_]*$/.test(s));
  const roles = (fp.roles ?? []).filter((r) => /^[a-z_][a-z0-9_]*$/.test(r));
  const list = schemas.map((s) => `'${s}'`).join(", ") || "''";
  const before = `
do $restore$
declare r record;
begin
  for r in
    select d.defaclnamespace as nsp, d.defaclobjtype as t, a.grantee
      from pg_default_acl d, aclexplode(d.defaclacl) a
     where d.defaclrole = 'postgres'::regrole
       and (d.defaclnamespace = 0 or d.defaclnamespace in (select oid from pg_namespace where nspname in (${list})))
  loop
    execute format('alter default privileges for role postgres %s revoke all on %s from %s',
      case when r.nsp = 0 then '' else format('in schema %I', (select nspname from pg_namespace where oid = r.nsp)) end,
      case r.t when 'r' then 'tables' when 'S' then 'sequences' when 'f' then 'functions' when 'T' then 'types' when 'n' then 'schemas' end,
      case when r.grantee = 0 then 'public' else quote_ident(pg_get_userbyid(r.grantee)) end);
  end loop;
end
$restore$;
${schemas.filter((s) => s !== "public").map((s) => `create schema if not exists "${s}";`).join("\n")}
${schemas.flatMap((s) => roles.map((r) => `grant create on schema "${s}" to "${r}";`)).join("\n")}
`;
  const after = schemas
    .flatMap((s) => roles.filter((r) => !schemaGrantsCreate(fp.acls, s, r)).map((r) => `revoke create on schema "${s}" from "${r}";`))
    .join("\n");
  return { before, after: `\n${after}\n` };
}

export async function fingerprint(ctx) {
  const fp = {};
  for (const [name, sql] of Object.entries(FINGERPRINT_SQL)) fp[name] = (await queryJson(sql, ctx)).map((r) => r.k);
  return fp;
}

/** Storage policies, as DDL a restore can replay (pg_dump leaves them out
 *  with the storage schema). Only the app's own: Supabase adds none. */
export const STORAGE_POLICIES_SQL = `
  select format('create policy %I on %I.%I as %s for %s to %s%s%s;',
                policyname, schemaname, tablename, permissive, cmd,
                array_to_string(array(select quote_ident(r) from unnest(roles) r), ', '),
                case when qual is null then '' else ' using (' || qual || ')' end,
                case when with_check is null then '' else ' with check (' || with_check || ')' end) as ddl,
         policyname
    from pg_policies where schemaname = 'storage' order by policyname`;

/** pg_cron jobs, as calls that recreate them. pg_dump leaves cron.job out of
 *  a data dump (the extension lives in pg_catalog, which no dump includes),
 *  so `supabase db dump` loses them too; the backup carries them here. */
export const CRON_JOBS_SQL = `
  select jobname, schedule, command, active,
         case when jobname is null then format('select cron.schedule(%L, %L);', schedule, command)
              else format('select cron.schedule(%L, %L, %L);', jobname, schedule, command) end
         || case when active then '' else format(' select cron.alter_job((select max(jobid) from cron.job where jobname = %L), active := false);', jobname) end
         as ddl
    from cron.job order by jobname nulls last, jobid`;

/** Whether this database has pg_cron's job table. */
export async function hasCron(ctx) {
  return (await queryJson(`select to_regclass('cron.job') is not null as ok`, ctx))[0].ok;
}

/** Exact row counts of every table in the data dump's schemas. */
export function liveCountsSql(tables) {
  if (tables.length === 0) return "select null::text as tbl, 0::bigint as n where false";
  return tables
    .map((t) => {
      const [s, r] = t.split(".");
      return `select '${t}' as tbl, (select count(*) from "${s}"."${r}") as n`;
    })
    .join(" union all ");
}

// --- comparison --------------------------------------------------------------

/** Differences between two {table: count} maps, as readable lines. */
export function diffCounts(expected, actual) {
  const out = [];
  for (const t of [...new Set([...Object.keys(expected), ...Object.keys(actual)])].sort()) {
    const e = expected[t];
    const a = actual[t];
    if (e !== a) out.push(`${t}: dump ${e ?? "absent"}, restored ${a ?? "absent"}`);
  }
  return out;
}

/** Differences between two fingerprints, by kind. */
export function diffFingerprint(expected, actual, kinds = Object.keys(expected)) {
  const out = [];
  for (const k of kinds) {
    const e = new Set(expected[k] ?? []);
    const a = new Set(actual[k] ?? []);
    for (const x of e) if (!a.has(x)) out.push(`${k}: missing ${x}`);
    for (const x of a) if (!e.has(x)) out.push(`${k}: unexpected ${x}`);
  }
  return out;
}

// --- age -----------------------------------------------------------------------

/** age recipients from a list ("age1... age1...") and/or a recipients file. */
export function ageRecipientArgs({ recipients, recipientsFile }) {
  const list = String(recipients ?? "").split(/[\s,]+/).filter(Boolean);
  // Native age keys only here; an SSH public key has a space in it, so it
  // goes in BACKUP_AGE_RECIPIENTS_FILE, one per line, as age -R reads it.
  for (const r of list) if (!/^age1[0-9a-z]{58}$/.test(r)) throw new BackupError(`not an age public key (age1...): ${r.slice(0, 12)}...; put SSH keys in BACKUP_AGE_RECIPIENTS_FILE`);
  const args = list.flatMap((r) => ["-r", r]);
  if (recipientsFile) args.push("-R", recipientsFile);
  if (args.length === 0) throw new BackupError("no age recipient: set BACKUP_AGE_RECIPIENTS (a public key, age1...) or BACKUP_AGE_RECIPIENTS_FILE");
  return args;
}

export const sha256File = async (path) => {
  const { createReadStream } = await import("node:fs");
  const h = createHash("sha256");
  for await (const c of createReadStream(path)) h.update(c);
  return h.digest("hex");
};

/** A Storage object's place in the shared encrypted object store. Keyed by a
 *  hash of its identity and version, so the store reveals no names. */
export const objectKey = (o) => createHash("sha256").update(`${o.bucket}\n${o.name}\n${o.etag ?? ""}\n${o.size ?? ""}`).digest("hex");

export const stamp = (d = new Date()) => d.toISOString().replace(/[:.]/g, "-").replace(/-\d{3}Z$/, "Z");

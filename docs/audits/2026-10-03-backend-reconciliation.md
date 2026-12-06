# Backend reconciliation evidence, 2026-10-03

Branch: `docs/feedback-remediation`. Current canonical status lives in [the issue register](../roadmaps/issue-register.md); this is the source/test investigation snapshot. Temporary probe paths below are evidence locations from this run, not prerequisites for later implementation. Rebuild permanent regressions from the specified cases.

# Strength Tracker backend reconciliation

Pinned source: `c3df56ee8426c68c57594937f288b63ddf7fd9d4`. Origin main `260fc9120593923949b890fa75de4de2cdb621e7` changes only cloud agent scripts and CLAUDE notes, no product code.

125 canonical records; status counts: completed_code 37, open 45, needs_reproduction 18, deferred 17, decision 8.
Assigned domain/MECE index IDs covered: 144/144. Unmapped: none.

Verification: full-chain DB pass; selected columns 568; MCP 220, coach 47, push 14, endurance normalization 9, infra 25, targeted Coach UI 23 tests passed; all four Deno typechecks passed. This is source/local proof, not phone/provider/hosted acceptance.

Fresh PGlite probes reproduce NaN goal and activity values, composite template/activity owner-null failure, and authenticated foreign-plan phase reference. Removed daily_readiness table makes that older NaN subclaim obsolete.

Do not rebuild the completed October fixes: grants/history guards, timezone/tracking SQL, atomic day replacement, superset validation, chunked/paged program reads, actor stamping, local bodyweight dates, ephemeral refusals, sweep gateway/success receipt, provider refresh/checkpoint, interrupted-turn metering, Coach recovery race/attachment retry, served build SHA.

Split partial IDs: MCP-1 actor fix complete/policy decision remains; EDGE-12 row isolation complete/concurrent sweep claim open; G08-F09 reads complete/writes unbounded; G08-F10 training strategy annotation fixed/activation-repeat hints open; A-03 selected parents fixed/foreign phase remaining; A-49 loads fixed/goal-activity NaN open. A-74 and A-120 ledger open text is stale at code layer.

| Canonical | Status | Source IDs | Boundary |
| --- | --- | --- | --- |
| BE-001 | completed_code | DB-1 | Account cascade preserves ordinary logged-history guard |
| BE-002 | completed_code | DB-2, MCP-2, A-203 | Training-max correction permission and historical refusal |
| BE-003 | completed_code | DB-3, DB-4, DB-13 | Encryption-key and coach-reservation execution grants |
| BE-004 | completed_code | DB-5, DB-6, DB-7, DB-11, A-46 | Owner-timezone and alternate-tracking SQL semantics |
| BE-005 | open | DB-8, G01-F02 | Composite SET NULL still clears required owner ID |
| BE-006 | open | DB-9, A-03, A-104 | Remaining cross-owner parent links |
| BE-007 | open | DB-10, G01-F03, A-49 | NaN still accepted in goals and activities |
| BE-008 | needs_reproduction | DB-12 | Custom exercise creation has a two-request ownership gap |
| BE-009 | completed_code | G01-F01, A-136 | SELECT parser and MCP health-column fix |
| BE-010 | deferred | G01-O01 | Expand constraint-driven DB verification |
| BE-011 | open | G07-F01, A-86 | Public MCP request body has no streamed limit |
| BE-012 | needs_reproduction | G07-F02, A-66 | OAuth resource and permission binding missing locally |
| BE-013 | open | G07-F03, A-170 | Tunnel child stderr is never drained |
| BE-014 | open | G07-F04, A-32 | Relay disconnect does not cancel upstream request |
| BE-015 | open | G07-F05, A-147 | MCP early-route request telemetry absent |
| BE-016 | decision | G07-O01, A-31 | Tunnel runtime credentials travel in child environments |
| BE-017 | completed_code | G08-F01, A-23, MCP-3, MCP-10, G08-F02, A-163 | Atomic planned-day replacement and preserved structure |
| BE-018 | open | G08-F03, G08-F04, A-82, A-83, MCP-15 | Concurrent phase/same-name program creation still races |
| BE-019 | completed_code | G08-F05, A-84 | Atomic training-plan replacement |
| BE-020 | decision | G08-F06, A-55, A-151 | Permanent bearer approval flag is an authority decision |
| BE-021 | completed_code | G08-F07, A-88, MCP-1 | Shared-exercise actor attribution |
| BE-022 | decision | MCP-1 | Shared exercise edit policy still permits any permanent account |
| BE-023 | open | G08-F08, A-89, MCP-16 | Whitespace and write-field bounds remain incomplete |
| BE-024 | open | G08-F09, A-173 | Plan read pagination fixed; nested write size unbounded |
| BE-025 | open | G08-F10, A-174 | Activation and repeat annotations remain understated |
| BE-026 | completed_code | MCP-4 | MCP note/history ID chunking |
| BE-027 | completed_code | MCP-5 | Recent sessions cap preserves newest sets |
| BE-028 | completed_code | MCP-6, MCP-8 | Candidate ranking and last nonempty session |
| BE-029 | completed_code | MCP-13 | Complete paged long-program reads |
| BE-030 | completed_code | MCP-9 | Legacy total-load input is intentional |
| BE-031 | open | MCP-7 | Trained-history lookup still has finite recent window |
| BE-032 | open | MCP-8 | Last-time bounded probing can falsely fall back |
| BE-033 | completed_code | MCP-11 | Exercise ID collision disclosure and non-Latin slug fix |
| BE-034 | completed_code | MCP-12, G09-F01 | Local-date bodyweight bounds |
| BE-035 | open | MCP-14 | Similar-day candidates still cap and rank untrained clones first |
| BE-036 | completed_code | MCP-17, A-151 | Ephemeral coach destructive/shared-row guards |
| BE-037 | deferred | MCP-18 | MCP timezone cache lifetime staleness |
| BE-038 | open | G09-F02, A-85, A-172 | Volume history silently caps at 1000 rows |
| BE-039 | open | G09-F03, A-33, A-80 | Standing-memory growth/read response unbounded |
| BE-040 | open | G09-F04, A-87 | Feedback text size unbounded |
| BE-041 | open | G09-F05 | MCP feedback provenance hardcoded Claude |
| BE-042 | open | G09-F06, A-119 | Observation resolution links and terminal state unguarded |
| BE-043 | deferred | G09-O01 | Feedback retry lacks client idempotency |
| BE-044 | decision | G10-F01, A-154, EDGE-7 | Coach retention and privacy-mode history |
| BE-045 | completed_code | G10-F02, A-10 | Coach recovered answer patches matching turn |
| BE-046 | open | G10-F03, A-175 | Stop makes partial answer no longer recoverable in UI |
| BE-047 | open | G10-F04, A-168 | Clean stream EOF leaves coach busy |
| BE-048 | completed_code | G10-F05, A-19, EDGE-8 | Failed generation usage estimate and daily cap |
| BE-049 | open | G10-F06, A-07, EDGE-9, A-18 | Check-in extraction quota has no atomic reservation |
| BE-050 | open | G10-F07, A-17 | Extraction claim timestamp strands worker-death sources |
| BE-051 | open | EDGE-10 | Mint failure and prior-read error are still unhandled state boundaries |
| BE-052 | open | G10-F08, A-81 | Standing-memory failure represented as no facts |
| BE-053 | completed_code | G10-F09, A-169 | Coach retry requires reattachment after reload |
| BE-054 | open | G10-F10, A-124 | Coach status/error accessibility semantics absent |
| BE-055 | deferred | G10-O01 | Coach positive tool allowlist |
| BE-056 | open | G10-O02 | Eval transcript user ID interpolated into SQL |
| BE-057 | completed_code | EDGE-3, A-150, A-152 | Stored coach context replay removed |
| BE-058 | needs_reproduction | EDGE-11 | Stored conversation has no token budget |
| BE-059 | open | EDGE-15 | Coach disabled-tool header still stale |
| BE-060 | completed_code | A-69 | Push SSRF endpoint allowlist |
| BE-061 | open | G11-F01, A-156 | Push subscription fanout remains unbounded |
| BE-062 | open | G11-F02, A-70 | Rest alert failure has no retry |
| BE-063 | completed_code | INFRA-1, EDGE-1, A-137, A-138 | Alert sweep gateway and sent-at fixes |
| BE-064 | needs_reproduction | A-137, A-138, A-121 | Scheduled sweep delivery and monitoring remain unproven |
| BE-065 | open | EDGE-12, G11-F03, A-20 | Sweep isolates throwing row but concurrent sends still race |
| BE-066 | open | EDGE-6, A-20 | Concurrent arm/schedule cancel each other |
| BE-067 | open | G11-F04, A-71 | Failed replacement leaves live alert orphan |
| BE-068 | open | G11-F05, A-72 | Expired subscription revoke errors ignored |
| BE-069 | needs_reproduction | EDGE-13 | Push follows redirect after allowlist |
| BE-070 | decision | G11-F06, A-155 | Lockscreen alert exercise privacy |
| BE-071 | completed_code | EDGE-2 | Intervals timestamp normalization |
| BE-072 | completed_code | EDGE-4, G12-F02, A-21 | Provider correction refresh preserves owner name |
| BE-073 | completed_code | EDGE-5, G12-F03, G12-F04, A-74, A-73 | Provider-specific checkpoint and error handling |
| BE-074 | deferred | G12-F01, A-75, EDGE-14 | Provider pagination still stops after first 200 |
| BE-075 | deferred | G12-F05, A-76 | Successful malformed provider body becomes empty sync |
| BE-076 | deferred | G12-F06, A-77 | Provider reads no deadline and serial |
| BE-077 | deferred | G12-F07, A-22, EDGE-14 | Endurance credential bookkeeping still swallows errors |
| BE-078 | deferred | G12-F08, G12-F11, A-142 | Endurance request size/malformed JSON/default routes |
| BE-079 | deferred | G12-F09, A-157 | Endurance backfill window and request frequency unbounded |
| BE-080 | deferred | G12-F10, A-193 | Strava credential expiry lacks refresh flow |
| BE-081 | deferred | G12-O01, G12-O02, G12-O03, A-139, A-140, A-141, A-78 | Phase 5 connection, schedule, sync URL and failure visibility |
| BE-082 | completed_code | A-159 | At-rest endurance encryption is implemented |
| BE-083 | decision | G13-F01, A-134 | Deploy still does not require backend CI |
| BE-084 | completed_code | G13-F02, A-135 | Served PWA SHA comparison is implemented |
| BE-085 | completed_code | G13-F03, A-52 | OAuth README contradiction corrected |
| BE-086 | open | INFRA-4 | Malformed relay target still outside catch |
| BE-087 | deferred | INFRA-5, A-35 | Workflow action/CLI and permissions hygiene |
| BE-088 | open | INFRA-6 | Build version/time metadata still misleading |
| BE-089 | deferred | INFRA-7, A-144 | CI dependency freeze and eval-suite coverage gaps |
| BE-090 | completed_code | A-01, A-02, A-07, A-24, A-25, A-26, A-149 | Chat quota/allowlist and missing backend config fail closed |
| BE-091 | needs_reproduction | 60d99b24-baee-4b37-a187-5b02cf72a258 | Bodyweight and energy trend context exists; body-image acceptance partial |
| BE-092 | completed_code | 6540c714-3277-4c61-87e5-8481db5c573a, cd011022-2f54-4719-bfa2-dcb77abf94ff | Planned versus performed diff and prescription rest exist |
| BE-093 | completed_code | 2d605d53-0988-4111-af51-bd2012fa5701, e3d56118-6f23-4a29-b41e-d0297fb2814b | Custom exercise instructions writable from permanent MCP |
| BE-094 | completed_code | 39c90ebc-3ae4-4914-a437-1c845c4227a8 | Standing memory supports owned editing and deletion |
| BE-095 | completed_code | A-120 | Session and set notes now feed memory extraction |
| BE-096 | deferred | 90a45b60-574b-461a-bb2b-fe9eb322d666, 677542cd-65f1-4ea2-8fe6-4698fa8914a3, 0e31f73d-34fa-4136-b088-b8a1e9f20f11, 11da8253-ba31-4fc9-bd59-e80680b6541b, f74c9734-546b-4cd6-ba6d-2f09fca59e6a, 99cd0ce5-c3d5-44da-af6a-b25fff7cd1e3 | Block review, role/fatigue/progression/objective proposals |
| BE-097 | deferred | 983889a0-5991-40fe-aacd-a53e5cecba30, 369bef22-d33d-40c4-8678-313efc69e158, 87c85831-6dfa-4af5-8674-05ace6fff4a4 | Protected coach plan and cross-modality/endurance dashboard |
| BE-098 | open | A-43 | Invalid user timezone still reaches SQL |
| BE-099 | needs_reproduction | A-44 | Phase overlap trigger races on direct owner writes |
| BE-100 | deferred | A-48 | coach_enabled anonymous execution grant residue |
| BE-101 | completed_code | INFRA-2 | PWA-only release retries pending schema migration |
| BE-102 | completed_code | INFRA-3 | Browser build rejects privileged Supabase key |
| BE-103 | completed_code | A-92 | Prescription history remains locked after every session reference |
| BE-104 | completed_code | A-205 | Late offline sets restore discarded empty sessions |
| BE-105 | open | A-27, A-145 | Seed input remains mutable and required by CI |
| BE-106 | needs_reproduction | A-34 | Test dependency vulnerability claim requires fresh advisory check |
| BE-107 | needs_reproduction | A-45 | Cross-source activity duplicate detection is not serialized |
| BE-108 | open | A-47 | Direct client can forge exercise editor audit stamp |
| BE-109 | decision | A-50 | Push and prompt retention needs product policy |
| BE-110 | open | A-53, A-54, A-56, A-57 | Deployment and login documentation still inconsistent |
| BE-111 | needs_reproduction | A-79 | Extraction fact insert and processed stamp remain separate commits |
| BE-112 | decision | A-93 | Set ordinal uniqueness conflicts with append-only corrections |
| BE-113 | needs_reproduction | A-100 | Activity measurement cross-field consistency |
| BE-114 | needs_reproduction | A-102 | Referral timestamp chronology |
| BE-115 | needs_reproduction | A-103 | Unused dated day conversion into a template |
| BE-116 | open | A-108, A-109 | PWA last-actual scan caps and timestamp boundary |
| BE-117 | open | A-116 | Coach JSON size guard trusts declared Content-Length |
| BE-118 | needs_reproduction | A-117, A-118 | Set-note recency and input bounds need current path check |
| BE-119 | open | A-146 | Sentry operation context is still dropped |
| BE-120 | needs_reproduction | A-153 | Bug-report diagnostics disclosure needs acceptance |
| BE-121 | needs_reproduction | A-176 | Simultaneous open sessions lack database exclusion |
| BE-122 | open | A-191, A-192 | Notification destination and badge count remain incomplete |
| BE-123 | needs_reproduction | A-200 | Session terminal lifecycle residual direct writes |
| BE-124 | needs_reproduction | A-201, A-202 | Confirmed strategy history and phase parent-date enforcement |
| BE-125 | open | A-209 | Push OFF can conceal server revocation failure |

Detailed source lines, specific next actions, acceptance and live limits are in the companion JSON. No source, repo docs, services or feedback statuses changed.

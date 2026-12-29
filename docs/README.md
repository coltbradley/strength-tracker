# Docs: start here

One entry point for `docs/`. If a question is not answered by the first row
that fits, it is not answered in `docs/`.

| You want to know | Read |
| --- | --- |
| What to work on next | [`roadmaps/2026-12-08-forward-plan.md`](roadmaps/2026-12-08-forward-plan.md), then Linear (team Strength Tracker, ST) for the live state of each item |
| The binding rules for any change | [`../AGENTS.md`](../AGENTS.md); the reasoning behind each rule is in [`rules/`](rules/) |
| Why something is the way it is | [`decisions.md`](decisions.md), the log of every deviation from the original [`spec.md`](spec.md) |
| The target design | [Native local-first apps](superpowers/specs/2026-12-06-native-local-first-design.md), [adaptive training](superpowers/specs/2026-12-06-adaptive-training-design.md), and [the training picture and coach state](superpowers/specs/2026-12-07-training-picture-and-coach-state.md) (load chart, Today/Week/Trends, running intensity, the coach's state document, fuelling and screening) |
| How the native apps read (sync pull: request, cursor, streams, ping) | [`superpowers/specs/2026-12-08-sync-pull-contract.md`](superpowers/specs/2026-12-08-sync-pull-contract.md) |
| Who may edit a shared exercise-library row | Decided 2026-12-09 (ST-20): [`decisions.md`](decisions.md), "Shared exercise edits need a listed library editor" |
| Product specs approved 2026-12-24, partly built (server parts are live; Linear says what is left): prompts (ST-31), injury instruments (ST-32), provider lifecycle (ST-48), block review (ST-52), protected plan and dashboard (ST-53, iPhone screens built) | [prompt flow](superpowers/specs/2026-12-09-subjective-prompt-flow.md), [instruments](superpowers/specs/2026-12-09-injury-and-health-instruments.md), [provider lifecycle](superpowers/specs/2026-12-09-endurance-provider-lifecycle.md), [block review](superpowers/specs/2026-12-09-block-review-and-proposals.md), [protected plan](superpowers/specs/2026-12-09-protected-plan-and-cross-modality-dashboard.md) |
| Bug status and evidence | [`roadmaps/issue-register.md`](roadmaps/issue-register.md) (and its JSON); the execution plan is [`superpowers/plans/2026-10-03-feedback-remediation.md`](superpowers/plans/2026-10-03-feedback-remediation.md) |
| How to release | [`deploy.md`](deploy.md) (a runbook; it holds no production status) and the stop-release [`roadmaps/release-ledger.md`](roadmaps/release-ledger.md) |
| One-time setup | [`setup.md`](setup.md); the owner's open setup steps are [`roadmaps/2026-12-06-setup-checklist.md`](roadmaps/2026-12-06-setup-checklist.md) |
| Security model | [`security.md`](security.md) |
| Backups, the restore drill, a real restore, and a lifter's own export | [`deploy.md`, "Backups and the restore drill"](deploy.md#backups-and-the-restore-drill); the scripts are in [`../scripts/backup/`](../scripts/backup/README.md) |
| User flows that must stay walkable | [`flows.md`](flows.md) |
| Architecture overview | [`architecture.md`](architecture.md) |
| The load-path release gate | [`live-load-sync-e2e.md`](live-load-sync-e2e.md) |
| Endurance evidence, and the metrics we refuse to compute | [`endurance-research.md`](endurance-research.md) |

## Plans and specs

Every file in [`superpowers/plans/`](superpowers/plans/) and
[`superpowers/specs/`](superpowers/specs/) opens with YAML front matter:

```yaml
---
status: active        # active | done | superseded
superseded_by: <path> # only when status is superseded
---
```

Only `active` files stay in `plans/` and `specs/`. When a plan is finished or
replaced, set its status and `git mv` it to
[`superpowers/archive/`](superpowers/archive/) (same `plans/` or `specs/`
subfolder), updating links to it in the same change.

## Historical, do not follow

- [`plan.md`](plan.md): the original build log.
- [`roadmaps/2026-09-19-consolidated-roadmap.md`](roadmaps/2026-09-19-consolidated-roadmap.md):
  the previous roadmap, kept for release history, phase gates and the
  2026-09-24 production snapshot.
- [`endurance-plan.md`](endurance-plan.md): superseded by the adaptive
  training spec.
- [`audits/`](audits/) and [`design-log/`](design-log/): dated evidence.
  Cite them; do not treat them as current instructions.
- [`superpowers/archive/`](superpowers/archive/): finished and superseded
  plans and specs.

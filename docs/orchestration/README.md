# docs/orchestration — the repo brain

Durable state that survives chat compaction and session resets. Every session reads
`HANDOFF.md` and `DECISIONS.md` before any work. The layout is canon's
([`DOC-TREE.md`](https://github.com/Lettuce-Labs/lettuce-codex/blob/main/DOC-TREE.md), `docs/orchestration/`).

| File | What it holds | How it changes |
|---|---|---|
| `HANDOFF.md` | Work in flight and the next concrete action | Frozen once records exist: see below |
| `DECISIONS.md` | Non-obvious calls and why they were made | Append-only; frozen once records exist |
| `_observations-log.md` | The Continuous Audit Discipline log (`patterns/continuous-audit-discipline.md`) | Append-only; frozen once records exist |
| `dispatch/` | One card per lane: the card its chip carried, committed by the lane as its first commit | One new file per lane |
| `records/<handoff\|decisions\|observations\|index>/<branch-slug>.md` | Each PR's own entries | One new file per PR |

**Each PR writes its entries as new files under `records/`**, never as an append to the three
shared files, so two open PRs cannot conflict on them. Get a path with
`bash .claude/hooks/records.sh path <kind> <branch>` and read a whole record with
`bash .claude/hooks/records.sh cat <kind>`.

`dispatch/` and `records/` do not exist yet: the first lane and the first close-out create them.

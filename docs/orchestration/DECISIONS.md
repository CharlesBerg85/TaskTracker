# DECISIONS — TaskTracker

Append-only. From here on each PR writes its decisions as a new file,
`docs/orchestration/records/decisions/<branch-slug>.md` (see `README.md` in this folder).

| Date | Decision |
|---|---|
| 2026-12-28 | Charles decided to vend the Lettuce Codex harness into TaskTracker before the remaining subitems of issue #1, so they are built under canon's gates (issue #15). |
| 2026-12-28 | Charles chose one PR for the first vend, not canon's "two PRs, the gate first": this repo had no gate before the vend. |
| 2026-12-30 | Canon `main` moved from `ffe5a1e5526d` to `712626518eec` before the vend was pushed, so it was rebuilt at the new commit and landed as PR 18 on 2027-01-01. |

# AtlasCAD Agent Instructions

## Current state

Phase 0 only. Do not implement product code or adopt an architecture until the human Product Owner gives explicit approval. Record that decision in `docs/DECISIONS.md`.

## Source of truth

Read these before starting work.

- `docs/PRODUCT_SPEC.md` for scope
- `docs/ROADMAP.md` for phases and exit tests
- `docs/TASKS.md` for tasks and acceptance criteria
- `docs/PROGRESS.md` for verified status
- `docs/DECISIONS.md` for Product Owner decisions

Consult these project references as applicable.

- `docs/ARCHITECTURE.md` for the architecture proposal
- `docs/KNOWN_ISSUES.md` for known issues
- `docs/TEST_STRATEGY.md` for testing
- `docs/LICENSING.md` for licensing
- `docs/DEVELOPMENT_SETUP.md` for environment setup

## Product invariants

- Native iPad app that works offline
- Exact local B-Rep geometry is authoritative, with initial units in millimetres
- Meshes are only derived for display or interchange
- Document integrity comes before features and polish
- Never claim a test passed unless it ran and passed
- Never claim Apple build, signing, simulator or device results without evidence from that environment

## Roles

- The human Product Owner decides product direction and approvals.
- Codex is the permanent PM, Lead Architect, Technical Director and independent reviewer.
- Claude Code, run through T3 `claudeAgent`, is the lead engineer and does most implementation.

## Workflow

1. Codex assigns small tasks with acceptance criteria through `delegate_task`, using self-contained briefs. Agents talk directly, with no human relays.
2. Codex checks finished tasks with `task_status` and reads threads with `t3_thread_read`. It sends corrections with `t3_thread_send` and uses `task_cancel` when appropriate.
3. Use separate worktrees when tasks could conflict.
4. Claude verifies its work and reports the diff, tests run and limitations. It makes no unrequested changes.
5. Codex independently inspects the git diff and tests for correctness, architecture, performance, security and data integrity, and delegates any needed corrections. Codex independently reruns applicable tests before acceptance.
6. Codex updates the docs, commits accepted work and continues within the approved milestone.

## Approval

Routine reversible changes within an approved milestone need no repeated approval. Ask the Product Owner before major product or architecture choices, destructive actions or anything paid.

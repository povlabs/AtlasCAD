# AtlasCAD Agent Instructions

## Current state

Release 0.1 authorized under D7 in `docs/DECISIONS.md`. Claude develops and coordinates, Codex reviews (D5, D8). Stop before release 0.2. Record device results only when verified.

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
- Claude Code, model `claude-opus-5-6`, is PM, architect and main developer (D5, D8). It writes all software and fixes. No model substitution without owner approval.
- Codex, via T3 `codex`, hunts for bugs and reviews independently (D8). It reports findings and does not change code unless asked. If it is unavailable, a separate Claude agent reviews.
- The coordinating thread plans, reviews, commits and updates the docs. Implementation agents work on one assigned task.
- No agent accepts its own work unreviewed. See the workflow.

## Workflow

1. Work in small tasks with acceptance criteria. Delegate with self-contained briefs when it helps. Agents talk directly, with no human relays.
2. The coordinator reads finished work, sends corrections and cancels tasks that are no longer needed.
3. Use separate worktrees when tasks could conflict.
4. The implementer verifies its work and reports the diff, tests run and limitations. It makes no unrequested changes.
5. Before acceptance, someone other than the author reviews the diff for correctness, architecture, performance, security and data integrity, and reruns applicable tests from a clean build. For code Claude wrote, prefer Codex.
6. The coordinator updates the docs, commits accepted work and continues within the approved milestone.

## Approval

Routine reversible changes within an approved milestone need no repeated approval. Ask the Product Owner before major product or architecture choices, destructive actions or anything paid.

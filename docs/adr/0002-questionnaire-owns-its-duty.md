# The questionnaire owns its duty

Status: accepted

In the canonical schema the duty/rubric link lived on the per-assignment
binding: `assignment_questionnaires.duty_id` (added by bridge
`20260320011304`) implied that the *same* questionnaire could be deployed for
a different duty in different assignments. In practice the flexibility was
theoretical:

- no code path ever writes it — no controller permits `duty_id` on
  assignment questionnaires, no model association references it, and no seed
  or spec populates it;
- no code path could read it correctly either — the one reader,
  `TeammateReviewResponseMap#questionnaire_by_duty`, queried the
  `questionnaires` table for `assignment_id`/`duty_id` columns it does not
  have (broken on real data; its spec only passed on mocks);
- `Duty#has_many :teammate_review_questionnaires` already anticipated a duty
  *on the questionnaire*.

And in the real world one rubric is never used for different duties, so the
per-assignment duty was a degree of freedom nobody exercised.

**Decision:** duty ownership moves to the questionnaire. Migration
`20261113000001_move_duty_to_questionnaires` adds a nullable
`questionnaires.duty_id` (`bigint` + index, no foreign-key constraint —
matching the constraint-free `assignment_questionnaires.duty_id` precedent,
and avoiding a `BIGINT → INT` mismatch on partially-converted legacy
databases), backfills it from the assignment-questionnaire rows (a
questionnaire takes the single duty its rows agree on; conflicting rows
yield NULL — never guess), and then drops
`assignment_questionnaires.duty_id` and its index.
`TeammateReviewResponseMap#questionnaire_by_duty` now resolves through the
questionnaire's own duty, which also repairs the latent bug above. The
`duty_id` column is exposed in `Questionnaire#as_json` and permitted in the
questionnaires controller (and documented in the swagger contract).

**Considered options**

1. *Keep the per-assignment `assignment_questionnaires.duty_id`*: rejected —
   no writer, no working reader, no data in either population, and it
   contradicts how duties work (a duty rubric is the rubric *for a duty*,
   not for a duty-in-one-assignment).
2. *A free-text `questionnaires.duty` name* (as in the very old original
   Expertiza schema): rejected — duty names are instructor-scoped free text,
   so a name match across instructors would silently bind the wrong rubric,
   and the `Duty` association the app already declares is only possible
   through an id.

**Consequences**

- One questionnaire serves at most one duty. An instructor who deploys the
  same rubric in several of their own assignments shares the same duty row
  (duties are instructor-owned and join to assignments through
  `assignments_duties`), so cross-assignment reuse stays consistent.
- Questionnaires without a duty (surveys, course evaluations, quizzes,
  bookmark ratings) keep the column NULL; it is `optional` in the model.
- On the legacy-migrated population the backfill is a no-op (no legacy row
  ever had a duty), so no data moves and nothing is lost.
- `db/schema.rb` is updated through the usual converged-shape dump
  (ADR-0001). The migration suppresses the post-migration dump on a
  legacy-derived database — marker tables pre-convergence, plus the
  `utf8mb4_general_ci` collation the committed convergence leaves on every
  table post-convergence (the canonical chain is `utf8mb4_unicode_ci`) — so
  the canonical file is never clobbered by a legacy-shaped dump in a fresh
  process against an already-converged database, regardless of execution
  order.
- The production in-place rollout is unchanged: the migration is guarded,
  idempotent, reversible, and runs in the same `rake db:migrate` chain.

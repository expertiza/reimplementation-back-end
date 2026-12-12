# frozen_string_literal: true

# Moves duty ownership from the per-assignment binding to the questionnaire
# (see docs/adr/0002-questionnaire-owns-its-duty.md).
#
# The canonical schema expressed the duty/rubric link on
# `assignment_questionnaires.duty_id` (added by the 20260320011304 bridge),
# which implies the same questionnaire could be deployed for a different duty
# in different assignments. In practice no code path ever writes or reads the
# column (no controller permits it, no association references it, and every
# row is NULL in both database populations), so the link moves to
# `questionnaires.duty_id`: a rubric serves at most one duty, and an
# assignment reads that duty from the questionnaire.
#
# Guarded and idempotent on both database populations and reversible
# (`down` moves the binding back, restoring whatever duty the questionnaires
# currently carry). On a legacy source it also suppresses the post-migration
# schema dump, exactly like the convergence, so the canonical db/schema.rb is
# never clobbered by a legacy-shaped dump when this migration runs in a fresh
# process against an already-converged database (the marker tables are gone
# by then, so the detection also uses shape evidence the convergence leaves
# behind: see legacy_shape?).
class MoveDutyToQuestionnaires < ActiveRecord::Migration[8.0]
  def up
    @was_legacy = legacy_source?
    ActiveRecord.dump_schema_after_migration = false if @was_legacy

    add_column :questionnaires, :duty_id, :bigint unless column_exists?(:questionnaires, :duty_id)
    add_index :questionnaires, :duty_id unless index_exists?(:questionnaires, :duty_id)
    if column_exists?(:assignment_questionnaires, :duty_id)
      backfill_questionnaire_duties
      remove_column :assignment_questionnaires, :duty_id
    end
  end

  def down
    add_column :assignment_questionnaires, :duty_id, :bigint unless column_exists?(:assignment_questionnaires, :duty_id)
    return unless column_exists?(:questionnaires, :duty_id)

    execute <<~SQL
      UPDATE assignment_questionnaires aq
      JOIN questionnaires q ON q.id = aq.questionnaire_id
      SET aq.duty_id = q.duty_id
      WHERE q.duty_id IS NOT NULL
    SQL
    remove_column :questionnaires, :duty_id
    add_index :assignment_questionnaires, :duty_id unless index_exists?(:assignment_questionnaires, :duty_id)
  end

  private

  # A questionnaire takes the duty its assignment-questionnaire rows agree on;
  # rows that disagree (one rubric, several duties) leave it NULL — never
  # guess. On both database populations every aq.duty_id is NULL, so this is
  # a no-op there; it exists so a hand-seeded database keeps its binding.
  def backfill_questionnaire_duties
    execute <<~SQL
      UPDATE questionnaires q
      JOIN (
        SELECT questionnaire_id, MIN(duty_id) AS duty_id
        FROM assignment_questionnaires
        WHERE duty_id IS NOT NULL
        GROUP BY questionnaire_id
        HAVING COUNT(DISTINCT duty_id) = 1
      ) aq ON aq.questionnaire_id = q.id
      SET q.duty_id = aq.duty_id
    SQL
  end

  # Same legacy-source detection as the convergence
  # (20261101000005_legacy_database_convergence): positive evidence of a legacy
  # database (marker tables the canonical chain never creates, plus shape
  # evidence that survives convergence — see legacy_shape?), never the
  # absence of a canonical table.
  LEGACY_MARKERS = %w[
    sessions goldberg_roles goldberg_users versions
    review_strategies reviews automated_metareviews
    assignments_questionnaires
  ].freeze

  def legacy_source?
    LEGACY_MARKERS.any? { |t| table_exists?(t) } || legacy_shape?
  end

  # Shape evidence that SURVIVES the convergence (which drops the marker
  # tables above, so they cannot detect an already-converged legacy database
  # in a fresh process): the committed convergence converts every legacy table
  # to the `utf8mb4_general_ci` collation, while the canonical chain is
  # `utf8mb4_unicode_ci`. A database with any `utf8mb4_general_ci` table is
  # therefore legacy-derived, and its dump must not touch db/schema.rb.
  # (A fully re-converged database whose collation matches the canonical one
  # is shape-identical to the canonical chain, so dumping it is harmless.)
  def legacy_shape?
    execute(<<~SQL).first.present?
      SELECT 1 FROM information_schema.TABLES
      WHERE TABLE_SCHEMA = DATABASE()
        AND TABLE_COLLATION = 'utf8mb4_general_ci'
      LIMIT 1
    SQL
  end

  # The convergence sets ActiveRecord.dump_schema_after_migration = false in
  # its own process, but that flag does not survive across `rake db:migrate`
  # invocations; if this migration ever runs in a fresh process against an
  # already-converged database, an unguarded dump would rewrite the canonical
  # db/schema.rb with the legacy shape.
  def change_schema!
    super unless @was_legacy
  end
end

# frozen_string_literal: true

module DataTransfer
  module Adapters
    # Assignments of one course; every imported assignment belongs to that course and
    # its instructor.
    class Assignments < Base
      BOOLS = %w[private has_teams has_topics require_quiz staggered_deadline allow_suggestions].freeze
      INTS = %w[max_team_size num_reviews num_reviewers rounds_of_reviews].freeze

      def fields
        @fields ||= [
          Field.build(:name, label: 'Name', required: true),
          Field.build(:directory_path, label: 'Directory path'),
          Field.build(:spec_location, label: 'Spec location'),
          *BOOLS.map { |f| Field.build(f) },
          *INTS.map { |f| Field.build(f) }
        ]
      end

      def available_duplicate_actions = [SKIP, UPDATE]

      def import_row(attrs, dup_action: SKIP)
        name = attrs['name'].to_s
        raise RowError.new('is required', field: 'name') if name.empty?

        values = coerce(attrs, strings: %w[directory_path spec_location], booleans: BOOLS, integers: INTS)

        persist(scope.assignments.find_by(name: name), values, dup_action) do
          Assignment.new(values.merge(name: name, course_id: scope.id, instructor_id: scope.instructor_id))
        end
      end

      def export_scope = scope.assignments.order(:id)

      def export_value(assignment, key) = assignment.public_send(key)
    end
  end
end

# frozen_string_literal: true

module DataTransfer
  module Adapters
    class Assignments < Base
      BOOLS = %w[private has_teams has_topics require_quiz staggered_deadline allow_suggestions].freeze
      INTS = %w[max_team_size num_reviews num_reviewers rounds_of_reviews].freeze

      def fields
        @fields ||= [
          Field.build(:name, label: 'Name', required: true),
          Field.build(:course, label: 'Course name', external: true),
          Field.build(:instructor, label: 'Instructor username', external: true),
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

        owner = resolve_owner(attrs['instructor'])
        values = coerce(attrs, strings: %w[directory_path spec_location], booleans: BOOLS, integers: INTS)
        if attrs['course'].present?
          course = visible_courses.find_by(name: attrs['course'])
          raise RowError.new("unknown course '#{attrs['course']}'", field: 'course') unless course

          values[:course_id] = course.id
        end

        assignment = Assignment.find_by(name: name, instructor_id: owner.id)
        if assignment
          return :skipped unless dup_action == UPDATE

          assignment.assign_attributes(values)
          return :skipped unless assignment.changed?

          save_or_row_error!(assignment)
          return :updated
        end

        save_or_row_error!(Assignment.new(values.merge(name: name, instructor_id: owner.id)))
        :created
      end

      def export_scope = visible_assignments.includes(:course, :instructor).order(:id)

      def export_value(assignment, key)
        case key
        when 'course' then assignment.course&.name
        when 'instructor' then assignment.instructor&.username
        else assignment.public_send(key)
        end
      end
    end
  end
end

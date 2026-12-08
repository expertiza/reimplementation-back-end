# frozen_string_literal: true

# CSV import/export for the assignments of one course. Every imported assignment belongs to
# that course and to its instructor.
module AssignmentImportExport
  extend ActiveSupport::Concern
  include DataTransfer

  BOOLEAN_COLUMNS = %w[private has_teams has_topics require_quiz staggered_deadline allow_suggestions].freeze
  INTEGER_COLUMNS = %w[max_team_size num_reviews num_reviewers rounds_of_reviews].freeze

  class_methods do
    def import_destination_model = Course

    def import_fields
      @import_fields ||= [
        DataTransfer::Field.build(:name, label: 'Name', required: true),
        DataTransfer::Field.build(:directory_path, label: 'Directory path'),
        DataTransfer::Field.build(:spec_location, label: 'Spec location'),
        *(BOOLEAN_COLUMNS + INTEGER_COLUMNS).map { |f| DataTransfer::Field.build(f) }
      ]
    end

    def export_fields = import_fields

    def export_scope(destination:, **)
      destination.assignments.order(:id)
    end

    # Validates one row and says what to do with it, without saving anything.
    def prepare_import(row, destination:, dup_action: DataTransfer::SKIP, **)
      name = row['name'].to_s
      raise DataTransfer::RowError.new('is required', field: 'name') if name.empty?

      values = DataTransfer.attributes_from_row(row, strings: %w[directory_path spec_location],
                                                     booleans: BOOLEAN_COLUMNS, integers: INTEGER_COLUMNS)
      existing = destination.assignments.find_by(name: name)
      return duplicate_plan(existing, values, dup_action) if existing

      DataTransfer::Plan.new(:create, attributes: values.merge(name: name, course_id: destination.id,
                                                               instructor_id: destination.instructor_id))
    end

    # Creates the assignment inside the course, or updates an existing one.
    # Returns :created, :updated or :skipped.
    def create_from_import!(row, destination:, **options)
      plan = prepare_import(row, destination: destination, **options)
      run_plan(plan) { create!(plan.data[:attributes]) }
    end
  end

  # One CSV row per assignment.
  def export_rows(columns:)
    [columns.map { |key| public_send(key) }]
  end
end

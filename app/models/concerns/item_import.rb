# frozen_string_literal: true

# Import individual questions into an existing questionnaire, matching duplicates by sequence.
module ItemImport
  extend ActiveSupport::Concern
  include DataTransfer

  class_methods do
    def import_destination_model = Questionnaire

    def import_allowed?(user:, destination:)
      return false unless user.at_least?('Instructor')
      return true if user.super_admin? || destination.instructor_id == user.id

      user.at_least?('Administrator') && user.account_hierarchy_ids.include?(destination.instructor_id)
    end

    def import_fields = csv_fields(standalone: true)

    # Questionnaire CSVs can omit questions and use "type" for the questionnaire type.
    def csv_fields(standalone:)
      [
        DataTransfer::Field.build(:seq, label: 'Question number', aliases: %w[position number item_number]),
        DataTransfer::Field.build(:txt, label: 'Question text', aliases: %w[question text item_text],
                                        required: standalone),
        DataTransfer::Field.build(:item_type, label: 'Question type', required: standalone,
                                              aliases: standalone ? %w[type] : []),
        DataTransfer::Field.build(:weight, label: 'Weight'),
        DataTransfer::Field.build(:size, label: 'Size'),
        DataTransfer::Field.build(:alternatives, label: 'Alternatives'),
        DataTransfer::Field.build(:break_before, label: 'Break before'),
        DataTransfer::Field.build(:min_label, label: 'Min label'),
        DataTransfer::Field.build(:max_label, label: 'Max label')
      ]
    end

    def create_from_import!(row, destination:, dup_action:, **)
      required_value(row, 'txt')
      attributes = import_attributes(row)
      existing = destination.items.find_by(seq: attributes[:seq]) if attributes[:seq]
      plan = plan_for_record(existing, attributes, dup_action)
      run_plan(plan) { destination.items.create!(attributes.reverse_merge(break_before: false)) }
    end
  end
end

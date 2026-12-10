# frozen_string_literal: true

# Import individual questions into an existing questionnaire, matching duplicates by sequence.
module ItemImport
  extend ActiveSupport::Concern
  include DataTransfer

  class_methods do
    # The importer uses questionnaire_id from the request to find the existing
    # Questionnaire whose questions it will create or update from the CSV.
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
        DataTransfer::Field.build(:seq, aliases: %w[position number item_number]),
        DataTransfer::Field.build(:txt, aliases: %w[question text item_text], required: standalone),
        DataTransfer::Field.build(:item_type, required: standalone, aliases: standalone ? %w[type] : []),
        *%w[weight size alternatives break_before min_label max_label].map { |key| DataTransfer::Field.build(key) }
      ]
    end

    def create_from_import!(row, destination:, dup_action:, **)
      required_value(row, 'txt')
      save_csv_item!(destination, import_attributes(row), dup_action)
    end

    # Rows with a sequence can match an item in this questionnaire. An unnumbered row appends.
    def save_csv_item!(questionnaire, attributes, dup_action)
      items = questionnaire.items
      item = attributes[:seq] ? items.find_or_initialize_by(seq: attributes[:seq]) : items.build
      item.break_before = false if item.new_record?
      save_imported_record!(item, attributes, dup_action)
    end
  end
end

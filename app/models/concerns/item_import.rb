# frozen_string_literal: true

# Defines CSV columns and saves items for both item and questionnaire imports.
# For a separate item file, it also checks who may edit the selected questionnaire.
module ItemImport
  extend ActiveSupport::Concern
  include DataTransfer

  class_methods do
    # questionnaire_id identifies the existing questionnaire that receives these items.
    def import_destination_model = Questionnaire

    def import_allowed?(user:, destination:)
      return false unless user.at_least?('Instructor')
      return true if user.super_admin? || destination.instructor_id == user.id

      user.at_least?('Administrator') && user.recursively_parent_of(destination.instructor)
    end

    def import_fields = csv_fields(standalone: true)

    # Both CSV formats require item text and type. Only a standalone item file
    # can use "type" for item_type because questionnaire files use it for questionnaire_type.
    def csv_fields(standalone:)
      [
        DataTransfer::Field.build(:seq, aliases: %w[position number item_number]),
        DataTransfer::Field.build(:txt, aliases: %w[question text item_text], required: true),
        DataTransfer::Field.build(:item_type, required: true, aliases: standalone ? %w[type] : []),
        *%w[weight size alternatives break_before min_label max_label].map { |key| DataTransfer::Field.build(key) }
      ]
    end

    def create_from_import(row, destination:, dup_action:, **)
      save_csv_item!(destination, import_attributes(row), dup_action)
    end

    # Skip or update an item with the same sequence number in this questionnaire.
    # A row without a sequence number always adds an item.
    def save_csv_item!(questionnaire, attributes, dup_action)
      items = questionnaire.items
      item = attributes[:seq] ? items.find_or_initialize_by(seq: attributes[:seq]) : items.build
      item.break_before = false if item.new_record?
      save_imported_record!(item, attributes, dup_action)
    end
  end
end

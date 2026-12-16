# frozen_string_literal: true

# Each CSV row describes one item. Rows with the same questionnaire name
# belong to one questionnaire owned by the importing user.
module QuestionnaireImportExport
  extend ActiveSupport::Concern
  include DataTransfer

  ITEM_COLUMNS = %w[seq txt item_type weight size alternatives break_before min_label max_label].freeze

  class_methods do
    def import_fields
      @import_fields ||= [
        DataTransfer::Field.build(:name, required: true),
        DataTransfer::Field.build(:questionnaire_type, aliases: %w[type], required: true),
        *%w[min_item_score max_item_score private instruction_loc].map { |key| DataTransfer::Field.build(key) },
        *Item.csv_fields(standalone: false)
      ]
    end

    # Export the user's questionnaires and, if a course is selected, its instructor's questionnaires.
    # The caller can also choose to include public questionnaires from other instructors.
    def records_for_export(user:, course_id: nil, include_public: false, **)
      owners = [user.id]
      if course_id.present?
        course = Course.find_by(id: course_id)
        raise DataTransfer::NotAllowed unless course && user.can_transfer?(course)

        owners << course.instructor_id
      end
      visible = where(instructor_id: owners)
      visible = visible.or(where(private: false)) if include_public
      # Fetch items for all questionnaires together to avoid a query per questionnaire.
      visible.includes(:items).order(:id)
    end

    # The first row for each questionnaire sets its options. Later rows with
    # the same name add or update items on that questionnaire.
    def create_from_import(row, user:, imported_records: {}, dup_action: DataTransfer::SKIP, **)
      name = required_value(row, 'name')
      item = Item.import_attributes(row)
      return save_item(imported_records[name], item, dup_action) if imported_records.key?(name)

      questionnaire = find_by(name: name, instructor_id: user.id)
      return :skipped if questionnaire && dup_action != DataTransfer::UPDATE

      questionnaire ||= build_questionnaire(row, name, user)
      result = save_imported_record!(questionnaire, questionnaire_attributes(row), dup_action)
      item_result = save_item(questionnaire, item, dup_action)
      imported_records[name] = questionnaire
      result == :skipped ? item_result : result
    end

    private

    def questionnaire_attributes(row)
      DataTransfer.attributes_from_row(row, strings: %w[instruction_loc], booleans: %w[private],
                                            integers: %w[min_item_score max_item_score])
    end

    def build_questionnaire(row, name, user)
      type = normalized_type(row['questionnaire_type'])
      type.constantize.new(name: name, instructor_id: user.id, questionnaire_type: type,
                           min_item_score: 0, max_item_score: 5)
    end

    # Skip ignores existing questionnaires. For a new one, keep every item
    # even if two items have the same sequence number.
    # Update matches items by sequence number and adds any without a match.
    def save_item(questionnaire, attributes, dup_action)
      return Item.save_csv_item!(questionnaire, attributes, dup_action) if dup_action == DataTransfer::UPDATE

      questionnaire.items.create!(attributes.reverse_merge(break_before: false))
      :created
    end

    # Accept both Review and ReviewQuestionnaire, but only for known questionnaire types.
    def normalized_type(raw)
      type = raw.to_s.delete(' ')
      type = "#{type}Questionnaire" if type.present? && !type.end_with?('Questionnaire')
      return type if Questionnaire::QUESTIONNAIRE_TYPES.include?(type)

      raise DataTransfer::RowError.new("must be one of #{Questionnaire::QUESTIONNAIRE_TYPES.join(', ')}",
                                       field: 'questionnaire_type')
    end
  end

  # Repeat the questionnaire fields for each item, ordered by sequence number and ID.
  # A questionnaire without items contributes no rows.
  def export_rows(columns:)
    items.map do |item|
      columns.map { |key| ITEM_COLUMNS.include?(key) ? item.public_send(key) : public_send(key) }
    end
  end
end

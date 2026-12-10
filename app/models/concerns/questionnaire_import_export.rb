# frozen_string_literal: true

# CSV import/export for questionnaires, one row per question. Rows that share a questionnaire
# name are grouped into one questionnaire; the questionnaire columns of the group's first row
# are used. A row without question text creates just the questionnaire. A questionnaire
# belongs to an instructor rather than to a course or assignment, so the importing user
# becomes its owner. A questionnaire that already exists is skipped together with its rows.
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

    # Select questionnaires owned by instructors visible to the caller, in ID order.
    # Preload items because each question contributes a separate CSV row.
    def records_for_export(user:, **)
      owners = DataTransfer.visible_owner_ids(user)
      (owners ? where(instructor_id: owners) : all).includes(:items).order(:id)
    end

    # The first row for each name supplies the questionnaire attributes. Subsequent
    # rows in the same file contribute questions to that questionnaire.
    def create_from_import!(row, user:, state: {}, dup_action: DataTransfer::SKIP, **)
      name = required_value(row, 'name')
      item = Item.import_attributes(row)
      return save_item(state[name], item, dup_action) if state.key?(name)

      questionnaire = find_by(name: name, instructor_id: user.id)
      return :skipped if questionnaire && dup_action != DataTransfer::UPDATE

      questionnaire ||= build_questionnaire(row, name, user)
      result = save_imported_record!(questionnaire, questionnaire_attributes(row), dup_action)
      item_result = save_item(questionnaire, item, dup_action, fallback: result)
      state[name] = questionnaire
      result == :created ? :created : item_result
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

    # A new questionnaire can contain multiple questions at the same position.
    # Only update mode uses the sequence to find an existing question.
    def save_item(questionnaire, attributes, dup_action, fallback: :skipped)
      return fallback unless attributes

      attributes = attributes.reverse_merge(break_before: false)
      return Item.save_csv_item!(questionnaire, attributes, dup_action) if dup_action == DataTransfer::UPDATE

      questionnaire.items.create!(attributes)
      :created
    end

    def normalized_type(raw)
      type = raw.to_s.delete(' ')
      type = "#{type}Questionnaire" if type.present? && !type.end_with?('Questionnaire')
      return type if Questionnaire::QUESTIONNAIRE_TYPES.include?(type)

      raise DataTransfer::RowError.new("must be one of #{Questionnaire::QUESTIONNAIRE_TYPES.join(', ')}",
                                       field: 'questionnaire_type')
    end
  end

  # One CSV row per question (a questionnaire without questions gives one row).
  def export_rows(columns:)
    sorted = items.sort_by { |i| [i.seq.to_i, i.id] }
    # [nil] gives one row with empty question columns when there are no questions
    (sorted.presence || [nil]).map do |item|
      columns.map { |key| ITEM_COLUMNS.include?(key) ? item&.public_send(key) : public_send(key) }
    end
  end
end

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
        DataTransfer::Field.build(:name, label: 'Name', required: true),
        DataTransfer::Field.build(:questionnaire_type, label: 'Type', aliases: %w[type], required: true),
        DataTransfer::Field.build(:min_item_score, label: 'Min item score'),
        DataTransfer::Field.build(:max_item_score, label: 'Max item score'),
        DataTransfer::Field.build(:private, label: 'Private'),
        DataTransfer::Field.build(:instruction_loc, label: 'Instruction location'),
        DataTransfer::Field.build(:seq, label: 'Question number', aliases: %w[position number]),
        DataTransfer::Field.build(:txt, label: 'Question text', aliases: %w[question text]),
        DataTransfer::Field.build(:item_type, label: 'Question type'),
        DataTransfer::Field.build(:weight, label: 'Weight'),
        DataTransfer::Field.build(:size, label: 'Size'),
        DataTransfer::Field.build(:alternatives, label: 'Alternatives'),
        DataTransfer::Field.build(:break_before, label: 'Break before'),
        DataTransfer::Field.build(:min_label, label: 'Min label'),
        DataTransfer::Field.build(:max_label, label: 'Max label')
      ]
    end

    def export_fields = import_fields

    def export_scope(user:, **)
      owners = DataTransfer.visible_owner_ids(user)
      (owners ? where(instructor_id: owners) : all).includes(:items).order(:id)
    end

    # Validates one row and says what to do with it, without saving anything.
    def prepare_import(row, user:, state: {}, dup_action: DataTransfer::SKIP, **)
      name = row['name'].to_s
      raise DataTransfer::RowError.new('is required', field: 'name') if name.empty?

      item = Item.import_attributes(row)
      # +state+ holds the questionnaires already handled earlier in this same file, by name:
      # their other rows just add (or update) a question.
      return DataTransfer::Plan.new(:add_item, item: item) if state[name]

      existing = find_by(name: name, instructor_id: user.id)
      return duplicate_plan(existing, update_attributes_for(row), dup_action, item: item) if existing

      DataTransfer::Plan.new(:create, name: name, item: item, attributes: attributes_for(row, name, user))
    end

    # Creates the questionnaire on its first row (or updates an existing one) and adds or
    # updates a question for every row that has one. Returns :created, :updated or :skipped.
    def create_from_import!(row, user:, state: {}, dup_action: DataTransfer::SKIP, **options)
      plan = prepare_import(row, user: user, state: state, dup_action: dup_action, **options)
      case plan.action
      when :skip then :skipped
      when :add_item then save_item(state[row['name']], plan.data[:item], dup_action) || :skipped
      when :update then update_questionnaire(plan, state, row['name'], dup_action)
      else create_questionnaire(plan, state, dup_action)
      end
    end

    private

    def create_questionnaire(plan, state, dup_action)
      type = plan.data[:attributes][:questionnaire_type]
      questionnaire = state[plan.data[:name]] = type.constantize.create!(plan.data[:attributes])
      save_item(questionnaire, plan.data[:item], dup_action)
      :created
    end

    def update_questionnaire(plan, state, name, dup_action)
      questionnaire = state[name] = plan.data[:record]
      result = update_record!(questionnaire, plan.data[:attributes])
      save_item(questionnaire, plan.data[:item], dup_action) || result
    end

    # An update only changes the columns the row provides (the type of a questionnaire never changes).
    def update_attributes_for(row)
      DataTransfer.attributes_from_row(row, strings: %w[instruction_loc], booleans: %w[private],
                                            integers: %w[min_item_score max_item_score])
    end

    def attributes_for(row, name, user)
      type = normalized_type(row['questionnaire_type'])
      { min_item_score: 0, max_item_score: 5 }
        .merge(DataTransfer.attributes_from_row(row, strings: %w[instruction_loc], booleans: %w[private],
                                                     integers: %w[min_item_score max_item_score]))
        .merge(name: name, instructor_id: user.id, questionnaire_type: type)
    end

    # "Review" and "Review Questionnaire" both mean ReviewQuestionnaire.
    # Adds the question, or (when updating) changes the one at the same position (seq).
    # Returns :created, :updated, or nil when the row has no question.
    def save_item(questionnaire, attributes, dup_action)
      return nil unless attributes

      existing = dup_action == DataTransfer::UPDATE && attributes[:seq] &&
                 questionnaire.items.find_by(seq: attributes[:seq])
      return update_record!(existing, attributes) if existing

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

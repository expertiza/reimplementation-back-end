# frozen_string_literal: true

# CSV import/export for questionnaires, one row per question. Rows that share a questionnaire
# name are grouped into one questionnaire; the questionnaire columns of the group's first row
# are used. A row without question text creates just the questionnaire. A questionnaire
# belongs to an instructor rather than to a course or assignment, so the importing user
# becomes its owner. A questionnaire that already exists is skipped together with its rows.
module QuestionnaireImportExport
  extend ActiveSupport::Concern
  include Transferable

  ITEM_COLUMNS = %w[seq txt item_type weight size alternatives break_before min_label max_label].freeze

  class_methods do
    include DataTransfer::Coercion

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
    def prepare_import(row, user:, state: {}, **)
      name = row['name'].to_s
      raise DataTransfer::RowError.new('is required', field: 'name') if name.empty?
      # +state+ holds the questionnaires created earlier in this same file, by name.
      # One that exists from before the import is skipped; one created by an earlier row
      # just gets another question.
      return DataTransfer::Plan.new(:skip) if state[name].nil? && exists?(name: name, instructor_id: user.id)

      item = item_attributes(row)
      return DataTransfer::Plan.new(:add_item, item: item) if state[name]

      DataTransfer::Plan.new(:create, name: name, item: item, attributes: attributes_for(row, name, user))
    end

    # Creates the questionnaire on its first row and adds a question for every row that has one.
    # Returns :created or :skipped.
    def create_from_import!(row, user:, state: {}, **options)
      plan = prepare_import(row, user: user, state: state, **options)
      return :skipped if plan.action == :skip

      if plan.action == :create
        type = plan.data[:attributes][:questionnaire_type]
        state[plan.data[:name]] = type.constantize.create!(plan.data[:attributes])
      end
      add_item(state[row['name']], plan.data[:item]) # nil when the row has no question
      :created
    end

    private

    def attributes_for(row, name, user)
      type = normalized_type(row['questionnaire_type'])
      { min_item_score: 0, max_item_score: 5 }
        .merge(coerce(row, strings: %w[instruction_loc], booleans: %w[private],
                           integers: %w[min_item_score max_item_score]))
        .merge(name: name, instructor_id: user.id, questionnaire_type: type)
    end

    # "Review" and "Review Questionnaire" both mean ReviewQuestionnaire.
    def normalized_type(raw)
      type = raw.to_s.delete(' ')
      type = "#{type}Questionnaire" if type.present? && !type.end_with?('Questionnaire')
      return type if Questionnaire::QUESTIONNAIRE_TYPES.include?(type)

      raise DataTransfer::RowError.new("must be one of #{Questionnaire::QUESTIONNAIRE_TYPES.join(', ')}",
                                       field: 'questionnaire_type')
    end

    # The question described by a row, or nil when the row has no question text.
    def item_attributes(row)
      return nil if row['txt'].nil? && row['item_type'].blank?

      coerce(row, strings: %w[size alternatives min_label max_label], booleans: %w[break_before],
                  integers: %w[weight seq])
        .reverse_merge(break_before: false)
        .merge(txt: row['txt'].to_s, item_type: normalized_item_type(row['item_type']))
    end

    def normalized_item_type(raw)
      type = raw.to_s.strip
      raise DataTransfer::RowError.new('is required', field: 'item_type') if type.empty?

      Item::ITEM_TYPES.find { |t| t.casecmp?(type) } ||
        raise(DataTransfer::RowError.new("must be one of #{Item::ITEM_TYPES.join(', ')}", field: 'item_type'))
    end

    def add_item(questionnaire, attributes)
      questionnaire.items.create!(attributes) if attributes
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

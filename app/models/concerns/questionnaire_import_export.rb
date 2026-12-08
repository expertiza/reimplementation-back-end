# frozen_string_literal: true

# CSV import/export for questionnaires. They belong to an instructor, not to a course or
# assignment, so there is no destination: the importing user becomes the owner.
module QuestionnaireImportExport
  extend ActiveSupport::Concern

  class_methods do
    include DataTransfer::Coercion

    def import_destination_model = nil

    # Who may import or export questionnaires at all.
    def import_min_role = 'Instructor'

    def import_fields
      @import_fields ||= [
        DataTransfer::Field.build(:name, label: 'Name', required: true),
        DataTransfer::Field.build(:questionnaire_type, label: 'Type', aliases: %w[type], required: true),
        DataTransfer::Field.build(:min_item_score, label: 'Min item score'),
        DataTransfer::Field.build(:max_item_score, label: 'Max item score'),
        DataTransfer::Field.build(:private, label: 'Private'),
        DataTransfer::Field.build(:instruction_loc, label: 'Instruction location')
      ]
    end

    def export_fields = import_fields

    # Super administrators see everything, administrators their own and their descendants', instructors their own.
    def export_scope(user:, **)
      return order(:id) if user.role.name == 'Super Administrator'

      admin = user.role.all_privileges_of?(Role.find_by(name: 'Administrator'))
      where(instructor_id: admin ? user.self_and_descendant_ids : [user.id]).order(:id)
    end

    # Validates one row and says what to do with it, without saving anything.
    def prepare_import(row, user:, **)
      name = row['name'].to_s
      raise DataTransfer::RowError.new('is required', field: 'name') if name.empty?
      return DataTransfer::Plan.new(:skip) if exists?(name: name, instructor_id: user.id)

      values = coerce(row, strings: %w[instruction_loc], booleans: %w[private],
                           integers: %w[min_item_score max_item_score])
      DataTransfer::Plan.new(:create, type: normalized_type(row['questionnaire_type']), name: name, values: values)
    end

    # Creates the questionnaire for the importing user. Returns :created or :skipped.
    def create_from_import!(row, user:, **options)
      plan = prepare_import(row, user: user, **options)
      return :skipped if plan.action == :skip

      type = plan.data[:type]
      type.constantize.create!({ min_item_score: 0, max_item_score: 5 }.merge(plan.data[:values])
                                 .merge(name: plan.data[:name], instructor_id: user.id, questionnaire_type: type))
      :created
    end

    private

    def normalized_type(raw)
      type = raw.to_s.delete(' ')
      type = "#{type}Questionnaire" if type.present? && !type.end_with?('Questionnaire')
      return type if Questionnaire::QUESTIONNAIRE_TYPES.include?(type)

      raise DataTransfer::RowError.new("must be one of #{Questionnaire::QUESTIONNAIRE_TYPES.join(', ')}",
                                       field: 'questionnaire_type')
    end
  end

  # One CSV row per questionnaire.
  def export_rows(columns:)
    [columns.map { |key| public_send(key) }]
  end
end

# frozen_string_literal: true

module DataTransfer
  module Adapters
    class Questionnaires < Base
      def fields
        @fields ||= [
          Field.build(:name, label: 'Name', required: true),
          Field.build(:questionnaire_type, label: 'Type', aliases: %w[type], required: true),
          Field.build(:min_item_score, label: 'Min item score'),
          Field.build(:max_item_score, label: 'Max item score'),
          Field.build(:private, label: 'Private'),
          Field.build(:instruction_loc, label: 'Instruction location')
        ]
      end

      def available_duplicate_actions = [SKIP, UPDATE]

      def import_row(attrs, dup_action: SKIP)
        name = attrs['name'].to_s
        raise RowError.new('is required', field: 'name') if name.empty?

        values = coerce(attrs, strings: %w[instruction_loc], booleans: %w[private],
                               integers: %w[min_item_score max_item_score])
        existing = Questionnaire.find_by(name: name, instructor_id: current_user.id)
        if existing
          return :skipped unless dup_action == UPDATE

          existing.assign_attributes(values)
          return :skipped unless existing.changed?

          save_or_row_error!(existing)
          return :updated
        end

        type = attrs['questionnaire_type'].to_s.delete(' ')
        type = "#{type}Questionnaire" if type.present? && !type.end_with?('Questionnaire')
        unless Questionnaire::QUESTIONNAIRE_TYPES.include?(type)
          raise RowError.new("must be one of #{Questionnaire::QUESTIONNAIRE_TYPES.join(', ')}",
                             field: 'questionnaire_type')
        end

        record = type.constantize.new({ min_item_score: 0, max_item_score: 5 }.merge(values)
                                        .merge(name: name, instructor_id: current_user.id, questionnaire_type: type))
        save_or_row_error!(record)
        :created
      end

      def export_scope
        ids = visible_owner_ids
        (ids ? Questionnaire.where(instructor_id: ids) : Questionnaire.all).order(:id)
      end

      def export_value(record, key) = record.public_send(key)
    end
  end
end

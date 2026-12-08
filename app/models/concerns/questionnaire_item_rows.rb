# frozen_string_literal: true

# The question part of a questionnaire CSV row: turning the row's question columns into an
# Item and adding it to (or updating it in) a questionnaire.
module QuestionnaireItemRows
  extend ActiveSupport::Concern

  ITEM_COLUMNS = %w[seq txt item_type weight size alternatives break_before min_label max_label].freeze

  class_methods do
    private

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
  end
end

# frozen_string_literal: true

module DataTransfer
  module Adapters
    # The items (questions) of one questionnaire, matched by position (seq).
    class Items < Base
      def fields
        @fields ||= [
          Field.build(:seq, label: 'Sequence', aliases: %w[position number]),
          Field.build(:txt, label: 'Text', aliases: %w[question text], required: true),
          Field.build(:item_type, label: 'Item type', aliases: %w[type], required: true),
          Field.build(:weight, label: 'Weight'),
          Field.build(:size, label: 'Size'),
          Field.build(:alternatives, label: 'Alternatives'),
          Field.build(:break_before, label: 'Break before'),
          Field.build(:min_label, label: 'Min label'),
          Field.build(:max_label, label: 'Max label')
        ]
      end

      def available_duplicate_actions = [SKIP, UPDATE]

      def prepare_import(_rows)
        @existing = scope.items.index_by { |i| i.seq.to_i }
      end

      def import_row(attrs, dup_action: SKIP)
        raise RowError.new('is required', field: 'txt') if attrs['txt'].nil?

        type = attrs['item_type'].to_s.strip
        raise RowError.new('is required', field: 'item_type') if type.empty?
        unless Item::ITEM_TYPES.any? { |t| t.casecmp?(type) }
          raise RowError.new("must be one of #{Item::ITEM_TYPES.join(', ')}", field: 'item_type')
        end

        values = coerce(attrs, strings: %w[size alternatives min_label max_label], booleans: %w[break_before],
                               integers: %w[weight seq])
        values[:txt] = attrs['txt']
        values[:item_type] = Item::ITEM_TYPES.find { |t| t.casecmp?(type) }
        persist(values[:seq] && @existing[values[:seq]], values, dup_action) do
          scope.items.build({ break_before: false }.merge(values)).tap { |item| @existing[item.seq.to_i] = item }
        end
      end

      def export_scope = scope.items.reorder(:seq, :id)

      def export_value(item, key) = item.public_send(key)
    end
  end
end

# frozen_string_literal: true

require 'csv'

module DataTransfer
  # Generates CSV text from an adapter's export scope.
  class Exporter
    FORMULA_PREFIX = /\A[=+\-@\t\r]/

    # +columns+ is an ordered list of field keys; defaults to all exportable fields.
    def initialize(adapter:, columns: nil)
      @adapter = adapter
      available = adapter.exportable_fields.index_by(&:key)
      keys = columns.presence ? Array(columns).map(&:to_s) : available.keys
      unknown = keys - available.keys
      raise ArgumentError, "Unknown export columns: #{unknown.join(', ')}" unless unknown.empty?

      @fields = keys.map { |k| available[k] }
    end

    def to_csv
      CSV.generate do |csv|
        csv << @fields.map(&:key)
        scope = @adapter.export_scope
        iterate(scope) { |record| csv << @fields.map { |f| sanitize(@adapter.export_value(record, f.key)) } }
      end
    end

    private

    # find_each batches by primary key and ignores any order the adapter declared, so
    # only use it for unordered scopes.
    def iterate(scope, &block)
      if scope.respond_to?(:find_each) && scope.order_values.empty?
        scope.find_each(&block)
      else
        scope.each(&block)
      end
    end

    # Neutralize spreadsheet formula injection (cells starting with = + - @).
    def sanitize(value)
      return value unless value.is_a?(String) && value.match?(FORMULA_PREFIX)

      "'#{value}"
    end
  end
end

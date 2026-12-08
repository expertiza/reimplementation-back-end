# frozen_string_literal: true

module DataTransfer
  # Turns raw CSV strings into typed attribute hashes, raising RowError (with the
  # offending field) when a value cannot be understood. Entities +extend+ this.
  module Coercion
    BOOLEANS = {
      'true' => true, '1' => true, 'yes' => true, 'y' => true,
      'false' => false, '0' => false, 'no' => false, 'n' => false
    }.freeze

    private

    def parse_bool(raw, field)
      return nil if raw.blank?

      BOOLEANS.fetch(raw.to_s.strip.downcase) do
        raise RowError.new("must be true or false, got '#{raw}'", field: field)
      end
    end

    def parse_int(raw, field)
      return nil if raw.blank?

      Integer(raw.to_s.strip, 10)
    rescue ArgumentError
      raise RowError.new("must be a whole number, got '#{raw}'", field: field)
    end

    # Builds {attr => value} for the listed fields that are present in the row.
    def coerce(row, booleans: [], integers: [], strings: [])
      # Plain text columns are kept as they are (blank ones are left out so model defaults apply);
      # booleans and integers are converted below.
      out = row.slice(*strings.map(&:to_s)).select { |_, v| v.present? }.symbolize_keys
      out.merge(typed(row, booleans) { |v, k| parse_bool(v, k) })
         .merge(typed(row, integers) { |v, k| parse_int(v, k) })
    end

    # Converts the +keys+ columns with the given block, leaving out blank cells.
    def typed(row, keys)
      keys.each_with_object({}) do |k, out|
        value = yield(row[k.to_s], k.to_s)
        out[k.to_sym] = value unless value.nil?
      end
    end
  end
end

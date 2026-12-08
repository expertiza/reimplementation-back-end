# frozen_string_literal: true

require 'csv'

module DataTransfer
  # Reads an uploaded CSV: size and row limits, UTF-8, header matching and real line
  # numbers. It knows the entity's fields but nothing about what a row means.
  class CsvReader
    MAX_BYTES = 2.megabytes
    MAX_ROWS = 5_000

    # +columns+ are the field keys found in the file, +rows+ are [line_number, {key => text}],
    # +ignored+ are headers that matched no field.
    Contents = Struct.new(:columns, :rows, :ignored)

    def initialize(io, fields:, use_headers: true, ordered_fields: nil)
      if !use_headers && !ordered_fields.is_a?(Array)
        raise ArgumentError, 'ordered_fields is required when the file has no header row'
      end

      @io = io
      @fields = fields
      @use_headers = use_headers
      @ordered_fields = ordered_fields
    end

    def read
      table = read_table
      header = @use_headers ? table.shift : nil # first row, removed from the data rows
      raise FileError, "Too many rows (maximum #{MAX_ROWS})" if table.size > MAX_ROWS

      mapping, ignored = column_mapping(header)
      # Turn each row of cells into {field_key => text}, using the column positions found above.
      rows = table.map { |line, cells| [line, mapping.to_h { |i, key| [key, cells[i]&.strip] }] }
      Contents.new(mapping.values, rows, ignored)
    end

    private

    # Returns [[source_line, cells], ...], skipping blank lines but keeping each record's
    # real line number (also after blank or multi-line records).
    def read_table
      csv = CSV.new(read_text, headers: false)
      csv.each_with_object([]) do |cells, table|
        next if cells.empty? # blank line

        # lineno is the line where the record ENDS; subtract the line breaks inside quoted
        # cells to get the line where it starts.
        table << [csv.lineno - cells.sum { |c| c.to_s.count("\n") }, cells]
      end
    rescue CSV::MalformedCSVError => e
      raise FileError, "Malformed CSV: #{e.message}"
    end

    def read_text
      data = @io.read(MAX_BYTES + 1).to_s
      raise FileError, "File too large (maximum #{MAX_BYTES / 1.megabyte} MB)" if data.bytesize > MAX_BYTES

      data.force_encoding(Encoding::UTF_8)
      raise FileError, 'File is not valid UTF-8' unless data.valid_encoding?

      data.delete_prefix("\uFEFF")
    end

    def column_mapping(header)
      @use_headers ? map_header_row(header&.last || []) : map_ordered_fields
    end

    # "Username", "user name" and aliases all find the same field.
    def field_lookup
      @field_lookup ||= @fields.each_with_object({}) do |f, lookup|
        f.header_names.each { |h| lookup[h] ||= f.key }
      end
    end

    def map_header_row(headers)
      mapping = {}
      ignored = []
      headers.each_with_index do |header, i|
        key = field_lookup[DataTransfer.normalize_header(header)]
        next ignored << header.to_s.strip unless key
        raise FileError, "Column '#{header.to_s.strip}' duplicates another column for '#{key}'" if mapping.value?(key)

        mapping[i] = key
      end
      [mapping, ignored]
    end

    def map_ordered_fields
      valid = @fields.map(&:key)
      mapping = {}
      @ordered_fields.each_with_index do |name, i|
        next if name.blank?
        raise FileError, "Unknown field '#{name}'" unless valid.include?(name)
        raise FileError, "Field '#{name}' is mapped to more than one column" if mapping.value?(name)

        mapping[i] = name
      end
      [mapping, []]
    end
  end
end

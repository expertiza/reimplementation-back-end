# frozen_string_literal: true

require 'csv'

module DataTransfer
  # Parses a CSV upload, maps headers to adapter fields and runs the adapter for
  # each row, collecting per-row results.
  #
  #   on_error: :abort (default) - any invalid row rolls back the whole batch
  #             :skip            - invalid rows are reported, valid rows are kept
  #   validate_only:  true             - validate everything, then roll back
  #   use_headers: false         - the file has no header row; +ordered_fields+ names
  #                                the field for each column (blank = ignore column)
  #   dup_action:                - one of adapter.available_duplicate_actions
  class Importer
    MAX_BYTES = 2 * 1024 * 1024
    MAX_ROWS = 5_000

    Result = Struct.new(:committed, :validate_only, :created, :updated, :skipped, :users_created,
                        :errors, :ignored_columns, keyword_init: true) do
      def to_h
        super.merge(error_count: errors.size)
      end
    end

    def initialize(adapter:, io:, validate_only: false, on_error: :abort, use_headers: true, ordered_fields: nil,
                   dup_action: nil)
      @adapter = adapter
      @io = io
      @validate_only = validate_only
      @on_error = on_error.to_sym
      @use_headers = use_headers
      @ordered_fields = ordered_fields
      @dup_action = dup_action.presence || adapter.available_duplicate_actions.first
      raise ArgumentError, 'on_error must be abort or skip' unless %i[abort skip].include?(@on_error)
      unless adapter.available_duplicate_actions.include?(@dup_action)
        raise ArgumentError, "Unknown duplicate action '#{@dup_action}'"
      end

      return unless !use_headers && !ordered_fields.is_a?(Array)

      raise ArgumentError, 'ordered_fields is required when the file has no header row'
    end

    def call
      headers, rows, ignored = parse
      missing = @adapter.importable_fields.select(&:required).reject { |f| headers.value?(f.key) }
      unless missing.empty?
        return failure(ignored, missing.map do |f|
          { row: nil, field: f.key, message: "missing required column '#{f.key}'" }
        end)
      end

      @adapter.prepare_import(rows.map(&:last))
      created = updated = skipped = 0
      errors = []

      ActiveRecord::Base.transaction do
        rows.each do |line, attrs|
          outcome = import_one(attrs, line, errors)
          created += 1 if outcome == :created
          updated += 1 if outcome == :updated
          skipped += 1 if outcome == :skipped
        end
        raise ActiveRecord::Rollback if @validate_only || (@on_error == :abort && errors.any?)
      end

      aborted = @on_error == :abort && errors.any?
      # An aborted real import saves nothing, so its counts are reported as zero.
      saved = ->(count) { aborted && !@validate_only ? 0 : count }
      users_created = @adapter.respond_to?(:users_created) ? @adapter.users_created : 0
      Result.new(committed: !@validate_only && !aborted, validate_only: @validate_only,
                 created: saved.call(created), updated: saved.call(updated), skipped: skipped,
                 users_created: saved.call(users_created), errors: errors, ignored_columns: ignored)
    end

    private

    def import_one(attrs, line, errors)
      ActiveRecord::Base.transaction(requires_new: true) { @adapter.import_row(attrs, dup_action: @dup_action) }
    rescue DataTransfer::RowError => e
      errors << { row: line, field: e.field, message: e.message }
      nil
    rescue ActiveRecord::RecordInvalid => e
      errors << { row: line, field: nil, message: e.record.errors.full_messages.to_sentence }
      nil
    end

    def failure(ignored, errors)
      Result.new(committed: false, validate_only: @validate_only, created: 0, updated: 0, skipped: 0, users_created: 0,
                 errors: errors, ignored_columns: ignored)
    end

    # Returns [{column_index => field_key}, [[line_number, attrs], ...], ignored_headers]
    def parse
      table = read_table
      header = @use_headers ? table.first : nil
      data_rows = @use_headers ? table.drop(1) : table
      raise FileError, "Too many rows (maximum #{MAX_ROWS})" if data_rows.size > MAX_ROWS

      mapping, ignored = @use_headers ? map_header_row(header&.last || []) : map_ordered_fields
      rows = data_rows.map do |line, cells|
        [line, mapping.each_with_object({}) { |(i, key), h| h[key] = cells[i]&.strip }]
      end
      [mapping, rows, ignored]
    end

    # Returns [[source_line, cells], ...], skipping blank lines but keeping the real
    # line number of each record (also correct after blank or multi-line records).
    def read_table
      csv = CSV.new(read_text, headers: false)
      csv.each_with_object([]) do |cells, table|
        next if cells.empty? # blank line; CSV's skip_blanks would also hide it from lineno

        extra_lines = cells.sum { |c| c.to_s.count("\n") }
        table << [csv.lineno - extra_lines, cells]
      end
    rescue CSV::MalformedCSVError => e
      raise FileError, "Malformed CSV: #{e.message}"
    end

    def field_lookup
      @field_lookup ||= @adapter.importable_fields.each_with_object({}) do |f, lookup|
        f.header_names.each { |h| lookup[h] ||= f.key }
      end
    end

    def map_header_row(headers)
      mapping = {}
      ignored = []
      headers.each_with_index do |header, i|
        key = field_lookup[DataTransfer.normalize_header(header)]
        unless key
          ignored << header.to_s.strip
          next
        end
        raise FileError, "Column '#{header.to_s.strip}' duplicates another column for '#{key}'" if mapping.value?(key)

        mapping[i] = key
      end
      [mapping, ignored]
    end

    def map_ordered_fields
      valid = @adapter.importable_fields.map(&:key)
      mapping = {}
      @ordered_fields.each_with_index do |name, i|
        next if name.blank?
        raise FileError, "Unknown field '#{name}'" unless valid.include?(name)
        raise FileError, "Field '#{name}' is mapped to more than one column" if mapping.value?(name)

        mapping[i] = name
      end
      [mapping, []]
    end

    def read_text
      data = @io.read(MAX_BYTES + 1).to_s
      raise FileError, "File too large (maximum #{MAX_BYTES / 1.megabyte} MB)" if data.bytesize > MAX_BYTES

      data.force_encoding(Encoding::UTF_8)
      raise FileError, 'File is not valid UTF-8' unless data.valid_encoding?

      data.delete_prefix('﻿')
    end
  end
end

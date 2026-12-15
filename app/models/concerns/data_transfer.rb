# frozen_string_literal: true

require 'csv'

# Coordinates CSV imports and exports for Expertiza models.
# On import, it matches CSV columns to model fields and passes each row to the
# model's create_from_import method. The model decides what to create, update,
# or skip. The whole file is saved only if every row succeeds. A preview or
# any row error rolls back all changes. Errors identify the line in the CSV.
# On export, it asks the model for records the caller may access and formats the
# selected fields as CSV text.
module DataTransfer
  extend ActiveSupport::Concern

  # Most exports emit a single row. Models may supply values from associated records.
  def export_rows(columns:)
    [columns.map { |key| export_value(key) }]
  end

  def export_value(key)
    public_send(key)
  end

  # What every importable entity gets by doing `include DataTransfer`: who may import into
  # or export from it, and how duplicates are handled. Entities override only what differs.
  class_methods do
    # Returns the class the importer looks up before it reads the CSV rows.
    # For example, returning Assignment makes it look up the assignment named by assignment_id.
    # The default nil means the import needs no parent record ID.
    def import_destination_model = nil

    # Request parameter that names the destination, e.g. :assignment_id.
    def import_destination_param
      :"#{import_destination_model.model_name.singular}_id"
    end

    # By default the same column declarations drive both dialogs.
    def export_fields = import_fields.select(&:exportable)

    def supports_user_creation? = false

    # What an import may do with a row that matches an existing record. First is the default.
    def import_duplicate_actions = [DataTransfer::SKIP, DataTransfer::UPDATE]

    # Teaching assistants can export course rosters and teams. Editing them by CSV requires an instructor.
    def import_allowed?(user:, destination: nil)
      return false if destination.is_a?(Course) && user.teaching_assistant?

      transfer_allowed?(user, destination)
    end

    def export_allowed?(user:, destination: nil)
      transfer_allowed?(user, destination)
    end

    private

    # Return the required cell or identify its column in the row error.
    def required_value(row, key)
      row[key].presence || raise(DataTransfer::RowError.new('is required', field: key))
    end

    # Persist a scoped record using the duplicate action chosen in the import dialog.
    def save_imported_record!(record, attributes, dup_action)
      if record.new_record?
        record.update!(attributes)
        return :created
      end
      return :skipped unless dup_action == UPDATE

      update_record!(record, attributes)
    end

    # Saves only when something actually changed. Returns :updated or :skipped.
    def update_record!(record, attributes)
      record.assign_attributes(attributes)
      return :skipped unless record.changed?

      record.save!
      :updated
    end

    # No destination: a minimum role is enough. With one: the user must manage it.
    def transfer_allowed?(user, destination)
      return user.at_least?('Instructor') if import_destination_model.nil?

      user.can_transfer?(destination)
    end
  end

  # What to do with a row that matches an existing record (sent by the import dialog).
  SKIP = 'SkipRecordAction'
  UPDATE = 'UpdateExistingRecordAction'

  # The class named in the URL is not an importable entity.
  class UnsupportedClass < StandardError; end

  # The assignment/course the records go into was not given or does not exist.
  class MissingDestination < StandardError; end

  # The user may not import into / export from that destination.
  class NotAllowed < StandardError; end

  # Ids of the instructors whose records +user+ may see or act for; nil means everyone.
  # Used to filter courses by owner.
  def self.visible_owner_ids(user)
    return nil if user.super_admin?

    user.at_least?('Administrator') ? user.self_and_descendant_ids : [user.id]
  end

  # When headers are present, match their normalized spelling to field keys or aliases.
  # Headerless files use the ordered_fields supplied by the caller.
  # "User Name " / "user-name" / "USERNAME" -> "user_name" / "user_name" / "username"
  def self.normalize_header(header)
    header.to_s.strip.downcase.gsub(/[\s-]+/, '_')
  end

  # The dialog and the CSV reader must accept the same headers, including aliases.
  def self.header_lookup(fields)
    fields.each_with_object({}) do |field, lookup|
      field.header_names.each { |header| lookup[header] ||= field.key }
    end
  end

  # Raised by an adapter for a problem with a single CSV row.
  class RowError < StandardError
    attr_reader :field

    def initialize(message, field: nil)
      super(message)
      @field = field
    end
  end

  # Raised when the file as a whole cannot be processed (too large, malformed, ...).
  class FileError < StandardError; end

  # A single CSV column declared by an adapter. The same declaration drives
  # import (header matching), export (column selection) and API metadata.
  # +external+ marks columns that come from related records rather than the
  # resource's own table.
  Field = Struct.new(:key, :aliases, :required, :exportable, :external, keyword_init: true) do
    def self.build(key, aliases: [], required: false, exportable: true, external: false)
      new(key: key.to_s, aliases: aliases, required: required, exportable: exportable, external: external)
    end

    # Header spellings accepted on import, normalized.
    def header_names
      ([key] + aliases).map { |h| DataTransfer.normalize_header(h) }
    end
  end

  # Turns one CSV row (all cells are text) into the attributes hash a model can save:
  # +strings+ are kept as text, +booleans+ become true/false ("yes", "no", "1", "0", ...)
  # and +integers+ become numbers. Blank cells are left out so the model's defaults apply;
  # a value that cannot be converted raises a RowError naming its column.
  def self.attributes_from_row(row, strings: [], booleans: [], integers: [])
    text = row.slice(*strings.map(&:to_s)).compact_blank.symbolize_keys
    text.merge(convert_columns(row, booleans) { |v, col| to_boolean(v, col) })
        .merge(convert_columns(row, integers) { |v, col| to_integer(v, col) })
  end

  BOOLEANS = {
    'true' => true, '1' => true, 'yes' => true, 'y' => true,
    'false' => false, '0' => false, 'no' => false, 'n' => false
  }.freeze

  def self.to_boolean(raw, column)
    BOOLEANS.fetch(raw.to_s.strip.downcase) do
      raise RowError.new("must be true or false, got '#{raw}'", field: column)
    end
  end

  # Parse a base-10 integer and turn Ruby's ArgumentError into a row error
  # so the import report identifies both the CSV line and the invalid column.
  def self.to_integer(raw, column)
    Integer(raw.to_s.strip, 10)
  rescue ArgumentError
    raise RowError.new("must be a whole number, got '#{raw}'", field: column)
  end

  # Applies the block to each listed column that has a value, as {column_symbol => converted}.
  def self.convert_columns(row, columns)
    row.slice(*columns.map(&:to_s)).compact_blank.to_h { |key, value| [key.to_sym, yield(value, key)] }
  end
  private_class_method :to_boolean, :to_integer, :convert_columns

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
      source_line = 1
      csv.each_with_object([]) do |cells, table|
        table << [source_line, cells] unless cells.empty?
        # CSV#line contains the raw record, including newlines inside quoted cells.
        source_line += csv.line.scan(/\r\n|[\r\n]/).size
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

    def map_header_row(headers)
      field_lookup = DataTransfer.header_lookup(@fields)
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

  # The one generic class for CSV import and export. It knows about files (size limits,
  # headers, line numbers, transactions, writing CSV) and nothing about the data.
  # Everything specific to a kind of record comes from the entity class, which must
  # respond to:
  #   import_fields / export_fields               -> [DataTransfer::Field]
  #   create_from_import(row, destination:, user:, **options)
  #                                               -> :created or :skipped; validates the
  #                                                  row and raises RowError when invalid
  #   records_for_export(destination:, user:)           -> the records the user may export
  # and whose records respond to export_rows(columns:) -> [[cell, ...], ...].
  class ImporterExporter
    FORMULA_PREFIX = /\A[=+\-@\t\r]/
    Result = Struct.new(:committed, :validate_only, :created, :updated, :skipped, :users_created,
                        :errors, :ignored_columns, keyword_init: true) do
      def to_h
        super.merge(error_count: errors.size)
      end
    end

    # URL name => entity class name.
    SHARED_ENTITIES = %w[AssignmentParticipant CourseParticipant User CourseTeam ProjectTopic Questionnaire]
                      .index_by(&:itself).merge('Team' => 'AssignmentTeam').freeze

    IMPORT_ENTITIES = SHARED_ENTITIES.merge('Item' => 'Item').freeze
    EXPORT_ENTITIES = SHARED_ENTITIES.merge('Course' => 'Course').freeze

    def self.entities_for(action)
      action == :export ? EXPORT_ENTITIES : IMPORT_ENTITIES
    end

    # The entity behind a URL name, for anyone who may see its field lists (teaching staff).
    # Raises UnsupportedClass or NotAllowed.
    def self.entity_for(class_name, user:, action:)
      entity = entities_for(action)[class_name.to_s]&.constantize
      raise UnsupportedClass, "Unsupported class '#{class_name}'" unless entity
      raise NotAllowed unless user.at_least?('Teaching Assistant')

      entity
    end

    # A ready importer/exporter for +action+ (:import or :export): resolves the entity and its
    # destination from the request +params+ and checks that +user+ may use them.
    # Raises UnsupportedClass, MissingDestination or NotAllowed.
    def self.for(class_name, params:, user:, action:)
      entity = entity_for(class_name, user: user, action: action)
      destination = find_destination(entity, params)
      allowed = entity.public_send(:"#{action}_allowed?", user: user, destination: destination)
      raise NotAllowed unless allowed

      new(entity: entity, destination: destination, user: user)
    end

    def self.find_destination(entity, params)
      model = entity.import_destination_model
      return nil unless model

      model.find_by(id: params[entity.import_destination_param]) ||
        raise(MissingDestination, "#{entity.import_destination_param} is required and must exist")
    end

    # The import dialog displays required, optional and related-record fields, supported
    # duplicate actions, and whether a roster may create missing accounts.
    def self.import_metadata(entity)
      field_groups(entity.import_fields).merge(
        header_lookup: DataTransfer.header_lookup(entity.import_fields),
        available_actions_on_dup: entity.import_duplicate_actions,
        supports_user_creation: entity.supports_user_creation?
      )
    end

    def self.export_metadata(entity)
      field_groups(entity.export_fields)
    end

    def self.field_groups(fields)
      mandatory, rest = fields.reject(&:external).partition(&:required)
      { mandatory_fields: mandatory.map(&:key), optional_fields: rest.map(&:key),
        external_fields: fields.select(&:external).map(&:key) }
    end

    attr_reader :entity

    # +destination+ is the assignment/course the records belong to (nil for global
    # entities); +user+ is who is importing/exporting.
    def initialize(entity:, user:, destination: nil)
      @entity = entity
      @destination = destination
      @user = user
    end

    # Commit the file only when every row succeeds. A row error rolls back the whole import.
    # With +validate_only+ the rows are checked (and counted) but always rolled back.
    def import(io:, validate_only: false, dup_action: nil, **options)
      options[:dup_action] = duplicate_action(dup_action)
      file = CsvReader.new(io, fields: @entity.import_fields, **options.extract!(:use_headers, :ordered_fields)).read
      missing = missing_columns(file)
      return missing_columns_result(missing, validate_only, file.ignored) unless missing.empty?

      counts, errors = save_rows(file.rows, validate_only, options.merge(state: {}))
      build_result(counts, errors, file.ignored, validate_only)
    end

    # Selected columns retain their requested order. By default include all declared export
    # fields, including required, optional and related-record columns.
    def export(columns: nil, **options)
      keys = export_columns(columns)
      CSV.generate do |csv|
        csv << keys
        records = @entity.records_for_export(destination: @destination, user: @user, **options)
        each_record(records) do |record|
          record.export_rows(columns: keys).each { |cells| csv << cells.map { |c| sanitize(c) } }
        end
      end
    end

    private

    # The chosen action, or the entity's default; entities may not offer every action.
    def duplicate_action(dup_action)
      allowed = @entity.import_duplicate_actions
      return allowed.first if dup_action.blank?
      return dup_action if allowed.include?(dup_action)

      raise ArgumentError, "Unknown duplicate action '#{dup_action}'"
    end

    def missing_columns(file)
      @entity.import_fields.select(&:required).reject { |f| file.columns.include?(f.key) }
    end

    # All rows in one transaction; rolled back when previewing or when any row failed.
    def save_rows(rows, validate_only, options)
      counts = Hash.new(0)
      errors = []
      users_before = User.count # to report how many accounts the import created
      ActiveRecord::Base.transaction do
        # counts is keyed by what each row returned: :created, :updated, :skipped (nil if it failed)
        rows.each { |line, row| counts[import_row(row, line, errors, options)] += 1 }
        counts[:users_created] = User.count - users_before
        raise ActiveRecord::Rollback if validate_only || errors.any?
      end
      [counts, errors]
    end

    # Undo a failed row at its savepoint, record its source line and continue checking later
    # rows. The outer transaction rolls back the file if any row failed.
    def import_row(row, line, errors, options)
      ActiveRecord::Base.transaction(requires_new: true) do
        @entity.create_from_import(row, destination: @destination, user: @user, **options)
      end
    rescue DataTransfer::RowError => e
      errors << { row: line, field: e.field, message: e.message }
      nil
    rescue ActiveRecord::RecordInvalid => e
      errors << { row: line, field: nil, message: e.record.errors.full_messages.to_sentence }
      nil
    end

    def build_result(counts, errors, ignored, validate_only)
      failed = errors.any? && !validate_only
      # After a failed import everything was rolled back, so report zero created.
      # A preview keeps its counts: they show what would happen.
      saved = ->(key) { failed ? 0 : counts[key] }
      Result.new(committed: !validate_only && errors.empty?, validate_only: validate_only,
                 created: saved.call(:created), updated: saved.call(:updated), skipped: counts[:skipped],
                 users_created: saved.call(:users_created), errors: errors, ignored_columns: ignored)
    end

    # Return one file-level error per missing header before processing any records.
    def missing_columns_result(missing, validate_only, ignored)
      errors = missing.map { |f| { row: nil, field: f.key, message: "missing required column '#{f.key}'" } }
      Result.new(committed: false, validate_only: validate_only, created: 0, updated: 0, skipped: 0, users_created: 0,
                 errors: errors, ignored_columns: ignored)
    end

    # Export the selected fields in order and reject unknown keys. With no selection,
    # export all fields the model offers, including optional and related-record fields.
    def export_columns(columns)
      available = @entity.export_fields.map(&:key)
      keys = columns.presence ? Array(columns).map(&:to_s) : available
      unknown = keys - available
      raise ArgumentError, "Unknown export columns: #{unknown.join(', ')}" unless unknown.empty?

      keys
    end

    # find_each batches by primary key and ignores any order the entity declared, so it
    # is only used for unordered scopes.
    def each_record(records, &block)
      if records.respond_to?(:find_each) && records.order_values.empty?
        records.find_each(&block)
      else
        records.each(&block)
      end
    end

    # Neutralize spreadsheet formula injection (cells starting with = + - @).
    def sanitize(value)
      return value unless value.is_a?(String) && value.match?(FORMULA_PREFIX)

      "'#{value}"
    end
  end
end

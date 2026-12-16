# frozen_string_literal: true

require 'csv'

# Shares CSV field definitions, value conversions and permission checks between models.
# On import, DataTransfer matches columns to fields and passes each row to the model to save.
# A preview or an error in any row rolls back all changes from the file.
# On export, it writes the selected fields from the records the model allows the user to see.
module DataTransfer
  extend ActiveSupport::Concern

  # Most records produce one CSV row. A questionnaire produces one row per item.
  def export_rows(columns:)
    [columns.map { |key| export_value(key) }]
  end

  def export_value(key)
    public_send(key)
  end

  class_methods do
    # Return the model that owns the imported records, or nil if no parent is needed.
    # For example, a topic import uses assignment_id to find its assignment.
    def import_destination_model = nil

    def import_destination_param
      :"#{import_destination_model.model_name.singular}_id"
    end

    # By default, export the import fields except those marked exportable: false.
    def export_fields = import_fields.select(&:exportable)

    # The first action is the default when a row matches an existing record.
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

    # Create new records automatically. The duplicate action applies only to existing records.
    def save_imported_record!(record, attributes, dup_action)
      if record.new_record?
        record.update!(attributes)
        return :created
      end
      return :skipped unless dup_action == UPDATE

      update_record!(record, attributes)
    end

    # Count an unchanged record as skipped, even when the user chose Update.
    def update_record!(record, attributes)
      record.assign_attributes(attributes)
      return :skipped unless record.changed?

      record.save!
      :updated
    end

    # For a course or assignment, check access to that specific record.
    def transfer_allowed?(user, destination)
      return user.at_least?('Instructor') if import_destination_model.nil?

      user.can_transfer?(destination)
    end
  end

  # These values match the duplicate actions in the import dialog.
  SKIP = 'SkipRecordAction'
  UPDATE = 'UpdateExistingRecordAction'

  class UnsupportedClass < StandardError; end

  class MissingDestination < StandardError; end

  class NotAllowed < StandardError; end

  # A nil result lets a super administrator export courses from every instructor.
  def self.visible_owner_ids(user)
    return nil if user.super_admin?

    user.at_least?('Administrator') ? user.self_and_descendant_ids : [user.id]
  end

  # Treat headers such as "User Name" and "user-name" as "user_name".
  def self.normalize_header(header)
    header.to_s.strip.downcase.gsub(/[\s-]+/, '_')
  end

  # The dialog and the CSV reader must accept the same headers, including aliases.
  def self.header_lookup(fields)
    fields.each_with_object({}) do |field, lookup|
      field.header_names.each { |header| lookup[header] ||= field.key }
    end
  end

  # A model can identify the column that caused a row to fail.
  class RowError < StandardError
    attr_reader :field

    def initialize(message, field: nil)
      super(message)
      @field = field
    end
  end

  # The CSV reader cannot process the file.
  class FileError < StandardError; end

  # A CSV column and its accepted headers. An external field comes from an
  # associated record, such as a participant's email address on User.
  Field = Struct.new(:key, :aliases, :required, :exportable, :external, keyword_init: true) do
    def self.build(key, aliases: [], required: false, exportable: true, external: false)
      new(key: key.to_s, aliases: aliases, required: required, exportable: exportable, external: external)
    end

    def header_names
      ([key] + aliases).map { |h| DataTransfer.normalize_header(h) }
    end
  end

  # Convert CSV text to model attributes. Omit blank cells to keep existing
  # values on updates and let model defaults apply to new records.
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

  # Convert Ruby's ArgumentError to a row error so the report identifies the line and column.
  def self.to_integer(raw, column)
    Integer(raw.to_s.strip, 10)
  rescue ArgumentError
    raise RowError.new("must be a whole number, got '#{raw}'", field: column)
  end

  def self.convert_columns(row, columns)
    row.slice(*columns.map(&:to_s)).compact_blank.to_h { |key, value| [key.to_sym, yield(value, key)] }
  end
  private_class_method :to_boolean, :to_integer, :convert_columns

  # Match CSV columns to model fields and keep the original line numbers for error messages.
  class CsvReader
    MAX_BYTES = 2.megabytes
    MAX_ROWS = 5_000

    # Each row holds its starting line number and a hash of field names and values.
    # The import report lists any headers that did not match a field.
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
      header = @use_headers ? table.shift : nil
      raise FileError, "Too many rows (maximum #{MAX_ROWS})" if table.size > MAX_ROWS

      mapping, ignored = column_mapping(header)
      # Turn each row of cells into {field_key => text}, using the column positions found above.
      rows = table.map { |line, cells| [line, mapping.to_h { |i, key| [key, cells[i]&.strip] }] }
      Contents.new(mapping.values, rows, ignored)
    end

    private

    # Count lines in the uploaded file, including blank lines and line breaks
    # inside quoted cells, so the user can find the start of a failed row.
    def read_table
      csv = CSV.new(read_text, headers: false)
      source_line = 1
      csv.each_with_object([]) do |cells, table|
        table << [source_line, cells] unless cells.empty?
        source_line += csv.line.scan(/\r\n|[\r\n]/).size
      end
    rescue CSV::MalformedCSVError => e
      raise FileError, "Malformed CSV: #{e.message}"
    end

    def read_text
      # Read one extra byte to detect oversized files without reading the entire upload.
      data = @io.read(MAX_BYTES + 1).to_s
      raise FileError, "File too large (maximum #{MAX_BYTES / 1.megabyte} MB)" if data.bytesize > MAX_BYTES

      data.force_encoding(Encoding::UTF_8)
      raise FileError, 'File is not valid UTF-8' unless data.valid_encoding?

      # Some spreadsheets put a UTF-8 byte order mark before the first header.
      data.delete_prefix("\uFEFF")
    end

    def column_mapping(header)
      @use_headers ? map_header_row(header&.last || []) : map_ordered_fields
    end

    # Two different headers can refer to the same field through its aliases.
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

    # Without a header row, a blank entry in ordered_fields skips that column.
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

  # On import, the model's create_from_import returns :created, :updated or :skipped for each row.
  # On export, records_for_export selects the records and export_rows supplies their CSV rows.
  class CsvImportExport
    FORMULA_PREFIX = /\A[=+\-@\t\r]/
    Result = Struct.new(:committed, :validate_only, :created, :updated, :skipped, :users_created,
                        :errors, :ignored_columns, keyword_init: true) do
      def to_h
        super.merge(error_count: errors.size)
      end
    end

    # Map supported URL names to Rails models. The Team route refers to assignment teams.
    SHARED_MODELS = %w[AssignmentParticipant CourseParticipant User CourseTeam ProjectTopic Questionnaire]
                    .index_by(&:itself).merge('Team' => 'AssignmentTeam').freeze

    IMPORT_MODELS = SHARED_MODELS.merge('Item' => 'Item').freeze
    EXPORT_MODELS = SHARED_MODELS.merge('Course' => 'Course').freeze

    def self.models_for(action)
      action == :export ? EXPORT_MODELS : IMPORT_MODELS
    end

    # Teaching staff can view the available fields before choosing a course or assignment.
    def self.model_for(class_name, user:, action:)
      model = models_for(action)[class_name.to_s]&.constantize
      raise UnsupportedClass, "Unsupported class '#{class_name}'" unless model
      raise NotAllowed unless user.at_least?('Teaching Assistant')

      model
    end

    # Check access to the selected record before reading or writing any rows.
    def self.for(class_name, params:, user:, action:)
      model = model_for(class_name, user: user, action: action)
      destination = find_destination(model, params)
      allowed = model.public_send(:"#{action}_allowed?", user: user, destination: destination)
      raise NotAllowed unless allowed

      new(model: model, destination: destination, user: user)
    end

    def self.find_destination(model, params)
      destination_model = model.import_destination_model
      return nil unless destination_model

      param = model.import_destination_param
      destination_model.find_by(id: params[param]) || raise(MissingDestination, "#{param} is required and must exist")
    end

    # The import dialog displays the field groups and choices for existing records.
    def self.import_metadata(model)
      field_groups(model.import_fields).merge(
        header_lookup: DataTransfer.header_lookup(model.import_fields),
        available_actions_on_dup: model.import_duplicate_actions
      )
    end

    def self.export_metadata(model)
      field_groups(model.export_fields)
    end

    def self.field_groups(fields)
      mandatory, optional = fields.reject(&:external).partition(&:required)
      { mandatory_fields: mandatory.map(&:key), optional_fields: optional.map(&:key),
        external_fields: fields.select(&:external).map(&:key) }
    end

    # The destination is the course, assignment or questionnaire named in the request, if any.
    def initialize(model:, user:, destination: nil)
      @model = model
      @destination = destination
      @user = user
    end

    # Save the file only if every row succeeds. A preview runs the same checks
    # and rolls back all changes, even when every row is valid.
    def import(io:, validate_only: false, dup_action: nil, **options)
      options[:dup_action] = duplicate_action(dup_action)
      file = CsvReader.new(io, fields: @model.import_fields, **options.extract!(:use_headers, :ordered_fields)).read
      missing = missing_columns(file)
      return missing_columns_result(missing, validate_only, file.ignored) unless missing.empty?

      # Rows in one file can share a record, such as a questionnaire with several items.
      counts, errors = save_rows(file.rows, validate_only, options.merge(imported_records: {}))
      build_result(counts, errors, file.ignored, validate_only)
    end

    # Write the header first, followed by the rows each record supplies.
    def export(columns: nil, **options)
      keys = export_columns(columns)
      CSV.generate do |csv|
        csv << keys
        records = @model.records_for_export(destination: @destination, user: @user, **options)
        each_record(records) do |record|
          record.export_rows(columns: keys).each { |cells| csv << cells.map { |c| sanitize(c) } }
        end
      end
    end

    private

    def duplicate_action(dup_action)
      allowed = @model.import_duplicate_actions
      return allowed.first if dup_action.blank?
      return dup_action if allowed.include?(dup_action)

      raise ArgumentError, "Unknown duplicate action '#{dup_action}'"
    end

    def missing_columns(file)
      @model.import_fields.select(&:required).reject { |f| file.columns.include?(f.key) }
    end

    # One transaction covers the entire file, including any accounts created for participants.
    def save_rows(rows, validate_only, options)
      counts = Hash.new(0)
      errors = []
      users_before = User.count
      ActiveRecord::Base.transaction do
        rows.each do |line, row|
          result = import_row(row, line, errors, options)
          counts[result] += 1 if result
        end
        counts[:users_created] = User.count - users_before
        raise ActiveRecord::Rollback if validate_only || errors.any?
      end
      [counts, errors]
    end

    # Roll back a failed row separately so we can report errors in later rows too.
    def import_row(row, line, errors, options)
      ActiveRecord::Base.transaction(requires_new: true) do
        @model.create_from_import(row, destination: @destination, user: @user, **options)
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
      # A preview shows what would change. A failed import saved no changes.
      saved = ->(key) { failed ? 0 : counts[key] }
      Result.new(committed: !validate_only && errors.empty?, validate_only: validate_only,
                 created: saved.call(:created), updated: saved.call(:updated), skipped: counts[:skipped],
                 users_created: saved.call(:users_created), errors: errors, ignored_columns: ignored)
    end

    # Report each missing required column once for the entire file.
    def missing_columns_result(missing, validate_only, ignored)
      errors = missing.map { |f| { row: nil, field: f.key, message: "missing required column '#{f.key}'" } }
      Result.new(committed: false, validate_only: validate_only, created: 0, updated: 0, skipped: 0, users_created: 0,
                 errors: errors, ignored_columns: ignored)
    end

    # Keep the selected column order. With no selection, export every field the
    # model offers, including optional fields and fields from associated records.
    def export_columns(columns)
      available = @model.export_fields.map(&:key)
      keys = columns.presence ? Array(columns).map(&:to_s) : available
      unknown = keys - available
      raise ArgumentError, "Unknown export columns: #{unknown.join(', ')}" unless unknown.empty?

      keys
    end

    # Use find_each only when the model has no preferred order. Rails batches by primary key.
    def each_record(records, &block)
      if records.respond_to?(:find_each) && records.order_values.empty?
        records.find_each(&block)
      else
        records.each(&block)
      end
    end

    # Prefix possible formulas with an apostrophe so spreadsheets display them as text.
    def sanitize(value)
      return value unless value.is_a?(String) && value.match?(FORMULA_PREFIX)

      "'#{value}"
    end
  end
end

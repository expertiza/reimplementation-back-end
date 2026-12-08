# frozen_string_literal: true

require 'csv'

module DataTransfer
  # The one generic class for CSV import and export. It knows about files (size limits,
  # headers, line numbers, transactions, writing CSV) and nothing about the data.
  # Everything specific to a kind of record comes from the entity class, which must
  # respond to:
  #   import_fields / export_fields               -> [DataTransfer::Field]
  #   create_from_import!(row, destination:, user:, **options)
  #                                               -> :created or :skipped; validates the
  #                                                  row and raises RowError when invalid
  #   export_scope(destination:, user:)           -> the records the user may export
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
    ENTITIES = {
      'AssignmentParticipant' => 'AssignmentParticipant',
      'CourseParticipant' => 'CourseParticipant',
      'User' => 'User',
      'Course' => 'Course',
      'Assignment' => 'Assignment',
      'Team' => 'AssignmentTeam',
      'CourseTeam' => 'CourseTeam',
      'ProjectTopic' => 'ProjectTopic',
      'Questionnaire' => 'Questionnaire'
    }.freeze

    # The entity behind a URL name, for anyone who may see its field lists (teaching staff).
    # Raises UnsupportedClass or NotAllowed.
    def self.entity_for(class_name, user:)
      entity = ENTITIES[class_name.to_s]&.constantize
      raise UnsupportedClass, "Unsupported class '#{class_name}'" unless entity
      raise NotAllowed unless AccessPolicy.new(user).at_least?('Teaching Assistant')

      entity
    end

    # A ready importer/exporter for +action+ (:import or :export): resolves the entity and its
    # destination from the request +params+ and checks that +user+ may use them.
    # Raises UnsupportedClass, MissingDestination or NotAllowed.
    def self.for(class_name, params:, user:, action:)
      entity = entity_for(class_name, user: user)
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

    # Field lists the frontend dialogs read.
    def self.import_metadata(entity)
      field_groups(entity.import_fields).merge(
        available_actions_on_dup: entity.import_duplicate_actions,
        supports_user_creation: entity.respond_to?(:supports_user_creation?) && entity.supports_user_creation?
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
      @state = {} # lets an entity keep track of earlier rows (e.g. questionnaire rows sharing a name)
    end

    # Imports every row inside one transaction: if any row is invalid nothing is saved.
    # With +validate_only+ the rows are checked (and counted) but always rolled back.
    def import(io:, validate_only: false, dup_action: nil, **options)
      options[:dup_action] = duplicate_action(dup_action)
      file = CsvReader.new(io, fields: @entity.import_fields, **options.extract!(:use_headers, :ordered_fields)).read
      missing = missing_columns(file)
      return missing_columns_result(missing, validate_only, file.ignored) unless missing.empty?

      @state = {} # fresh per import: rows of one file may refer to each other, files must not
      counts, errors = save_rows(file.rows, validate_only, options)
      build_result(counts, errors, file.ignored, validate_only)
    end

    # Returns CSV text with the given +columns+ (default: all exportable fields).
    def export(columns: nil)
      fields = export_columns(columns)
      CSV.generate do |csv|
        csv << fields.map(&:key)
        records = @entity.export_scope(destination: @destination, user: @user)
        each_record(records) do |record|
          record.export_rows(columns: fields.map(&:key)).each { |cells| csv << cells.map { |c| sanitize(c) } }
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

    # One savepoint per row, so a bad row can be reported without hiding the others.
    def import_row(row, line, errors, options)
      ActiveRecord::Base.transaction(requires_new: true) do
        @entity.create_from_import!(row, destination: @destination, user: @user, state: @state, **options)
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

    def missing_columns_result(missing, validate_only, ignored)
      errors = missing.map { |f| { row: nil, field: f.key, message: "missing required column '#{f.key}'" } }
      Result.new(committed: false, validate_only: validate_only, created: 0, updated: 0, skipped: 0, users_created: 0,
                 errors: errors, ignored_columns: ignored)
    end

    # --- writing ---------------------------------------------------------------

    def export_columns(columns)
      available = @entity.export_fields.index_by(&:key)
      keys = columns.presence ? Array(columns).map(&:to_s) : available.keys
      unknown = keys - available.keys
      raise ArgumentError, "Unknown export columns: #{unknown.join(', ')}" unless unknown.empty?

      keys.map { |k| available[k] }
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

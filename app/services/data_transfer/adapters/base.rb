# frozen_string_literal: true

module DataTransfer
  module Adapters
    # Contract between a resource (e.g. a course roster) and the generic
    # Importer/Exporter. Subclasses declare +fields+ once; import, export and the
    # API metadata are all derived from that declaration.
    class Base
      SKIP = 'SkipRecordAction'
      UPDATE = 'UpdateExistingRecordAction'

      BOOLEANS = {
        'true' => true, '1' => true, 'yes' => true, 'y' => true,
        'false' => false, '0' => false, 'no' => false, 'n' => false
      }.freeze

      # +scope+ is the assignment/course/questionnaire the CSV applies to (nil for
      # global resources such as users); +current_user+ is who is importing/exporting.
      def initialize(scope = nil, current_user: nil)
        @scope = scope
        @current_user = current_user
      end

      def fields
        raise NotImplementedError
      end

      def importable_fields = fields.select(&:importable)
      def exportable_fields = fields.select(&:exportable)

      # What to do when a row matches an existing record. First entry is the default.
      def available_duplicate_actions
        [SKIP]
      end

      # Hook called once with every parsed row (array of attribute hashes keyed by
      # field key) before any import_row call, so adapters can preload lookups.
      def prepare_import(_rows); end

      # Process one row. Return :created, :updated or :skipped; raise
      # DataTransfer::RowError (or ActiveRecord::RecordInvalid) for an invalid row.
      def import_row(_attrs, dup_action: SKIP)
        raise NotImplementedError
      end

      # Enumerable of records the current user may export.
      def export_scope
        raise NotImplementedError
      end

      def export_value(_record, _key)
        raise NotImplementedError
      end

      # Whether this adapter can create missing related records (e.g. user accounts)
      # when asked to. The modal shows an opt-in checkbox when true.
      def supports_user_creation?
        false
      end

      # Shapes consumed by the frontend import/export modals.
      def import_metadata
        field_groups(importable_fields).merge(available_actions_on_dup: available_duplicate_actions,
                                              supports_user_creation: supports_user_creation?)
      end

      def export_metadata
        field_groups(exportable_fields)
      end

      private

      attr_reader :scope, :current_user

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
      def super_admin? = current_user.role.name == 'Super Administrator'
      def admin? = current_user.role.all_privileges_of?(Role.find_by(name: 'Administrator'))

      # Ids of the instructors whose records the current user may see (nil = everyone).
      def visible_owner_ids
        return nil if super_admin?

        admin? ? current_user.self_and_descendant_ids : [current_user.id]
      end

      def visible_courses
        ids = visible_owner_ids
        ids ? Course.where(instructor_id: ids) : Course.all
      end

      def visible_assignments
        ids = visible_owner_ids
        return Assignment.all unless ids

        Assignment.where(instructor_id: ids).or(Assignment.where(course_id: visible_courses.select(:id)))
      end

      # Resolves the optional `instructor` column to a user the importer may act for.
      def resolve_owner(username)
        return current_user if username.blank?

        owner = User.find_by(username: username)
        raise RowError.new("unknown instructor '#{username}'", field: 'instructor') unless owner
        ids = visible_owner_ids
        if ids && !ids.include?(owner.id)
          raise RowError.new("you cannot import on behalf of '#{username}'", field: 'instructor')
        end

        owner
      end

      def coerce(attrs, booleans: [], integers: [], strings: [])
        out = {}
        strings.each { |k| out[k.to_sym] = attrs[k.to_s] if attrs[k.to_s].present? }
        booleans.each { |k| (v = parse_bool(attrs[k.to_s], k.to_s)).nil? || out[k.to_sym] = v }
        integers.each { |k| (v = parse_int(attrs[k.to_s], k.to_s)).nil? || out[k.to_sym] = v }
        out
      end

      def save_or_row_error!(record)
        record.save!
      rescue ActiveRecord::RecordInvalid => e
        raise RowError.new(e.record.errors.full_messages.to_sentence)
      end

      def field_groups(list)
        {
          mandatory_fields: list.select { |f| f.required && !f.external }.map(&:key),
          optional_fields: list.reject { |f| f.required || f.external }.map(&:key),
          external_fields: list.select(&:external).map(&:key)
        }
      end
    end
  end
end

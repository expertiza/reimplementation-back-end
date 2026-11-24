# frozen_string_literal: true

module DataTransfer
  module Adapters
    # Contract between a resource (e.g. a course roster) and the generic
    # Importer/Exporter. Subclasses declare +fields+ once; import, export and the
    # API metadata are all derived from that declaration.
    class Base
      SKIP = 'SkipRecordAction'
      UPDATE = 'UpdateExistingRecordAction'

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

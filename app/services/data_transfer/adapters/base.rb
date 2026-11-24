# frozen_string_literal: true

module DataTransfer
  module Adapters
    # Contract between a resource (e.g. an assignment roster) and the generic
    # Importer/Exporter. Subclasses declare +fields+ once; both directions and the
    # API metadata are derived from that declaration.
    class Base
      def fields
        raise NotImplementedError
      end

      def importable_fields = fields.select(&:importable)
      def exportable_fields = fields.select(&:exportable)

      # Hook called once with every parsed row (array of attribute hashes keyed by
      # field key) before any import_row call, so adapters can preload lookups.
      def prepare_import(_rows); end

      # Process one row. Return :created or :skipped; raise DataTransfer::RowError
      # (or ActiveRecord::RecordInvalid) for an invalid row.
      def import_row(_attrs)
        raise NotImplementedError
      end

      # Enumerable of records the current user may export.
      def export_scope
        raise NotImplementedError
      end

      def export_value(_record, _key)
        raise NotImplementedError
      end

      def metadata
        { fields: fields.map(&:to_metadata) }
      end
    end
  end
end

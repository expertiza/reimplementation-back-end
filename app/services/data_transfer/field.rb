# frozen_string_literal: true

module DataTransfer
  # A single CSV column declared by an adapter. The same declaration drives
  # import (header matching), export (column selection) and API metadata.
  # +external+ marks columns that come from related records rather than the
  # resource's own table.
  Field = Struct.new(:key, :label, :aliases, :required, :importable, :exportable, :external, keyword_init: true) do
    def self.build(key, label: nil, aliases: [], required: false, importable: true, exportable: true, external: false)
      new(key: key.to_s, label: label || key.to_s.humanize, aliases: aliases.map(&:to_s), required: required,
          importable: importable, exportable: exportable, external: external)
    end

    # Header spellings accepted on import, normalized.
    def header_names
      ([key] + aliases).map { |h| DataTransfer.normalize_header(h) }
    end
  end
end

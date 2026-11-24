# frozen_string_literal: true

module DataTransfer
  # A single CSV column declared by an adapter. The same declaration drives
  # import (header matching), export (column selection) and API metadata.
  Field = Struct.new(:key, :label, :aliases, :required, :importable, :exportable, keyword_init: true) do
    def self.build(key, label: nil, aliases: [], required: false, importable: true, exportable: true)
      new(key: key.to_s, label: label || key.to_s.humanize, aliases: aliases.map { |a| a.to_s }, required: required,
          importable: importable, exportable: exportable)
    end

    # Header spellings accepted on import, normalized.
    def header_names
      ([key] + aliases).map { |h| DataTransfer.normalize_header(h) }
    end

    def to_metadata
      { key: key, label: label, required: required, importable: importable, exportable: exportable, aliases: aliases }
    end
  end
end

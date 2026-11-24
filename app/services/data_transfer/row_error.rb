# frozen_string_literal: true

module DataTransfer
  # Raised by an adapter for a problem with a single CSV row.
  class RowError < StandardError
    attr_reader :field

    def initialize(message, field: nil)
      super(message)
      @field = field
    end
  end
end

# frozen_string_literal: true

module DataTransfer
  # Raised when the file as a whole cannot be processed (too large, malformed, ...).
  class FileError < StandardError; end
end

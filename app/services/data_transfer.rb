# frozen_string_literal: true

# Shared CSV import/export framework. Resource specifics live in adapters
# (see DataTransfer::Adapters::Base); authorization stays in the controllers.
module DataTransfer
  # "User Name " / "user-name" / "USERNAME" -> "user_name" / "user_name" / "username"
  def self.normalize_header(header)
    header.to_s.strip.downcase.gsub(/[\s\-]+/, '_')
  end
end

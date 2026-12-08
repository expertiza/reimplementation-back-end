# frozen_string_literal: true

# CSV import/export. DataTransfer::ImporterExporter is the one generic class; every
# importable entity (participants, teams, topics, questionnaires) supplies its own
# fields, validation and row mapping through a model mixin (see app/models/concerns).
module DataTransfer
  # What an entity decided to do with one CSV row: +action+ is :create or :skip and
  # +data+ is whatever the entity needs to carry that out.
  Plan = Struct.new(:action, :data)

  # "User Name " / "user-name" / "USERNAME" -> "user_name" / "user_name" / "username"
  def self.normalize_header(header)
    header.to_s.strip.downcase.gsub(/[\s-]+/, '_')
  end
end

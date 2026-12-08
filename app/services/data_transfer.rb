# frozen_string_literal: true

# CSV import/export. DataTransfer::ImporterExporter is the one generic class; every
# importable entity (participants, teams, topics, questionnaires) supplies its own
# fields, validation and row mapping through a model mixin (see app/models/concerns).
module DataTransfer
  # What to do with a row that matches an existing record (sent by the import dialog).
  SKIP = 'SkipRecordAction'
  UPDATE = 'UpdateExistingRecordAction'

  # The class named in the URL is not an importable entity.
  class UnsupportedClass < StandardError; end

  # The assignment/course the records go into was not given or does not exist.
  class MissingDestination < StandardError; end

  # The user may not import into / export from that destination.
  class NotAllowed < StandardError; end

  # What an entity decided to do with one CSV row: +action+ is :create or :skip and
  # +data+ is whatever the entity needs to carry that out.
  Plan = Struct.new(:action, :data)

  # Ids of the instructors whose records +user+ may see or act for; nil means everyone.
  # Used to filter courses and questionnaires by owner.
  def self.visible_owner_ids(user)
    return nil if user.role.name == 'Super Administrator'

    admin = user.role.all_privileges_of?(Role.find_by(name: 'Administrator'))
    admin ? user.self_and_descendant_ids : [user.id]
  end

  # "User Name " / "user-name" / "USERNAME" -> "user_name" / "user_name" / "username"
  def self.normalize_header(header)
    header.to_s.strip.downcase.gsub(/[\s-]+/, '_')
  end
end

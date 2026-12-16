# frozen_string_literal: true

# A roster is the list of participants in one course or assignment. Import can add
# users to that list or update participant fields. Export reads the list to produce a CSV.
module ParticipantImportExport
  extend ActiveSupport::Concern
  include DataTransfer

  ACCOUNT_COLUMNS = %w[username name email role parent email_on_review email_on_submission institution].freeze
  PERMISSIONS = %w[can_submit can_review can_take_quiz can_mentor].freeze

  class_methods do
    # Each participant subclass identifies which roster to use. AssignmentParticipant uses
    # the assignment named by assignment_id. CourseParticipant uses the course named by course_id.
    def import_destination_model
      raise NotImplementedError, 'call this on AssignmentParticipant or CourseParticipant'
    end

    def import_fields
      @import_fields ||= [
        *roster_account_fields,
        DataTransfer::Field.build(:handle),
        *PERMISSIONS.map { |p| DataTransfer::Field.build(p) }
      ]
    end

    def records_for_export(destination:, **)
      where(parent_id: destination.id).includes(user: %i[role parent institution]).order(:id)
    end

    # Add the user to the roster. For an existing participant, apply changes only in update mode.
    def create_from_import(row, destination:, user:, dup_action: DataTransfer::SKIP, **)
      attributes = DataTransfer.attributes_from_row(row, strings: %w[handle], booleans: PERMISSIONS)
      account = find_or_create_user_for_row(row, destination, user)
      participant, created = find_or_add_participant(parent_id: destination.id, user: account)
      return :skipped unless created || dup_action == DataTransfer::UPDATE

      result = update_record!(participant, attributes)
      created ? :created : result
    end

    private

    # A username alone identifies an existing account. For a new username, check
    # permission to import users and create a student account from the row's name and email.
    def find_or_create_user_for_row(row, destination, importer)
      username = required_value(row, 'username')
      account = User.find_by(username: username)
      return account if account
      raise DataTransfer::NotAllowed unless User.import_allowed?(user: importer)

      User.build_imported_account(row, owner: destination.instructor).tap(&:save!)
    end

    # Reuse account column names and aliases. Only username is required to add an existing user to the roster.
    def roster_account_fields
      fields = User.export_fields.index_by(&:key)
      fields['parent'] = DataTransfer::Field.build(:parent)
      ACCOUNT_COLUMNS.map do |key|
        field = fields.fetch(key).dup
        field.required = key == 'username'
        field.external = !field.required
        field
      end
    end
  end

  def export_value(key)
    ACCOUNT_COLUMNS.include?(key) ? user.export_value(key) : super
  end
end

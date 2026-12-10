# frozen_string_literal: true

# CSV import/export for the participants of one assignment or course. All validation
# of a row lives here; DataTransfer::ImporterExporter only reads and writes the file.
# AssignmentParticipant and CourseParticipant each say which destination they belong to.
module ParticipantImportExport
  extend ActiveSupport::Concern
  include DataTransfer

  PERMISSIONS = %w[can_submit can_review can_take_quiz can_mentor].freeze

  class_methods do
    # The assignment or course the participants are imported into / exported from.
    def import_destination_model
      raise NotImplementedError, 'call this on AssignmentParticipant or CourseParticipant'
    end

    # The dialog offers an opt-in "create missing users" checkbox for rosters.
    def supports_user_creation? = true

    def import_fields
      @import_fields ||= [
        *roster_account_fields,
        DataTransfer::Field.build(:handle, label: 'Handle'),
        *PERMISSIONS.map { |p| DataTransfer::Field.build(p, label: p.humanize) }
      ]
    end

    def export_fields = import_fields

    def records_for_export(destination:, **)
      where(parent_id: destination.id).includes(user: %i[role parent institution]).order(:id)
    end

    # Validates one row and says what to do with it, without saving anything.
    def prepare_import(row, destination:, dup_action: DataTransfer::SKIP, create_missing_users: false, **)
      username = required_value(row, 'username')
      attrs = import_attributes(row)
      user = User.find_by(username: username)
      # Unknown username: build (not save) a new account, but only if the user opted in.
      unless user || create_missing_users
        raise DataTransfer::RowError.new("unknown username '#{username}'", field: 'username')
      end

      user ||= User.build_imported_account(row, owner: destination.instructor)
      existing = user.persisted? && find_by(parent_id: destination.id, user_id: user.id)
      plan_for_record(existing, attrs, dup_action, user: user)
    end

    # Enrolls the user (creating the account first when allowed), or updates an existing
    # participant's handle and permissions. Returns :created, :updated or :skipped.
    def create_from_import!(row, destination:, **options)
      plan = prepare_import(row, destination: destination, **options)
      run_plan(plan) do
        plan.data[:user].save! if plan.data[:user].new_record? # the new account, if there is one
        participant, created = enroll(parent_id: destination.id, user: plan.data[:user])
        next :skipped unless created # enroll found an existing participant, so leave it alone

        participant.update!(plan.data[:attributes]) if plan.data[:attributes].any?
      end
    end

    private

    # Reuse account column names and aliases. Only username is required to enroll an existing account.
    def roster_account_fields
      fields = User.export_fields.index_by(&:key)
      fields['parent'] = DataTransfer::Field.build(:parent)
      %w[username name email role parent email_on_review email_on_submission institution].map do |key|
        field = fields.fetch(key).dup
        field.required = key == 'username'
        field.external = !field.required
        field
      end
    end

    def import_attributes(row)
      DataTransfer.attributes_from_row(row, strings: %w[handle], booleans: PERMISSIONS)
    end
  end

  # Columns that come from the participant's user rather than the participant itself.
  USER_COLUMNS = %w[username name email email_on_review email_on_submission].freeze
  USER_ASSOCIATION_COLUMNS = { 'role' => :role, 'parent' => :parent, 'institution' => :institution }.freeze

  def export_value(key)
    return user.public_send(key) if USER_COLUMNS.include?(key)
    return user.public_send(USER_ASSOCIATION_COLUMNS[key])&.name if USER_ASSOCIATION_COLUMNS.key?(key)

    public_send(key)
  end
end

# frozen_string_literal: true

# CSV import/export for the participants of one assignment or course. All validation
# of a row lives here; DataTransfer::ImporterExporter only reads and writes the file.
# AssignmentParticipant and CourseParticipant each say which destination they belong to.
module ParticipantImportExport
  extend ActiveSupport::Concern
  include DataTransfer

  PERMISSIONS = %w[can_submit can_review can_take_quiz can_mentor].freeze

  class_methods do
    include DataTransfer::Coercion

    # The assignment or course the participants are imported into / exported from.
    def import_destination_model
      raise NotImplementedError, 'call this on AssignmentParticipant or CourseParticipant'
    end

    # The dialog offers an opt-in "create missing users" checkbox for rosters.
    def supports_user_creation? = true

    def import_fields
      @import_fields ||= [
        DataTransfer::Field.build(:username, label: 'Username', aliases: %w[user_name login], required: true),
        # Name and email are only used when creating a new account.
        DataTransfer::Field.build(:name, label: 'Name', aliases: %w[full_name], external: true),
        DataTransfer::Field.build(:email, label: 'Email', external: true),
        # Context columns, exported for reference; accepted and ignored on import.
        DataTransfer::Field.build(:role, label: 'Role', external: true),
        DataTransfer::Field.build(:parent, label: 'Parent', external: true),
        DataTransfer::Field.build(:email_on_review, label: 'Email on review', external: true),
        DataTransfer::Field.build(:email_on_submission, label: 'Email on submission', external: true),
        DataTransfer::Field.build(:institution, label: 'Institution', external: true),
        DataTransfer::Field.build(:handle, label: 'Handle'),
        *PERMISSIONS.map { |p| DataTransfer::Field.build(p, label: p.humanize) }
      ]
    end

    def export_fields = import_fields

    def export_scope(destination:, **)
      where(parent_id: destination.id).includes(user: %i[role parent institution]).order(:id)
    end

    # Validates one row and says what to do with it, without saving anything.
    def prepare_import(row, destination:, dup_action: DataTransfer::SKIP, create_missing_users: false, **)
      username = row['username'].to_s
      raise DataTransfer::RowError.new('is required', field: 'username') if username.empty?

      attrs = import_attributes(row)
      user = User.find_by(username: username)
      # Unknown username: build (not save) a new account, but only if the user opted in.
      user ||= new_user_for(row, username, destination, create_missing_users)
      existing = user.persisted? && find_by(parent_id: destination.id, user_id: user.id)
      return duplicate_plan(existing, attrs, dup_action) if existing

      DataTransfer::Plan.new(:create, user: user, attrs: attrs)
    end

    # Enrolls the user (creating the account first when allowed), or updates an existing
    # participant's handle and permissions. Returns :created, :updated or :skipped.
    def create_from_import!(row, destination:, **options)
      plan = prepare_import(row, destination: destination, **options)
      run_plan(plan) do
        plan.data[:user].save! if plan.data[:user].new_record? # the new account, if there is one
        participant, created = enroll(parent_id: destination.id, user: plan.data[:user])
        next :skipped unless created # enroll found an existing participant, so leave it alone

        participant.update!(plan.data[:attrs]) if plan.data[:attrs].any?
      end
    end

    private

    def import_attributes(row)
      coerce(row, strings: %w[handle], booleans: PERMISSIONS)
    end

    # New accounts are students under the destination's instructor and institution, with a
    # random password (they must use password reset) and no email sent.
    def new_user_for(row, username, destination, allowed)
      raise DataTransfer::RowError.new("unknown username '#{username}'", field: 'username') unless allowed

      check_new_user_columns(row, username)
      owner = destination.instructor
      User.new(username: username, name: row['name'], email: row['email'], password: SecureRandom.base64(24),
               role: Role.find_by!(name: 'Student'), institution_id: owner&.institution_id, parent_id: owner&.id)
    end

    def check_new_user_columns(row, username)
      %w[name email].each do |column|
        next if row[column].present?

        raise DataTransfer::RowError.new("is required to create user '#{username}'", field: column)
      end
      return unless User.exists?(email: row['email'])

      raise DataTransfer::RowError.new("email '#{row['email']}' already belongs to another account", field: 'email')
    end
  end

  # One CSV row per participant.
  def export_rows(columns:)
    [columns.map { |key| export_value(key) }]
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

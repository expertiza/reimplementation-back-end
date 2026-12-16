# frozen_string_literal: true

# Import new user accounts and export accounts linked through parent_id.
module UserImportExport
  extend ActiveSupport::Concern
  include DataTransfer

  EMAIL_PREFERENCES = %w[email_on_review email_on_submission email_on_review_of_review copy_of_emails].freeze

  class_methods do
    def import_fields
      @import_fields ||= [
        DataTransfer::Field.build(:username, aliases: %w[user_name login], required: true),
        DataTransfer::Field.build(:name, required: true),
        DataTransfer::Field.build(:email, required: true),
        DataTransfer::Field.build(:role),
        DataTransfer::Field.build(:institution, external: true),
        DataTransfer::Field.build(:password, exportable: false),
        *EMAIL_PREFERENCES.map { |f| DataTransfer::Field.build(f) }
      ]
    end

    # Skip existing usernames so an import cannot change anyone's password or role.
    def import_duplicate_actions = [DataTransfer::SKIP]

    # Follow parent_id to include the user and all accounts they created directly or indirectly.
    # UNION prevents duplicates if the same account is reached again.
    def records_for_export(user:, **)
      where(<<~SQL, user.id).includes(:role, :institution).order(:id)
        users.id IN (
          WITH RECURSIVE accounts AS (
            SELECT id FROM users WHERE id = ?
            UNION
            SELECT users.id FROM users JOIN accounts ON users.parent_id = accounts.id
          )
          SELECT id FROM accounts
        )
      SQL
    end

    def create_from_import(row, user:, **)
      username = required_value(row, 'username')
      return :skipped if exists?(username: username)

      account = build_imported_account(row, owner: user, role: role_for(row['role'], user))
      account.assign_attributes(DataTransfer.attributes_from_row(row, booleans: EMAIL_PREFERENCES))
      account.password = row['password'] if row['password'].present?
      account.institution_id = institution_id_for(row['institution'], user)
      account.save!
      :created
    end

    # Both user and participant imports require a name and email for a new account.
    # Participant imports use the default student role and the instructor's institution.
    def build_imported_account(row, owner:, role: Role.find_by!(name: 'Student'))
      name = required_value(row, 'name')
      email = required_value(row, 'email')
      if exists?(email: email)
        raise DataTransfer::RowError.new("email '#{email}' already belongs to another account", field: 'email')
      end

      new(username: row['username'], name: name, email: email, parent_id: owner&.id,
          institution_id: owner&.institution_id, password: SecureRandom.base64(24), role: role)
    end

    private

    # A user may only create accounts with a role strictly below their own
    # (a super administrator may also create other super administrators).
    def role_for(name, importer)
      name = 'Student' if name.blank?
      role = Role.where('LOWER(name) = ?', name.to_s.downcase).first
      raise DataTransfer::RowError.new("unknown role '#{name}'", field: 'role') unless role

      allowed = importer.role.all_privileges_of?(role) && (role != importer.role || importer.super_admin?)
      raise DataTransfer::RowError.new("you cannot assign the role '#{role.name}'", field: 'role') unless allowed

      role
    end

    def institution_id_for(name, importer)
      return importer.institution_id if name.blank?

      institution = Institution.where('LOWER(name) = ?', name.to_s.downcase).first
      raise DataTransfer::RowError.new("unknown institution '#{name}'", field: 'institution') unless institution

      institution.id
    end
  end

  def export_value(key)
    return public_send(key)&.name if %w[role institution parent].include?(key)

    super
  end
end

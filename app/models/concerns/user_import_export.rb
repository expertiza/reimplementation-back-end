# frozen_string_literal: true

# CSV import/export for users. New accounts belong to the importing user (their parent) and
# may only receive a role below the importer's own. Rows for usernames that already exist
# are skipped, so an import can never change or take over an existing account.
module UserImportExport
  extend ActiveSupport::Concern
  include DataTransfer

  FLAGS = %w[email_on_review email_on_submission email_on_review_of_review copy_of_emails].freeze

  class_methods do
    def import_fields
      @import_fields ||= [
        DataTransfer::Field.build(:username, aliases: %w[user_name login], required: true),
        DataTransfer::Field.build(:name, required: true),
        DataTransfer::Field.build(:email, required: true),
        DataTransfer::Field.build(:role),
        DataTransfer::Field.build(:institution, external: true),
        DataTransfer::Field.build(:password, exportable: false),
        *FLAGS.map { |f| DataTransfer::Field.build(f) }
      ]
    end

    # Users are create-only: updating an existing account could change a more powerful
    # user's password or role, so an import never touches existing accounts.
    def import_duplicate_actions = [DataTransfer::SKIP]

    # Follow parent_id in the database so the export doesn't build a separate
    # list of all account IDs in Ruby. UNION visits each account only once.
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
      account.assign_attributes(DataTransfer.attributes_from_row(row, booleans: FLAGS))
      account.password = row['password'] if row['password'].present?
      account.institution_id = institution_id_for(row['institution'], user)
      account.save!
      :created
    end

    # Build the student account used by roster imports. Direct account imports can supply
    # additional settings after role and institution validation.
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

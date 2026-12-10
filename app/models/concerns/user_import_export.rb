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
        DataTransfer::Field.build(:role, label: 'Role'),
        DataTransfer::Field.build(:institution, label: 'Institution', external: true),
        DataTransfer::Field.build(:password, label: 'Password', exportable: false),
        *FLAGS.map { |f| DataTransfer::Field.build(f) }
      ]
    end

    # Users are create-only: updating an existing account could change a more powerful
    # user's password or role, so an import never touches existing accounts.
    def import_duplicate_actions = [DataTransfer::SKIP]

    def export_fields = import_fields.select(&:exportable)

    # Export the caller and users created by anyone in their hierarchy, ordered by ID.
    def records_for_export(user:, **)
      where(id: user.account_hierarchy_ids).includes(:role, :institution).order(:id)
    end

    def create_from_import!(row, user:, **)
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

    def super_admin?(user) = user.role.name == 'Super Administrator'

    # A user may only create accounts with a role strictly below their own
    # (a super administrator may also create other super administrators).
    def role_for(name, importer)
      name = 'Student' if name.blank?
      role = Role.where('LOWER(name) = ?', name.to_s.downcase).first
      raise DataTransfer::RowError.new("unknown role '#{name}'", field: 'role') unless role

      allowed = importer.role.all_privileges_of?(role) && (role != importer.role || super_admin?(importer))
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
    case key
    when 'role' then role&.name
    when 'institution' then institution&.name
    else public_send(key)
    end
  end
end

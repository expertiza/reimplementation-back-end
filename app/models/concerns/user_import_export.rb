# frozen_string_literal: true

# CSV import/export for users. New accounts belong to the importing user (their parent) and
# may only receive a role below the importer's own. Rows for usernames that already exist
# are skipped, so an import can never change or take over an existing account.
module UserImportExport
  extend ActiveSupport::Concern
  include Transferable

  FLAGS = %w[email_on_review email_on_submission email_on_review_of_review copy_of_emails].freeze

  class_methods do
    include DataTransfer::Coercion

    def import_fields
      @import_fields ||= [
        DataTransfer::Field.build(:username, label: 'Username', aliases: %w[user_name login], required: true),
        DataTransfer::Field.build(:name, label: 'Full name', aliases: %w[full_name], required: true),
        DataTransfer::Field.build(:email, label: 'Email', required: true),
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

    # Super administrators see everyone, administrators their own users and their institution's,
    # everyone else only the users they created (and themselves).
    def export_scope(user:, **)
      users = if super_admin?(user) # .or() combines the conditions: created by me, same institution, or me
                all
              elsif administrator?(user)
                where(parent_id: user.id).or(where(institution_id: user.institution_id)).or(where(id: user.id))
              else
                where(parent_id: user.id).or(where(id: user.id))
              end
      users.includes(:role, :institution).order(:id)
    end

    # Validates one row and says what to do with it, without saving anything.
    def prepare_import(row, user:, **)
      username = row['username'].to_s
      raise DataTransfer::RowError.new('is required', field: 'username') if username.empty?
      # An existing username is never changed, so an import cannot take over an account.
      return DataTransfer::Plan.new(:skip) if exists?(username: username)

      %w[name email].each do |column|
        raise DataTransfer::RowError.new('is required', field: column) if row[column].blank?
      end
      DataTransfer::Plan.new(:create, attributes: new_user_attributes(row, user))
    end

    # Creates the account. Returns :created or :skipped.
    def create_from_import!(row, user:, **options)
      plan = prepare_import(row, user: user, **options)
      return :skipped if plan.action == :skip

      create!(plan.data[:attributes])
      :created
    end

    private

    def super_admin?(user) = user.role.name == 'Super Administrator'
    def administrator?(user) = user.role.all_privileges_of?(Role.find_by(name: 'Administrator'))

    def new_user_attributes(row, importer)
      coerce(row, strings: %w[name email], booleans: FLAGS).merge(
        username: row['username'], parent_id: importer.id,
        password: row['password'].presence || SecureRandom.base64(24),
        role: role_for(row['role'], importer), institution_id: institution_id_for(row['institution'], importer)
      )
    end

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

  # One CSV row per user.
  def export_rows(columns:)
    [columns.map { |key| export_value(key) }]
  end

  def export_value(key)
    case key
    when 'role' then role&.name
    when 'institution' then institution&.name
    else public_send(key)
    end
  end
end

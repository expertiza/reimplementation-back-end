# frozen_string_literal: true

module DataTransfer
  module Adapters
    # Users the current user is allowed to manage. New users are created under the
    # importer (parent) and can only receive a role below the importer's own.
    class Users < Base
      include Visibility

      FLAGS = %w[email_on_review email_on_submission email_on_review_of_review copy_of_emails].freeze

      def fields
        @fields ||= [
          Field.build(:username, label: 'Username', aliases: %w[user_name login], required: true),
          Field.build(:name, label: 'Full name', aliases: %w[full_name], required: true),
          Field.build(:email, label: 'Email', required: true),
          Field.build(:role, label: 'Role'),
          Field.build(:institution, label: 'Institution', external: true),
          Field.build(:password, label: 'Password', exportable: false),
          *FLAGS.map { |f| Field.build(f) }
        ]
      end

      def available_duplicate_actions = [SKIP, UPDATE]

      def prepare_import(_rows)
        @roles = Role.all.index_by { |r| r.name.downcase }
        @institutions = Institution.all.index_by { |i| i.name.to_s.downcase }
      end

      def import_row(attrs, dup_action: SKIP)
        username = attrs['username'].to_s
        raise RowError.new('is required', field: 'username') if username.empty?

        user = User.find_by(username: username)
        return update_existing(user, attrs, dup_action) if user

        %w[name email].each { |f| raise RowError.new('is required', field: f) if attrs[f].blank? }
        user = User.new(username: username, name: attrs['name'], email: attrs['email'], parent_id: current_user.id,
                        password: attrs['password'].presence || SecureRandom.base64(24),
                        role: resolve_role(attrs['role'], default: 'Student'),
                        institution_id: resolve_institution(attrs['institution']))
        user.assign_attributes(coerce(attrs, booleans: FLAGS))
        save_or_row_error!(user)
        :created
      end

      def export_scope
        base = if super_admin?
                 User.all
               elsif admin?
                 User.where(parent_id: current_user.id).or(User.where(institution_id: current_user.institution_id))
                     .or(User.where(id: current_user.id))
               else
                 User.where(parent_id: current_user.id).or(User.where(id: current_user.id))
               end
        base.includes(:role, :institution).order(:id)
      end

      def export_value(user, key)
        case key
        when 'role' then user.role&.name
        when 'institution' then user.institution&.name
        else user.public_send(key)
        end
      end

      private

      def update_existing(user, attrs, dup_action)
        return :skipped unless dup_action == UPDATE

        raise RowError.new("you cannot modify '#{user.username}'", field: 'username') unless manageable?(user)

        changes = coerce(attrs, strings: %w[name email], booleans: FLAGS)
        changes[:password] = attrs['password'] if attrs['password'].present?
        if attrs['role'].present? && user.id != current_user.id
          changes[:role] = resolve_role(attrs['role'], default: nil)
        end
        changes[:institution_id] = resolve_institution(attrs['institution']) if attrs['institution'].present?
        user.assign_attributes(changes)
        return :skipped unless user.changed? || changes.key?(:password)

        save_or_row_error!(user)
        :updated
      end

      # Self, or an account the importer owns/administers whose role is strictly below
      # the importer's own (so a password-only row cannot reset a more privileged account).
      def manageable?(user)
        return true if super_admin? || user.id == current_user.id
        return false unless strictly_below_importer?(user.role)

        user.parent_id == current_user.id ||
          (admin? && user.institution_id.present? && user.institution_id == current_user.institution_id)
      end

      def strictly_below_importer?(role)
        role.present? && role != current_user.role && current_user.role.all_privileges_of?(role)
      end

      def resolve_role(name, default:)
        name = default if name.blank?
        role = @roles[name.to_s.downcase]
        raise RowError.new("unknown role '#{name}'", field: 'role') unless role

        allowed = current_user.role.all_privileges_of?(role) && (role != current_user.role || super_admin?)
        raise RowError.new("you cannot assign the role '#{role.name}'", field: 'role') unless allowed

        role
      end

      def resolve_institution(name)
        return current_user.institution_id if name.blank?

        inst = @institutions[name.to_s.downcase]
        raise RowError.new("unknown institution '#{name}'", field: 'institution') unless inst

        inst.id
      end
    end
  end
end

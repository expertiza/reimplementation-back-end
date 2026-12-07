# frozen_string_literal: true

module DataTransfer
  module Adapters
    # Shared roster logic for the participants of one assignment or course.
    # Subclasses only say which participant class they enroll into. Enrollment is
    # delegated to <participant_class>.enroll so handle defaults match single-user
    # enrollment.
    class ParticipantRoster < Base
      PERMISSIONS = %w[can_submit can_review can_take_quiz can_mentor].freeze

      # Opt-in: create a student account for usernames that do not exist yet
      # (requires the row to provide name and email).
      attr_writer :create_missing_users
      attr_reader :users_created

      def initialize(parent, current_user: nil)
        super
        @parent = parent
        @create_missing_users = false
        @users_created = 0
      end

      def supports_user_creation?
        true
      end

      def participant_class
        raise NotImplementedError
      end

      def fields
        @fields ||= [
          Field.build(:username, label: 'Username', aliases: %w[user_name login], required: true),
          # Name and email are only used when creating a new account; for existing users they are ignored.
          Field.build(:name, label: 'Name', aliases: %w[full_name], external: true),
          Field.build(:email, label: 'Email', external: true),
          # Read-only context columns, in the same order as the participants table. They are
          # exported for reference; on import they are accepted and ignored.
          Field.build(:role, label: 'Role', external: true),
          Field.build(:parent, label: 'Parent', external: true),
          Field.build(:email_on_review, label: 'Email on review', external: true),
          Field.build(:email_on_submission, label: 'Email on submission', external: true),
          Field.build(:institution, label: 'Institution', external: true),
          Field.build(:handle, label: 'Handle'),
          *PERMISSIONS.map { |p| Field.build(p, label: p.humanize) }
        ]
      end

      def available_duplicate_actions
        [SKIP, UPDATE]
      end

      def prepare_import(rows)
        @users_created = 0
        usernames = rows.filter_map { |r| r['username'].presence }.uniq
        @users = User.where(username: usernames).index_by { |u| u.username.downcase }
        @existing = participant_class.where(parent_id: @parent.id).index_by(&:user_id)
      end

      def import_row(attrs, dup_action: SKIP)
        username = attrs['username'].to_s
        raise RowError.new('is required', field: 'username') if username.empty?

        extras = parse_extras(attrs)
        user = @users[username.downcase]
        new_user = false
        unless user
          raise RowError.new("unknown username '#{username}'", field: 'username') unless @create_missing_users

          user = build_user(username, attrs)
          new_user = true
        end

        begin
          existing = @existing[user.id]
          return update_existing(existing, extras, dup_action) if existing

          participant, created = participant_class.enroll(parent_id: @parent.id, user: user)
          participant.update!(extras) if created && extras.any?
          @existing[user.id] = participant
          return :skipped unless created
        rescue StandardError
          @users.delete(username.downcase) if new_user # the row is rolled back, so forget the account
          raise
        end
        @users_created += 1 if new_user
        :created
      end

      def export_scope
        participant_class.where(parent_id: @parent.id).includes(user: %i[role parent institution]).order(:id)
      end

      def export_value(participant, key)
        case key
        when 'username' then participant.user.username
        when 'name' then participant.user.name
        when 'email' then participant.user.email
        when 'role' then participant.user.role&.name
        when 'parent' then participant.user.parent&.name
        when 'email_on_review' then participant.user.email_on_review
        when 'email_on_submission' then participant.user.email_on_submission
        when 'institution' then participant.user.institution&.name
        else participant.public_send(key)
        end
      end

      private

      # New accounts are students under the assignment's/course's instructor and
      # institution, with a random password (they must use password reset) and no email sent.
      def build_user(username, attrs)
        name = attrs['name'].to_s
        email = attrs['email'].to_s
        raise RowError.new("is required to create user '#{username}'", field: 'name') if name.empty?
        raise RowError.new("is required to create user '#{username}'", field: 'email') if email.empty?
        if User.exists?(email: email)
          raise RowError.new("email '#{email}' already belongs to another account", field: 'email')
        end

        owner = @parent.instructor
        user = User.create!(username: username, name: name, email: email, password: SecureRandom.base64(24),
                            role: Role.find_by!(name: 'Student'), institution_id: owner&.institution_id,
                            parent_id: owner&.id)
        @users[username.downcase] = user
      end

      def update_existing(participant, extras, dup_action)
        return :skipped unless dup_action == UPDATE && extras.any?

        participant.update!(extras)
        :updated
      end

      def parse_extras(attrs)
        extras = {}
        extras[:handle] = attrs['handle'] if attrs['handle'].present?
        PERMISSIONS.each do |perm|
          raw = attrs[perm]
          next if raw.blank?

          raise RowError.new("must be true or false, got '#{raw}'", field: perm) unless BOOLEANS.key?(raw.downcase)

          extras[perm.to_sym] = BOOLEANS[raw.downcase]
        end
        extras
      end
    end
  end
end

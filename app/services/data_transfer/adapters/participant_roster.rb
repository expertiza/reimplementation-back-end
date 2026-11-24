# frozen_string_literal: true

module DataTransfer
  module Adapters
    # Shared roster logic for the participants of one assignment or course.
    # Subclasses only say which participant class they enroll into. Enrollment is
    # delegated to <participant_class>.enroll so handle defaults match single-user
    # enrollment.
    class ParticipantRoster < Base
      BOOLEANS = {
        'true' => true, '1' => true, 'yes' => true, 'y' => true,
        'false' => false, '0' => false, 'no' => false, 'n' => false
      }.freeze
      PERMISSIONS = %w[can_submit can_review can_take_quiz can_mentor].freeze

      def initialize(parent)
        @parent = parent
      end

      def participant_class
        raise NotImplementedError
      end

      def fields
        @fields ||= [
          Field.build(:username, label: 'Username', aliases: %w[user_name login], required: true),
          Field.build(:name, label: 'Full name', importable: false, external: true),
          Field.build(:email, label: 'Email', importable: false, external: true),
          Field.build(:handle, label: 'Handle'),
          *PERMISSIONS.map { |p| Field.build(p, label: p.humanize) }
        ]
      end

      def available_duplicate_actions
        [SKIP, UPDATE]
      end

      def prepare_import(rows)
        usernames = rows.filter_map { |r| r['username'].presence }.uniq
        @users = User.where(username: usernames).index_by { |u| u.username.downcase }
        @existing = participant_class.where(parent_id: @parent.id).index_by(&:user_id)
      end

      def import_row(attrs, dup_action: SKIP)
        username = attrs['username'].to_s
        raise RowError.new('is required', field: 'username') if username.empty?

        user = @users[username.downcase]
        raise RowError.new("unknown username '#{username}'", field: 'username') unless user

        extras = parse_extras(attrs)
        existing = @existing[user.id]
        return update_existing(existing, extras, dup_action) if existing

        participant, created = participant_class.enroll(parent_id: @parent.id, user: user)
        @existing[user.id] = participant
        return :skipped unless created

        participant.update!(extras) unless extras.empty?
        :created
      end

      def export_scope
        participant_class.where(parent_id: @parent.id).includes(:user).order(:id)
      end

      def export_value(participant, key)
        case key
        when 'username' then participant.user.username
        when 'name' then participant.user.name
        when 'email' then participant.user.email
        else participant.public_send(key)
        end
      end

      private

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

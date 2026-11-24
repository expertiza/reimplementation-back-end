# frozen_string_literal: true

module DataTransfer
  module Adapters
    # Participants of one assignment. Enrollment is delegated to
    # AssignmentParticipant.enroll so handle defaults match single-user enrollment.
    class AssignmentRoster < Base
      BOOLEANS = {
        'true' => true, '1' => true, 'yes' => true, 'y' => true,
        'false' => false, '0' => false, 'no' => false, 'n' => false
      }.freeze
      PERMISSIONS = %w[can_submit can_review can_take_quiz can_mentor].freeze

      def initialize(assignment)
        @assignment = assignment
      end

      def fields
        @fields ||= [
          Field.build(:username, label: 'Username', aliases: %w[user_name login], required: true),
          Field.build(:name, label: 'Full name', importable: false),
          Field.build(:email, label: 'Email', importable: false),
          Field.build(:handle, label: 'Handle'),
          *PERMISSIONS.map { |p| Field.build(p, label: p.humanize) }
        ]
      end

      def prepare_import(rows)
        usernames = rows.filter_map { |r| r['username'].presence }.uniq
        @users = User.where(username: usernames).index_by { |u| u.username.downcase }
        @enrolled = AssignmentParticipant.where(parent_id: @assignment.id).pluck(:user_id).to_set
      end

      def import_row(attrs)
        username = attrs['username'].to_s
        raise RowError.new('is required', field: 'username') if username.empty?

        user = @users[username.downcase]
        raise RowError.new("unknown username '#{username}'", field: 'username') unless user
        return :skipped if @enrolled.include?(user.id)

        extras = parse_extras(attrs)
        participant, created = AssignmentParticipant.enroll(parent_id: @assignment.id, user: user)
        @enrolled << user.id
        return :skipped unless created

        participant.update!(extras) unless extras.empty?
        :created
      end

      def export_scope
        AssignmentParticipant.where(parent_id: @assignment.id).includes(:user).order(:id)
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

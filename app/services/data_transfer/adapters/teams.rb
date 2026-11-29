# frozen_string_literal: true

module DataTransfer
  module Adapters
    # Teams of one assignment. Members are usernames of existing participants,
    # separated by ';'.
    class Teams < Base
      SEPARATOR = /\s*;\s*/

      def fields
        @fields ||= [
          Field.build(:name, label: 'Team name', aliases: %w[team_name teamname], required: true),
          Field.build(:members, label: 'Member usernames', aliases: %w[member_usernames usernames], external: true)
        ]
      end

      def available_duplicate_actions = [SKIP, UPDATE]

      def import_row(attrs, dup_action: SKIP)
        name = attrs['name'].to_s
        raise RowError.new('is required', field: 'name') if name.empty?

        usernames = attrs['members'].to_s.split(SEPARATOR).reject(&:empty?)
        team = AssignmentTeam.find_by(parent_id: scope.id, name: name)
        return :skipped if team && dup_action != UPDATE

        created = team.nil?
        team ||= AssignmentTeam.new(name: name, parent_id: scope.id)
        save_or_row_error!(team) if created
        added = usernames.count { |u| add_member(team, u) }
        return :created if created

        added.positive? ? :updated : :skipped
      end

      def export_scope
        AssignmentTeam.where(parent_id: scope.id).includes(participants: :user).order(:id)
      end

      def export_value(team, key)
        key == 'members' ? team.participants.map { |p| p.user.username }.join(';') : team.public_send(key)
      end

      private

      # Returns true when the user was newly added to the team.
      def add_member(team, username)
        user = User.find_by(username: username)
        raise RowError.new("unknown username '#{username}'", field: 'members') unless user

        result = team.add_member(user)
        return true if result[:success]
        return false if result[:error] == 'Participant already on the team'

        raise RowError.new("#{username}: #{result[:error]}", field: 'members')
      end
    end
  end
end

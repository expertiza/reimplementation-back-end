# frozen_string_literal: true

# CSV import/export for the teams of one assignment or course (AssignmentTeam and CourseTeam each
# say which). A team's members are the usernames of existing participants, separated by ';'.
module TeamImportExport
  extend ActiveSupport::Concern
  include DataTransfer

  MEMBER_SEPARATOR = /\s*;\s*/

  class_methods do
    # Each team subclass identifies where its teams belong. AssignmentTeam uses the assignment
    # named by assignment_id. CourseTeam uses the course named by course_id.
    def import_destination_model
      raise NotImplementedError, 'call this on AssignmentTeam or CourseTeam'
    end

    def import_fields
      @import_fields ||= [
        DataTransfer::Field.build(:name, aliases: %w[team_name teamname], required: true),
        DataTransfer::Field.build(:members, aliases: %w[member_usernames usernames], external: true)
      ]
    end

    def records_for_export(destination:, **)
      where(parent_id: destination.id).includes(participants: :user).order(:id)
    end

    # Resolve roster members first. Updating a team adds only members who are missing.
    def create_from_import(row, destination:, dup_action: DataTransfer::SKIP, **)
      name = required_value(row, 'name')
      members = roster_members(destination, row['members'])
      team = find_or_initialize_by(parent_id: destination.id, name: name)
      created = team.new_record?
      return :skipped unless created || dup_action == DataTransfer::UPDATE

      team.save! if created
      added = members.count { |member| add_imported_member(team, member) }
      return :created if created

      added.positive? ? :updated : :skipped
    end

    private

    def roster_members(destination, names)
      names.to_s.split(MEMBER_SEPARATOR).reject(&:empty?).map do |username|
        find_participant_by_username(destination, username)
      end
    end

    # A username identifies a user account. To join this team, the user must have
    # a participant record in the same course or assignment, so search its participant list.
    def find_participant_by_username(destination, username)
      destination.participants.joins(:user).find_by(users: { username: username }) ||
        raise(DataTransfer::RowError.new("#{username} is not a participant in this #{destination.model_name.singular}",
                                         field: 'members'))
    end

    def add_imported_member(team, member)
      result = team.add_member(member)
      return true if result[:success]
      return false if result[:error] == 'Participant already on the team'

      raise DataTransfer::RowError.new("#{member.user.username}: #{result[:error]}", field: 'members')
    end
  end

  def export_value(key)
    return participants.map { |participant| participant.user.username }.join(';') if key == 'members'

    super
  end
end

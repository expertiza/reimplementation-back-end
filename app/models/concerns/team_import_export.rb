# frozen_string_literal: true

# CSV import/export for the teams of one assignment or course (AssignmentTeam and CourseTeam each
# say which). A team's members are the usernames of existing participants, separated by ';'.
module TeamImportExport
  extend ActiveSupport::Concern
  include DataTransfer

  MEMBER_SEPARATOR = /\s*;\s*/
  REPLACE = 'ReplaceTeamMembersAction'
  RENAME = 'ChangeOffendingFieldAction'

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

    def import_duplicate_actions = [DataTransfer::SKIP, DataTransfer::UPDATE, REPLACE, RENAME]

    # For a matching name in this course or assignment, Skip leaves the team alone
    # and Update adds members. Replace keeps the team but uses only the listed
    # participants. Rename creates another team with the next available suffix.
    def create_from_import(row, destination:, dup_action: DataTransfer::SKIP, **)
      name = required_value(row, 'name')
      team = team_for_import(destination, name, dup_action)
      return :skipped if team.persisted? && dup_action == DataTransfer::SKIP

      members = roster_members(destination, row['members'])
      created = team.new_record?
      team.save! if created
      changed = update_members(team, members, replace: !created && dup_action == REPLACE)
      return :created if created

      changed ? :updated : :skipped
    end

    private

    # Look up names within this team type and parent, including teams created earlier in the file.
    def team_for_import(destination, name, action)
      teams = where(parent_id: destination.id).lock
      team = teams.find_or_initialize_by(name: name)
      suffix = 2
      while action == RENAME && team.persisted?
        team = teams.find_or_initialize_by(name: "#{name} (#{suffix})")
        suffix += 1
      end
      team
    end

    # Return whether membership changed, including replacements that only remove members.
    def update_members(team, members, replace:)
      removed = remove_unlisted_members(team, members) if replace
      added = members.count { |member| add_imported_member(team, member) }
      added.positive? || removed
    end

    # Remove members first to free capacity. Keep the team and its submissions
    # even if every member is changing. The row transaction protects against failed additions.
    def remove_unlisted_members(team, members)
      raise DataTransfer::RowError.new('Replace requires at least one member', field: 'members') if members.empty?

      removed = team.participants.to_a - members
      removed.each { |member| team.remove_member(member, destroy_if_empty: false) }
      removed.any?
    end

    # Return the participant records for the semicolon-separated usernames in the members column.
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

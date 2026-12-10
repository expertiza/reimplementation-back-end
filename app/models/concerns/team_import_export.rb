# frozen_string_literal: true

# CSV import/export for the teams of one assignment or course (AssignmentTeam and CourseTeam each
# say which). A team's members are the usernames of existing participants, separated by ';'.
module TeamImportExport
  extend ActiveSupport::Concern
  include DataTransfer

  MEMBER_SEPARATOR = /\s*;\s*/

  class_methods do
    def import_destination_model
      raise NotImplementedError, 'call this on AssignmentTeam or CourseTeam'
    end

    def import_fields
      @import_fields ||= [
        DataTransfer::Field.build(:name, label: 'Team name', aliases: %w[team_name teamname], required: true),
        DataTransfer::Field.build(:members, label: 'Member usernames', aliases: %w[member_usernames usernames],
                                            external: true)
      ]
    end

    def export_fields = import_fields

    def records_for_export(destination:, **)
      where(parent_id: destination.id).includes(participants: :user).order(:id)
    end

    # Validates one row and says what to do with it, without saving anything.
    def prepare_import(row, destination:, dup_action: DataTransfer::SKIP, **)
      name = required_value(row, 'name')
      usernames = row['members'].to_s.split(MEMBER_SEPARATOR).reject(&:empty?)
      members = usernames.map { |username| find_member(destination, username) }
      existing = find_by(parent_id: destination.id, name: name)
      plan_for_record(existing, { name: name }, dup_action, members: members)
    end

    # Creates the team and adds its members; for an existing team (update) it adds the listed
    # members that are not on it yet. Returns :created, :updated or :skipped.
    def create_from_import!(row, destination:, **options)
      plan = prepare_import(row, destination: destination, **options)
      return :skipped if plan.action == :skip

      if plan.action == :update
        return add_members(plan.data[:record], plan.data[:members]).positive? ? :updated : :skipped
      end

      team = create!(plan.data[:attributes].merge(parent_id: destination.id))
      add_members(team, plan.data[:members])
      :created
    end

    private

    def find_member(destination, username)
      destination.participants.joins(:user).find_by(users: { username: username }) ||
        raise(DataTransfer::RowError.new("#{username} is not a participant in this #{destination.model_name.singular}",
                                         field: 'members'))
    end

    # Adds the members and returns how many were newly added. The team's own rules (must be a
    # participant, not full, ...) decide whether each one works; someone already on it is not an error.
    def add_members(team, members)
      members.count { |member| add_imported_member(team, member) }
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

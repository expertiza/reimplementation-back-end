# frozen_string_literal: true

# CSV import/export for the teams of one assignment or course (AssignmentTeam and CourseTeam each
# say which). A team's members are the usernames of existing participants, separated by ';'.
module TeamImportExport
  extend ActiveSupport::Concern
  include Transferable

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

    def export_scope(destination:, **)
      where(parent_id: destination.id).includes(participants: :user).order(:id)
    end

    # Validates one row and says what to do with it, without saving anything.
    def prepare_import(row, destination:, dup_action: DataTransfer::SKIP, **)
      name = row['name'].to_s
      raise DataTransfer::RowError.new('is required', field: 'name') if name.empty?

      # "amy; bob" -> ["amy", "bob"]; each name must belong to an existing user
      usernames = row['members'].to_s.split(MEMBER_SEPARATOR).reject(&:empty?)
      members = usernames.map { |u| find_member(u) }
      existing = find_by(parent_id: destination.id, name: name)
      return duplicate_plan(existing, {}, dup_action, users: members) if existing

      DataTransfer::Plan.new(:create, name: name, users: members)
    end

    # Creates the team and adds its members; for an existing team (update) it adds the listed
    # members that are not on it yet. Returns :created, :updated or :skipped.
    def create_from_import!(row, destination:, **options)
      plan = prepare_import(row, destination: destination, **options)
      return :skipped if plan.action == :skip

      if plan.action == :update
        return (if add_members(plan.data[:record],
plan.data[:users]).positive?
                  :updated
                else
                  :skipped
                end)
      end

      team = create!(name: plan.data[:name], parent_id: destination.id)
      add_members(team, plan.data[:users])
      :created
    end

    private

    def find_member(username)
      User.find_by(username: username) ||
        raise(DataTransfer::RowError.new("unknown username '#{username}'", field: 'members'))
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

      raise DataTransfer::RowError.new("#{member.username}: #{result[:error]}", field: 'members')
    end
  end

  # One CSV row per team.
  def export_rows(columns:)
    [columns.map { |key| key == 'members' ? participants.map { |p| p.user.username }.join(';') : public_send(key) }]
  end
end

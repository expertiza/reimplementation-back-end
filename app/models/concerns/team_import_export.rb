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
    def prepare_import(row, destination:, **)
      name = row['name'].to_s
      raise DataTransfer::RowError.new('is required', field: 'name') if name.empty?
      return DataTransfer::Plan.new(:skip) if exists?(parent_id: destination.id, name: name)

      # "amy; bob" -> ["amy", "bob"]; each name must belong to an existing user
      usernames = row['members'].to_s.split(MEMBER_SEPARATOR).reject(&:empty?)
      DataTransfer::Plan.new(:create, name: name, users: usernames.map { |u| find_member(u) })
    end

    # Creates the team and adds its members. Returns :created or :skipped.
    def create_from_import!(row, destination:, **options)
      plan = prepare_import(row, destination: destination, **options)
      return :skipped if plan.action == :skip

      team = create!(name: plan.data[:name], parent_id: destination.id)
      plan.data[:users].each { |member| add_imported_member(team, member) }
      :created
    end

    private

    def find_member(username)
      User.find_by(username: username) ||
        raise(DataTransfer::RowError.new("unknown username '#{username}'", field: 'members'))
    end

    # The team's own rules (must be a participant, not full, ...) decide whether it works.
    def add_imported_member(team, member)
      result = team.add_member(member)
      return if result[:success]

      raise DataTransfer::RowError.new("#{member.username}: #{result[:error]}", field: 'members')
    end
  end

  # One CSV row per team.
  def export_rows(columns:)
    [columns.map { |key| key == 'members' ? participants.map { |p| p.user.username }.join(';') : public_send(key) }]
  end
end

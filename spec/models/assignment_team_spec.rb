# frozen_string_literal: true

require 'rails_helper'

RSpec.describe AssignmentTeam, type: :model do
  
  include RolesHelper
  # --------------------------------------------------------------------------
  # Global Setup
  # --------------------------------------------------------------------------
  # Create the full roles hierarchy once, to be shared by all examples.
  before(:each) do
    @roles = create_roles_hierarchy
  end

  # ------------------------------------------------------------------------
  # Helper: DRY-up creation of student users with a predictable pattern.
  # ------------------------------------------------------------------------
  def create_student(suffix)
    User.create!(
      username:            suffix,
      email:           "#{suffix}@example.com",
      name:       suffix.split('_').map(&:capitalize).join(' '),
      password_digest: "password",
      role_id:          @roles[:student].id,
      institution_id:  institution.id
    )
  end

  # ------------------------------------------------------------------------
  # Shared Data Setup: Build core domain objects used across tests.
  # ------------------------------------------------------------------------
  let(:institution) do
    # All users belong to the same institution to satisfy foreign key constraints.
    Institution.create!(name: "NC State")
  end

  let(:instructor) do
    # The instructor will own assignments and courses in subsequent tests.
    User.create!(
      username:            "instructor",
      name:       "Instructor User",
      email:           "instructor@example.com",
      password_digest: "password",
      role_id:          @roles[:instructor].id,
      institution_id:  institution.id
    )
  end

  let(:team_owner) do
    User.create!(
      username:            "team_owner",
      name:       "Team Owner",
      email:           "team_owner@example.com",
      password_digest: "password",
      role_id:          @roles[:student].id,
      institution_id:  institution.id
    )
  end

  let(:assignment)  { Assignment.create!(name: "Assignment 1", instructor_id: instructor.id, max_team_size: 3) }
  let(:course)  { Course.create!(name: "Course 1", instructor_id: instructor.id, institution_id: institution.id, directory_path: "/course1") }

  let(:assignment_team) do
    AssignmentTeam.create!(
      parent_id:      assignment.id,
      name:           'team 1',
    )
  end


  describe 'validations' do
    it 'is valid with valid attributes' do
      expect(assignment_team).to be_valid
    end

    it 'is not valid without an assignment' do
      team = build(:assignment_team, assignment: nil)
      expect(team).not_to be_valid
      expect(team.errors[:assignment]).to include("must exist")
    end

    it 'validates type must be AssignmentTeam' do
      team = build(:assignment_team)
      team.type = 'WrongType'
      expect(team).not_to be_valid
      expect(team.errors[:type]).to include("must be 'Assignment' or 'Course' or 'Mentor'")
    end
  end

  describe '#add_member' do
    context 'when user is not enrolled in the assignment' do
      it 'does not add the member to the team' do
        unenrolled_user = create_student("add_user")

        expect {
          assignment_team.add_member(unenrolled_user)
        }.not_to change(TeamsParticipant, :count)
      end

      it 'returns false' do
        unenrolled_user = create_student("add_user")
        
        result = assignment_team.add_member(unenrolled_user)
        expect(result[:success]).to be false
        expect(result[:error]).to eq("#{unenrolled_user.username} is not a participant in this assignment")
      end
    end
  end

  describe '.team' do
    let(:user) { create_student('team_lookup') }
    let(:participant) { AssignmentParticipant.create!(user_id: user.id, parent_id: assignment.id, handle: user.username) }

    it 'finds the participant\'s team for the assignment, ignoring course teams they also belong to' do
      course_team = CourseTeam.create!(name: 'course team', parent_id: course.id)
      TeamsParticipant.create!(team_id: course_team.id, participant_id: participant.id, user_id: user.id)
      TeamsParticipant.create!(team_id: assignment_team.id, participant_id: participant.id, user_id: user.id)

      expect(AssignmentTeam.team(participant)).to eq(assignment_team)
    end

    it 'is nil when the user has only a course team, or no team' do
      course_team = CourseTeam.create!(name: 'course team', parent_id: course.id)
      TeamsParticipant.create!(team_id: course_team.id, participant_id: participant.id, user_id: user.id)

      expect(AssignmentTeam.team(participant)).to be_nil
      expect(AssignmentTeam.team(nil)).to be_nil
    end
  end

  describe 'associations' do
    it { should belong_to(:assignment) }
    it { should have_many(:teams_participants).dependent(:destroy) }
    it { should have_many(:users).through(:teams_participants) }
  end

  describe 'team management' do
    let(:enrolled_user) { create(:user) }
    let(:unenrolled_user) { create(:user) }

    before do
      @participant = create(:assignment_participant, user: enrolled_user, assignment: assignment)
    end

    it 'cannot add unenrolled user' do
      result = assignment_team.add_member(unenrolled_user)

      expect(result[:success]).to be false
      expect(result[:error]).to eq("#{unenrolled_user.username} is not a participant in this assignment")
    end
  end
  describe '#submitted_files' do
    # Point the team's directory at a temp folder instead of pg_data
    around do |example|
      Dir.mktmpdir do |dir|
        @team_dir = dir
        example.run
      end
    end

    before { allow(assignment_team).to receive(:path).and_return(@team_dir) }

    it 'returns no files when the team has no directory number' do
      assignment_team.update!(directory_num: nil)
      File.write(File.join(@team_dir, 'report.pdf'), 'data')

      expect(assignment_team.submitted_files).to eq([])
    end

    it 'returns no files when the directory only has empty folders' do
      assignment_team.update!(directory_num: 0)
      FileUtils.mkdir_p(File.join(@team_dir, 'drafts'))

      expect(assignment_team.submitted_files).to eq([])
    end

    it 'returns uploaded files, including ones in subfolders' do
      assignment_team.update!(directory_num: 0)
      FileUtils.mkdir_p(File.join(@team_dir, 'drafts'))
      File.write(File.join(@team_dir, 'report.pdf'), 'data')
      File.write(File.join(@team_dir, 'drafts', 'v1.txt'), 'data')

      expect(assignment_team.submitted_files).to contain_exactly(
        File.join(@team_dir, 'report.pdf'),
        File.join(@team_dir, 'drafts', 'v1.txt')
      )
    end
  end

  describe '#has_submissions?' do
    it 'is true when the team uploaded files but submitted no hyperlinks' do
      allow(assignment_team).to receive(:submitted_files).and_return(['/some/file.pdf'])

      expect(assignment_team.has_submissions?).to be true
    end

    it 'does not scan the upload folder when the team has hyperlinks' do
      assignment_team.update!(submitted_hyperlinks: YAML.dump(['https://example.com']))
      expect(assignment_team).not_to receive(:submitted_files)

      expect(assignment_team.has_submissions?).to be true
    end

    it 'is false when the team has neither files nor hyperlinks' do
      allow(assignment_team).to receive(:submitted_files).and_return([])

      expect(assignment_team.has_submissions?).to be false
    end
  end
end 

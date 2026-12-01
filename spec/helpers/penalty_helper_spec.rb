# frozen_string_literal: true

require 'rails_helper'

# Regression coverage for the late-penalty scoping in PenaltyHelper: only
# submission records belonging to the participant's assignment (not the
# team's submissions for other assignments) may count against the late
# penalty, and the submission due date is looked up via the canonical
# assignment_id column.
RSpec.describe PenaltyHelper, type: :helper do
  include PenaltyHelper
  include RolesHelper

  before(:each) { @roles = create_roles_hierarchy }

  let(:instructor) do
    User.create!(username: 'penalty_prof', name: 'Prof', email: 'penalty@example.com',
                 password_digest: 'password', role_id: @roles[:instructor].id)
  end

  let(:student) do
    User.create!(username: 'penalty_student', name: 'Student', email: 'penalty.student@example.com',
                 password_digest: 'password', role_id: @roles[:student].id)
  end

  let(:institution) { Institution.create!(name: 'Penalty Inst') }

  let(:course) do
    Course.create!(name: 'Penalty Course', instructor_id: instructor.id,
                   institution: institution, directory_path: 'penalty_course')
  end

  let(:late_policy) do
    LatePolicy.create!(instructor_id: instructor.id, penalty_per_unit: 10, max_penalty: 100, penalty_unit: 'Day')
  end

  let(:assignment) do
    Assignment.create!(name: 'Penalty A', instructor: instructor, course: course, late_policy_id: late_policy.id)
  end

  let(:other_assignment) { Assignment.create!(name: 'Penalty B', instructor: instructor, course: course) }

  let(:team) { AssignmentTeam.create!(parent_id: assignment.id, name: 'Penalty Team') }

  let(:participant) do
    AssignmentParticipant.create!(user_id: student.id, parent_id: assignment.id, team_id: team.id,
                                  handle: student.username)
  end

  # Participant#team resolves through the teams_participants join table.
  let!(:teams_participant) do
    TeamsParticipant.create!(team_id: team.id, user_id: student.id, participant_id: participant.id)
  end

  let!(:due_date) do
    AssignmentDueDate.create!(
      assignment_id: assignment.id,
      parent_type: 'Assignment',
      deadline_type_id: ExpertizaConstants::DeadlineTypes::SUBMISSION,
      due_at: Time.zone.now
    )
  end

  # Exactly 2 days late for THIS assignment (anchored to the due date so the
  # penalty math is exact).
  let!(:late_record) do
    SubmissionRecord.create!(
      team_id: team.id, assignment_id: assignment.id, record_type: 'file',
      content: 'late.txt', operation: 'Submit File', submitted_by: student.name,
      updated_at: due_date.due_at + 2.days
    )
  end

  # 3 days late, but for a DIFFERENT assignment of the same team.
  let!(:other_late_record) do
    SubmissionRecord.create!(
      team_id: team.id, assignment_id: other_assignment.id, record_type: 'file',
      content: 'other.txt', operation: 'Submit File', submitted_by: student.name,
      updated_at: due_date.due_at + 3.days
    )
  end

  it 'counts only submission records for the participant\'s own assignment' do
    # 2 late days * 10 per day; the 3-day-late record for the other
    # assignment must not be counted.
    expect(penalty_for(participant.id)[:submission]).to be_within(0.01).of(20)
  end

  it 'charges the maximum penalty when the team has no record for the assignment' do
    late_record.destroy
    other_late_record # ensure the cross-assignment record exists

    expect(penalty_for(participant.id)[:submission]).to eq(100) # policy.max_penalty
  end
end
# frozen_string_literal: true

require 'swagger_helper'
require 'json_web_token'

RSpec.describe 'StudentReview API', type: :request do
  before(:all) do
    @roles = create_roles_hierarchy
  end

  let!(:instructor) do
    User.create!(
      username: 'sr_instructor',
      password_digest: 'password',
      role_id: @roles[:instructor].id,
      name: 'SR Instructor',
      email: 'sr_instructor@example.com'
    )
  end

  let!(:student) do
    User.create!(
      username: 'sr_student',
      password_digest: 'password',
      role_id: @roles[:student].id,
      name: 'SR Student',
      email: 'sr_student@example.com'
    )
  end

  let!(:assignment) do
    Assignment.create!(
      name: 'SR Assignment',
      instructor: instructor,
      review_assignment_strategy: 'Auto-Selected'
    )
  end

  let!(:participant) do
    AssignmentParticipant.create!(
      user_id: student.id,
      parent_id: assignment.id,
      handle: student.username
    )
  end

  let!(:reviewee_team) do
    AssignmentTeam.create!(name: 'Reviewee Team', parent_id: assignment.id)
  end

  let(:token)         { JsonWebToken.encode({ id: student.id }) }
  let(:Authorization) { "Bearer #{token}" }

  # -------------------------------------------------------------------------
  # GET /assignments/:assignment_id/student_review/list
  # -------------------------------------------------------------------------
  path '/assignments/{assignment_id}/student_review/list' do
    get 'List of reviews assigned to the current student' do
      tags 'StudentReview'
      produces 'application/json'
      parameter name: :assignment_id, in: :path, type: :integer, required: true
      parameter name: 'Authorization', in: :header, type: :string

      response '200', 'returns empty review list when no reviews assigned' do
        let(:assignment_id) { assignment.id }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['assignment_id']).to eq(assignment.id)
          expect(data['num_reviews_total']).to eq(0)
          expect(data['num_reviews_completed']).to eq(0)
          expect(data['num_reviews_in_progress']).to eq(0)
          expect(data['reviews']).to eq([])
          expect(data['can_request_review']).to be true
        end
      end

      response '200', 'reports the required count and stops offering reviews at the allowed cap' do
        let(:assignment_id) { assignment.id }

        before do
          assignment.update!(num_reviews_required: 2, num_reviews_allowed: 1)
          ReviewResponseMap.create!(reviewer_id: participant.id, reviewee_id: reviewee_team.id,
                                    reviewed_object_id: assignment.id)
        end

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['num_reviews_required']).to eq(2)
          expect(data['can_request_review']).to be false
        end
      end

      response '200', 'returns review list with status for assigned reviews' do
        let(:assignment_id) { assignment.id }

        let!(:mapping) do
          ReviewResponseMap.create!(
            reviewer_id: participant.id,
            reviewee_id: reviewee_team.id,
            reviewed_object_id: assignment.id
          )
        end

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['num_reviews_total']).to eq(1)
          expect(data['reviews'].size).to eq(1)
          review = data['reviews'].first
          expect(review['mapping_id']).to eq(mapping.id)
          expect(review['reviewee_team_id']).to eq(reviewee_team.id)
          expect(review['status']).to eq('not_started')
        end
      end

      response '200', 'marks review as completed when last response is submitted' do
        let(:assignment_id) { assignment.id }

        let!(:mapping) do
          ReviewResponseMap.create!(
            reviewer_id: participant.id,
            reviewee_id: reviewee_team.id,
            reviewed_object_id: assignment.id
          )
        end

        let!(:submitted_response) do
          Response.create!(
            map_id: mapping.id,
            is_submitted: true,
            round: 1
          )
        end

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['num_reviews_completed']).to eq(1)
          expect(data['num_reviews_in_progress']).to eq(0)
          review = data['reviews'].first
          expect(review['status']).to eq('completed')
        end
      end

      response '200', 'asks for resubmissions once for all reviews, not once per review' do
        let(:assignment_id) { assignment.id }
        let(:submission_queries) { [] }

        before do
          # An open review stage, so each submitted review is checked for resubmissions
          AssignmentDueDate.create!(parent: assignment, deadline_type_id: ExpertizaConstants::DeadlineTypes::REVIEW,
                                    round: 1, due_at: 1.week.from_now, submission_allowed_id: 1, review_allowed_id: 3)
          extra_teams = Array.new(2) { |i| AssignmentTeam.create!(name: "Extra #{i}", parent_id: assignment.id) }
          [reviewee_team, *extra_teams].each do |team|
            map = ReviewResponseMap.create!(reviewer_id: participant.id, reviewee_id: team.id,
                                            reviewed_object_id: assignment.id)
            Response.create!(map_id: map.id, is_submitted: true, round: 1)
          end
          @subscription = ActiveSupport::Notifications.subscribe('sql.active_record') do |*, payload|
            submission_queries << payload[:sql] if payload[:sql].include?('`submission_records`')
          end
        end

        after { ActiveSupport::Notifications.unsubscribe(@subscription) }

        run_test! do |response|
          expect(JSON.parse(response.body)['reviews'].size).to eq(3)
          expect(submission_queries.size).to eq(1)
        end
      end

      response '200', 'lists earlier submitted versions' do
        let(:assignment_id) { assignment.id }

        let!(:mapping) do
          ReviewResponseMap.create!(
            reviewer_id: participant.id,
            reviewee_id: reviewee_team.id,
            reviewed_object_id: assignment.id
          )
        end

        let!(:older) { Response.create!(map_id: mapping.id, is_submitted: true, round: 1) }
        let!(:latest) { Response.create!(map_id: mapping.id, is_submitted: true, round: 1) }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['reviews'].first['round']).to eq(1)
          expect(data['reviews'].first['previous_versions'].map { |v| v['response_id'] }).to eq([older.id])
        end
      end

      response '200', 'marks review as in_progress when response started but not submitted' do
        let(:assignment_id) { assignment.id }

        let!(:mapping) do
          ReviewResponseMap.create!(
            reviewer_id: participant.id,
            reviewee_id: reviewee_team.id,
            reviewed_object_id: assignment.id
          )
        end

        let!(:draft_response) do
          Response.create!(
            map_id: mapping.id,
            is_submitted: false,
            round: 1
          )
        end

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['num_reviews_in_progress']).to eq(1)
          review = data['reviews'].first
          expect(review['status']).to eq('in_progress')
        end
      end

      response '403', 'non-participant cannot list reviews' do
        let!(:other_student) do
          User.create!(
            username: 'sr_other',
            password_digest: 'password',
            role_id: @roles[:student].id,
            name: 'Other Student',
            email: 'sr_other@example.com'
          )
        end
        let(:token)         { JsonWebToken.encode({ id: other_student.id }) }
        let(:Authorization) { "Bearer #{token}" }
        let(:assignment_id) { assignment.id }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['error']).to eq('You are not a participant in this assignment.')
        end
      end

      response '401', 'missing token returns Not Authorized' do
        let(:Authorization) { 'Bearer ' }
        let(:assignment_id)   { assignment.id }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['error']).to eq('Not Authorized')
        end
      end
    end
  end
end

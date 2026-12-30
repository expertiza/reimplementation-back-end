# frozen_string_literal: true

require 'swagger_helper'
require 'json_web_token'

RSpec.describe 'StudentQuizzes API', type: :request do
  before(:all) { @roles = create_roles_hierarchy }

  let!(:instructor) do
    User.create!(username: 'sq_instructor', password_digest: 'password', role_id: @roles[:instructor].id,
                 name: 'SQ Instructor', email: 'sq_instructor@example.com')
  end
  let!(:student) do
    User.create!(username: 'sq_student', password_digest: 'password', role_id: @roles[:student].id,
                 name: 'SQ Student', email: 'sq_student@example.com')
  end
  let!(:assignment) { Assignment.create!(name: 'SQ Assignment', instructor: instructor) }
  let!(:participant) do
    AssignmentParticipant.create!(user_id: student.id, parent_id: assignment.id, handle: student.username)
  end

  let(:Authorization) { "Bearer #{JsonWebToken.encode({ id: student.id })}" }

  path '/assignments/{assignment_id}/student_quizzes/list' do
    get 'Quizzes assigned to the current student' do
      tags 'StudentQuizzes'
      produces 'application/json'
      parameter name: :assignment_id, in: :path, type: :integer, required: true
      parameter name: 'Authorization', in: :header, type: :string

      response '200', 'lists quiz maps with their status' do
        let(:assignment_id) { assignment.id }
        let!(:quiz) do
          QuizQuestionnaire.create!(name: 'SQ Quiz', instructor_id: instructor.id, private: false,
                                    min_item_score: 0, max_item_score: 1)
        end

        before do
          other = User.create!(username: 'sq_other', password_digest: 'password', role_id: @roles[:student].id,
                               name: 'SQ Other', email: 'sq_other@example.com')
          other_participant = AssignmentParticipant.create!(user_id: other.id, parent_id: assignment.id,
                                                            handle: other.username)
          [participant, other_participant].each do |reviewer|
            QuizResponseMap.new(reviewed_object_id: quiz.id, reviewer_id: reviewer.id, reviewee_id: 0)
                           .save!(validate: false)
          end
        end

        run_test! do |response|
          quizzes = JSON.parse(response.body)['quizzes']
          expect(quizzes.size).to eq(1)
          expect(quizzes.first).to include('quiz_name' => 'SQ Quiz', 'status' => 'not_started')
        end
      end

      response '403', 'user is not a participant' do
        let(:assignment_id) { assignment.id }
        before { participant.destroy }

        run_test!
      end
    end
  end
end

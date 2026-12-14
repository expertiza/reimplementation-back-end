# frozen_string_literal: true

# Quizzes a student has been assigned (legacy: student_quizzes#index).
class StudentQuizzesController < ApplicationController
  def action_allowed?
    current_user_has_student_privileges?
  end

  # GET /assignments/:assignment_id/student_quizzes/list
  def list
    assignment = Assignment.find(params[:assignment_id])
    participant = AssignmentParticipant.find_by(parent_id: assignment.id, user_id: current_user.id)
    unless participant
      return render json: { error: 'You are not a participant in this assignment.' }, status: :forbidden
    end

    maps = QuizResponseMap.mappings_for_reviewer(participant.id).includes(:responses, :quiz_questionnaire)
    render json: {
      assignment_id: assignment.id,
      assignment_name: assignment.name,
      quizzes: maps.map { |m| { mapping_id: m.id, quiz_name: m.questionnaire&.name, status: m.status } }
    }
  end
end

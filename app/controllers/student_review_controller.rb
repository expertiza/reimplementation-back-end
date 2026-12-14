class StudentReviewController < ApplicationController
  before_action :set_assignment_and_participant

  def action_allowed?
    current_user_has_student_privileges?
  end

  # List the reviews assigned to a student (or, in the future, a team).
  # GET /assignments/:assignment_id/student_review/list
  def list
    reviewer_id = reviewer_id_for(@participant)
    mappings    = ReviewResponseMap
                  .where(reviewer_id: reviewer_id, reviewed_object_id: @assignment.id)
                  .includes(:responses, :reviewee)
    # Shuffle calibration reviews so they appear at unpredictable positions
    # in the list, preventing students from identifying them by position.
    mappings = mappings.sort_by { rand } if @assignment.is_calibrated?
    review_list = mappings.map { |map| serialize_mapping(map) }
    completed   = review_list.count { |r| r[:status] == 'completed' }
    in_progress = review_list.count { |r| r[:status] == 'in_progress' }

    render json: {
      assignment_id: @assignment.id,
      assignment_name: @assignment.name,
      is_calibrated: @assignment.is_calibrated?,
      is_dynamic: @assignment.review_assignment_strategy == 'Auto-Selected',
      topics_assigned_by_bidding: @assignment.topics_assigned_by_bidding,
      can_choose_topic_to_review: @assignment.can_choose_topic_to_review,
      num_reviews_total: review_list.size,
      num_reviews_completed: completed,
      num_reviews_in_progress: in_progress,
      reviews: review_list
    }
  end

  # Return the questionnaire and any answers that have been saved for this review.
  # GET /assignments/:assignment_id/student_review/:mapping_id/form
  def form
    mapping = ReviewResponseMap.find_by(id: params[:mapping_id], reviewed_object_id: @assignment.id)
    unless mapping
      return render json: { error: 'No review found with that ID for this assignment.' },
                    status: :not_found
    end
    unless reviewer_for?(mapping)
      return render json: { error: 'You are not the author of this review.' }, status: :forbidden
    end

    reviewee        = mapping.reviewee
    current         = mapping.current_response
    topic           = topic_of(reviewee) if reviewee.is_a?(AssignmentTeam)

    render json: {
      assignment_id: @assignment.id,
      assignment_name: @assignment.name,
      mapping_id: mapping.id,
      reviewee_team_name: reviewee.try(:name),
      topic_name: topic&.topic_name,
      questionnaire: rubric_for(mapping, current)&.form_json,
      response: serialize_response(current)
    }
  end

  private

  # Returns true if the current participant is the reviewer for this mapping,
  # accounting for team-based review where the reviewer is a team rather than an individual.
  def reviewer_for?(mapping)
    if mapping.reviewing_is_done_by_teams?
      team_reviewer?(mapping)
    else
      mapping.reviewer_id == @participant.id
    end
  end

  # Returns true if the current user belongs to the team that is the reviewer for this mapping.
  # Invoked when the assignment uses team-based reviews (reviewing_is_done_by_teams?).
  def team_reviewer?(mapping)
    mapping.reviewer.is_a?(AssignmentTeam) &&
      mapping.reviewer.participants.exists?(user_id: current_user.id)
  end

  # Serializes a Response record into a hash for the API response, including its answers.
  # Returns nil if no response exists yet.
  def serialize_response(response)
    return nil unless response

    {
      id: response.id,
      is_submitted: response.is_submitted,
      additional_comment: response.additional_comment,
      updated_at: response.updated_at,
      answers: response.scores.map do |a|
        { id: a.id, item_id: a.item_id, answer: a.answer, comments: a.comments }
      end
    }
  end

  # Called before every action to load the assignment and verify the current user
  # is a participant; renders 403 and halts the action if they are not.
  def set_assignment_and_participant
    @assignment  = Assignment.find(params[:assignment_id])
    @participant = AssignmentParticipant.find_by(parent_id: @assignment.id, user_id: current_user.id)
    render json: { error: 'You are not a participant in this assignment.' }, status: :forbidden unless @participant
  end

  # Returns the reviewer id to use for query lookups: the participant's team id
  # when reviews are done by teams, otherwise the participant's own id.
  def reviewer_id_for(participant)
    @assignment.is_review_done_by_teams ? participant.team&.id || participant.id : participant.id
  end

  # A saved review is shown with the rubric it was answered on.
  def rubric_for(mapping, response)
    response&.questionnaire_of_answers || mapping.current_questionnaire
  end

  def topic_of(team)
    SignedUpTeam.find_by(team_id: team&.id)&.project_topic
  end

  # Serializes a ReviewResponseMap into the shape returned by the list endpoint.
  def serialize_mapping(map)
    topic = topic_of(map.reviewee)

    {
      mapping_id: map.id,
      reviewee_team_id: map.reviewee&.id,
      reviewee_team_name: map.reviewee&.name,
      topic_id: topic&.id,
      topic_name: topic&.topic_name,
      status: map.status,
      # Round the action link opens: the review being worked on, else the one about to start.
      round: map.current_response&.round || map.new_response_round,
      submission_updated: map.has_submission_been_updated?,
      previous_versions: previous_versions(map)
    }
  end

  # Submitted responses other than the one being worked on, newest first.
  def previous_versions(map)
    (map.responses.select(&:is_submitted) - [map.current_response])
      .sort_by(&:id).reverse
      .map { |r| { response_id: r.id, round: r.round, updated_at: r.updated_at } }
  end
end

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
                  .includes(:responses, :reviewee).to_a
    preload_submission_times(mappings)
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
      # "Required" is the assignment's target; students may request more, up to the allowed cap.
      num_reviews_required: @assignment.num_reviews_required,
      num_review_rounds: @assignment.num_review_rounds,
      can_request_review: ReviewAllocator.new(@assignment).can_accept_more_reviews?(@participant),
      num_reviews_total: review_list.size,
      num_reviews_completed: completed,
      num_reviews_in_progress: in_progress,
      reviews: review_list
    }
  end

  private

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

  def topic_of(team)
    SignedUpTeam.find_by(team_id: team&.id)&.project_topic
  end

  # One query for the latest submission of every reviewed team, instead of one per review.
  def preload_submission_times(mappings)
    times = SubmissionRecord.where(assignment_id: @assignment.id, team_id: mappings.map(&:reviewee_id))
                            .group(:team_id).maximum(:updated_at)
    mappings.each { |map| map.latest_submission_times = times }
  end

  # Serializes a ReviewResponseMap into the shape returned by the list endpoint.
  def serialize_mapping(map)
    topic = topic_of(map.reviewee)
    current = map.current_response # once per review; the fields below all derive from it

    {
      mapping_id: map.id,
      reviewee_team_id: map.reviewee&.id,
      reviewee_team_name: map.reviewee&.name,
      topic_id: topic&.id,
      topic_name: topic&.topic_name,
      status: map.status(current),
      # Round the action link opens: the review being worked on, else the one about to start.
      round: current&.round || map.new_response_round,
      submission_updated: map.has_submission_been_updated?,
      previous_versions: previous_versions(map, current)
    }
  end

  # Submitted responses other than the one being worked on, newest first.
  def previous_versions(map, current)
    (map.responses.select(&:is_submitted) - [current])
      .sort_by(&:id).reverse
      .map { |r| { response_id: r.id, round: r.round, updated_at: r.updated_at } }
  end
end

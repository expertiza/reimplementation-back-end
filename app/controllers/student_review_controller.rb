class StudentReviewController < ApplicationController
  include SubmittedContentHelper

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
    latest_response = mapping.responses.includes(:scores).max_by(&:id)
    topic           = reviewee.is_a?(AssignmentTeam) ? SignedUpTeam.find_by(team_id: reviewee.id)&.project_topic : nil

    render json: {
      assignment_id: @assignment.id,
      assignment_name: @assignment.name,
      mapping_id: mapping.id,
      reviewee_team_name: reviewee.try(:name),
      topic_name: topic&.topic_name,
      questionnaire: serialize_questionnaire(@assignment),
      response: serialize_response(latest_response)
    }
  end

  # List folder contents of the reviewee team's uploads, plus its hyperlinks, so the reviewer can see
  # the work under review.
  # GET /assignments/:assignment_id/student_review/:mapping_id/list_submitted_artifacts
  def list_submitted_artifacts
    mapping = ReviewResponseMap.find_by(id: params[:mapping_id], reviewed_object_id: @assignment.id)
    unless mapping
      return render json: { error: 'No review found with that ID for this assignment.' },
                    status: :not_found
    end
    unless reviewer_for?(mapping)
      return render json: { error: 'You are not the author of this review.' }, status: :forbidden
    end

    team = mapping.reviewee
    folder_path = clean_folder(params.dig(:folder, :name) || '/')

    full_path = team_folder_path(team, folder_path)

    # Nothing has been uploaded to this folder yet
    unless full_path && File.exist?(full_path)
      return render json: { current_folder: folder_path, files: [], folders: [], hyperlinks: team.hyperlinks },
                    status: :ok
    end

    # Verify that the full_path points to a directory, not a file
    unless File.directory?(full_path)
      return render json: { error: 'The specified path is not a directory.' }, status: :bad_request
    end

    render json: { current_folder: folder_path, **folder_entries(full_path), hyperlinks: team.hyperlinks }, status: :ok
  end

  # Download one of the reviewee team's uploaded files.
  # GET /assignments/:assignment_id/student_review/:mapping_id/download
  def download
    mapping = ReviewResponseMap.find_by(id: params[:mapping_id], reviewed_object_id: @assignment.id)
    unless mapping
      return render json: { error: 'No review found with that ID for this assignment.' },
                    status: :not_found
    end
    unless reviewer_for?(mapping)
      return render json: { error: 'You are not the author of this review.' }, status: :forbidden
    end

    folder_name = params.dig(:current_folder, :name)
    file_name = params[:download]
    return render json: { error: 'Folder name is required.' }, status: :bad_request if folder_name.blank?
    return render json: { error: 'File name is required.' }, status: :bad_request if file_name.blank?

    path = team_file_path(mapping.reviewee, clean_folder(folder_name), file_name)
    return render json: { error: "File '#{file_name}' does not exist." }, status: :not_found unless path

    # send_file returns immediately, do NOT render after this line
    send_file(path, disposition: 'inline')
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

  # Finds the active questionnaire for the assignment (current round first,
  # then unscoped, then first) and returns a serialized hash for the API response.
  def serialize_questionnaire(assignment)
    current_round = DueDate.current_round_number_for(assignment)
    aq = assignment.assignment_questionnaires.find_by(used_in_round: current_round) if current_round.positive?
    aq ||= assignment.assignment_questionnaires.find_by(used_in_round: nil)
    aq ||= assignment.assignment_questionnaires.first
    q = aq&.questionnaire
    return nil unless q

    {
      id: q.id,
      name: q.name,
      min_item_score: q.min_item_score,
      max_item_score: q.max_item_score,
      items: q.items.order(:seq).map do |item|
        { id: item.id, txt: item.txt, item_type: item.item_type,
          weight: item.weight, seq: item.seq }
      end
    }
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

  # Returns 'completed', 'in_progress', or 'not_started' based on the most recent response for the mapping.
  def review_status(map)
    last_response = map.responses.max_by(&:id)
    return 'not_started' unless last_response

    last_response.is_submitted ? 'completed' : 'in_progress'
  end

  # Serializes a ReviewResponseMap into the shape returned by the list endpoint.
  def serialize_mapping(map)
    topic = SignedUpTeam.find_by(team_id: map.reviewee&.id)&.project_topic

    {
      mapping_id: map.id,
      reviewee_team_id: map.reviewee&.id,
      reviewee_team_name: map.reviewee&.name,
      topic_id: topic&.id,
      topic_name: topic&.topic_name,
      status: review_status(map),
      submission_updated: map.has_submission_been_updated?
    }
  end
end

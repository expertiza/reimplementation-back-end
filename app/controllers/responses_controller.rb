# frozen_string_literal: true

class ResponsesController < ApplicationController
  include ReviewFiles

  before_action :set_response, only: [:show, :update, :submit, :unsubmit, :destroy]

  # Authorization: determines if current user can perform the action
  def action_allowed?
    case action_name
    when 'show'
      resp = Response.find_by(id: params[:id])
      return false unless resp&.response_map&.reviewer_assignment
      current_user_owns_response?(resp) ||
        current_user_teaching_staff_of_assignment?(resp.response_map.reviewer_assignment.id) ||
        parent_admin_for_response?(resp)
    when 'create', 'form', 'files', 'upload_file', 'download_file', 'delete_file'
      # Quiz/survey maps have no assignment column, so go through the reviewer's assignment.
      # Must be the same id the action loads; only create also accepts response_map_id.
      id = action_name == 'create' ? params[:response_map_id] || params[:map_id] : params[:map_id]
      map = ResponseMap.find_by(id: id)
      return false unless map

      reviewer_side?(map) || (%w[files download_file].include?(action_name) && author_of_reviewed_work?(map))

    when 'update', 'submit'
      resp = Response.find_by(id: params[:id])
      return false unless resp && resp.response_map&.reviewer_assignment

      current_user_owns_response?(resp) ||
        current_user_teaching_staff_of_assignment?(resp.response_map.reviewer_assignment.id) ||
        parent_admin_for_response?(resp)

    when 'unsubmit', 'destroy'
      resp = Response.find_by(id: params[:id])
      return false unless resp && resp.response_map&.reviewer_assignment

      current_user_teaching_staff_of_assignment?(resp.response_map.reviewer_assignment.id) ||
        parent_admin_for_response?(resp)

    else
      false
    end
  end

  # GET /responses/:id
  def show
    return render json: { error: "#{response_label} not found" }, status: :not_found unless @response

    render json: {
      id: @response.id,
      is_submitted: @response.is_submitted,
      additional_comment: @response.additional_comment,
      updated_at: @response.updated_at,
      answers: @response.scores.map do |a|
        { id: a.id, item_id: a.item_id, answer: a.answer, comments: a.comments }
      end
    }
  end

  # GET /responses/form?map_id=:id[&response_id=:id]
  # response_id opens one saved version of the same map, read-only.
  # Everything the UI needs to render the form for any response map (review, quiz, survey...).
  def form
    map = ResponseMap.find_by(id: params[:map_id])
    return render json: { error: 'ResponseMap not found' }, status: :not_found unless map

    assignment = map.reviewer_assignment
    reviewee = map.reviewee
    team = reviewee if reviewee.is_a?(AssignmentTeam)
    topic = team && SignedUpTeam.find_by(team_id: team.id)&.project_topic
    if params[:response_id]
      # Looked up through the map, which is what authorization was checked against.
      current = map.responses.find_by(id: params[:response_id])
      return render json: { error: 'Response not found' }, status: :not_found unless current
    else
      current = map.current_response
    end
    rubric = rubric_for(map, current, params[:response_id] && current.round)
    render json: {
      map_id: map.id,
      label: map.response_map_label,
      accepts_files: map.is_a?(ReviewResponseMap) && takes_files?(rubric),
      assignment_id: assignment&.id,
      assignment_name: assignment&.name,
      reviewee_name: reviewee.try(:name),
      topic_name: topic&.topic_name,
      questionnaire: rubric&.form_json,
      response: current && {
        id: current.id, is_submitted: current.is_submitted, additional_comment: current.additional_comment,
        updated_at: current.updated_at,
        answers: current.scores.map { |a| a.slice(:id, :item_id, :answer, :comments) }
      }
    }
  end

  # POST /responses
  def create
    @response_map = ResponseMap.find_by(id: params[:response_map_id] || params[:map_id])
    return render json: { error: 'ResponseMap not found' }, status: :not_found unless @response_map

    @response = Response.new(
      map_id: @response_map.id,
      is_submitted: false,
      round: @response_map.new_response_round,
      created_at: Time.current
    )

    if @response.save
      render json: { message: "#{response_label} started successfully", response: @response }, status: :created
    else
      render json: { error: @response.errors.full_messages.to_sentence }, status: :unprocessable_entity
    end
  end

  # PATCH /responses/:id
  # Reviewer edits existing draft (still unsubmitted)
  def update
    return render json: { error: "#{response_label} not found" }, status: :not_found unless @response
    return render json: { error: 'forbidden' }, status: :forbidden if @response.is_submitted?

    if @response.update(response_params)
      render json: { message: "#{response_label} saved successfully", response: @response }, status: :ok
    else
      render json: { error: @response.errors.full_messages.to_sentence }, status: :unprocessable_entity
    end
  end

  # PATCH /responses/:id/submit
  # Lock the response and calculate final score
  def submit
    return render json: { error: "#{response_label} not found" }, status: :not_found unless @response

    # Under the map's row lock, which review file uploads and deletes also take
    @response.response_map.with_lock do
      @response.reload
      submit_locked
    end
  end

  # PATCH /responses/:id/unsubmit
  # Instructor/Admin allows a submitted response to be reopened for editing.
  def unsubmit
    return render json: { error: "#{response_label} not found" }, status: :not_found unless @response

    if @response.is_submitted?
      if @response.update(is_submitted: false)
        render json: { message: "#{response_label} reopened for editing. The reviewer can now make changes.", response: @response }, status: :ok
      else
        render json: { error: @response.errors.full_messages.to_sentence }, status: :unprocessable_entity
      end
    else
      render json: { error: "This #{response_label.downcase} is not submitted, so it cannot be reopened" }, status: :unprocessable_entity
    end
  end

  # DELETE /responses/:id
  # Instructor/Admin deletes a response
  def destroy
    return render json: { error: "#{response_label} not found" }, status: :not_found unless @response

    @response.destroy
    head :no_content
  rescue StandardError => e
    render json: { error: e.message }, status: :unprocessable_entity
  end

  private

  # The submit checks and the save, run while the review's row lock is held.
  def submit_locked
    if @response.is_submitted?
      return render json: { error: "#{response_label} has already been submitted" }, status: :unprocessable_entity
    end

    if @response.without_content?
      return render json: { error: "Cannot submit a blank #{response_label.downcase}. Answer at least one item." },
                    status: :unprocessable_entity
    end

    # Optimistic concurrency: reject if another window saved a draft since the client last loaded.
    if params[:updated_at].present?
      client_ts = begin
        Time.zone.parse(params[:updated_at].to_s)
      rescue ArgumentError, TypeError
        nil
      end
      if client_ts && @response.updated_at.floor(3) != client_ts.floor(3)
        return render json: { error: 'Your review is out of date. Please refresh and try again.' },
                      status: :conflict
      end
    end
    response_map = @response.response_map
    # Check deadline
    unless DueDate.assignment_open_for?(action: :submission, assignment: response_map&.reviewer_assignment, topic: reviewee_topic_for(response_map))
      return render json: { error: "#{response_label} deadline has passed" }, status: :forbidden
    end

    # Lock response
    @response.is_submitted = true

    # Calculate score via ScorableHelper
    total_score = @response.aggregate_questionnaire_score

    if @response.save
      render json: {
        message: "#{response_label} submitted and scored successfully",
        response: @response,
        total_score: total_score
      }, status: :ok
    else
      render json: { error: @response.errors.full_messages.to_sentence }, status: :unprocessable_entity
    end
  end

  def set_response
    @response = Response.find_by(id: params[:id])
  end

  def response_params
    # Keep generic PATCH narrowly scoped to draft editing. The map binding and
    # submitted state are controlled by dedicated endpoints (`create`, `submit`,
    # `unsubmit`) so reviewers cannot reattach a response to a different map or
    # self-lock a draft through the update action.
    p = params.require(:response).permit(
      :additional_comment,
      scores_attributes: [:id, :item_id, :answer, :comments]
    )
    (p[:scores_attributes] || []).each { |s| s[:answer] = s[:answer].to_i if s.key?(:answer) && !s[:answer].nil? }
    p
  end

  def current_user_owns_response?(resp = @response)
    return false unless resp&.map && current_user

    reviewer_owned_by_current_user?(resp.map.reviewer)
  end

  # Keep these wrappers local to this controller for now. The shared primitives
  # (`find_assignment_instructor`, `current_user_ancestor_of?`, role checks) are
  # already provided by Authorization. The policy here is response-specific:
  # allow an Administrator only when they are an ancestor of the assignment's
  # instructor, which is the rule used to reopen/delete responses and to let an
  # admin act on a response map during creation.
  def parent_admin_for_response?(response) # TODO: move this to generic parent-admin helper if we find more use cases
    assignment = response&.response_map&.reviewer_assignment
    parent_admin_for_assignment?(assignment)
  end

  def parent_admin_for_assignment?(assignment)  # TODO: move this to generic parent-admin helper if we find more use cases. mention the admin who created the instructor i
    instructor = assignment && find_assignment_instructor(assignment)
    user_logged_in? && current_user_is_a?('Administrator') && instructor && current_user_ancestor_of?(instructor)
  end

  # A saved review is shown with the rubric it was answered on.
  def rubric_for(map, response, round = nil)
    response&.questionnaire_for_answers || map.current_questionnaire(round)
  end

  # As in legacy, files can be attached only when the rubric has an upload question.
  def takes_files?(rubric)
    rubric.present? && rubric.items.any?(&:upload_file?)
  end

  # Authors may read a review's attachments once that review has been submitted.
  def author_of_reviewed_work?(map)
    team = map.reviewee
    user_logged_in? && team.is_a?(AssignmentTeam) && team.users.include?(current_user) &&
      Response.exists?(map_id: map.id, is_submitted: true)
  end

  # The reviewer, or staff who may act for them.
  def reviewer_side?(map)
    assignment = map.reviewer_assignment
    response_owner?(map) ||
      (assignment && (current_user_teaching_staff_of_assignment?(assignment.id) ||
                      parent_admin_for_assignment?(assignment)))
  end

  def response_owner?(map)
    user_logged_in? && reviewer_owned_by_current_user?(map.reviewer)
  end

  # Controller-level message helper for the human-readable response type used in
  # API messages, such as "Review" or "Teammate Review".
  def response_label
    return @response.rubric_label if @response

    map_label = @response_map&.response_map_label
    map_label.presence || 'Response'
  end

  # Keep response-map-to-topic lookup here; deadline comparison belongs on DueDate.
  def reviewee_topic_for(response_map)
    assignment = response_map&.reviewer_assignment
    reviewee = response_map&.reviewee
    return nil unless assignment && reviewee.respond_to?(:signed_up_teams)

    signup = reviewee.signed_up_teams
                    .joins(:project_topic)
                    .find_by(project_topics: { assignment_id: assignment.id })
    signup&.project_topic
  end

  def reviewer_owned_by_current_user?(reviewer)
    # Response maps point to Participant records, but authorization is based on
    # the logged-in User. Compare through `reviewer.user_id` rather than the
    # participant's own id so the actual reviewer can edit/submit their draft.
    return reviewer.participants.exists?(user_id: current_user.id) if reviewer.is_a?(AssignmentTeam)

    reviewer&.user_id == current_user.id
  end
end

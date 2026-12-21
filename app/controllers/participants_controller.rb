class ParticipantsController < ApplicationController
  include ParticipantsHelper

  # Participants are managed by the teaching staff of their assignment or course.
  # A user may also read their own participant records and timeline.
  def action_allowed?
    case action_name
    when 'teammates' then true # scoped to current_user by the action
    when 'list_user_participants' then params[:user_id].to_i == current_user.id || current_user_has_ta_privileges?
    when 'list_assignment_participants', 'add', 'copy_from_course', 'copy_to_course' then staff_of?(Assignment.find_by(id: params[:assignment_id]))
    when 'list_course_participants', 'add_to_course' then staff_of?(Course.find_by(id: params[:course_id]))
    when 'show', 'timeline', 'update_authorization', 'destroy' then participant_allowed?
    else false
    end
  end

  # Lists a course's participants with their user, role and parent.
  # GET /participants/course/:course_id
  def list_course_participants
    course = find_course
    return unless course

    render json: course.participants.order(:id).as_json(include: { user: { include: %i[role parent] } }), status: :ok
  end

  # Adds a user (user_id) to a course roster; adding the same user twice is rejected.
  # POST /participants/course/:course_id
  def add_to_course
    course = find_course
    return unless course

    user = find_user
    return unless user

    if course.participants.exists?(user_id: user.id)
      return render json: { error: "The user #{user.username} is already a participant." }, status: :unprocessable_entity
    end

    participant = CourseParticipant.new(parent_id: course.id, user_id: user.id)
    participant.set_handle
    if participant.persisted?
      render json: participant, status: :created
    else
      render json: participant.errors, status: :unprocessable_entity
    end
  end

  # Adds course participants who are not yet in the assignment, keeping their authorization.
  # POST /participants/assignment/:assignment_id/copy_from_course
  def copy_from_course
    copy_participants do |assignment|
      [assignment.course.participants, ->(user) { assignment.add_participant(user.id) }]
    end
  end

  # Adds assignment participants who are not yet in the course, keeping their authorization.
  # POST /participants/assignment/:assignment_id/copy_to_course
  def copy_to_course
    copy_participants do |assignment|
      add = lambda do |user|
        CourseParticipant.new(parent_id: assignment.course_id, user_id: user.id).tap(&:set_handle)
      end
      [assignment.participants, add]
    end
  end

  # Return a list of participants for a given user
  # params - user_id
  # GET /participants/user/:user_id
  def list_user_participants
    user = find_user if params[:user_id].present?
    return if params[:user_id].present? && user.nil?

    participants = filter_user_participants(user)

    if participants.nil?
      render json: participants.errors, status: :unprocessable_entity
    else
      render json: participants.map(&:attributes), status: :ok
    end
  end

  # Return a list of participants for a given assignment
  # params - assignment_id
  # GET /participants/assignment/:assignment_id
  def list_assignment_participants
    assignment = find_assignment if params[:assignment_id].present?
    return if params[:assignment_id].present? && assignment.nil?

    participants = filter_assignment_participants(assignment)

    if participants.nil?
      render json: participants.errors, status: :unprocessable_entity
    else
      render json: participants.as_json(include: { user: { include: %i[role parent] } }), status: :ok
    end
  end

  # Return a specified participant
  # params - id
  # GET /participants/:id
  def show
    participant = Participant.find(params[:id])

    if participant.nil?
      render json: participant.errors, status: :unprocessable_entity
    else
      render json: participant, status: :created
    end
  end

  # Assign the specified authorization to the participant and add them to an assignment
  # POST /participants/:authorization
  def add
    user = find_user
    return unless user

    assignment = find_assignment
    return unless assignment

    authorization = validate_authorization
    return unless authorization

    permissions = retrieve_participant_permissions(authorization)

    # add_participant raises an error if the user is already a participant
    begin
      participant = assignment.add_participant(user)
    rescue StandardError => e
      render json: { error: e.message }, status: :unprocessable_entity
      return
    end
    participant.authorization = authorization
    participant.can_submit = permissions[:can_submit]
    participant.can_review = permissions[:can_review]
    participant.can_take_quiz = permissions[:can_take_quiz]
    participant.can_mentor = permissions[:can_mentor]

    if participant.save
      render json: participant, status: :created
    else
      render json: participant.errors, status: :unprocessable_entity
    end
  end

  # Update the specified participant to the specified authorization
  # PATCH /participants/:id/:authorization
  def update_authorization
    participant = find_participant
    return unless participant

    authorization = validate_authorization
    return unless authorization

    permissions = retrieve_participant_permissions(authorization)

    participant.authorization = authorization
    participant.can_submit = permissions[:can_submit]
    participant.can_review = permissions[:can_review]
    participant.can_take_quiz = permissions[:can_take_quiz]
    participant.can_mentor = permissions[:can_mentor]

    if participant.save
      render json: participant, status: :created
    else
      render json: participant.errors, status: :unprocessable_entity
    end
  end

  # Delete a participant
  # params - id
  # DELETE /participants/:id
  def destroy
    participant = Participant.find_by(id: params[:id])

    if participant.nil?
      render json: { error: 'Not Found' }, status: :not_found
    elsif participant.destroy
      successful_deletion_message = if params[:team_id].nil?
                                      "Participant #{params[:id]} in Assignment #{params[:assignment_id]} has been deleted successfully!"
                                    else
                                      "Participant #{params[:id]} in Team #{params[:team_id]} of Assignment #{params[:assignment_id]} has been deleted successfully!"
                                    end
      render json: { message: successful_deletion_message }, status: :ok
    else
      render json: participant.errors, status: :unprocessable_entity
    end
  rescue ActiveRecord::InvalidForeignKey
    render json: { error: 'This participant is on a team or has invitations, so cannot be removed.' },
           status: :unprocessable_entity
  end

  # Returns all teammates grouped by course for the current user.
  # GET /participants/teammates
  def teammates
    render json: AssignmentParticipant.all_teammates(current_user), status: :ok
  end

  # Returns the timeline of due dates and submitted review activity for a participant.
  # GET /participants/:id/timeline
  def timeline
    participant = AssignmentParticipant.find_by(id: params[:id])
    if participant.nil?
      render json: { error: 'Participant not found' }, status: :not_found
    elsif participant.user_id != current_user.id
      render json: { error: 'Unauthorized' }, status: :forbidden
    else
      render json: participant.timeline_events, status: :ok
    end
  end

  # Permitted parameters for creating a Participant object
  def participant_params
    params.require(:participant).permit(:user_id, :assignment_id, :authorization, :can_submit,
                                        :can_review, :can_take_quiz, :can_mentor, :handle,
                                        :team_id, :join_team_request_id, :permission_granted,
                                        :topic, :current_stage, :stage_deadline)
  end

  private

  # Filters participants based on the provided user
  # Returns participants ordered by their IDs
  def filter_user_participants(user)
    participants = Participant.where(user_id: user.id) if user
    participants.order(:id)
  end

  # Filters participants based on the provided assignment
  # Returns participants ordered by their IDs
  def filter_assignment_participants(assignment)
    participants = Participant.where(parent_id: assignment.id, type: 'AssignmentParticipant') if assignment
    participants.order(:id)
  end

  # Copies whoever is missing on the other side, keeping their authorization and permissions.
  # The block returns the source participants and a lambda that creates the copy for a user.
  def copy_participants
    assignment = find_assignment
    return unless assignment

    unless assignment.course
      return render json: { error: 'This assignment is not part of a course.' }, status: :unprocessable_entity
    end

    source, add = yield(assignment)
    target = action_name == 'copy_from_course' ? assignment.participants : assignment.course.participants
    missing = source.where.not(user_id: target.map(&:user_id)).includes(:user).to_a

    Participant.transaction do
      missing.each do |from|
        add.call(from.user).update!(from.slice(:authorization, :can_submit, :can_review, :can_take_quiz, :can_mentor))
      end
    end
    render json: { message: "#{missing.size} participant(s) copied." }, status: :ok
  end

  # Whether the current user may act on the participant in the request: the participant themselves
  # (show and timeline only) or the staff of its course or assignment. A missing record passes so
  # the action can answer 404.
  def participant_allowed?
    participant = Participant.find_by(id: params[:id])
    return true unless participant # let the action render 404
    return true if %w[show timeline].include?(action_name) && participant.user_id == current_user.id

    staff_of?(participant.is_a?(CourseParticipant) ? participant.course : participant.assignment)
  end

  # True if the current user manages the given assignment or course, or TAs its course.
  # nil passes so that the action can render its own 404
  def staff_of?(record)
    return true unless record

    course = record.is_a?(Course) ? record : record.course
    current_user_can_manage?(record) || current_user_TAs_course?(course)
  end

  # Finds a user based on the user_id parameter
  # Returns the user if found
  def find_user
    user_id = params[:user_id]
    user = User.find_by(id: user_id)
    render json: { error: 'User not found' }, status: :not_found unless user
    user
  end

  # Finds an assignment based on the assignment_id parameter
  # Returns the assignment if found
  def find_assignment
    assignment_id = params[:assignment_id]
    assignment = Assignment.find_by(id: assignment_id)
    render json: { error: 'Assignment not found' }, status: :not_found unless assignment
    assignment
  end

  # Finds a course from the course_id parameter; renders 404 and returns nil when missing.
  def find_course
    course = Course.find_by(id: params[:course_id])
    render json: { error: 'Course not found' }, status: :not_found unless course
    course
  end

  # Finds a participant based on the id parameter
  # Returns the participant if found
  def find_participant
    participant_id = params[:id]
    participant = Participant.find_by(id: participant_id)
    render json: { error: 'Participant not found' }, status: :not_found unless participant
    participant
  end

  # Validates that the authorization parameter is present and is one of the following valid authorizations: reader, reviewer, submitter, mentor
  # Returns the authorization if valid
  def validate_authorization
    valid_authorizations = %w[participant reader reviewer submitter mentor]
    authorization = params[:authorization]
    authorization = authorization.downcase if authorization.present?

    unless authorization
      render json: { error: 'authorization is required' }, status: :unprocessable_entity
      return
    end

    unless valid_authorizations.include?(authorization)
      render json: { error: 'authorization not valid. Valid authorizations are: Participant, Reader, Reviewer, Submitter, Mentor' },
             status: :unprocessable_entity
      return
    end

    authorization
  end
end
# frozen_string_literal: true

class Assignment < ApplicationRecord
  include AssignmentImportExport
  include MetricHelper
  has_many :participants, class_name: 'AssignmentParticipant', foreign_key: 'parent_id', dependent: :destroy
  has_many :users, through: :participants, inverse_of: :assignment
  has_many :teams, class_name: 'AssignmentTeam', foreign_key: 'parent_id', dependent: :destroy, inverse_of: :assignment
  has_many :invitations, class_name: 'Invitation', foreign_key: 'assignment_id', dependent: :destroy # , inverse_of: :assignment
  has_many :assignment_questionnaires, dependent: :destroy
  accepts_nested_attributes_for :assignment_questionnaires, allow_destroy: true
  has_many :questionnaires, through: :assignment_questionnaires
  has_many :response_maps, foreign_key: 'reviewed_object_id', dependent: :destroy, inverse_of: :assignment
  has_many :review_mappings, class_name: 'ReviewResponseMap', foreign_key: 'reviewed_object_id', dependent: :destroy,
                             inverse_of: :assignment
  has_many :project_topics, class_name: 'ProjectTopic', foreign_key: 'assignment_id', dependent: :destroy
  has_many :due_dates, as: :parent, class_name: 'DueDate', dependent: :destroy
  accepts_nested_attributes_for :due_dates, allow_destroy: true
  has_many :assignments_duties, dependent: :destroy
  has_many :duties, through: :assignments_duties
  belongs_to :course, optional: true
  belongs_to :instructor, class_name: 'User', inverse_of: :assignments
  accepts_nested_attributes_for :assignment_questionnaires, allow_destroy: true

  validates :name, presence: true

  # Virtual attributes not backed by a DB column
  attr_accessor :title, :description

  # Map frontend field names to the actual DB column names
  alias_attribute :review_strategy, :review_assignment_strategy
  alias_attribute :maximum_number_of_reviews_per_submission, :max_reviews_per_submission
  alias_attribute :show_teammate_review, :show_teammate_reviews
  alias_attribute :is_review_anonymous, :is_anonymous
  alias_attribute :allow_self_reviews, :is_selfreview_enabled
  alias_attribute :set_allowed_number_of_reviews_per_reviewer, :num_reviews_allowed
  alias_attribute :set_required_number_of_reviews_per_reviewer, :num_reviews_required
  alias_attribute :reviews_visible_to_other_reviewers, :reviews_visible_to_all
  alias_attribute :review_rubric_varies_by_round,            :vary_by_round
  alias_attribute :number_of_review_rounds,                  :rounds_of_reviews
  alias_attribute :is_pair_programming,                      :enable_pair_programming
  alias_attribute :allow_participants_to_create_bookmarks,   :use_bookmark
  alias_attribute :allow_tag_prompts,                        :is_answer_tagging_allowed
  alias_attribute :available_to_students,                    :availability_flag
  # Feature flags added in reimplementation migration.
  # Explicit methods instead of alias_attribute so the app loads even before the migration runs
  # (Rails 7.1 alias_attribute validates column existence at class-load time).
  def review_rubric_varies_by_topic
    read_attribute(:vary_by_topic)
  end

  def review_rubric_varies_by_topic=(val)
    write_attribute(:vary_by_topic, val)
  end

  def review_rubric_varies_by_role
    read_attribute(:vary_by_role)
  end

  def review_rubric_varies_by_role=(val)
    write_attribute(:vary_by_role, val)
  end

  def auto_assign_mentors
    read_attribute(:auto_assign_mentor)
  end

  def auto_assign_mentors=(val)
    write_attribute(:auto_assign_mentor, val)
  end

  def is_role_based
    read_attribute(:team_members_have_duties)
  end

  def is_role_based=(val)
    write_attribute(:team_members_have_duties, val)
  end

  def enable_bidding_for_reviews
    read_attribute(:bidding_for_reviews_enabled)
  end

  def enable_bidding_for_reviews=(val)
    write_attribute(:bidding_for_reviews_enabled, val)
  end

  def is_review_done_by_teams
    read_attribute(:reviewing_is_done_by_teams)
  end

  def is_review_done_by_teams=(val)
    write_attribute(:reviewing_is_done_by_teams, val)
  end
  # Frontend field names that map to differently-named existing DB columns
  alias_attribute :allow_topic_suggestion_from_students,     :allow_suggestions
  alias_attribute :allow_reviewer_to_choose_topic_to_review, :can_choose_topic_to_review
  alias_attribute :staggered_deadline_assignment,            :staggered_deadline

  # Purely virtual flags — no DB column, not persisted
  attr_writer :show_template_review, :has_max_review_limit,
              :calibration_for_training, :apply_late_policy

  def review_questionnaire_id
    Questionnaire.find_by_assignment_id id
  end

  def teams?
    @teams ||= teams.any?
  end

  def num_review_rounds
    review_rounds = due_dates.where(deadline_type_id: DueDate::REVIEW_DEADLINE_TYPE_ID).count
    review_rounds.positive? ? review_rounds : (rounds_of_reviews || 0)
  end

  # Initializes the directory path for
  def path
    if course_id.nil? && instructor_id.nil?
      raise 'The path cannot be created. The assignment must be associated with either a course or an instructor.'
    end

    path_text = if !course_id.nil? && course_id.positive?
                  "#{Rails.root}/pg_data/#{FileHelper.clean_path(instructor.username)}/#{FileHelper.clean_path(course.directory_path)}/"
                else
                  "#{Rails.root}/pg_data/#{FileHelper.clean_path(instructor.username)}/"
                end
    path_text + FileHelper.clean_path(directory_path)
  end

  # Add a participant to the assignment based on the provided user_id.
  # This method first finds the User with the given user_id. If the user does not exist, it raises an error.
  # It then checks if the user is already a participant in the assignment. If so, it raises an error.
  # If the user is not a participant, a new AssignmentParticipant is created and associated with the assignment.
  # The participant's handle is set, and the newly created participant is returned.
  # Raises an error if the user does not exist or if the user is already a participant.
  # Returns the newly created AssignmentParticipant.
  def add_participant(user_or_id)
    user = user_or_id.is_a?(User) ? user_or_id : User.find_by(id: user_or_id)
    raise 'The user account does not exist' if user.nil?

    participant, created = AssignmentParticipant.enroll(parent_id: id, user: user)
    raise "The user #{user.username} is already a participant." unless created

    participant
  end

  # The instructor of an assignment in a course is the course's instructor; otherwise
  # the +fallback+ user (normally the one creating it).
  def assign_instructor_from_course(fallback:)
    self.instructor_id = course&.instructor_id || fallback.id
  end

  # Saves the assignment and, when +copy_roster+ is true, enrolls everyone in its course
  # as an AssignmentParticipant. One transaction: a failed enrollment leaves nothing behind.
  # Returns false (with errors set) when the assignment itself is invalid.
  def save_with_course_roster(copy_roster: false)
    transaction do
      next false unless save

      enroll_course_participants if copy_roster
      true
    end
  end

  # Enrolls the assignment's course participants (existing enrollments are left alone).
  def enroll_course_participants
    return if course_id.blank?

    CourseParticipant.where(parent_id: course_id).includes(:user).find_each do |course_participant|
      AssignmentParticipant.enroll(parent_id: id, user: course_participant.user) if course_participant.user
    end
  end

  # Remove a participant from the assignment based on the provided user_id.
  # This method finds the AssignmentParticipant with the given assignment_id and user_id,
  # and then deletes the corresponding record from the database.
  # No return value; the participant is removed from the assignment.
  def remove_participant(user_id)
    # Find the AssignmentParticipant associated with this assignment and user
    assignment_participant = AssignmentParticipant.where(parent_id: id, user_id: user_id).first
    # Delete the AssignmentParticipant record
    return unless assignment_participant

    assignment_participant.destroy
  end

  # Remove the assignment from the associated course.
  # This method sets the course_id of the assignment to nil, effectively removing its course association.
  # Returns the modified assignment object with course_id set to nil.
  def remove_assignment_from_course
    # Set the course_id of the assignment to nil
    self.course_id = nil
    # Return the modified assignment
    self
  end

  # Assign a course to the assignment based on the provided course_id.
  # If the assignment already belongs to the specified course, an error is raised.
  # Returns the modified assignment object with the updated course assignment.
  def assign_course(course_id)
    # Find the assignment by its ID
    assignment = Assignment.where(id: id).first
    # Check if the assignment already belongs to the provided course_id
    if assignment.course_id == course_id
      # Raises error if the assignment already belongs to the provided course_id
      raise 'The assignment already belongs to this course id.'
    end

    # Update the assignment's course assignment
    assignment.course_id = course_id
    # Return the modified assignment
    assignment
  end

  # Create a copy of the assignment, including its name, instructor, and course assignment.
  # The new assignment is named "Copy of [original assignment name]".
  # Returns the newly created assignment object, which is a copy of the original assignment.
  def copy
    copied_assignment = Assignment.new(
      name: "Copy of #{name}",
      course_id: course_id
    )

    # Assign the correct instructor to the copied assignment
    copied_assignment.instructor = instructor

    # Save the copied assignment to the database
    copied_assignment.save

    copied_assignment
  end

  def is_calibrated?
    is_calibrated
  end

  def pair_programming_enabled?
    enable_pair_programming
  end

  def has_badge?
    has_badge
  end

  def staggered_and_no_topic?(topic_id)
    staggered_deadline? && topic_id.nil?
  end

  # This method return the value of the has_topics field for the given assignment object.
  # has_topics is of boolean type and is set true if there is any topic associated with the assignment.
  def topics?
    @topics ||= project_topics.any?
  end

  # This method return if the given assignment is a team assignment.
  # Checks if the value of max_team_size for the given assignment object is greater than 1
  def team_assignment?
    !max_team_size.nil? && max_team_size > 1
  end

  # Auxiliary method for checking the validity of the field reviews_allowed for the given assignment object
  # Checks if review_allowed is not null and not negative.
  def valid_reviews_allowed?(reviews_allowed)
    reviews_allowed && reviews_allowed != -1
  end

  # method for checking if reviews_required are smaller than reviews_allowed for the given assignment object.
  def num_reviews_greater?(reviews_required, reviews_allowed)
    valid_reviews_allowed?(reviews_allowed) and reviews_required > reviews_allowed
  end

  # This method checks if for the given review type, required reviews and allowed reviews have valid order of values
  # Receives a parameter review_type and return an object with boolean value of 'success' and corresponding message
  # If the parameter is of a invalid type, the corresponding error message is received.
  def valid_num_review(review_type)
    if review_type == 'review'
      # checks for reviews
      if num_reviews_greater?(num_reviews_required, num_reviews_allowed)
        { success: false, message: 'Number of reviews required cannot be greater than number of reviews allowed' }
      else
        { success: true }
      end

      # checks for meta-reviews
    elsif review_type == 'metareview'
      if num_reviews_greater?(num_metareviews_required, num_metareviews_allowed)
        { success: false,
          message: 'Number of metareviews required cannot be greater than number of metareviews allowed' }
      else
        { success: true }
      end

    # for invalid review_type
    else
      { success: false, message: 'Please enter a valid review type.' }
    end
  end

  # This method check if for the given assignment,different type of rubrics are used in different round.
  # Checks if for the given assignment any questionnaire is present with used_in_round field not nil.
  # Returns a boolean value whether such questionnaire is present.
  def varying_rubrics_by_round?
    return false unless vary_by_round

    rubric_with_round = AssignmentQuestionnaire.where(assignment_id: id).where.not(used_in_round: nil).first
    # Check if any rubric has a specified round
    rubric_with_round.present?
  end

  def review_rounds(questionnaireType)
    review_rounds = []
    if varying_rubrics_by_round?
      all_questionnaires = AssignmentQuestionnaire.where(assignment_id: id).where.not(used_in_round: nil).all
      all_questionnaires.each do |q|
        review_rounds << q.used_in_round if q.questionnaire.questionnaire_type == "#{questionnaireType}Questionnaire"
      end
    end
    review_rounds
  end
end

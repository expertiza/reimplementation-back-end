# frozen_string_literal: true

class Course < ApplicationRecord
  include CourseExport

  belongs_to :instructor, class_name: 'User', foreign_key: 'instructor_id'
  belongs_to :institution, foreign_key: 'institution_id'
  has_many :assignments, dependent: :destroy
  validates :name, presence: true
  validates :directory_path, presence: true
  has_many :participants, class_name: 'CourseParticipant', foreign_key: 'parent_id', dependent: :destroy, inverse_of: :course
  has_many :users, through: :course_participants, inverse_of: :course
  has_many :ta_mappings, dependent: :destroy
  has_many :tas, through: :ta_mappings, source: :ta
  has_many :teams, class_name: 'CourseTeam', foreign_key: 'parent_id', dependent: :destroy, inverse_of: :course

  # Returns the submission directory for the course
  def path
    raise 'Path can not be created as the course must be associated with an instructor.' if instructor_id.nil?
    Rails.root + '/' + Institution.find(institution_id).name.gsub(" ", "") + '/' + User.find(instructor_id).name.gsub(" ", "") + '/' + directory_path + '/'
  end

  # Enroll a user (or user id) in the course as a CourseParticipant.
  # Raises if the user does not exist or is already enrolled.
  def add_participant(user_or_id)
    user = user_or_id.is_a?(User) ? user_or_id : User.find_by(id: user_or_id)
    raise 'The user account does not exist' if user.nil?

    participant, created = CourseParticipant.find_or_add_participant(parent_id: id, user: user)
    raise "The user #{user.username} is already a participant." unless created

    participant
  end

  # Add a Teaching Assistant to the course
  def add_ta(user)
    if user.nil?
      return { success: false, message: "The user with id #{user.id} does not exist" }
    elsif TaMapping.exists?(user_id: user.id, course_id: id)
      return { success: false, message: "The user with id #{user.id} is already a TA for this course." }
    else
      ta_mapping = TaMapping.create(user_id: user.id, course_id: id)
      ta_role = Role.find_by(name: 'Teaching Assistant')
      user.update(role: ta_role) if ta_role
      if ta_mapping.save
        return { success: true, data: ta_mapping.slice(:course_id, :user_id) }
      else
        return { success: false, message: ta_mapping.errors }
      end
    end
  end

  # Removes Teaching Assistant from the course
  def remove_ta(user_id)
    # ta_mappings only contains this course's TA mappings (has_many :ta_mappings above),
    ta_mapping = ta_mappings.find_by(user_id: user_id)
    return { success: false, message: "No TA mapping found for the specified course and TA" } if ta_mapping.nil?
    ta = User.find(ta_mapping.user_id)
    ta_count = TaMapping.where(user_id: user_id).size - 1
    if ta_count.zero?
      ta.update(role_id: Role::STUDENT)
    end
    ta_mapping.destroy
    { success: true, ta_name: ta.username }
  end

  # Assignments that have at least one participant.
  # Used by course report endpoints to exclude empty assignments.
  def active_assignments
    assignments
      .joins("INNER JOIN participants ON participants.parent_id = assignments.id AND participants.type = 'AssignmentParticipant'")
      .distinct
      .to_a
  end

  # All students who participated in at least one of the given assignments,
  # ordered by name. Used to build the rows of the course report table.
  def unique_users(assignment_ids)
    User
      .joins("INNER JOIN participants ON participants.user_id = users.id")
      .where("participants.type = 'AssignmentParticipant' AND participants.parent_id IN (?)", assignment_ids)
      .distinct
      .order(:name)
  end

  # Creates a copy of the course
  def copy_course
    new_course = dup
    new_course.directory_path += '_copy'
    new_course.name += '_copy'
    new_course.save
  end
end

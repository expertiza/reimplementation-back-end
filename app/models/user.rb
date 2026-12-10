# frozen_string_literal: true

class User < ApplicationRecord
  include UserImportExport
  has_secure_password
  after_initialize :set_defaults

  # username must be lowercase and unique
  validates :username, presence: true, uniqueness: true, allow_blank: false
                   # format: { with: /\A[a-z]+\z/, message: 'must be in lowercase' }
  validates :email, presence: true, format: { with: URI::MailTo::EMAIL_REGEXP }
  validates :password, length: { minimum: 6 }, presence: true, allow_nil: true
  validates :name, presence: true, length: { maximum: 50 }

  belongs_to :role
  belongs_to :institution, optional: true
  belongs_to :parent, class_name: 'User', optional: true
  has_many :users, foreign_key: 'parent_id', dependent: :nullify
  has_many :invitations
  has_many :assignments
  has_many :teams_users, dependent: :destroy
  has_many :teams, through: :teams_users
  has_many :participants

  scope :students, -> { where role_id: Role::STUDENT }
  scope :tas, -> { where role_id: Role::TEACHING_ASSISTANT }
  scope :instructors, -> { where role_id: Role::INSTRUCTOR }
  scope :administrators, -> { where role_id: Role::ADMINISTRATOR }
  scope :superadministrators, -> { where role_id: Role::SUPER_ADMINISTRATOR }

  delegate :student?, to: :role
  delegate :ta?, to: :role
  delegate :instructor?, to: :role
  delegate :administrator?, to: :role
  delegate :super_administrator?, to: :role

  def self.instantiate(record)
    case record.role_id
    when Role::TEACHING_ASSISTANT
      record.becomes(Ta)
    when Role::INSTRUCTOR
      record.becomes(Instructor)
    when Role::ADMINISTRATOR
      record.becomes(Administrator)
    when Role::SUPER_ADMINISTRATOR
      record.becomes(SuperAdministrator)
    else
      super
    end
  end

  # Welcome email to be sent to the user after they sign up
  def welcome_email; end

  # Return a user object if the user is found in the database, the input can be either email or username
  def self.login_user(login)
    user = User.find_by(email: login)
    if user.nil?
      short_name = login.split('@').first
      user_list = User.where(username: short_name)
      user = user_list.first if user_list.one?
    end
    user
  end

  # Reset the password for the user
  def reset_password
    random_password = SecureRandom.alphanumeric(10)
    user.password_digest = BCrypt::Password.create(random_password)
    user.save
  end

  # Get instructor_id of the user, if the user is TA,
  # return the id of the instructor else return the id of the user for superior roles
  def instructor_id
    case role
    when Role::INSTRUCTOR, Role::ADMINISTRATOR, Role::SUPER_ADMINISTRATOR
      id
    when Role::TEACHING_ASSISTANT
      my_instructor
    else
      raise NotImplementedError, "Unknown role: #{role.name}"
    end
  end

  def can_impersonate?(user)
    return true if role.super_admin?
    return true if teaching_assistant_for?(user)
    return true if recursively_parent_of(user)

    false
  end

  def recursively_parent_of(user)
    p = user.parent
    return false if p.nil?
    return true if p == self
    return false if p.role.super_admin?

    recursively_parent_of(p)
  end

  def teaching_assistant_for?(student)
    return false unless teaching_assistant?
    return false unless student.role.name == 'Student'

    # We have to use the Ta object instead of User object
    # because single table inheritance is not currently functioning
    ta = Ta.find(id)
    return true if ta.courses_assisted_with.any? do |c|
      c.assignments.map(&:participants).flatten.map(&:user_id).include? student.id
    end
  end

  def teaching_assistant?
    true if role.ta?
  end

  # --- What the user may manage, by role hierarchy (used by controllers and CSV import/export) ---
  #   Administrator and above - the resource's owning instructor is the user or a descendant
  #   Instructor              - the user owns the resource
  #   Teaching Assistant      - the user is mapped to the resource's course

  # True when the user's role is +role_name+ or a more powerful one.
  def at_least?(role_name)
    role.present? && role.all_privileges_of?(Role.find_by(name: role_name))
  end

  def super_admin? = at_least?('Super Administrator')

  # May the user create, read, update or delete +resource+ (an Assignment or a Course)?
  def can_manage?(resource)
    return false unless resource
    return manages_as_admin?(resource) if at_least?('Administrator')

    manages_as_instructor_or_ta?(resource)
  end

  # Like +can_manage?+, but a super administrator may always transfer data.
  def can_transfer?(resource)
    super_admin? || can_manage?(resource)
  end

  def self.from_params(params)
    user = params[:user_id] ? User.find(params[:user_id]) : User.find_by(username: params[:user][:username])
    raise "User #{params[:user_id] || params[:user][:username]} not found" if user.nil?

    user
  end

  # This will override the default as_json method in the ApplicationRecord class and specify
  # that only the id, username, name, and email attributes should be included when a User object is serialized.
  def as_json(options = {})
    super(options.merge({
                          only: %i[id username name email email_on_review email_on_submission
                                   email_on_review_of_review],
                          include:
                          {
                            role: { only: %i[id name] },
                            parent: { only: %i[id username] },
                            institution: { only: %i[id name] }
                          }
                        })).tap do |hash|
      hash['parent'] ||= { id: nil, username: nil }
      hash['institution'] ||= { id: nil, name: nil }
    end
  end

  def set_defaults
    self.is_new_user = true
    self.copy_of_emails ||= false
    self.email_on_review ||= false
    self.email_on_submission ||= false
    self.email_on_review_of_review ||= false
    self.etc_icons_on_homepage ||= true
  end

  def generate_jwt
    JWT.encode({ id: id, exp: 60.days.from_now.to_i }, Rails.application.credentials.secret_key_base)
  end

  def self_and_descendant_ids
    User.where(parent_id: id).pluck(:id) + [id]
  end

  # Account exports include all generations under the caller. Track visited IDs so
  # legacy cycles in the parent relationship terminate.
  def account_hierarchy_ids
    visited = Set[id]
    parents = [id]
    until parents.empty?
      parents = User.where(parent_id: parents).pluck(:id).reject { |child| visited.include?(child) }
      visited.merge(parents)
    end
    visited.to_a
  end

  private

  def manages_as_admin?(resource)
    owner = owner_of(resource)
    # "descendant": the instructor was created by this admin, or by someone the admin created
    owner.present? && (owner.id == id || recursively_parent_of(owner))
  end

  def manages_as_instructor_or_ta?(resource)
    case role&.name
    when 'Instructor' then owner_of(resource)&.id == id
    when 'Teaching Assistant' then mapped_to_course_of?(resource)
    else false
    end
  end

  def mapped_to_course_of?(resource)
    course = resource.is_a?(Course) ? resource : resource.course
    course.present? && TaMapping.exists?(user_id: id, course_id: course.id)
  end

  # The instructor who owns the resource; an assignment in a course belongs to the course's instructor.
  def owner_of(resource)
    case resource
    when Assignment then resource.course ? Course.find_by(id: resource.course.id).instructor : resource.instructor
    when Course then resource.instructor
    end
  end
end

# frozen_string_literal: true

# Who may manage an assignment or a course, based on the role hierarchy. It works on a plain
# user, so both controllers (through the Authorization concern) and models can ask it.
#   Administrator and above - the resource's owning instructor is the user or a descendant
#   Instructor              - the user owns the resource
#   Teaching Assistant      - the user is mapped to the resource's course
class AccessPolicy
  def initialize(user)
    @user = user
  end

  # True when the user's role is +role_name+ or a more powerful one.
  def at_least?(role_name)
    user&.role.present? && user.role.all_privileges_of?(Role.find_by(name: role_name))
  end

  def super_admin? = at_least?('Super Administrator')

  def teaching_assistant? = user&.role&.name == 'Teaching Assistant'

  # May the user create, read, update or delete +resource+ (an Assignment or a Course)?
  def can_manage?(resource)
    return false unless user && resource
    return manages_as_admin?(resource) if at_least?('Administrator')

    manages_as_instructor_or_ta?(resource)
  end

  # Like +can_manage?+, but a super administrator may always transfer data.
  def can_transfer?(resource)
    super_admin? || can_manage?(resource)
  end

  private

  attr_reader :user

  def manages_as_admin?(resource)
    owner = owner_of(resource)
    # "descendant": the instructor was created by this admin, or by someone the admin created
    owner.present? && (owner.id == user.id || user.recursively_parent_of(owner))
  end

  def manages_as_instructor_or_ta?(resource)
    case user.role&.name
    when 'Instructor' then owner_of(resource)&.id == user.id
    when 'Teaching Assistant' then mapped_to_course_of?(resource)
    else false
    end
  end

  def mapped_to_course_of?(resource)
    course = resource.is_a?(Course) ? resource : resource.course
    course.present? && TaMapping.exists?(user_id: user.id, course_id: course.id)
  end

  # The instructor who owns the resource; an assignment in a course belongs to the course's instructor.
  def owner_of(resource)
    case resource
    when Assignment then resource.course ? Course.find_by(id: resource.course.id).instructor : resource.instructor
    when Course then resource.instructor
    end
  end
end

# frozen_string_literal: true

# Who a user may manage, based on the role hierarchy. Included by User, so controllers and
# models simply ask the user: user.can_manage?(assignment).
#   Administrator and above - the resource's owning instructor is the user or a descendant
#   Instructor              - the user owns the resource
#   Teaching Assistant      - the user is mapped to the resource's course
module UserAccess
  extend ActiveSupport::Concern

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

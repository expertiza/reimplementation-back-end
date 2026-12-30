# frozen_string_literal: true

# Who may see a peer review and the files attached to it. Shared by ResponsesController (listing and
# changing those files) and DownloadsController (downloading them).
module ReviewAccess
  extend ActiveSupport::Concern

  private

  # True if the current user is this review's reviewer (or on the reviewing team), teaching staff of
  # its assignment, or an admin above its instructor; false for everyone else, including the authors.
  def reviewer_or_staff?(map)
    assignment = map.reviewer_assignment
    response_owner?(map) ||
      (assignment && (current_user_teaching_staff_of_assignment?(assignment.id) ||
                      parent_admin_for_assignment?(assignment)))
  end

  def response_owner?(map)
    user_logged_in? && reviewer_owned_by_current_user?(map.reviewer)
  end

  def reviewer_owned_by_current_user?(reviewer)
    # Response maps point to Participant records, but authorization is based on
    # the logged-in User. Compare through `reviewer.user_id` rather than the
    # participant's own id so the actual reviewer can edit/submit their draft.
    return reviewer.participants.exists?(user_id: current_user.id) if reviewer.is_a?(AssignmentTeam)

    reviewer&.user_id == current_user.id
  end

  # TODO: move this to a generic parent-admin helper if we find more use cases
  def parent_admin_for_assignment?(assignment)
    instructor = assignment && find_assignment_instructor(assignment)
    user_logged_in? && current_user_is_a?('Administrator') && instructor && current_user_ancestor_of?(instructor)
  end

  # Authors may read a review's attachments once that review has been submitted.
  def author_of_reviewed_work?(map)
    team = map.reviewee
    user_logged_in? && team.is_a?(AssignmentTeam) && team.users.include?(current_user) &&
      Response.exists?(map_id: map.id, is_submitted: true)
  end

  # Whether the current user may see this attached file. Returns a Boolean.
  # If you are saving a file along with your review, and you haven't submitted the review, the author
  # should not be able to see the file. So visible_file? will be false in that case.
  # The reviewer and staff always get true; anyone else only for files no newer than the latest
  # submitted version, and false when nothing has been submitted.
  def visible_file?(path, map)
    return true if reviewer_or_staff?(map)

    @published_at ||= Response.where(map_id: map.id, is_submitted: true).maximum(:updated_at)
    @published_at.present? && File.mtime(path) <= @published_at
  end
end

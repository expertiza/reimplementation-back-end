# frozen_string_literal: true

# The one endpoint that sends an uploaded file. `source` says which files are meant, and each source
# has its own rule for who may download them:
#   submission          id (participant)  the team's own work: its members, or staff of the assignment
#   reviewed_submission map_id            the work under review: that review's reviewer
#   attachment          map_id            files attached to a review: reviewer, staff, or the authors
# The folder is always worked out here from the participant or review, never taken as a full path.
class DownloadsController < ApplicationController
  include SubmittedContentHelper
  include ReviewAccess

  def action_allowed?
    case params[:source]
    when 'submission' then own_submission_allowed?
    when 'reviewed_submission' then review_map.present? && response_owner?(review_map)
    when 'attachment'
      review_map.present? && (reviewer_or_staff?(review_map) || author_of_reviewed_work?(review_map))
    else false
    end
  end

  # GET /download?source=:source&download=:file_name[&current_folder[name]=:folder]
  def show
    file_name = params[:download]
    return render json: { error: 'File name is required.' }, status: :bad_request if file_name.blank?

    path = params[:source] == 'attachment' ? attachment_path(file_name) : submission_path(file_name)
    return render json: { error: "File '#{file_name}' does not exist." }, status: :not_found unless path

    # Submitted work opens in the browser; review attachments are saved
    send_file(path, disposition: params[:source] == 'attachment' ? 'attachment' : 'inline')
  end

  private

  def participant
    @participant ||= AssignmentParticipant.find_by(id: params[:id])
  end

  def review_map
    @review_map ||= ReviewResponseMap.find_by(id: params[:map_id])
  end

  def own_submission_allowed?
    return false unless participant

    participant.user_id == current_user.id ||
      participant.team&.users&.include?(current_user) ||
      current_user_teaching_staff_of_assignment?(participant.parent_id) ||
      parent_admin_for_assignment?(participant.assignment)
  end

  # The path of the named file in the submitting team's folder, or nil if there is no such file.
  # A file name or folder that points outside the team's folder (for example "../x") counts as no
  # such file; team_file_path (SubmittedContentHelper) makes that check.
  def submission_path(file_name)
    team = params[:source] == 'submission' ? participant&.team : review_map&.reviewee
    return unless team.is_a?(AssignmentTeam)

    team_file_path(team, clean_folder(params.dig(:current_folder, :name) || '/'), file_name)
  end

  # Returns the path of the attached file named file_name, or nil. The result is nil when either
  # (1) this review has no file with that name, or
  # (2) the current user is on the reviewee team (the team being reviewed) and is not allowed to see the
  # file yet. This happens when the reviewer, working on a new draft of the review, saves a file that has
  # not been submitted. A file with the same name replaces the earlier one, so the reviewee team cannot
  # download it again until the reviewer submits the new version.
  # Any folders in file_name are ignored ("../x.txt" is read as "x.txt"), so a request can only reach
  # files attached to this review.
  def attachment_path(file_name)
    team = review_map&.reviewee
    return unless team.is_a?(AssignmentTeam)

    team.set_team_directory_num
    path = File.join("#{team.path}_review/#{review_map.id}", File.basename(file_name.to_s))
    path if File.file?(path) && visible_file?(path, review_map)
  end
end

# frozen_string_literal: true

module ParticipantsHelper
  # ===========================================================
  # A participant can be one of the following authorizations:
  # Reader
  # Reviewer
  # Submitter
  # Mentor
  # ===========================================================
  # Grant a participant permissions to submit, review,
  # take quizzes, and mentor based on their authorization
  def retrieve_participant_permissions(authorization)
    default_permissions = {
      can_submit: true,
      can_review: true,
      can_take_quiz: true,
      can_mentor: false
    }

    permissions_map = {
      'participant' => {},
      'reader' => { can_submit: false },
      'reviewer' => { can_submit: false, can_take_quiz: false },
      'submitter' => { can_review: false, can_take_quiz: false },
      'mentor' => { can_mentor: true }
    }

    default_permissions.merge(permissions_map[authorization])
  end

  # Sets a participant's authorization and the permissions that come with it (not saved).
  # Shared here so any controller that changes authorizations does it the same way.
  def apply_authorization(participant, authorization)
    participant.assign_attributes(
      retrieve_participant_permissions(authorization)
        .slice(:can_submit, :can_review, :can_take_quiz, :can_mentor)
        .merge(authorization: authorization)
    )
  end
end

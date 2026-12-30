# frozen_string_literal: true
class ReviewResponseMap < ResponseMap
  include ExpertizaConstants::ResponseMapTitles
  belongs_to :reviewee, class_name: 'Team', foreign_key: 'reviewee_id', inverse_of: false

  # When reviewing_is_done_by_teams, reviewer_id holds an AssignmentTeam id.
  def reviewer
    reviewing_is_done_by_teams? ? AssignmentTeam.find_by(id: reviewer_id) : super
  end

  # The latest submission time of each reviewed team, as { team_id => time }. The method that
  # populates the review list (StudentReviewController#preload_submission_times) fills this in for all
  # its reviews at once, so outdated? does not query the database once per review.
  # When latest_submission_times is not set, outdated? looks the submission time up itself.
  attr_accessor :latest_submission_times

  # Current round's questionnaire, then unscoped, then first.
  # Legacy rule (Response#create_or_get_response): review again in a new round, or after the
  # team resubmits. A response without a round counts as current so a draft is never dropped.
  def outdated?(response)
    return false if DueDate.current_stage_for(assignment) == 'Finished'
    return true if response.round && response.round < current_round

    response.is_submitted && submitted_since?(response.updated_at)
  end

  def new_response_round
    current_round.nonzero?
  end

  # An assignment also links teammate, feedback etc. rubrics, often with no round either.
  OTHER_RUBRIC_TYPES = /Teammate|Feedback|Quiz|Survey|Bookmark|Evaluation/

  # This round's rubric, else the all-rounds one, else the last round that has one.
  def current_questionnaire(round = nil)
    pick_rubric_link(review_rubric_links, round || current_round)&.questionnaire
  end

  scope :for_assignment, ->(assignment_id) { where(reviewed_object_id: assignment_id) }

  # Returns the assignment associated with this review map.
  def reviewer_assignment
    return assignment
  end

  # Backward-compatible alias used by older call sites.
  def response_assignment
    reviewer_assignment
  end

  def questionnaire_type
    'Review'
  end
    
  def get_title
    REVIEW_RESPONSE_MAP_TITLE
  end

  # Get the review response map
  def review_map_type
    'ReviewResponseMap'
  end

  # Records the instructor's (or TA's) grade and comment for this review.
  # Does nothing when the assignment uses team-based reviews, since ReviewGrade is
  # keyed on an individual participant_id and teams cannot receive it.
  def assign_grade(grade:, comment:)
    return if reviewing_is_done_by_teams?

    ReviewGrade.find_or_create_by!(participant_id: reviewer_id)
               .update!(grade_for_reviewer: grade, comment_for_reviewer: comment)
  end

  private

  def review_rubric_links
    assignment.assignment_questionnaires.includes(:questionnaire).order(:id)
              .reject { |aq| aq.questionnaire&.questionnaire_type.to_s.match?(OTHER_RUBRIC_TYPES) }
  end

  # True when the reviewed team has submitted again after `time`.
  def submitted_since?(time)
    if latest_submission_times
      latest = latest_submission_times[reviewee_id]
      return latest.present? && latest > time
    end

    SubmissionRecord.where(team_id: reviewee_id, assignment_id: reviewed_object_id)
                    .where('updated_at > ?', time).exists?
  end

  # Picks the AssignmentQuestionnaire link to use for a round from `links` (in id order):
  # the link for that round, else the one used in every round (used_in_round nil), else the link
  # of the latest round that has one. If several links share a round, the earliest wins.
  def pick_rubric_link(links, round)
    by_round = links.reverse.index_by(&:used_in_round) # reversed so the earliest link wins
    (round.positive? && by_round[round]) || by_round[nil] || by_round[by_round.keys.compact.max]
  end
end

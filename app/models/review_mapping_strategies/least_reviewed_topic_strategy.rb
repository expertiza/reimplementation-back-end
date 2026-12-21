require_relative 'base_strategy'

module ReviewMappingStrategies
  class LeastReviewedTopicStrategy < BaseStrategy
    # Assign reviewer to review a team in a topic-balanced way.
    # When topic is nil, picks the topic with the fewest reviews within review_topic_threshold
    # of the minimum (automatic). When topic is given, uses it directly (explicit student choice).
    # In both cases selects the team within that topic with the fewest reviews.
    # Returns nil if no eligible topic or team is available.
    def assign_one(reviewer, topic: nil)
      t_counts = team_review_counts
      topics = topic ? [topic] : eligible_topics(topic_review_counts)
      # A topic can have nothing for this reviewer (e.g. only their own team), so try the next one.
      topics.each do |candidate|
        team = eligible_teams_on_topic(reviewer, candidate, t_counts).min_by { |t| t_counts[t.id] || 0 }
        return team if team
      end
      nil
    end

    private

    # Returns the number of submitted reviews per topic for this assignment,
    # keyed by project_topic_id. Only counts mappings that have a submitted response.
    def topic_review_counts
      ReviewResponseMap
        .where(reviewed_object_id: @assignment.id)
        .joins(:responses).where(responses: { is_submitted: true })
        .joins('INNER JOIN signed_up_teams ON signed_up_teams.team_id = response_maps.reviewee_id')
        .group('signed_up_teams.project_topic_id')
        .count
    end

    # Returns the topics that have submitted work and are within review_topic_threshold of
    # the fewest reviews among them, least-reviewed first.
    def eligible_topics(counts)
      topics = submitted_topics
      return [] if topics.empty?

      limit = topics.map { |t| count_for(counts, t.id) }.min + topic_threshold
      topics.select { |t| count_for(counts, t.id) <= limit }.sort_by { |t| count_for(counts, t.id) }
    end

    def submitted_topics
      ProjectTopic.where(assignment_id: @assignment.id).includes(:teams).select { |t| t.teams.any?(&:has_submissions?) }
    end

    def topic_threshold
      @assignment.review_topic_threshold || 0
    end

    # Safe lookup into a review-count hash; returns 0 when the id has no reviews yet.
    def count_for(counts, id)
      counts[id] || 0
    end

    # Returns the number of submitted reviews per team for this assignment,
    # keyed by reviewee_id. Only counts mappings that have a submitted response.
    # Result is cached on first call so repeated use within one strategy instance
    # does not issue additional queries.
    def team_review_counts
      @team_review_counts ||= ReviewResponseMap
                              .where(reviewed_object_id: @assignment.id)
                              .joins(:responses).where(responses: { is_submitted: true })
                              .group(:reviewee_id)
                              .count
    end

    # Returns teams within `topic` that a reviewer can be assigned to.
    # Two-pass filter:
    # 1. Remove teams without submissions, self-review, duplicates, and teams at the hard cap
    # (max_reviews_per_submission).
    # 2. Of what remains, keep only teams within min_count + review_topic_threshold
    #    (the fairness window), where min_count is the fewest reviews any remaining team has.
    def eligible_teams_on_topic(reviewer, topic, team_counts)
      base = base_eligible_teams(reviewer, topic)
      apply_threshold_window(base, team_counts)
    end

    # Pass 1: exclude teams without submissions, the reviewer's own team, already-assigned teams,
    # and teams at the hard cap.
    def base_eligible_teams(reviewer, topic)
      rid = effective_reviewer_id(reviewer)
      topic.teams.reject do |team|
        !team.has_submissions? ||
          team.participants.include?(reviewer) ||
          ReviewResponseMap.exists?(reviewer_id: rid, reviewee_id: team.id,
                                    reviewed_object_id: @assignment.id) ||
          review_cap_reached?(team)
      end
    end

    # Pass 2: keep only teams whose submitted-review count is within the fairness window.
    # The window upper bound is global_min + review_topic_threshold, where global_min is
    # the minimum review count across ALL teams with submissions, not just the teams on
    # this particular topic. Using the assignment-wide minimum prevents a topic where every
    # team already has many reviews from continuing to generate new assignments just because
    # its local minimum is high; the window stays anchored to the least-reviewed team
    # anywhere in the assignment.
    def apply_threshold_window(teams, team_counts)
      global_min = @assignment.teams.select(&:has_submissions?).map { |t| count_for(team_counts, t.id) }.min || 0
      teams.reject { |team| count_for(team_counts, team.id) > global_min + topic_threshold }
    end

    # Returns true if the team has already received the maximum number of reviews
    # allowed per submission (max_reviews_per_submission on the assignment).
    def review_cap_reached?(team)
      max = @assignment.max_reviews_per_submission
      max && ReviewResponseMap.where(reviewee_id: team.id, reviewed_object_id: @assignment.id).count >= max
    end
  end
end

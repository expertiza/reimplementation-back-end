# frozen_string_literal: true

class AssignmentParticipant < Participant
  has_many :sent_invitations, class_name: 'Invitation', foreign_key: 'from_id'
  has_many :review_mappings, class_name: 'ReviewResponseMap', foreign_key: 'reviewee_id'
  has_many :response_maps, foreign_key: 'reviewee_id'
  has_many :sent_invitations, class_name: 'Invitation', foreign_key: 'from_id'
  belongs_to :duty, optional: true
  belongs_to :user
  validates :handle, presence: true

  # Delegation methods to avoid Law of Demeter violations
  delegate :username, to: :user, allow_nil: true
  delegate :id, to: :team, prefix: true, allow_nil: true
  delegate :id, to: :assignment, prefix: true, allow_nil: true
  delegate :path, to: :team, prefix: true, allow_nil: true

  # Fetches the team for specific participant
  def team
    AssignmentTeam.team(self)
  end

  def submission_team
    team
  end

  # Fetches Assignment Directory.
  def dir_path
    assignment.try :directory_path
  end

  # Gets the student directory path
  def path
    "#{assignment.path}/#{team.directory_num}"
  end
    
  def retract_sent_invitations
    sent_invitations.each(&:retract)
  end

  def set_handle
    desired = user.handle.to_s.strip # a blank handle would fail the presence validation
    self.handle = if desired.empty? || AssignmentParticipant.exists?(parent_id: assignment.id, handle: desired)
                    user.username
                  else
                    desired
                  end
    self.save
  end

  def retract_sent_invitations
    sent_invitations.each(&:retract)
  end

  def aggregate_teammate_review_grade(teammate_review_mappings)
    ResponseMap.compute_average_reviewer_score(teammate_review_mappings)
  end

  # Returns a hash of { course_name => [teammate_fullnames] } for all
  # assignment teams the user has been part of.
  def self.all_teammates(user)
    result = {}
    user.teams.each do |team|
      next unless team.is_a?(AssignmentTeam)
      assignment = Assignment.find_by(id: team.parent_id)
      next if assignment.nil? || assignment[:is_calibrated]

      course_name = assignment.course&.name || 'Unknown Course'
      teammates = team.users.where.not(id: user.id).map(&:name)
      next if teammates.empty?

      result[course_name] ||= []
      result[course_name] |= teammates
    end
    result.transform_values(&:sort).sort.to_h
  end

  # Builds a unified timeline of due dates and submitted review activity for this participant.
  # Due dates are labeled with round info; peer reviews and author feedback appear as timestamped entries.
  def timeline_events
    timeline = []

    DueDate.fetch_due_dates(assignment).each do |due_date|
      label = "#{due_date.deadline_name.to_s.humanize} deadline"
      timeline << {
        'id'    => nil,
        'name'  => due_date.round && due_date.round > 1 ? "#{label} (round #{due_date.round})" : label,
        'date'  => due_date.due_at.iso8601,
        'type'  => due_date.deadline_type_id,
        'round' => due_date.round
      }
    end

    begun_review_maps.find_each do |map|
      current_id = nil # looked up once, and only if the map has a draft
      # Every review the participant has begun, submitted or not (as in legacy)
      Response.where(map_id: map.id).order(updated_at: :desc).each do |response|
        timeline << {
          'id' => response.id,
          'map_id' => map.id,
          'name' => "Round #{response.round} peer review",
          # The draft still being written opens for editing; anything else opens read-only
          'editable' => !response.is_submitted && response.id == (current_id ||= map.current_response&.id || 0),
          'date'  => response.updated_at.iso8601,
          'type'  => ExpertizaConstants::DeadlineTypes::REVIEW,
          'round' => response.round
        }
      end
    end

    FeedbackResponseMap.where(reviewer_id: id).find_each do |map|
      response = Response.where(map_id: map.id, is_submitted: true).order(updated_at: :desc).first
      next if response.nil?

      timeline << {
        'id' => response.id,
        'map_id' => map.id,
        'name'  => 'Author feedback',
        'date'  => response.updated_at.iso8601,
        'type'  => nil,
        'round' => response.round
      }
    end

    timeline.sort_by { |item| item['date'] }
  end

  private

  # reviewer_id is a participant id, or a team id on team-reviewed maps; the two can collide.
  def begun_review_maps
    maps = ReviewResponseMap.where(reviewer_id: id, reviewing_is_done_by_teams: [false, nil])
    own_team = team
    own_team ? maps.or(ReviewResponseMap.where(reviewer_id: own_team.id, reviewing_is_done_by_teams: true)) : maps
  end
end

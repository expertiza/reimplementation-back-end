# frozen_string_literal: true

class DueDate < ApplicationRecord
  include Comparable
  # Any due date with deadline_type_id == DueDate::REVIEW_DEADLINE_TYPE_ID (constant = 2) is treated as a review deadline and counts as a review round
  REVIEW_DEADLINE_TYPE_ID = 2
  # Named constants for teammate review statuses
  ALLOWED = 3
  LATE_ALLOWED = 2
  NOT_ALLOWED = 1

  NAMED_TYPES = [
    ExpertizaConstants::DeadlineTypes::SIGNUP,
    ExpertizaConstants::DeadlineTypes::DROP_TOPIC,
    ExpertizaConstants::DeadlineTypes::TEAM_FORMATION
  ].freeze

  belongs_to :parent, polymorphic: true
  validate :due_at_is_valid_datetime
  validates :due_at, presence: true
  before_save :set_deadline_name

  attr_accessor :teammate_review_allowed, :submission_allowed, :review_allowed

  # Returns the current stage name for an assignment based on its next upcoming due date
  def self.current_stage_for(assignment)
    next_due = next_due_date(assignment)
    return 'Finished' unless next_due

    ExpertizaConstants::DeadlineTypes::NAMES[next_due.deadline_type_id] || 'Unknown'
  end

  def due_at_is_valid_datetime
    errors.add(:due_at, 'must be a valid datetime') unless due_at.is_a?(Time)
  end

  # Method to compare due dates
  def <=>(other)
    due_at <=> other.due_at
  end

  # Return the set of due dates sorted by due_at
  def self.sort_due_dates(due_dates)
    due_dates.sort_by(&:due_at)
  end

  # Fetches all due dates for the parent Assignment or Topic
  def self.fetch_due_dates(parent)
    return [] unless parent.respond_to?(:to_model) && parent.id

    due_dates = where(parent: parent)
    sort_due_dates(due_dates)
  end

  # Class method to check if any due date is in the future
  def self.any_future_due_dates?(due_dates)
    due_dates.any? { |due_date| due_date.due_at > Time.zone.now }
  end

  def set(deadline, assignment_id, max_round)
    self.deadline_type_id = deadline
    self.parent_id = assignment_id
    self.round = max_round
    save
  end

  # Fetches due dates from parent then selects the next upcoming due date
  def self.next_due_date(parent, reference_time: Time.current)
    due_dates = fetch_due_dates(parent)
    due_dates.find { |due_date| due_date.due_at > reference_time }
  end

  # Finds the next deadline for the requested action.
  # For submissions, topic deadlines are checked first when a topic is given;
  # otherwise the assignment-level deadline is used.
  def self.next_due_date_for(action:, assignment:, topic: nil, reference_time: Time.current)
    return nil unless assignment&.id

    case action.to_sym
    when :submission
      return TopicDueDate.next_due_date(assignment.id, topic.id, reference_time: reference_time) if topic&.id

      next_due_date(assignment, reference_time: reference_time)
    else
      raise ArgumentError, "Unsupported due date action: #{action}"
    end
  end

  # Returns true when the requested action is still allowed by its due date.
  def self.assignment_open_for?(action:, assignment:, topic: nil, reference_time: Time.current)
    return true unless assignment

    next_due = next_due_date_for(action: action, assignment: assignment, topic: topic, reference_time: reference_time)
    next_due.nil? || next_due.due_at > reference_time
  end

  # Determines the current round for a parent (assignment/topic) using one consistent rule:
  # - If any round-based due dates are in the past, use the latest past due date's round.
  # - Otherwise, use the earliest upcoming due date's round.
  # - If no round-based due dates exist, return 0.
  def self.current_round_number_for(parent, reference_time: Time.current)
    return 0 unless parent&.id

    scoped = where(parent: parent).where.not(round: nil, due_at: nil)

    latest_past = scoped.where('due_at <= ?', reference_time).order(due_at: :desc).first
    return latest_past.round.to_i if latest_past

    earliest_upcoming = scoped.where('due_at > ?', reference_time).order(due_at: :asc).first
    return earliest_upcoming.round.to_i if earliest_upcoming

    0
  end

  # Rows saved before the name was filled in have it blank, so derive it from the type.
  def deadline_name
    super.presence || ExpertizaConstants::DeadlineTypes::NAMES[deadline_type_id]
  end

  private

  def set_deadline_name
    return unless NAMED_TYPES.include?(deadline_type_id)

    self.deadline_name = ExpertizaConstants::DeadlineTypes::NAMES[deadline_type_id]
  end

  public

  # Creates duplicate due dates and assigns them to a new assignment
  def copy(new_assignment_id)
    new_due_date = dup
    new_due_date.parent_id = new_assignment_id
    new_due_date.save
  end
end

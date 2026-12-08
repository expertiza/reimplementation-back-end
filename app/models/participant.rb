# frozen_string_literal: true

class Participant < ApplicationRecord
  include ParticipantImportExport

  # Associations
  belongs_to :user
  has_many   :join_team_requests, dependent: :destroy
  # belongs_to :team, optional: true
  belongs_to :assignment, class_name: 'Assignment', foreign_key: 'parent_id', optional: true, inverse_of: :participants
  belongs_to :course, class_name: 'Course', foreign_key: 'parent_id', optional: true, inverse_of: :participants

  # Validations
  validates :user_id, presence: true
  validates :parent_id, presence: true
  validates :type, presence: true, inclusion: { in: %w[AssignmentParticipant CourseParticipant], message: "must be either 'AssignmentParticipant' or 'CourseParticipant'" }

  # Enrolls +user+ in the assignment/course identified by +parent_id+.
  # Must be called on a concrete subclass (AssignmentParticipant / CourseParticipant).
  # Idempotent: returns [participant, created] where +created+ is false when the
  # user was already enrolled. Raises ActiveRecord::RecordInvalid on invalid data.
  def self.enroll(parent_id:, user:)
    raise NotImplementedError, 'call enroll on AssignmentParticipant or CourseParticipant' if self == Participant

    existing = find_by(parent_id: parent_id, user_id: user.id)
    return [existing, false] if existing

    participant = create!(parent_id: parent_id, user_id: user.id,
                          handle: default_handle(parent_id, user))
    [participant, true]
  rescue ActiveRecord::RecordNotUnique
    # A concurrent request enrolled the user first; the unique index rejected ours.
    winner = find_by(parent_id: parent_id, user_id: user.id)
    raise unless winner

    [winner, false]
  end

  # The user's preferred handle if set and unused within this assignment/course,
  # otherwise their username.
  def self.default_handle(parent_id, user)
    desired = user.handle.to_s.strip
    return user.username if desired.empty? || exists?(parent_id: parent_id, handle: desired)

    desired
  end

  def retract_sent_invitations
    # do nothing. Invitations are only sent by AssignmentParticipants only.
  end

  # Methods
  def fullname
    user.name
  end

  def team
    TeamsParticipant.where(participant: self).first&.team
  end

end
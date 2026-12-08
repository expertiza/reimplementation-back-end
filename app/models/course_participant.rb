# frozen_string_literal: true

class CourseParticipant < Participant
  # CSV import/export: these participants belong to a course, so the request must pass course_id.
  def self.import_destination_model = Course

  belongs_to :user
  validates :handle, presence: true

  def set_handle
    self.handle = self.class.default_handle(parent_id, user)
    save
  end
end

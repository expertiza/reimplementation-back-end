# frozen_string_literal: true

class CourseParticipant < Participant
  # course_id identifies the course whose participants are listed in the CSV.
  def self.import_destination_model = Course

  belongs_to :user
  validates :handle, presence: true

  def set_handle
    self.handle = self.class.default_handle(parent_id, user)
    save
  end
end

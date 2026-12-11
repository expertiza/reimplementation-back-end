# frozen_string_literal: true

class CourseParticipant < Participant
  # The importer looks up the Course using course_id from the request
  # and enrolls the users listed in the CSV in that course.
  def self.import_destination_model = Course

  belongs_to :user
  validates :handle, presence: true

  def set_handle
    self.handle = self.class.default_handle(parent_id, user)
    save
  end
end

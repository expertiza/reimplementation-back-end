# frozen_string_literal: true

module DataTransfer
  module Adapters
    class CourseRoster < ParticipantRoster
      def participant_class = CourseParticipant
    end
  end
end

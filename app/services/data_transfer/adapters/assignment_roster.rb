# frozen_string_literal: true

module DataTransfer
  module Adapters
    class AssignmentRoster < ParticipantRoster
      def participant_class = AssignmentParticipant
    end
  end
end

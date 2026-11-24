# frozen_string_literal: true

module DataTransfer
  # Maps the :class segment of /import/:class and /export/:class to an adapter and
  # to the scoping record (assignment or course) that gets authorized.
  class Registry
    Entry = Struct.new(:name, :scope_model, :scope_param, :adapter_class, keyword_init: true) do
      def scope(params)
        scope_model.find_by(id: params[scope_param])
      end

      def adapter_for(scope)
        adapter_class.new(scope)
      end
    end

    ENTRIES = {
      'AssignmentParticipant' => Entry.new(name: 'AssignmentParticipant', scope_model: Assignment,
                                           scope_param: :assignment_id, adapter_class: Adapters::AssignmentRoster),
      'CourseParticipant' => Entry.new(name: 'CourseParticipant', scope_model: Course,
                                       scope_param: :course_id, adapter_class: Adapters::CourseRoster)
    }.freeze

    def self.find(name)
      ENTRIES[name.to_s]
    end

    def self.names
      ENTRIES.keys
    end
  end
end

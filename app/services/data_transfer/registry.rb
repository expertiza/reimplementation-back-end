# frozen_string_literal: true

module DataTransfer
  # Maps the :class segment of /import/:class and /export/:class to an adapter and
  # to the scoping record (assignment or course) that gets authorized.
  class Registry
    # +scope_model+ is the record the CSV applies to (nil for global resources such
    # as users). Global resources require +min_role+; scoped ones are authorized
    # against the scope record.
    Entry = Struct.new(:name, :scope_model, :scope_param, :adapter_class, :min_role, keyword_init: true) do
      def global? = scope_model.nil?

      def scope(params)
        scope_model&.find_by(id: params[scope_param])
      end

      def adapter_for(scope, current_user)
        adapter_class.new(scope, current_user: current_user)
      end
    end

    ENTRIES = [
      Entry.new(name: 'AssignmentParticipant', scope_model: Assignment, scope_param: :assignment_id,
                adapter_class: Adapters::AssignmentRoster),
      Entry.new(name: 'CourseParticipant', scope_model: Course, scope_param: :course_id,
                adapter_class: Adapters::CourseRoster),
      Entry.new(name: 'User', adapter_class: Adapters::Users, min_role: 'Instructor'),
      Entry.new(name: 'Course', adapter_class: Adapters::Courses, min_role: 'Instructor'),
      Entry.new(name: 'Assignment', scope_model: Course, scope_param: :course_id,
                adapter_class: Adapters::Assignments),
      Entry.new(name: 'Questionnaire', adapter_class: Adapters::Questionnaires, min_role: 'Instructor'),
      Entry.new(name: 'Item', scope_model: Questionnaire, scope_param: :questionnaire_id,
                adapter_class: Adapters::Items),
      Entry.new(name: 'ProjectTopic', scope_model: Assignment, scope_param: :assignment_id,
                adapter_class: Adapters::ProjectTopics),
      Entry.new(name: 'Team', scope_model: Assignment, scope_param: :assignment_id,
                adapter_class: Adapters::Teams)
    ].index_by(&:name).freeze

    def self.find(name)
      ENTRIES[name.to_s]
    end

    def self.names
      ENTRIES.keys
    end
  end
end

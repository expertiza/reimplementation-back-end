# frozen_string_literal: true

module DataTransfer
  module Adapters
    # Topics of one assignment, matched by topic identifier (or name when none is given).
    class ProjectTopics < Base
      def fields
        @fields ||= [
          Field.build(:topic_identifier, label: 'Topic identifier', aliases: %w[topic_id identifier]),
          Field.build(:topic_name, label: 'Topic name', aliases: %w[name], required: true),
          Field.build(:max_choosers, label: 'Max choosers', aliases: %w[num_slots slots]),
          Field.build(:category, label: 'Category'),
          Field.build(:description, label: 'Description'),
          Field.build(:link, label: 'Link'),
          Field.build(:micropayment, label: 'Micropayment')
        ]
      end

      def available_duplicate_actions = [SKIP, UPDATE]

      def import_row(attrs, dup_action: SKIP)
        name = attrs['topic_name'].to_s
        raise RowError.new('is required', field: 'topic_name') if name.empty?

        values = coerce(attrs, strings: %w[topic_identifier category description link],
                               integers: %w[max_choosers micropayment])
        values[:topic_name] = name
        existing = if attrs['topic_identifier'].present?
                     scope.project_topics.find_by(topic_identifier: attrs['topic_identifier'])
                   else
                     scope.project_topics.find_by(topic_name: name)
                   end
        if existing
          return :skipped unless dup_action == UPDATE

          existing.assign_attributes(values)
          return :skipped unless existing.changed?

          save_or_row_error!(existing)
          return :updated
        end

        save_or_row_error!(scope.project_topics.build(values))
        :created
      end

      def export_scope = scope.project_topics.order(:id)

      def export_value(topic, key) = topic.public_send(key)
    end
  end
end

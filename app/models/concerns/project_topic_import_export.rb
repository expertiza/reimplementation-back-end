# frozen_string_literal: true

# Import and export topics for one assignment.
module ProjectTopicImportExport
  extend ActiveSupport::Concern
  include DataTransfer

  class_methods do
    # assignment_id identifies the assignment that owns the topics in this file.
    def import_destination_model = Assignment

    def import_fields
      @import_fields ||= [
        DataTransfer::Field.build(:topic_identifier, aliases: %w[topic_id identifier]),
        DataTransfer::Field.build(:topic_name, aliases: %w[name], required: true),
        DataTransfer::Field.build(:max_choosers, aliases: %w[num_slots slots]),
        *%w[category description link micropayment].map { |key| DataTransfer::Field.build(key) }
      ]
    end

    def records_for_export(destination:, **)
      destination.project_topics.order(:id)
    end

    # Match by identifier when supplied, otherwise by topic name within the assignment.
    def create_from_import(row, destination:, dup_action: DataTransfer::SKIP, **)
      name = required_value(row, 'topic_name')
      match = row['topic_identifier'].present? ? { topic_identifier: row['topic_identifier'] } : { topic_name: name }
      topic = destination.project_topics.find_or_initialize_by(match)
      attributes = DataTransfer.attributes_from_row(row, strings: %w[topic_identifier category description link],
                                                         integers: %w[max_choosers micropayment])
      save_imported_record!(topic, attributes.merge(topic_name: name), dup_action)
    end
  end
end

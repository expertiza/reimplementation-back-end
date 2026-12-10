# frozen_string_literal: true

# CSV import/export for the topics of one assignment. A topic is matched by its
# identifier, or by its name when the row has no identifier.
module ProjectTopicImportExport
  extend ActiveSupport::Concern
  include DataTransfer

  class_methods do
    # The importer uses assignment_id from the request to find the Assignment
    # whose project topics it will create or update from the CSV.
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
    def create_from_import!(row, destination:, dup_action: DataTransfer::SKIP, **)
      name = required_value(row, 'topic_name')
      match = row['topic_identifier'].present? ? { topic_identifier: row['topic_identifier'] } : { topic_name: name }
      topic = destination.project_topics.find_or_initialize_by(match)
      attributes = DataTransfer.attributes_from_row(row, strings: %w[topic_identifier category description link],
                                                         integers: %w[max_choosers micropayment])
      save_imported_record!(topic, attributes.merge(topic_name: name), dup_action)
    end
  end
end

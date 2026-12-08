# frozen_string_literal: true

# CSV import/export for the topics of one assignment. A topic is matched by its
# identifier, or by its name when the row has no identifier.
module ProjectTopicImportExport
  extend ActiveSupport::Concern
  include Transferable

  class_methods do
    include DataTransfer::Coercion

    def import_destination_model = Assignment

    def import_fields
      @import_fields ||= [
        DataTransfer::Field.build(:topic_identifier, label: 'Topic identifier', aliases: %w[topic_id identifier]),
        DataTransfer::Field.build(:topic_name, label: 'Topic name', aliases: %w[name], required: true),
        DataTransfer::Field.build(:max_choosers, label: 'Max choosers', aliases: %w[num_slots slots]),
        DataTransfer::Field.build(:category, label: 'Category'),
        DataTransfer::Field.build(:description, label: 'Description'),
        DataTransfer::Field.build(:link, label: 'Link'),
        DataTransfer::Field.build(:micropayment, label: 'Micropayment')
      ]
    end

    def export_fields = import_fields

    def export_scope(destination:, **)
      destination.project_topics.order(:id)
    end

    # Validates one row and says what to do with it, without saving anything.
    def prepare_import(row, destination:, **)
      name = row['topic_name'].to_s
      raise DataTransfer::RowError.new('is required', field: 'topic_name') if name.empty?
      return DataTransfer::Plan.new(:skip) if existing_topic(row, destination, name)

      values = coerce(row, strings: %w[topic_identifier category description link],
                           integers: %w[max_choosers micropayment])
      DataTransfer::Plan.new(:create, values: values.merge(topic_name: name))
    end

    # Creates the topic. Returns :created or :skipped.
    def create_from_import!(row, destination:, **options)
      plan = prepare_import(row, destination: destination, **options)
      return :skipped if plan.action == :skip

      destination.project_topics.create!(plan.data[:values])
      :created
    end

    private

    def existing_topic(row, destination, name)
      topics = destination.project_topics
      if row['topic_identifier'].present?
        topics.find_by(topic_identifier: row['topic_identifier'])
      else
        topics.find_by(topic_name: name)
      end
    end
  end

  # One CSV row per topic.
  def export_rows(columns:)
    [columns.map { |key| public_send(key) }]
  end
end

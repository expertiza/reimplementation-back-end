# frozen_string_literal: true

# Shared by ImportController and ExportController. Maps the :class segment of the URL to
# an entity class, authorizes the request against the assignment/course the CSV applies
# to (using the same rule as that resource's own controller) and builds the
# DataTransfer::ImporterExporter.
module DataTransferScoping
  extend ActiveSupport::Concern

  # URL name => entity class name.
  ENTITIES = {
    'AssignmentParticipant' => 'AssignmentParticipant',
    'CourseParticipant' => 'CourseParticipant',
    'Team' => 'AssignmentTeam',
    'ProjectTopic' => 'ProjectTopic',
    'Questionnaire' => 'Questionnaire'
  }.freeze

  def action_allowed?
    # Field metadata is not resource-specific; any teaching staff may read it.
    return current_user_has_ta_privileges? if action_name == 'index'

    entity = transfer_entity
    return true unless entity # the action renders the 404

    return current_user_has_privileges_of?(entity.import_min_role) if entity.import_destination_model.nil?

    destination = find_destination(entity)
    return true unless destination # the action renders the 422

    # Mirrors CoursesController: TAs are read-only on courses.
    return false if action_name == 'import' && destination.is_a?(Course) && current_user_is_a?('Teaching Assistant')

    current_user_can_manage?(destination)
  end

  private

  def transfer_entity
    ENTITIES[params[:class].to_s]&.constantize
  end

  def find_destination(entity)
    entity.import_destination_model&.find_by(id: params[destination_param(entity)])
  end

  def destination_param(entity)
    :"#{entity.import_destination_model.model_name.singular}_id"
  end

  # Returns the entity class, or renders a 404 (check +performed?+).
  def entity_or_not_found
    entity = transfer_entity
    return entity if entity

    render json: { error: "Unsupported class '#{params[:class]}'", supported: ENTITIES.keys }, status: :not_found
    nil
  end

  # Returns a ready ImporterExporter, or renders an error (check +performed?+).
  def importer_exporter
    entity = entity_or_not_found or return
    destination = find_destination(entity)
    if entity.import_destination_model && destination.nil?
      render json: { error: "#{destination_param(entity)} is required and must exist" },
             status: :unprocessable_entity
      return
    end
    DataTransfer::ImporterExporter.new(entity: entity, destination: destination, user: current_user)
  end

  def parse_ordered_fields
    return nil if params[:ordered_fields].blank?

    parsed = JSON.parse(params[:ordered_fields])
    raise ArgumentError, 'ordered_fields must be a JSON array' unless parsed.is_a?(Array)

    parsed
  rescue JSON::ParserError
    raise ArgumentError, 'Invalid JSON for ordered_fields'
  end

  def bool_param(name, default:)
    return default unless params.key?(name)

    ActiveModel::Type::Boolean.new.cast(params[name])
  end
end

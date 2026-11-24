# frozen_string_literal: true

# Shared by ImportController and ExportController. Resolves the :class segment via
# DataTransfer::Registry and authorizes against the assignment/course the CSV
# applies to, using the same rule as that resource's own controller.
module DataTransferScoping
  extend ActiveSupport::Concern

  def action_allowed?
    # Field metadata is not resource-specific; any teaching staff may read it.
    return current_user_has_ta_privileges? if action_name == 'index'

    scope = registry_entry&.scope(params)
    return true unless scope # the action renders the 404/422

    # Mirrors CoursesController: TAs are read-only on courses.
    return false if action_name == 'import' && scope.is_a?(Course) && current_user_is_a?('Teaching Assistant')

    current_user_can_manage?(scope)
  end

  private

  def registry_entry
    DataTransfer::Registry.find(params[:class])
  end

  # Returns an adapter, or renders an error and returns nil.
  # +scoped+ is false for metadata requests, which need no assignment/course.
  def resolve_adapter(scoped:)
    entry = registry_entry
    unless entry
      render json: { error: "Unsupported class '#{params[:class]}'", supported: DataTransfer::Registry.names },
             status: :not_found
      return
    end
    return entry.adapter_for(nil) unless scoped

    scope = entry.scope(params)
    unless scope
      render json: { error: "#{entry.scope_param} is required and must exist" }, status: :unprocessable_entity
      return
    end
    entry.adapter_for(scope)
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

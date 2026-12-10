# frozen_string_literal: true

# Shared by ImportController and ExportController: turns the data-transfer errors into HTTP
# responses and parses the request options both endpoints accept.
class ImportExportController < ApplicationController
  rescue_from DataTransfer::UnsupportedClass do |e|
    supported = DataTransfer::ImporterExporter.entities_for(controller_name.to_sym).keys
    render json: { error: e.message, supported: supported }, status: :not_found
  end
  rescue_from DataTransfer::MissingDestination do |e|
    render json: { error: e.message }, status: :unprocessable_entity
  end
  rescue_from DataTransfer::NotAllowed do
    render json: { error: "You are not authorized to #{params[:action]} #{params[:class]}" }, status: :forbidden
  end

  private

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

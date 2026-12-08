# frozen_string_literal: true

# Generic CSV export endpoint consumed by the frontend ExportModal.
class ExportController < ApplicationController
  include DataTransferScoping

  # GET /export/:class -> field metadata for the modal
  def index
    entity = entity_or_not_found or return
    render json: DataTransfer::ImporterExporter.export_metadata(entity), status: :ok
  end

  # POST /export/:class
  #   ordered_fields: JSON array of the selected columns, in output order
  #   plus assignment_id / course_id for roster classes
  def export
    transfer = importer_exporter
    return if performed?

    csv = transfer.export(columns: parse_ordered_fields)
    render json: { message: 'Export generated successfully.', file: csv }, status: :ok
  rescue ArgumentError => e
    render json: { error: e.message, message: e.message }, status: :unprocessable_entity
  end
end

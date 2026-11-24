# frozen_string_literal: true

# Generic CSV export endpoint consumed by the frontend ExportModal.
class ExportController < ApplicationController
  include DataTransferScoping

  # GET /export/:class -> field metadata for the modal
  def index
    adapter = resolve_adapter(scoped: false) or return
    render json: adapter.export_metadata, status: :ok
  end

  # POST /export/:class (multipart)
  #   ordered_fields: JSON array of the selected columns, in output order
  #   plus assignment_id / course_id for roster classes
  def export
    adapter = resolve_adapter(scoped: true) or return
    csv = DataTransfer::Exporter.new(adapter: adapter, columns: parse_ordered_fields).to_csv
    render json: { message: 'Export generated successfully.', file: csv }, status: :ok
  rescue ArgumentError => e
    render json: { error: e.message, message: e.message }, status: :unprocessable_entity
  end
end

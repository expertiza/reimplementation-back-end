# frozen_string_literal: true

# Generic CSV export endpoint consumed by the frontend ExportModal.
class ExportController < ImportExportController
  # Lists required, optional and related-record columns for the export dialog.
  def index
    entity = DataTransfer::ImporterExporter.entity_for(params[:class], user: current_user, action: :export)
    render json: DataTransfer::ImporterExporter.export_metadata(entity), status: :ok
  end

  # POST /export/:class
  #   ordered_fields: JSON array of the selected columns, in output order
  #   plus assignment_id / course_id for roster classes
  def export
    transfer = DataTransfer::ImporterExporter.for(params[:class], params: params, user: current_user,
                                                                  action: :export)
    csv = transfer.export(columns: parse_ordered_fields)
    render json: { message: 'Export generated successfully.', file: csv }, status: :ok
  rescue ArgumentError => e
    render json: { error: e.message, message: e.message }, status: :unprocessable_entity
  end
end

# frozen_string_literal: true

# List available columns and export the selected records as CSV.
class ExportController < ImportExportController
  # GET /export/:class
  def index
    model = DataTransfer::CsvImportExport.model_for(params[:class], user: current_user, action: :export)
    render json: DataTransfer::CsvImportExport.export_metadata(model), status: :ok
  end

  # POST /export/:class
  # Export all available fields unless ordered_fields lists specific columns.
  # For questionnaires, include_public adds public questionnaires from other instructors.
  def export
    transfer = csv_transfer(:export)
    csv = transfer.export(columns: parse_ordered_fields, course_id: params[:course_id],
                          include_public: bool_param(:include_public, default: false))
    render json: { message: 'Export generated successfully.', file: csv }, status: :ok
  rescue ArgumentError => e
    render json: { error: e.message, message: e.message }, status: :unprocessable_entity
  end
end

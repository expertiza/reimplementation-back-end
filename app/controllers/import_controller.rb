# frozen_string_literal: true

# List accepted columns, preview changes and import a CSV file.
class ImportController < ImportExportController
  # GET /import/:class
  def index
    model = DataTransfer::CsvImportExport.model_for(params[:class], user: current_user, action: :import)
    render json: DataTransfer::CsvImportExport.import_metadata(model), status: :ok
  end

  # POST /import/:class (multipart)
  # When importing into an existing record, pass assignment_id, course_id or questionnaire_id.
  def import
    transfer = csv_transfer(:import)
    file = params[:csv_file]
    return render_error('csv_file is required') unless file.respond_to?(:read)

    result = transfer.import(io: file, **import_options)
    failed = result.errors.any? && !result.validate_only
    render json: result.to_h.merge(message: message_for(result)), status: failed ? :unprocessable_entity : :ok
  rescue DataTransfer::FileError, ArgumentError => e
    render_error(e.message)
  end

  private

  def import_options
    {
      # Preview the changes and report row errors without saving anything.
      validate_only: bool_param(:validate_only, default: false),
      # By default, the first CSV row names the columns. Set to false if it contains data.
      use_headers: bool_param(:use_headers, default: true),
      # Without headers, list the fields in column order, e.g. ["username", "email"].
      ordered_fields: parse_ordered_fields,
      # New records are created automatically. This choice applies only to duplicates.
      dup_action: params[:dup_action]
    }
  end

  def render_error(message)
    render json: { error: message, message: message }, status: :unprocessable_entity
  end

  def message_for(result)
    counts = "#{result.created} created, #{result.updated} updated, #{result.skipped} skipped"
    counts += ", #{result.users_created} new user accounts" if result.users_created.positive?
    return "Check only (nothing saved): #{counts}." if result.validate_only && result.errors.empty?
    return "Import complete: #{counts}." if result.errors.empty?

    prefix = result.validate_only ? 'Check found problems' : 'Import failed, nothing was saved'
    "#{prefix}. #{error_details(result.errors)}"
  end

  def error_details(errors)
    details = errors.first(5).map { |e| [e[:row] && "row #{e[:row]}", e[:message]].compact.join(': ') }
    more = errors.size > 5 ? " (and #{errors.size - 5} more)" : ''
    "#{details.join('; ')}#{more}"
  end
end

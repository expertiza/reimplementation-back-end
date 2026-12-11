# frozen_string_literal: true

# Generic CSV import endpoint consumed by the frontend ImportModal.
class ImportController < ImportExportController
  # GET /import/:class -> field metadata for the modal
  def index
    entity = DataTransfer::ImporterExporter.entity_for(params[:class], user: current_user, action: :import)
    render json: DataTransfer::ImporterExporter.import_metadata(entity), status: :ok
  end

  # POST /import/:class (multipart)
  # Scoped imports identify their destination by assignment_id, course_id or questionnaire_id.
  def import
    transfer = DataTransfer::ImporterExporter.for(params[:class], params: params, user: current_user,
                                                                  action: :import)
    file = params[:csv_file]
    return render_error('csv_file is required') unless file.respond_to?(:read)
    return unless allow_roster_account_creation?(transfer)

    result = transfer.import(
      io: file,
      # Preview the changes and report row errors without saving anything.
      validate_only: bool_param(:validate_only, default: false),
      # By default, the first CSV row names the columns. Set to false if it contains data.
      use_headers: bool_param(:use_headers, default: true),
      # For a headerless file, supply field names in column order, e.g. ["username", "email"].
      ordered_fields: parse_ordered_fields,
      # Skip matching records by default, or update them if this import supports updates.
      dup_action: params[:dup_action],
      # Roster imports can create a student account for an unknown username. By default the row gets an error.
      create_missing_users: bool_param(:create_missing_users, default: false)
    )
    failed = result.errors.any? && !result.validate_only
    render json: result.to_h.merge(message: message_for(result)), status: failed ? :unprocessable_entity : :ok
  rescue DataTransfer::FileError, ArgumentError => e
    render_error(e.message)
  end

  private

  # Creating accounts is opt-in, only for rosters, and only for instructors and above.
  def allow_roster_account_creation?(transfer)
    return true unless bool_param(:create_missing_users, default: false)

    unless transfer.entity.supports_user_creation?
      render_error("#{params[:class]} imports cannot create users")
      return false
    end
    return true if current_user_has_instructor_privileges?

    render_error('Only instructors can create user accounts', status: :forbidden)
    false
  end

  def render_error(message, status: :unprocessable_entity)
    render json: { error: message, message: message }, status: status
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

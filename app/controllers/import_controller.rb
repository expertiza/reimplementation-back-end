# frozen_string_literal: true

# Generic CSV import endpoint consumed by the frontend ImportModal.
class ImportController < ApplicationController
  include DataTransferScoping

  # GET /import/:class -> field metadata for the modal
  def index
    adapter = resolve_adapter(scoped: false) or return
    render json: adapter.import_metadata, status: :ok
  end

  # POST /import/:class (multipart)
  #   csv_file, use_headers (default true), ordered_fields (JSON, when no headers),
  #   dup_action, validate_only, on_error (abort|skip), plus assignment_id / course_id
  def import
    adapter = resolve_adapter(scoped: true) or return
    file = params[:csv_file]
    return render_error('csv_file is required') unless file.respond_to?(:read)

    if bool_param(:create_missing_users, default: false)
      return render_error("#{params[:class]} imports cannot create users") unless adapter.supports_user_creation?

      unless current_user_has_instructor_privileges?
        msg = 'Only instructors can create user accounts'
        return render json: { error: msg, message: msg },
                      status: :forbidden
      end

      adapter.create_missing_users = true
    end

    result = DataTransfer::Importer.new(
      adapter: adapter, io: file,
      validate_only: bool_param(:validate_only, default: false),
      on_error: params[:on_error].presence || :abort,
      use_headers: bool_param(:use_headers, default: true),
      ordered_fields: parse_ordered_fields,
      dup_action: params[:dup_action]
    ).call
    failed = result.errors.any? && !result.validate_only
    render json: result.to_h.merge(message: message_for(result)), status: failed ? :unprocessable_entity : :ok
  rescue DataTransfer::FileError, ArgumentError => e
    render_error(e.message)
  end

  private

  def render_error(message)
    render json: { error: message, message: message }, status: :unprocessable_entity
  end

  def problem_prefix(result, counts)
    return 'Check found problems' if result.validate_only
    return "Import finished with problems; the valid rows were saved (#{counts})" if result.committed

    'Import failed, nothing was saved'
  end

  def message_for(result)
    counts = "#{result.created} created, #{result.updated} updated, #{result.skipped} skipped"
    counts += ", #{result.users_created} new user accounts" if result.users_created.positive?
    return "Check only (nothing saved): #{counts}." if result.validate_only && result.errors.empty?

    if result.errors.any?
      details = result.errors.first(5).map { |e| [e[:row] && "row #{e[:row]}", e[:message]].compact.join(': ') }
      more = result.errors.size > 5 ? " (and #{result.errors.size - 5} more)" : ''
      return "#{problem_prefix(result, counts)}. #{details.join('; ')}#{more}"
    end

    "Import complete: #{counts}."
  end
end

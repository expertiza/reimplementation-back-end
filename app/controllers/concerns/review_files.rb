# frozen_string_literal: true

# Files a reviewer attaches to a peer review. They live on the file space, never the DB, in
# "<reviewee team's submission dir>_review/<response map id>/", and are shared by every
# version of that review.
module ReviewFiles
  extend ActiveSupport::Concern
  include SubmittedContentHelper

  included do
    before_action :set_review_files_dir, only: %i[files upload_file download_file delete_file]
  end

  # GET /responses/files?map_id=:id
  def files
    names = Dir.exist?(@review_dir) ? Dir.children(@review_dir).sort : []
    render json: names.map { |name| { name: name, size: File.size(File.join(@review_dir, name)) } }
  end

  # POST /responses/files?map_id=:id (multipart: uploaded_file)
  def upload_file
    uploaded = params[:uploaded_file]
    error = upload_error(uploaded)
    return file_error(error, :bad_request) if error

    name = FileHelper.clean_filename(uploaded.original_filename.tr('\\', '/'))
    FileUtils.mkdir_p(@review_dir)
    write_new_file(File.join(@review_dir, name), uploaded)
    render json: { name: name }, status: :created
  rescue Errno::EEXIST
    file_error('A file with that name is already attached. Delete it first or rename yours.', :conflict)
  end

  # GET /responses/download_file?map_id=:id&name=:name
  def download_file
    path = review_file_path
    return file_error('File not found.', :not_found) unless path

    send_file path, disposition: 'attachment'
  end

  # DELETE /responses/files?map_id=:id&name=:name
  def delete_file
    path = review_file_path
    return file_error('File not found.', :not_found) unless path

    File.delete(path)
    head :no_content
  end

  private

  # EXCL: never replace an earlier upload silently. A failed write leaves nothing behind.
  def write_new_file(path, uploaded)
    created = false
    File.open(path, File::WRONLY | File::CREAT | File::EXCL, binmode: true) do |f|
      created = true
      f.write(uploaded.read)
    end
  rescue StandardError
    FileUtils.rm_f(path) if created
    raise
  end

  def upload_error(uploaded)
    return 'No file provided.' unless uploaded.respond_to?(:original_filename)

    limit = SubmittedContentController::MAX_FILE_SIZE_MB
    return "File size must be smaller than #{limit}MB." unless check_content_size(uploaded, limit)
    return if valid_file_extension?(uploaded.original_filename)

    "File extension not allowed. Supported extensions: #{ALLOWED_EXTENSIONS.join(', ')}."
  end

  def set_review_files_dir
    map = ReviewResponseMap.find_by(id: params[:map_id])
    team = map&.reviewee
    return file_error('This response does not take files.', :not_found) unless team.is_a?(AssignmentTeam)

    refusal = change_refusal(map)
    return file_error(refusal, :forbidden) if refusal

    team.set_team_directory_num
    @review_dir = "#{team.path}_review/#{map.id}"
  end

  # Why this request may not add or delete files, or nil.
  def change_refusal(map)
    return if request.get? || request.head?

    current = map.current_response
    return 'The review has been submitted; its files are locked.' if current&.is_submitted

    'This review form does not ask for files.' if request.post? && !takes_files?(rubric_for(map, current))
  end

  # basename keeps the name inside the review's own folder.
  def review_file_path
    path = File.join(@review_dir, File.basename(params[:name].to_s))
    path if File.file?(path)
  end

  def file_error(message, status)
    render json: { error: message }, status: status
  end
end

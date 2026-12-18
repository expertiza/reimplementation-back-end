# frozen_string_literal: true

require 'swagger_helper'
require 'json_web_token'

# GET /download: the one endpoint that sends an uploaded file. Each `source` has its own rule for
# who may download; review attachments are also covered in spec/requests/review_files_spec.rb.
RSpec.describe 'Downloads API', type: :request do
  include_context 'request review student setup'

  let(:root) { Dir.mktmpdir }
  let(:team) { AssignmentTeam.create!(name: 'Submitting Team', parent_id: assignment.id) }
  let(:author) do
    User.create!(username: 'dl_author', password_digest: 'password', name: 'Author',
                 email: 'dl_author@example.com', role_id: student.role_id)
  end
  let(:author_participant) do
    AssignmentParticipant.create!(user_id: author.id, parent_id: assignment.id, handle: author.username)
  end
  let(:map) do
    ReviewResponseMap.create!(reviewer_id: participant.id, reviewee_id: team.id, reviewed_object_id: assignment.id)
  end
  let(:reviewer_headers) { { 'Authorization' => "Bearer #{token}" } }
  let(:author_headers) { { 'Authorization' => "Bearer #{JsonWebToken.encode({ id: author.id })}" } }

  before do
    TeamsParticipant.create!(team_id: team.id, participant_id: author_participant.id, user_id: author.id)
    allow_any_instance_of(AssignmentTeam).to receive(:path).and_return("#{root}/1")
    allow_any_instance_of(AssignmentTeam).to receive(:directory_num).and_return(1)
    allow_any_instance_of(AssignmentTeam).to receive(:set_team_directory_num)
    FileUtils.mkdir_p("#{root}/1/docs")
    File.write("#{root}/1/report.txt", 'work')
    File.write("#{root}/secret.txt", 'secret')
  end

  after { FileUtils.remove_entry(root) }

  def download(headers, **params)
    get '/download', params: params, headers: headers
  end

  # The team's own members get their submitted file, shown in the browser.
  it 'sends a submission to a member of the team' do
    download(author_headers, source: 'submission', id: author_participant.id, download: 'report.txt')

    expect(response).to have_http_status(:ok)
    expect(response.body).to eq('work')
    expect(response.headers['Content-Disposition']).to start_with('inline')
  end

  # Changing the id in the URL must not give another team's files.
  it "refuses another student's submission" do
    download(reviewer_headers, source: 'submission', id: author_participant.id, download: 'report.txt')

    expect(response).to have_http_status(:forbidden)
  end

  # The reviewer of a mapping reads the work under review.
  it 'sends the work under review to its reviewer' do
    download(reviewer_headers, source: 'reviewed_submission', map_id: map.id, download: 'report.txt')

    expect(response.body).to eq('work')
  end

  # Being on the reviewed team does not make you the reviewer.
  it 'refuses the work under review to anyone but the reviewer' do
    download(author_headers, source: 'reviewed_submission', map_id: map.id, download: 'report.txt')

    expect(response).to have_http_status(:forbidden)
  end

  # Neither the file name nor the folder can climb out of the team's folder.
  it 'never leaves the team folder' do
    [{ download: '../secret.txt' }, { download: 'secret.txt', current_folder: { name: '..' } }].each do |params|
      download(author_headers, source: 'submission', id: author_participant.id, **params)

      expect(response).to have_http_status(:not_found)
    end
  end

  # A folder or a missing file is "not found"; no file name is a bad request.
  it 'answers for folders, missing files and a missing name' do
    { 'docs' => :not_found, 'missing.txt' => :not_found, '' => :bad_request }.each do |name, status|
      download(author_headers, source: 'submission', id: author_participant.id, download: name)

      expect(response).to have_http_status(status)
    end
  end

  # An unknown source or review gives nothing away.
  it 'refuses an unknown source or review' do
    download(reviewer_headers, source: 'other', download: 'report.txt')
    expect(response).to have_http_status(:forbidden)

    download(reviewer_headers, source: 'attachment', map_id: 0, download: 'report.txt')
    expect(response).to have_http_status(:forbidden)
  end
end

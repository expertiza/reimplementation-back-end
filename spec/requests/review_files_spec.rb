# frozen_string_literal: true

require 'swagger_helper'
require 'json_web_token'

RSpec.describe 'Review file attachments', type: :request do
  include_context 'request review student setup'

  let(:team) { AssignmentTeam.create!(name: 'Files Team', parent_id: assignment.id) }
  let(:map) do
    ReviewResponseMap.create!(reviewer_id: participant.id, reviewee_id: team.id,
                              reviewed_object_id: assignment.id)
  end
  let(:headers) { { 'Authorization' => "Bearer #{token}" } }
  let(:root) { Dir.mktmpdir }
  let(:dir) { "#{root}/1_review/#{map.id}" }

  before do
    allow_any_instance_of(AssignmentTeam).to receive(:set_team_directory_num)
    allow_any_instance_of(AssignmentTeam).to receive(:path).and_return("#{root}/1")
  end

  after { FileUtils.remove_entry(root) }

  def upload(name, body = 'notes')
    file = Rack::Test::UploadedFile.new(StringIO.new(body), 'text/plain', original_filename: name)
    post "/responses/files?map_id=#{map.id}", params: { uploaded_file: file }, headers: headers
  end

  it 'stores, lists, downloads and deletes a file in <team dir>_review/<map id>' do
    upload('my notes.txt')
    expect(response).to have_http_status(:created)
    expect(File.read("#{dir}/my_notes.txt")).to eq('notes')

    get "/responses/files?map_id=#{map.id}", headers: headers
    expect(JSON.parse(response.body)).to eq([{ 'name' => 'my_notes.txt', 'size' => 5 }])

    get "/responses/download_file?map_id=#{map.id}&name=my_notes.txt", headers: headers
    expect(response.body).to eq('notes')

    delete "/responses/files?map_id=#{map.id}&name=my_notes.txt", headers: headers
    expect(response).to have_http_status(:no_content)
    expect(File.exist?("#{dir}/my_notes.txt")).to be false
  end

  it 'refuses a duplicate name, a bad extension and a path outside the folder' do
    upload('a.txt')
    upload('a.txt')
    expect(response).to have_http_status(:conflict)

    upload('a.exe')
    expect(response).to have_http_status(:bad_request)

    File.write("#{root}/secret.txt", 'x')
    get "/responses/download_file?map_id=#{map.id}&name=../../secret.txt", headers: headers
    expect(response).to have_http_status(:not_found)
  end

  it 'locks the files once the review is submitted' do
    Response.create!(map_id: map.id, is_submitted: true)
    upload('late.txt')
    expect(response).to have_http_status(:forbidden)
  end

  it 'is closed to other students' do
    other = User.create!(username: 'rf_other', password_digest: 'password', name: 'Other',
                         email: 'rf_other@example.com', role_id: student.role_id)
    get "/responses/files?map_id=#{map.id}",
        headers: { 'Authorization' => "Bearer #{JsonWebToken.encode({ id: other.id })}" }
    expect(response).to have_http_status(:forbidden)
  end

  it 'lets an author read the files only once the review is submitted, and never change them' do
    author = User.create!(username: 'rf_author', password_digest: 'password', name: 'Author',
                          email: 'rf_author@example.com', role_id: student.role_id)
    member = AssignmentParticipant.create!(user_id: author.id, parent_id: assignment.id, handle: author.username)
    TeamsParticipant.create!(team_id: team.id, participant_id: member.id, user_id: author.id)
    author_headers = { 'Authorization' => "Bearer #{JsonWebToken.encode({ id: author.id })}" }
    upload('a.txt')

    get "/responses/files?map_id=#{map.id}", headers: author_headers
    expect(response).to have_http_status(:forbidden)

    Response.create!(map_id: map.id, is_submitted: true)
    get "/responses/download_file?map_id=#{map.id}&name=a.txt", headers: author_headers
    expect(response.body).to eq('notes')

    delete "/responses/files?map_id=#{map.id}&name=a.txt", headers: author_headers
    expect(response).to have_http_status(:forbidden)
    expect(File.exist?("#{dir}/a.txt")).to be true
  end
end

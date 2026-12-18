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

  let(:rubric) do
    ReviewQuestionnaire.create!(name: 'Files Rubric', questionnaire_type: 'ReviewQuestionnaire', private: false,
                                min_item_score: 0, max_item_score: 5, instructor_id: assignment.instructor_id)
  end
  let!(:upload_item) do
    Item.create!(questionnaire: rubric, txt: 'Attach your notes', item_type: 'Upload file',
                 seq: 1, weight: 0, break_before: true)
  end

  before do
    AssignmentQuestionnaire.create!(assignment: assignment, questionnaire: rubric)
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

    get "/download?source=attachment&map_id=#{map.id}&download=my_notes.txt", headers: headers
    expect(response.body).to eq('notes')

    delete "/responses/files?map_id=#{map.id}&name=my_notes.txt", headers: headers
    expect(response).to have_http_status(:no_content)
    expect(File.exist?("#{dir}/my_notes.txt")).to be false
  end

  it 'changes files under the review\'s row lock, which submitting takes too' do
    locks = 0
    allow_any_instance_of(ReviewResponseMap).to receive(:with_lock).and_wrap_original do |original, *args, &block|
      locks += 1
      original.call(*args, &block)
    end

    upload('a.txt')
    delete "/responses/files?map_id=#{map.id}&name=a.txt", headers: headers

    expect(response).to have_http_status(:no_content)
    expect(locks).to eq(2)
  end

  it 'replaces a file of the same name' do
    upload('a.txt', 'one')
    upload('a.txt', 'two')

    expect(response).to have_http_status(:created)
    expect(File.read("#{dir}/a.txt")).to eq('two')
    expect(Dir.children(dir)).to eq(['a.txt'])
  end

  it 'refuses a bad extension and a path outside the folder' do
    upload('a.exe')
    expect(response).to have_http_status(:bad_request)

    File.write("#{root}/secret.txt", 'x')
    get "/download?source=attachment&map_id=#{map.id}&download=../../secret.txt", headers: headers
    expect(response).to have_http_status(:not_found)
  end

  it 'leaves nothing behind, and keeps the old file, when writing an upload fails' do
    upload('a.txt', 'one')
    allow_any_instance_of(ActionDispatch::Http::UploadedFile).to receive(:read).and_raise(Errno::ENOSPC)
    upload('a.txt', 'two')

    expect(response).to have_http_status(:internal_server_error)
    expect(File.read("#{dir}/a.txt")).to eq('one')
    expect(Dir.children(dir)).to eq(['a.txt'])
  end

  it 'answers HEAD on a submitted review like GET' do
    Response.create!(map_id: map.id, is_submitted: true)
    head "/responses/files?map_id=#{map.id}", headers: headers
    expect(response).to have_http_status(:ok)
  end

  it 'takes no upload when the rubric has no upload question' do
    upload_item.update!(item_type: 'Text area')
    upload('a.txt')
    expect(response).to have_http_status(:forbidden)

    get "/responses/form?map_id=#{map.id}", headers: headers
    expect(JSON.parse(response.body)['accepts_files']).to be false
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

  it 'does not let one map id authorize access to another' do
    other = User.create!(username: 'rf_victim', password_digest: 'password', name: 'Victim',
                         email: 'rf_victim@example.com', role_id: student.role_id)
    member = AssignmentParticipant.create!(user_id: other.id, parent_id: assignment.id, handle: other.username)
    victim_map = ReviewResponseMap.create!(reviewer_id: member.id, reviewee_id: team.id,
                                           reviewed_object_id: assignment.id)

    ['/responses/form', '/responses/files'].each do |url|
      get "#{url}?response_map_id=#{map.id}&map_id=#{victim_map.id}", headers: headers
      expect(response).to have_http_status(:forbidden)
    end
  end

  it 'lets a member of a reviewing team use the files' do
    reviewers = AssignmentTeam.create!(name: 'Reviewing Team', parent_id: assignment.id)
    TeamsParticipant.create!(team_id: reviewers.id, participant_id: participant.id, user_id: participant.user_id)
    team_map = ReviewResponseMap.create!(reviewer_id: reviewers.id, reviewee_id: team.id,
                                         reviewed_object_id: assignment.id, reviewing_is_done_by_teams: true)

    get "/responses/files?map_id=#{team_map.id}", headers: headers
    expect(response).to have_http_status(:ok)
  end

  it 'hides files attached after the latest submission from authors, but not from the reviewer' do
    author = User.create!(username: 'rf_author2', password_digest: 'password', name: 'Author2',
                          email: 'rf_author2@example.com', role_id: student.role_id)
    member = AssignmentParticipant.create!(user_id: author.id, parent_id: assignment.id, handle: author.username)
    TeamsParticipant.create!(team_id: team.id, participant_id: member.id, user_id: author.id)
    author_headers = { 'Authorization' => "Bearer #{JsonWebToken.encode({ id: author.id })}" }
    upload('published.txt')
    Response.create!(map_id: map.id, is_submitted: true)
    File.write("#{dir}/draft.txt", 'x') # attached for a re-review, after the submission
    FileUtils.touch("#{dir}/draft.txt", mtime: Time.now + 60)

    get "/responses/files?map_id=#{map.id}", headers: author_headers
    expect(JSON.parse(response.body).map { |f| f['name'] }).to eq(['published.txt'])
    get "/download?source=attachment&map_id=#{map.id}&download=draft.txt", headers: author_headers
    expect(response).to have_http_status(:not_found)

    get "/responses/files?map_id=#{map.id}", headers: headers
    expect(JSON.parse(response.body).map { |f| f['name'] }).to eq(%w[draft.txt published.txt])
  end

  # A super admin passes the permission check without being staff, so the file check must still answer.
  it 'lists nothing, without failing, for a super admin when the review was never submitted' do
    role = Role.find_or_create_by!(name: 'Super Administrator')
    admin = User.create!(username: 'rf_super', password_digest: 'password', name: 'Super',
                         email: 'rf_super@example.com', role_id: role.id)
    upload('a.txt')

    get "/responses/files?map_id=#{map.id}",
        headers: { 'Authorization' => "Bearer #{JsonWebToken.encode({ id: admin.id })}" }

    expect(response).to have_http_status(:ok)
    expect(JSON.parse(response.body)).to eq([])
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
    get "/download?source=attachment&map_id=#{map.id}&download=a.txt", headers: author_headers
    expect(response.body).to eq('notes')

    delete "/responses/files?map_id=#{map.id}&name=a.txt", headers: author_headers
    expect(response).to have_http_status(:forbidden)
    expect(File.exist?("#{dir}/a.txt")).to be true
  end
end

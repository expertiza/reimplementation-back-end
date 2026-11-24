# frozen_string_literal: true

require 'rails_helper'
require 'json_web_token'

RSpec.describe 'Assignment participant CSV import/export', type: :request do
  include RolesHelper

  let!(:roles) { create_roles_hierarchy }
  let!(:institution) { Institution.create!(name: 'NCSU') }
  let!(:owner) { create(:user, role: roles[:instructor], institution: institution) }
  let!(:other_instructor) { create(:user, role: roles[:instructor], institution: institution) }
  let!(:student) { create(:user, role: roles[:student], institution: institution) }
  let!(:assignment) { Assignment.create!(name: 'A1', instructor_id: owner.id) }
  let!(:alice) { create(:user, username: 'alice', role: roles[:student], institution: institution) }

  def headers_for(user)
    { 'Authorization' => "Bearer #{JsonWebToken.encode({ id: user.id })}" }
  end

  def csv_upload(text)
    Rack::Test::UploadedFile.new(StringIO.new(text), 'text/csv', original_filename: 'roster.csv')
  end

  describe 'POST /assignments/:id/participants/import' do
    let(:path) { "/assignments/#{assignment.id}/participants/import" }

    it 'imports for the owning instructor' do
      post path, params: { file: csv_upload("username\nalice\n") }, headers: headers_for(owner)

      expect(response).to have_http_status(:ok)
      expect(JSON.parse(response.body)).to include('committed' => true, 'created' => 1)
    end

    it 'is idempotent' do
      2.times { post path, params: { file: csv_upload("username\nalice\n") }, headers: headers_for(owner) }

      expect(AssignmentParticipant.where(parent_id: assignment.id).count).to eq(1)
      expect(JSON.parse(response.body)).to include('created' => 0, 'skipped' => 1)
    end

    it 'returns 422 with row errors and imports nothing when a row is invalid' do
      post path, params: { file: csv_upload("username\nalice\nghost\n") }, headers: headers_for(owner)

      body = JSON.parse(response.body)
      expect(response).to have_http_status(:unprocessable_entity)
      expect(body['errors']).to contain_exactly(a_hash_including('row' => 3, 'field' => 'username'))
      expect(AssignmentParticipant.where(parent_id: assignment.id)).to be_empty
    end

    it 'supports dry_run' do
      post path, params: { file: csv_upload("username\nalice\n"), dry_run: 'true' }, headers: headers_for(owner)

      expect(JSON.parse(response.body)).to include('dry_run' => true, 'committed' => false, 'created' => 1)
      expect(AssignmentParticipant.where(parent_id: assignment.id)).to be_empty
    end

    it 'requires a file' do
      post path, headers: headers_for(owner)
      expect(response).to have_http_status(:unprocessable_entity)
    end

    it 'returns 422 for a malformed file' do
      post path, params: { file: csv_upload("username\n\"oops\n") }, headers: headers_for(owner)
      expect(response).to have_http_status(:unprocessable_entity)
    end

    it 'forbids an instructor who does not own the assignment' do
      post path, params: { file: csv_upload("username\nalice\n") }, headers: headers_for(other_instructor)

      expect(response).to have_http_status(:forbidden)
      expect(AssignmentParticipant.where(parent_id: assignment.id)).to be_empty
    end

    it 'forbids students' do
      post path, params: { file: csv_upload("username\nalice\n") }, headers: headers_for(student)
      expect(response).to have_http_status(:forbidden)
    end

    it 'requires authentication' do
      post path, params: { file: csv_upload("username\nalice\n") }
      expect(response).to have_http_status(:unauthorized)
    end

    it '404s for an unknown assignment' do
      post '/assignments/0/participants/import', params: { file: csv_upload("username\nalice\n") },
                                                 headers: headers_for(owner)
      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'GET /assignments/:id/participants/export' do
    let(:path) { "/assignments/#{assignment.id}/participants/export" }

    before { assignment.add_participant(alice) }

    it 'exports the roster as CSV for the owner' do
      get path, headers: headers_for(owner)

      expect(response).to have_http_status(:ok)
      expect(response.media_type).to eq('text/csv')
      expect(CSV.parse(response.body, headers: true).map { |r| r['username'] }).to eq(['alice'])
    end

    it 'honours the columns parameter and rejects unknown ones' do
      get path, params: { columns: 'username' }, headers: headers_for(owner)
      expect(response.body.lines.first.strip).to eq('username')

      get path, params: { columns: 'bogus' }, headers: headers_for(owner)
      expect(response).to have_http_status(:unprocessable_entity)
    end

    it 'forbids other instructors and students' do
      get path, headers: headers_for(other_instructor)
      expect(response).to have_http_status(:forbidden)
      get path, headers: headers_for(student)
      expect(response).to have_http_status(:forbidden)
    end

    it 'round-trips export -> import into another assignment owned by the same instructor' do
      get path, headers: headers_for(owner)
      csv = response.body
      target = Assignment.create!(name: 'A2', instructor_id: owner.id)

      post "/assignments/#{target.id}/participants/import", params: { file: csv_upload(csv) }, headers: headers_for(owner)
      expect(JSON.parse(response.body)).to include('created' => 1)
      post "/assignments/#{target.id}/participants/import", params: { file: csv_upload(csv) }, headers: headers_for(owner)
      expect(JSON.parse(response.body)).to include('created' => 0, 'skipped' => 1)
    end
  end

  describe 'GET /assignments/:id/participants/import_metadata' do
    it 'describes the CSV fields' do
      get "/assignments/#{assignment.id}/participants/import_metadata", headers: headers_for(owner)

      fields = JSON.parse(response.body)['fields']
      expect(fields.map { |f| f['key'] }).to include('username', 'handle', 'can_submit')
      expect(fields.find { |f| f['key'] == 'username' }).to include('required' => true)
    end
  end
end

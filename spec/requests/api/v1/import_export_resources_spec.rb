# frozen_string_literal: true

require 'rails_helper'
require 'json_web_token'

# Questionnaires, topics and teams go through the same /import/:class and /export/:class
# endpoints as the rosters; each supplies its own validation.
RSpec.describe 'CSV import/export for every resource', type: :request do
  include RolesHelper

  let!(:roles) { create_roles_hierarchy }
  let!(:institution) { Institution.create!(name: 'NCSU') }
  let!(:admin) { create(:user, role: roles[:admin], institution: institution) }
  let!(:owner) { create(:user, role: roles[:instructor], institution: institution, parent_id: admin.id) }
  let!(:other) { create(:user, role: roles[:instructor], institution: institution) }
  let!(:student) { create(:user, role: roles[:student], institution: institution) }
  let!(:ta) { create(:user, role: roles[:ta], institution: institution) }

  def headers_for(user) = { 'Authorization' => "Bearer #{JsonWebToken.encode({ id: user.id })}" }
  def csv(text) = Rack::Test::UploadedFile.new(StringIO.new(text), 'text/csv', original_filename: 'x.csv')
  def json = JSON.parse(response.body)

  def import(klass, text, user: owner, **params)
    post "/import/#{klass}", params: { csv_file: csv(text) }.merge(params), headers: headers_for(user)
  end

  def export(klass, user: owner, **params)
    post "/export/#{klass}", params: params, headers: headers_for(user)
    CSV.parse(json['file'], headers: true)
  end

  describe 'authorization' do
    it 'keeps students and TAs out of questionnaire import/export' do
      [student, ta].each do |u|
        import('Questionnaire', "name,type\nx,Review\n", user: u)
        expect(response).to have_http_status(:forbidden)
        post '/export/Questionnaire', headers: headers_for(u)
        expect(response).to have_http_status(:forbidden)
      end
    end

    it 'keeps another instructor out of an assignment\'s topics and teams' do
      a = Assignment.create!(name: 'A', instructor_id: owner.id)
      %w[ProjectTopic Team].each do |klass|
        import(klass, "name\nx\n", user: other, assignment_id: a.id)
        expect(response).to have_http_status(:forbidden)
      end
    end

    it 'rejects classes that are not supported and lists the ones that are' do
      get '/import/User', headers: headers_for(owner)
      expect(response).to have_http_status(:not_found)
      expect(json['supported']).to match_array(
        %w[AssignmentParticipant CourseParticipant Team ProjectTopic Questionnaire]
      )
    end

    it 'serves metadata for every supported class' do
      json_keys = %w[mandatory_fields optional_fields external_fields]
      DataTransferScoping::ENTITIES.each_key do |name|
        get "/import/#{name}", headers: headers_for(owner)
        expect(response).to have_http_status(:ok)
        expect(json.keys).to include(*json_keys)
        get "/export/#{name}", headers: headers_for(owner)
        expect(response).to have_http_status(:ok)
      end
    end
  end

  describe 'Questionnaire' do
    it 'imports a questionnaire for the importing instructor and exports it back' do
      import('Questionnaire', "name,type,min_item_score,max_item_score\nRubric,Review,0,5\n")
      expect(response).to have_http_status(:ok), response.body
      q = Questionnaire.find_by(name: 'Rubric')
      expect(q).to have_attributes(questionnaire_type: 'ReviewQuestionnaire', instructor_id: owner.id)

      import('Questionnaire', "name,type\nRubric,Review\n")
      expect(json).to include('created' => 0, 'skipped' => 1)
      expect(export('Questionnaire').map { |r| r['name'] }).to eq(['Rubric'])
    end

    it 'rejects an unknown questionnaire type' do
      import('Questionnaire', "name,type\nBad,Nonsense\n")
      expect(response).to have_http_status(:unprocessable_entity)
      expect(json['message']).to include('must be one of')
    end

    it 'exports only what the user may see' do
      Questionnaire.create!(name: 'Mine', instructor_id: owner.id, questionnaire_type: 'ReviewQuestionnaire',
                            min_item_score: 0, max_item_score: 5)
      Questionnaire.create!(name: 'Theirs', instructor_id: other.id, questionnaire_type: 'ReviewQuestionnaire',
                            min_item_score: 0, max_item_score: 5)
      expect(export('Questionnaire').map { |r| r['name'] }).to eq(['Mine'])
    end
  end

  describe 'ProjectTopic and Team' do
    let!(:assignment) { Assignment.create!(name: 'A1', instructor_id: owner.id, has_topics: true, has_teams: true) }

    it 'imports topics and exports them back' do
      import('ProjectTopic', "topic_identifier,topic_name,max_choosers\nT1,Graphs,2\nT2,Trees,1\n",
             assignment_id: assignment.id)
      expect(response).to have_http_status(:ok), response.body
      expect(assignment.project_topics.pluck(:topic_name)).to match_array(%w[Graphs Trees])

      import('ProjectTopic', "topic_identifier,topic_name,max_choosers\nT1,Graphs,2\n", assignment_id: assignment.id)
      expect(json).to include('created' => 0, 'skipped' => 1)
      expect(export('ProjectTopic', assignment_id: assignment.id).map { |r| r['topic_identifier'] }).to eq(%w[T1 T2])
    end

    it 'imports teams made of existing participants and rejects non-participants' do
      a = create(:user, username: 'amy', role: roles[:student])
      b = create(:user, username: 'bob', role: roles[:student])
      AssignmentParticipant.enroll(parent_id: assignment.id, user: a)
      AssignmentParticipant.enroll(parent_id: assignment.id, user: b)

      import('Team', "name,members\nTeam1,amy;bob\n", assignment_id: assignment.id)
      expect(response).to have_http_status(:ok), response.body
      expect(AssignmentTeam.find_by(name: 'Team1').participants.map { |p| p.user.username }).to match_array(%w[amy bob])
      expect(export('Team', assignment_id: assignment.id).first['members'].split(';')).to match_array(%w[amy bob])

      import('Team', "name,members\nTeam2,#{student.username}\n", assignment_id: assignment.id)
      expect(response).to have_http_status(:unprocessable_entity)
      expect(json['message']).to include('is not a participant')
      expect(AssignmentTeam.find_by(name: 'Team2')).to be_nil
    end
  end

  describe 'file handling' do
    it 'reports the real source line even after blank lines' do
      import('Questionnaire', "name,type\nGood,Review\n\nBad,Nonsense\n")
      expect(json['errors'].first['row']).to eq(4)
    end

    it 'rejects two columns that map to the same field' do
      import('Questionnaire', "name,Name,type\nA,B,Review\n")
      expect(response).to have_http_status(:unprocessable_entity)
      expect(json['error']).to match(/duplicates/)
    end

    it 'checks the file without saving when validate_only is set' do
      import('Questionnaire', "name,type\nPreview,Review\n", validate_only: true)
      expect(response).to have_http_status(:ok)
      expect(json).to include('created' => 1, 'validate_only' => true)
      expect(Questionnaire.find_by(name: 'Preview')).to be_nil
    end
  end
end

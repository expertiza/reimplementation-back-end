# frozen_string_literal: true

require 'rails_helper'
require 'json_web_token'

# Users, courses, assignments, questionnaires, items, topics and teams all go through
# the same /import/:class and /export/:class endpoints as the rosters.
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
    %w[User Course Questionnaire].each do |klass|
      it "keeps #{klass} import/export from students and TAs" do
        [student, ta].each do |u|
          import(klass, "name\nx\n", user: u)
          expect(response).to have_http_status(:forbidden)
          post "/export/#{klass}", headers: headers_for(u)
          expect(response).to have_http_status(:forbidden)
        end
      end
    end

    it 'keeps another instructor out of a questionnaire, assignment and their items/topics/teams' do
      q = Questionnaire.create!(name: 'Q', instructor_id: owner.id, questionnaire_type: 'ReviewQuestionnaire',
                                min_item_score: 0, max_item_score: 5)
      a = Assignment.create!(name: 'A', instructor_id: owner.id)
      import('Item', "txt,item_type\nHi,Criterion\n", user: other, questionnaire_id: q.id)
      expect(response).to have_http_status(:forbidden)
      %w[ProjectTopic Team].each do |klass|
        import(klass, "name\nx\n", user: other, assignment_id: a.id)
        expect(response).to have_http_status(:forbidden)
      end
    end

    it 'unknown class is a 404 and metadata works for every registered class' do
      get '/import/Nope', headers: headers_for(owner)
      expect(response).to have_http_status(:not_found)
      DataTransfer::Registry.names.each do |n|
        get "/import/#{n}", headers: headers_for(owner)
        expect(response).to have_http_status(:ok)
        get "/export/#{n}", headers: headers_for(owner)
        expect(response).to have_http_status(:ok)
      end
    end
  end

  describe 'User' do
    it 'creates users under the importer with a lower role and round-trips through export' do
      import('User',
"username,name,email,role\nnew1,New One,new1@x.com,Student\nnew2,New Two,new2@x.com,Teaching Assistant\n")
      expect(response).to have_http_status(:ok), response.body
      expect(User.find_by(username: 'new1')).to have_attributes(parent_id: owner.id, institution_id: institution.id)
      expect(User.find_by(username: 'new2').role.name).to eq('Teaching Assistant')

      table = export('User')
      expect(table.headers).not_to include('password')
      expect(table.map { |r| r['username'] }).to include('new1', 'new2')
    end

    it 'refuses to grant a role at or above the importer and rolls everything back' do
      import('User', "username,name,email,role\nok1,Ok,ok1@x.com,Student\nbad,Bad,bad@x.com,Instructor\n")
      expect(response).to have_http_status(:unprocessable_entity)
      expect(json['message']).to include("cannot assign the role 'Instructor'")
      expect(User.find_by(username: 'ok1')).to be_nil
    end

    it 'skips duplicates by default and updates only users the importer manages' do
      mine = create(:user, username: 'mine', role: roles[:student], parent_id: owner.id)
      theirs = create(:user, username: 'theirs', role: roles[:student], parent_id: other.id)
      import('User', "username,name,email\nmine,Renamed,mine@x.com\n")
      expect(mine.reload.name).not_to eq('Renamed')
      import('User', "username,name,email\nmine,Renamed,mine@x.com\n", dup_action: 'UpdateExistingRecordAction')
      expect(mine.reload.name).to eq('Renamed')
      import('User', "username,name,email\ntheirs,Hacked,t@x.com\n", dup_action: 'UpdateExistingRecordAction')
      expect(response).to have_http_status(:unprocessable_entity)
      expect(theirs.reload.name).not_to eq('Hacked')
    end

    it 'only exports users the exporter manages' do
      create(:user, username: 'mine', role: roles[:student], parent_id: owner.id)
      create(:user, username: 'theirs', role: roles[:student], parent_id: other.id)
      names = export('User').map { |r| r['username'] }
      expect(names).to include('mine')
      expect(names).not_to include('theirs')
    end
  end

  describe 'Course and Assignment' do
    it 'imports courses, then assignments inside a course, and exports both' do
      import('Course', "name,directory_path,institution\nCS517,cs517,NCSU\nCS600,,\n")
      expect(response).to have_http_status(:ok), response.body
      expect(Course.where(instructor_id: owner.id).pluck(:name)).to match_array(%w[CS517 CS600])
      expect(Course.find_by(name: 'CS600').directory_path).to eq('cs600')

      cs517 = Course.find_by(name: 'CS517')
      import('Assignment', "name,max_team_size,has_teams,private\nHW1,3,yes,false\nHW2,,,\n", course_id: cs517.id)
      expect(response).to have_http_status(:ok), response.body
      expect(Assignment.find_by(name: 'HW1')).to have_attributes(instructor_id: owner.id, course_id: cs517.id,
                                                                 max_team_size: 3, has_teams: true)

      rows = export('Assignment', course_id: cs517.id).map(&:to_h)
      expect(rows.map { |r| r['name'] }).to match_array(%w[HW1 HW2])
      expect(export('Assignment', course_id: Course.find_by(name: 'CS600').id).count).to eq(0)
    end

    it 'requires a course, rejects bad numbers, and skips duplicates' do
      course = Course.create!(name: 'C', directory_path: 'c', instructor: owner, institution: institution)
      Assignment.create!(name: 'HW1', instructor_id: owner.id, course_id: course.id)
      import('Assignment', "name\nHW9\n")
      expect(response).to have_http_status(:unprocessable_entity)
      import('Assignment', "name,max_team_size\nHW9,lots\n", course_id: course.id)
      expect(json['message']).to include('must be a whole number')
      import('Assignment', "name\nHW1\n", course_id: course.id)
      expect(json).to include('created' => 0, 'skipped' => 1)
    end

    it "does not let an instructor import into another instructor's course, nor a TA import at all" do
      theirs = Course.create!(name: 'Theirs', directory_path: 't', instructor: other, institution: institution)
      import('Assignment', "name\nHW1\n", course_id: theirs.id)
      expect(response).to have_http_status(:forbidden)
      mine = Course.create!(name: 'Mine', directory_path: 'm', instructor: owner, institution: institution)
      TaMapping.create!(user_id: ta.id, course_id: mine.id)
      import('Assignment', "name\nHW1\n", user: ta, course_id: mine.id)
      expect(response).to have_http_status(:forbidden)
      expect(Assignment.find_by(name: 'HW1')).to be_nil
    end
  end

  describe 'Questionnaire and Item' do
    it 'imports questionnaires and then their items, matching items by sequence' do
      import('Questionnaire', "name,type,min_item_score,max_item_score\nRubric,Review,0,5\n")
      expect(response).to have_http_status(:ok), response.body
      q = Questionnaire.find_by(name: 'Rubric')
      expect(q.questionnaire_type).to eq('ReviewQuestionnaire')
      expect(q.instructor_id).to eq(owner.id)

      csv = "seq,txt,item_type,weight,break_before\n1,Is it clear?,Criterion,2,false\n2,Comments,Text area,,true\n"
      import('Item', csv, questionnaire_id: q.id)
      expect(response).to have_http_status(:ok), response.body
      expect(q.items.reload.map(&:txt)).to eq(['Is it clear?', 'Comments'])

      import('Item', "seq,txt,item_type\n1,Reworded,Criterion\n", questionnaire_id: q.id,
                                                                  dup_action: 'UpdateExistingRecordAction')
      expect(json).to include('updated' => 1, 'created' => 0)
      expect(q.items.reload.first.txt).to eq('Reworded')

      table = export('Item', questionnaire_id: q.id)
      expect(table.map { |r| r['txt'] }).to eq(%w[Reworded Comments])
    end

    it 'rejects an unknown questionnaire type and an unknown item type' do
      import('Questionnaire', "name,type\nBad,Nonsense\n")
      expect(response).to have_http_status(:unprocessable_entity)
      q = Questionnaire.create!(name: 'Q', instructor_id: owner.id, questionnaire_type: 'ReviewQuestionnaire',
                                min_item_score: 0, max_item_score: 5)
      import('Item', "txt,item_type\nHi,Banana\n", questionnaire_id: q.id)
      expect(json['message']).to include('must be one of')
      expect(q.items.count).to eq(0)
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

  describe 'review feedback regressions' do
    let(:course_inst) { Institution.first }

    it 'does not let an administrator reset the password of a higher or equal role' do
      peer = create(:user, role: roles[:admin], institution: institution)
      import('User', "username,name,email,password\n#{peer.username},#{peer.name},#{peer.email},hacked123\n",
             user: admin, dup_action: 'UpdateExistingRecordAction')
      expect(response).to have_http_status(:unprocessable_entity)
      expect(peer.reload.authenticate('hacked123')).to be_falsey
    end

    it 'reports the real source line even after blank lines' do
      import('Course', "name,institution\nGood,NCSU\n\nBad,Nowhere\n")
      expect(json['errors'].first['row']).to eq(4)
    end

    it 'rejects two columns that map to the same field' do
      import('Course', "name,Name\nA,B\n")
      expect(response).to have_http_status(:unprocessable_entity)
      expect(json['error']).to match(/duplicates/)
    end

    it 'says valid rows were saved when skipping bad rows' do
      import('Course', "name,institution\nSaved,NCSU\nBad,Nowhere\n", on_error: 'skip')
      expect(Course.where(name: 'Saved')).to exist
      expect(json['message']).to include('valid rows were saved')
    end

    it 'exports items in sequence order' do
      q = Questionnaire.create!(name: 'Q', instructor_id: owner.id, questionnaire_type: 'ReviewQuestionnaire',
                                min_item_score: 0, max_item_score: 5)
      import('Item', "seq,txt,item_type\n2,Second,Criterion\n1,First,Criterion\n", questionnaire_id: q.id)
      table = export('Item', questionnaire_id: q.id)
      expect(table.map { |r| r['txt'] }).to eq(%w[First Second])
    end
  end
end

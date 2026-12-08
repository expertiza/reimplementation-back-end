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
    %w[User Course Questionnaire].each do |klass|
      it "keeps students and TAs out of #{klass} import/export" do
        [student, ta].each do |u|
          import(klass, "name\nx\n", user: u)
          expect(response).to have_http_status(:forbidden)
          post "/export/#{klass}", headers: headers_for(u)
          expect(response).to have_http_status(:forbidden)
        end
      end
    end

    it 'keeps another instructor out of an assignment\'s topics and teams and a course\'s assignments' do
      a = Assignment.create!(name: 'A', instructor_id: owner.id)
      %w[ProjectTopic Team].each do |klass|
        import(klass, "name\nx\n", user: other, assignment_id: a.id)
        expect(response).to have_http_status(:forbidden)
      end
      c = create(:course, instructor: owner, institution: institution)
      import('Assignment', "name\nx\n", user: other, course_id: c.id)
      expect(response).to have_http_status(:forbidden)
      import('Assignment', "name\nx\n", user: ta, course_id: c.id)
      expect(response).to have_http_status(:forbidden)
    end

    it 'rejects classes that are not supported and lists the ones that are' do
      get '/import/Nope', headers: headers_for(owner)
      expect(response).to have_http_status(:not_found)
      expect(json['supported']).to match_array(
        %w[AssignmentParticipant CourseParticipant User Course Assignment Team CourseTeam ProjectTopic Questionnaire]
      )
    end

    it 'serves metadata for every supported class' do
      json_keys = %w[mandatory_fields optional_fields external_fields]
      DataTransfer::ImporterExporter::ENTITIES.each_key do |name|
        get "/import/#{name}", headers: headers_for(owner)
        expect(response).to have_http_status(:ok)
        expect(json.keys).to include(*json_keys)
        get "/export/#{name}", headers: headers_for(owner)
        expect(response).to have_http_status(:ok)
      end
    end
  end

  describe 'User' do
    it 'creates users under the importer with a lower role and round-trips through export' do
      import('User', "username,name,email,role\nnew1,New One,new1@x.com,Student\n" \
                     "new2,New Two,new2@x.com,Teaching Assistant\n")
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

    it 'offers only the skip action and refuses to update users' do
      get '/import/User', headers: headers_for(owner)
      expect(json['available_actions_on_dup']).to eq(%w[SkipRecordAction])

      mine = create(:user, username: 'mine2', role: roles[:student], parent_id: owner.id)
      import('User', "username,name,email\nmine2,Renamed,mine2@x.com\n", dup_action: 'UpdateExistingRecordAction')
      expect(response).to have_http_status(:unprocessable_entity)
      expect(mine.reload.name).not_to eq('Renamed')
    end

    it 'skips usernames that already exist, so existing accounts are never changed' do
      mine = create(:user, username: 'mine', role: roles[:student], parent_id: owner.id)
      theirs = create(:user, username: 'theirs', role: roles[:student], parent_id: other.id)
      import('User', "username,name,email,password\nmine,Renamed,mine@x.com,hacked123\n" \
                     "theirs,Hacked,t@x.com,hacked123\n")
      expect(json).to include('created' => 0, 'skipped' => 2)
      expect([mine, theirs].map { |u| u.reload.name }).not_to include('Renamed', 'Hacked')
      expect(theirs.authenticate('hacked123')).to be_falsey
    end

    it 'reports an unknown role or institution by row' do
      import('User', "username,name,email,role\nu1,U,u1@x.com,Wizard\n")
      expect(json['errors'].first).to include('row' => 2, 'field' => 'role')
      import('User', "username,name,email,institution\nu2,U,u2@x.com,Nowhere\n")
      expect(json['errors'].first).to include('field' => 'institution')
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
      import('Course', "name,private\nECE517,true\nCSC316,false\n")
      expect(response).to have_http_status(:ok), response.body
      course = Course.find_by(name: 'ECE517')
      expect(course).to have_attributes(instructor_id: owner.id, private: true, directory_path: 'ece517',
                                        institution_id: institution.id)

      import('Assignment', "name,has_teams,max_team_size\nHW1,true,3\nHW2,false,\n", course_id: course.id)
      expect(response).to have_http_status(:ok), response.body
      expect(Assignment.find_by(name: 'HW1')).to have_attributes(course_id: course.id, instructor_id: owner.id,
                                                                 has_teams: true, max_team_size: 3)

      expect(export('Course').map { |r| r['name'] }).to match_array(%w[ECE517 CSC316])
      expect(export('Assignment', course_id: course.id).map { |r| r['name'] }).to eq(%w[HW1 HW2])
    end

    it 'skips existing courses and assignments, and requires an existing course for assignments' do
      import('Course', "name\nOnce\n")
      import('Course', "name\nOnce\n")
      expect(json).to include('created' => 0, 'skipped' => 1)

      import('Assignment', "name\nHW\n")
      expect(response).to have_http_status(:unprocessable_entity)
    end

    it 'only lets an instructor act for others they manage, and rejects unknown institutions' do
      import('Course', "name,instructor\nX,#{other.username}\n")
      expect(json['message']).to include('cannot import on behalf of')
      import('Course', "name,institution\nY,Nowhere\n")
      expect(json['errors'].first).to include('field' => 'institution')
    end

    it 'only exports courses the exporter manages' do
      create(:course, name: 'Mine', instructor: owner, institution: institution)
      create(:course, name: 'Theirs', instructor: other, institution: institution)
      expect(export('Course').map { |r| r['name'] }).to eq(['Mine'])
    end
  end

  describe 'Questionnaire' do
    let(:rows) do
      "name,type,min_item_score,max_item_score,seq,txt,item_type,weight,break_before\n" \
        "Rubric,Review,0,5,1,Is it clear?,Criterion,2,false\n" \
        "Rubric,,,,2,Comments,Text area,,true\n" \
        "Empty,Review,,,,,,,\n"
    end

    it 'imports one questionnaire per name with a question per row, owned by the importer' do
      import('Questionnaire', rows)
      expect(response).to have_http_status(:ok), response.body
      rubric = Questionnaire.find_by(name: 'Rubric')
      expect(rubric).to have_attributes(questionnaire_type: 'ReviewQuestionnaire', instructor_id: owner.id)
      expect(rubric.items.order(:seq).map(&:txt)).to eq(['Is it clear?', 'Comments'])
      expect(Questionnaire.find_by(name: 'Empty').items).to be_empty
    end

    it 'exports one row per question and can be imported again by someone else' do
      import('Questionnaire', rows)
      table = export('Questionnaire')
      expect(table.select { |r| r['name'] == 'Rubric' }.map { |r| r['txt'] }).to eq(['Is it clear?', 'Comments'])
      expect(table.find { |r| r['name'] == 'Empty' }['txt']).to be_nil

      post '/import/Questionnaire', params: { csv_file: csv(CSV.generate do |c|
        c << table.headers
        table.each do |r|
          c << r.fields
        end
      end) },
                                    headers: headers_for(other)
      expect(response).to have_http_status(:ok), response.body
      expect(Questionnaire.where(name: 'Rubric').count).to eq(2)
    end

    it 'skips a questionnaire that already exists together with its rows' do
      import('Questionnaire', rows)
      import('Questionnaire', rows)
      expect(json).to include('created' => 0, 'skipped' => 3)
      expect(Questionnaire.find_by(name: 'Rubric').items.count).to eq(2)
    end

    it 'rejects an unknown questionnaire or question type and saves nothing' do
      import('Questionnaire', "name,type\nBad,Nonsense\n")
      expect(json['message']).to include('must be one of')
      import('Questionnaire', "name,type,txt,item_type\nQ,Review,Hi,Banana\n")
      expect(json['errors'].first).to include('field' => 'item_type')
      expect(Questionnaire.find_by(name: 'Q')).to be_nil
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

  describe 'CourseTeam' do
    let!(:course) { create(:course, instructor: owner, institution: institution) }

    it 'imports teams into a course and exports them back' do
      a = create(:user, username: 'cam', role: roles[:student])
      CourseParticipant.enroll(parent_id: course.id, user: a)

      import('CourseTeam', "name,members\nCT1,cam\n", course_id: course.id)
      expect(response).to have_http_status(:ok), response.body
      expect(CourseTeam.find_by(name: 'CT1', parent_id: course.id).participants.map { |p| p.user.username })
        .to eq(['cam'])
      expect(export('CourseTeam', course_id: course.id).first['members']).to eq('cam')
    end
  end

  describe 'updating existing records' do
    let(:update) { { dup_action: 'UpdateExistingRecordAction' } }
    let!(:course) { create(:course, name: 'ECE517', info: 'old', instructor: owner, institution: institution) }
    let!(:assignment) { Assignment.create!(name: 'A1', instructor_id: owner.id, course_id: course.id) }

    it 'updates courses and assignments from the columns given' do
      import('Course', "name,info\nECE517,new info\n", **update)
      expect(json).to include('updated' => 1, 'created' => 0)
      expect(course.reload).to have_attributes(info: 'new info')

      import('Assignment', "name,max_team_size\nA1,4\n", course_id: course.id, **update)
      expect(json).to include('updated' => 1)
      expect(assignment.reload.max_team_size).to eq(4)

      import('Assignment', "name,max_team_size\nA1,4\n", course_id: course.id, **update)
      expect(json).to include('updated' => 0, 'skipped' => 1) # nothing changed
    end

    it 'updates topics matched by identifier' do
      assignment.project_topics.create!(topic_identifier: 'T1', topic_name: 'Old name', max_choosers: 1)
      import('ProjectTopic', "topic_identifier,topic_name,max_choosers\nT1,New name,3\n",
             assignment_id: assignment.id, **update)
      expect(json).to include('updated' => 1)
      expect(assignment.project_topics.find_by(topic_identifier: 'T1')).to have_attributes(topic_name: 'New name',
                                                                                           max_choosers: 3)
    end

    it 'adds new members to an existing team' do
      amy = create(:user, username: 'amy2', role: roles[:student])
      bob = create(:user, username: 'bob2', role: roles[:student])
      [amy, bob].each { |u| AssignmentParticipant.enroll(parent_id: assignment.id, user: u) }
      import('Team', "name,members\nT,amy2\n", assignment_id: assignment.id)

      import('Team', "name,members\nT,amy2;bob2\n", assignment_id: assignment.id, **update)
      expect(json).to include('updated' => 1, 'created' => 0)
      expect(AssignmentTeam.find_by(name: 'T').participants.map { |p| p.user.username }).to match_array(%w[amy2 bob2])
    end

    it 'updates a questionnaire and the questions at the same position, and adds new ones' do
      import('Questionnaire', "name,type,seq,txt,item_type\nRub,Review,1,Old text,Criterion\n")
      csv = "name,type,instruction_loc,seq,txt,item_type\nRub,Review,http://x,1,New text,Criterion\n" \
            "Rub,,,2,Second,Text area\n"
      import('Questionnaire', csv, **update)
      expect(response).to have_http_status(:ok), response.body
      rubric = Questionnaire.find_by(name: 'Rub')
      expect(rubric.instruction_loc).to eq('http://x')
      expect(rubric.items.order(:seq).map(&:txt)).to eq(['New text', 'Second'])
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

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
    %w[User Questionnaire].each do |klass|
      it "keeps students and TAs out of #{klass} import/export" do
        [student, ta].each do |u|
          import(klass, "name\nx\n", user: u)
          expect(response).to have_http_status(:forbidden)
          post "/export/#{klass}", headers: headers_for(u)
          expect(response).to have_http_status(:forbidden)
        end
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
      get '/import/Nope', headers: headers_for(owner)
      expect(response).to have_http_status(:not_found)
      expect(json['supported']).to match_array(
        %w[AssignmentParticipant CourseParticipant User Team CourseTeam ProjectTopic Questionnaire Item]
      )
    end

    it 'serves metadata for every supported class' do
      json_keys = %w[mandatory_fields optional_fields external_fields]
      %i[import export].each do |action|
        DataTransfer::ImporterExporter.entities_for(action).each_key do |name|
          get "/#{action}/#{name}", headers: headers_for(owner)
          expect(response).to have_http_status(:ok)
          expect(json.keys).to include(*json_keys)
        end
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

    it 'exports all generations of descendants and excludes unrelated users in the same institution' do
      child = create(:user, role: roles[:student], parent_id: owner.id)
      names = export('User', user: admin).map { |row| row['username'] }
      expect(names).to include(admin.username, owner.username, child.username)
      expect(names).not_to include(other.username)
    end

    it 'uses the same creator hierarchy for the super administrator' do
      root = create(:user, role: roles[:super_admin])
      admin.update!(parent: root)
      names = export('User', user: root).map { |row| row['username'] }
      expect(names).to include(root.username, admin.username, owner.username)
      expect(names).not_to include(other.username)
    end

    it 'requires the name header when importing user accounts' do
      import('User', "username,full_name,email\nlegacy,Legacy Name,legacy@example.com\n")
      expect(response).to have_http_status(:unprocessable_entity)
      expect(json.fetch('errors')).to include(a_hash_including('field' => 'name'))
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
    %w[/import/Assignment /export/Assignment /import/Course].each do |path|
      it "rejects metadata and transfers for #{path}" do
        get path, headers: headers_for(owner)
        expect(response).to have_http_status(:not_found)
        expect(json.fetch('supported')).not_to include(path.split('/').last)

        post path, params: { csv_file: csv("name\nExample\n") }, headers: headers_for(owner)
        expect(response).to have_http_status(:not_found)
      end
    end

    it 'serves course export metadata' do
      get '/export/Course', headers: headers_for(owner)
      expect(json.fetch('mandatory_fields')).to include('name')
    end

    it 'only exports courses the exporter manages' do
      create(:course, name: 'Mine', instructor: owner, institution: institution)
      create(:course, name: 'Theirs', instructor: other, institution: institution)
      expect(export('Course').map { |r| r['name'] }).to eq(['Mine'])
    end
  end

  describe 'Item' do
    let(:questionnaire) do
      Questionnaire.create!(name: 'Existing', instructor_id: owner.id, questionnaire_type: 'ReviewQuestionnaire',
                            min_item_score: 0, max_item_score: 5)
    end
    let(:rows) { "item number,item text,type,break_before\n3,First question,Criterion,true\n" }

    it 'imports into the selected questionnaire and respects the duplicate action' do
      get '/import/Item', headers: headers_for(owner)
      expect(json['mandatory_fields']).to match_array(%w[txt item_type])
      import('Item', rows, questionnaire_id: questionnaire.id)
      expect(json).to include('created' => 1)
      import('Item', rows, questionnaire_id: questionnaire.id)
      expect(json).to include('skipped' => 1)
      import('Item', "seq,txt,item_type\n3,Updated,Text area\n", questionnaire_id: questionnaire.id,
                                                                 dup_action: 'UpdateExistingRecordAction')
      expect(json).to include('updated' => 1)
      expect(questionnaire.items.sole).to have_attributes(seq: 3, txt: 'Updated', break_before: true)
    end

    it 'requires a destination the importer manages' do
      import('Item', rows)
      expect(response).to have_http_status(:unprocessable_entity)
      import('Item', rows, questionnaire_id: questionnaire.id, user: other)
      expect(response).to have_http_status(:forbidden)
      expect(questionnaire.items).to be_empty
    end

    it 'checks the chain of account creators for an administrator importing items' do
      manager = create(:user, role: roles[:admin], parent: admin)
      owner.update!(parent: manager)
      import('Item', rows, questionnaire_id: questionnaire.id, user: admin)
      expect(response).to have_http_status(:ok), response.body

      unrelated = create(:user, role: roles[:admin])
      import('Item', rows, questionnaire_id: questionnaire.id, user: unrelated)
      expect(response).to have_http_status(:forbidden)
    end

    it 'rolls back the file when a later item has an invalid type' do
      import('Item', "#{rows}4,Second question,Unknown,false\n", questionnaire_id: questionnaire.id)
      expect(json['errors'].first).to include('row' => 3, 'field' => 'item_type')
      expect(questionnaire.items).to be_empty
    end
  end

  describe 'Questionnaire' do
    let(:rows) do
      "name,type,min_item_score,max_item_score,Item Number,Item Text,item_type,weight,break_before\n" \
        "Rubric,Review,0,5,1,Is it clear?,Criterion,2,false\n" \
        "Rubric,,,,2,Comments,Text area,,true\n"
    end

    it 'reads settings from the first row of each questionnaire and adds one item per row' do
      import('Questionnaire', "#{rows}Feedback,Review,1,7,1,Why?,Text area,,false\n")
      expect(response).to have_http_status(:ok), response.body
      rubric = Questionnaire.find_by(name: 'Rubric')
      expect(rubric).to have_attributes(questionnaire_type: 'ReviewQuestionnaire', instructor_id: owner.id)
      expect(rubric.items.order(:seq).map(&:txt)).to eq(['Is it clear?', 'Comments'])
      expect(Questionnaire.find_by!(name: 'Feedback')).to have_attributes(min_item_score: 1, max_item_score: 7)
    end

    it 'requires item columns and rolls back the file if an item is blank' do
      import('Questionnaire', "name,type\nEmpty,Review\n")
      expect(json.fetch('errors').pluck('field')).to match_array(%w[txt item_type])
      import('Questionnaire', "#{rows}Empty,Review,,,,,,,\n")
      expect(json.fetch('errors').first).to include('row' => 4, 'field' => 'txt')
      expect(Questionnaire.where(name: %w[Rubric Empty])).to be_empty
    end

    it 'exports one row per item and can be imported again by someone else' do
      import('Questionnaire', rows)
      Questionnaire.create!(name: 'Empty', instructor_id: owner.id, questionnaire_type: 'ReviewQuestionnaire',
                            min_item_score: 0, max_item_score: 5)
      table = export('Questionnaire')
      expect(table.select { |r| r['name'] == 'Rubric' }.map { |r| r['txt'] }).to eq(['Is it clear?', 'Comments'])
      expect(table.map { |r| r['name'] }).not_to include('Empty')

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
      expect(json).to include('created' => 0, 'skipped' => 2)
      expect(Questionnaire.find_by(name: 'Rubric').items.count).to eq(2)
    end

    it 'rejects an unknown questionnaire or item type and saves nothing' do
      import('Questionnaire', "name,type,txt,item_type\nBad,Nonsense,Hi,Criterion\n")
      expect(json['message']).to include('must be one of')
      import('Questionnaire', "name,type,txt,item_type\nQ,Review,Hi,Banana\n")
      expect(json['errors'].first).to include('field' => 'item_type')
      expect(Questionnaire.find_by(name: 'Q')).to be_nil
    end

    it 'keeps both items when a new questionnaire repeats a sequence number with Skip selected' do
      get '/import/Questionnaire', headers: headers_for(owner)
      expect(json.fetch('header_lookup')).to include('question' => 'txt', 'item_text' => 'txt',
                                                     'type' => 'questionnaire_type')
      import('Questionnaire', "name,type,seq,question,item_type\nRub,Review,1,One,Criterion\nRub,,1,Two,Criterion\n")
      expect(Questionnaire.find_by!(name: 'Rub').items.pluck(:txt)).to eq(%w[One Two])
    end

    it 'includes public questionnaires from other instructors only on request' do
      import('Questionnaire', "name,type,txt,item_type,private\nMine,Review,One,Criterion,true\n")
      import('Questionnaire', "name,type,txt,item_type,private\nShared,Review,Two,Criterion,false\n" \
                              "Hidden,Review,Three,Criterion,true\n", user: other)
      expect(export('Questionnaire')['name']).to eq(['Mine'])
      expect(export('Questionnaire', include_public: true)['name']).to match_array(%w[Mine Shared])
    end

    it 'includes private questionnaires from the course instructor only for an authorized course' do
      course = create(:course, instructor: owner, institution: institution)
      import('Questionnaire', "name,type,txt,item_type,private\nMine,Review,One,Criterion,true\n")
      expect(export('Questionnaire', user: admin)['name']).to be_empty
      expect(export('Questionnaire', user: admin, course_id: course.id)['name']).to eq(['Mine'])
      post '/export/Questionnaire', params: { course_id: course.id }, headers: headers_for(other)
      expect(response).to have_http_status(:forbidden)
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
      AssignmentParticipant.find_or_add_participant(parent_id: assignment.id, user: a)
      AssignmentParticipant.find_or_add_participant(parent_id: assignment.id, user: b)

      import('Team', "name,members\nTeam1,amy;bob\n", assignment_id: assignment.id)
      expect(response).to have_http_status(:ok), response.body
      expect(AssignmentTeam.find_by(name: 'Team1').participants.map { |p| p.user.username }).to match_array(%w[amy bob])
      expect(export('Team', assignment_id: assignment.id).first['members'].split(';')).to match_array(%w[amy bob])

      elsewhere = create(:assignment)
      AssignmentParticipant.find_or_add_participant(parent_id: elsewhere.id, user: student)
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
      CourseParticipant.find_or_add_participant(parent_id: course.id, user: a)

      import('CourseTeam', "name,members\nCT1,cam\n", course_id: course.id)
      expect(response).to have_http_status(:ok), response.body
      expect(CourseTeam.find_by(name: 'CT1', parent_id: course.id).participants.map { |p| p.user.username })
        .to eq(['cam'])
      expect(export('CourseTeam', course_id: course.id).first['members']).to eq('cam')
    end
  end

  describe 'duplicate teams' do
    let(:assignment) { create(:assignment, instructor: owner, max_team_size: 1) }
    let(:team) { assignment.teams.find_by!(name: 'Alpha') }

    before do
      [student, ta, other].each { |user| assignment.add_participant(user) }
      import('Team', "name,members\nAlpha,#{student.username}\n", assignment_id: assignment.id)
    end

    it 'offers the same four options for course and assignment teams, with Skip first' do
      %w[Team CourseTeam].each do |type|
        get "/import/#{type}", headers: headers_for(owner)
        expect(json.fetch('available_actions_on_dup')).to eq(
          %w[SkipRecordAction UpdateExistingRecordAction ReplaceTeamMembersAction ChangeOffendingFieldAction]
        )
      end
      import('Team', "name,members\nAlpha,#{ta.username}\n", assignment_id: assignment.id)
      expect(json).to include('skipped' => 1)
      expect(team.participants.pluck(:user_id)).to eq([student.id])
    end

    it 'replaces every member of a full team without deleting the team' do
      original_id = team.id
      original_member = team.participants.sole
      original_member.update!(team_id: original_id)
      import('Team', "name,members\nAlpha,#{ta.username}\n", assignment_id: assignment.id,
                                                             dup_action: 'ReplaceTeamMembersAction')
      expect(json).to include('updated' => 1)
      expect(AssignmentTeam.find(original_id).participants.pluck(:user_id)).to eq([ta.id])
      expect(original_member.reload[:team_id]).to be_nil
    end

    it 'preserves the existing members if the replacement is empty or exceeds capacity' do
      ['', "#{ta.username};#{other.username}"].each do |members|
        import('Team', "name,members\nAlpha,#{members}\n", assignment_id: assignment.id,
                                                           dup_action: 'ReplaceTeamMembersAction')
        expect(response).to have_http_status(:unprocessable_entity)
        expect(json.fetch('errors').first).to include('row' => 2, 'field' => 'members')
        expect(team.reload.participants.pluck(:user_id)).to eq([student.id])
      end
    end

    it 'renames each duplicate using the next available name in the assignment' do
      import('Team', "name,members\nAlpha,#{ta.username}\nAlpha,#{other.username}\n",
             assignment_id: assignment.id, dup_action: 'ChangeOffendingFieldAction')
      expect(json).to include('created' => 2)
      expect(assignment.teams.order(:id).pluck(:name)).to eq(['Alpha', 'Alpha (2)', 'Alpha (3)'])
      expect(team.participants.pluck(:user_id)).to eq([student.id])
    end
  end

  describe 'updating existing records' do
    let(:update) { { dup_action: 'UpdateExistingRecordAction' } }
    let!(:course) { create(:course, name: 'ECE517', info: 'old', instructor: owner, institution: institution) }
    let!(:assignment) { Assignment.create!(name: 'A1', instructor_id: owner.id, course_id: course.id) }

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
      [amy, bob].each { |u| AssignmentParticipant.find_or_add_participant(parent_id: assignment.id, user: u) }
      import('Team', "name,members\nT,amy2\n", assignment_id: assignment.id)

      import('Team', "name,members\nT,amy2;bob2\n", assignment_id: assignment.id, **update)
      expect(json).to include('updated' => 1, 'created' => 0)
      expect(AssignmentTeam.find_by(name: 'T').participants.map { |p| p.user.username }).to match_array(%w[amy2 bob2])
    end

    it 'updates items by sequence number and adds new ones' do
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
      import('Questionnaire', "name,type,txt,item_type\nGood,Review,One,Criterion\n\nBad,Nonsense,Two,Criterion\n")
      expect(json['errors'].first['row']).to eq(4)
    end

    it 'reports the start of a multiline record and the physical line of the next error' do
      import('Questionnaire', "name,type,txt,item_type\r\n\"First\r\nitem\",Nonsense,One,Criterion\r\n" \
                              "\r\nNext,Nonsense,Two,Criterion")
      expect(json.fetch('errors').pluck('row')).to eq([2, 5])
    end

    it 'rejects two columns that map to the same field' do
      import('Questionnaire', "name,Name,type\nA,B,Review\n")
      expect(response).to have_http_status(:unprocessable_entity)
      expect(json['error']).to match(/duplicates/)
    end

    it 'checks the file without saving when validate_only is set' do
      import('Questionnaire', "name,type,txt,item_type\nPreview,Review,One,Criterion\n", validate_only: true)
      expect(response).to have_http_status(:ok)
      expect(json).to include('created' => 1, 'validate_only' => true)
      expect(Questionnaire.find_by(name: 'Preview')).to be_nil
    end
  end
end

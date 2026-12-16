# frozen_string_literal: true

require 'rails_helper'
require 'json_web_token'

RSpec.describe 'Generic CSV import/export (/import/:class, /export/:class)', type: :request do
  include RolesHelper

  let!(:roles) { create_roles_hierarchy }
  let!(:institution) { Institution.create!(name: 'NCSU') }
  let!(:owner) { create(:user, role: roles[:instructor], institution: institution) }
  let!(:other_instructor) { create(:user, role: roles[:instructor], institution: institution) }
  let!(:student) { create(:user, role: roles[:student], institution: institution) }
  let!(:ta) { create(:user, role: roles[:ta], institution: institution) }
  let!(:assignment) { Assignment.create!(name: 'A1', instructor_id: owner.id) }
  let!(:course) { create(:course, instructor: owner, institution: institution) }
  let!(:alice) { create(:user, username: 'alice', role: roles[:student], institution: institution) }

  def headers_for(user)
    { 'Authorization' => "Bearer #{JsonWebToken.encode({ id: user.id })}" }
  end

  def csv_upload(text)
    Rack::Test::UploadedFile.new(StringIO.new(text), 'text/csv', original_filename: 'roster.csv')
  end

  def json = JSON.parse(response.body)

  # Both roster types go through the same endpoints, so run the same expectations.
  [
    ['AssignmentParticipant', :assignment_id, :assignment, AssignmentParticipant],
    ['CourseParticipant', :course_id, :course, CourseParticipant]
  ].each do |klass_name, scope_param, scope_fn, model|
    describe klass_name do
      let(:scope) { public_send(scope_fn) }
      let(:scope_params) { { scope_param => scope.id } }
      let(:import_path) { "/import/#{klass_name}" }
      let(:export_path) { "/export/#{klass_name}" }
      let(:enrolled) { model.where(parent_id: scope.id) }

      describe 'GET metadata' do
        it 'returns the shape the modals read' do
          get import_path, headers: headers_for(owner)
          expect(response).to have_http_status(:ok)
          expect(json).to include('mandatory_fields' => ['username'],
                                  'external_fields' => %w[name email role parent email_on_review
                                                          email_on_submission institution])
          expect(json['available_actions_on_dup']).to eq(%w[SkipRecordAction UpdateExistingRecordAction])

          get export_path, headers: headers_for(owner)
          expect(json).to include('mandatory_fields' => ['username'],
                                  'external_fields' => %w[name email role parent email_on_review email_on_submission
                                                          institution])
        end

        it 'is forbidden to students' do
          get import_path, headers: headers_for(student)
          expect(response).to have_http_status(:forbidden)
        end
      end

      describe 'POST import' do
        def post_import(user, text, extra = {})
          post import_path, params: { csv_file: csv_upload(text) }.merge(scope_params).merge(extra),
                            headers: headers_for(user)
        end

        it 'automatically creates a student account and adds the new participant' do
          csv = "username,name,email\nbrandnew,Brand New,brandnew@example.com\n"

          post_import(owner, csv)
          expect(response).to have_http_status(:ok)
          expect(json).to include('created' => 1, 'users_created' => 1)
          expect(json['message']).to match(/1 new user accounts/)
          expect(enrolled.joins(:user).where(users: { username: 'brandnew' })).to exist
        end

        it 'only lets instructors create accounts' do
          TaMapping.create!(user_id: ta.id, course_id: course.id)
          scope.update!(course_id: course.id) if scope.is_a?(Assignment) # TA manages it via the course
          post_import(ta, "username,name,email\nbrandnew,Brand New,brandnew@example.com\n")

          expect(response).to have_http_status(:forbidden)
          expect(User.find_by(username: 'brandnew')).to be_nil
        end

        it 'imports for the owning instructor and returns a message' do
          post_import(owner, "username\nalice\n", use_headers: 'true')

          expect(response).to have_http_status(:ok)
          expect(json).to include('committed' => true, 'created' => 1)
          expect(json['message']).to match(/1 created/)
        end

        it 'accepts a header-less file with ordered_fields' do
          post_import(owner, "alice\n", use_headers: 'false', ordered_fields: ['username'].to_json)

          expect(json).to include('created' => 1)
          expect(enrolled.count).to eq(1)
        end

        it 'creates no duplicates on repeated imports' do
          2.times { post_import(owner, "username\nalice\n") }

          expect(enrolled.count).to eq(1)
          expect(json).to include('created' => 0, 'skipped' => 1)
        end

        it 'skips an existing participant by default and updates it with UpdateExistingRecordAction' do
          post_import(owner, "username,can_submit\nalice,true\n")
          post_import(owner, "username,can_submit\nalice,false\n")
          expect(json).to include('skipped' => 1)
          expect(enrolled.reload.first.can_submit).to be true

          post_import(owner, "username,can_submit\nalice,false\n", dup_action: 'UpdateExistingRecordAction')
          expect(json).to include('updated' => 1, 'created' => 0)
          expect(enrolled.reload.first.can_submit).to be false
        end

        it 'rejects an unknown duplicate action' do
          post_import(owner, "username\nalice\n", dup_action: 'DeleteEverything')
          expect(response).to have_http_status(:unprocessable_entity)
        end

        it 'returns 422 with row errors and imports nothing when a row is invalid' do
          post_import(owner, "username\nalice\nghost\n")

          expect(response).to have_http_status(:unprocessable_entity)
          expect(json['errors']).to contain_exactly(a_hash_including('row' => 3, 'field' => 'name'))
          expect(json['message']).to match(/nothing was saved.*row 3/)
          expect(enrolled).to be_empty
        end

        it 'supports validate_only' do
          post_import(owner, "username\nalice\n", validate_only: 'true')

          expect(response).to have_http_status(:ok)
          expect(json).to include('validate_only' => true, 'committed' => false)
          expect(enrolled).to be_empty
        end

        it 'rejects bad input with 422' do
          post import_path, params: scope_params, headers: headers_for(owner)
          expect(response).to have_http_status(:unprocessable_entity)

          post_import(owner, "username\n\"oops\n")
          expect(response).to have_http_status(:unprocessable_entity)

          post_import(owner, "username\nalice\n", dup_action: 'Nope')
          expect(response).to have_http_status(:unprocessable_entity)

          post_import(owner, "alice\n", use_headers: 'false', ordered_fields: 'not json')
          expect(response).to have_http_status(:unprocessable_entity)
        end

        it 'requires the scoping id to exist' do
          post import_path, params: { csv_file: csv_upload("username\nalice\n") }, headers: headers_for(owner)
          expect(response).to have_http_status(:unprocessable_entity)

          post import_path, params: { csv_file: csv_upload("username\nalice\n"), scope_param => 0 },
                            headers: headers_for(owner)
          expect(response).to have_http_status(:unprocessable_entity)
        end

        it 'forbids another instructor and students, and writes nothing' do
          post_import(other_instructor, "username\nalice\n")
          expect(response).to have_http_status(:forbidden)
          post_import(student, "username\nalice\n")
          expect(response).to have_http_status(:forbidden)
          expect(enrolled).to be_empty
        end

        it 'requires authentication' do
          post import_path, params: { csv_file: csv_upload("username\nalice\n") }.merge(scope_params)
          expect(response).to have_http_status(:unauthorized)
        end
      end

      describe 'POST export' do
        before { scope.add_participant(alice) }

        def post_export(user, extra = {})
          post export_path, params: scope_params.merge(extra), headers: headers_for(user)
        end

        it 'returns {message, file} with all columns by default' do
          post_export(owner)

          expect(response).to have_http_status(:ok)
          expect(json['message']).to be_present
          rows = CSV.parse(json['file'], headers: true)
          expect(rows.headers).to start_with('username', 'name', 'email')
          expect(rows.map { |r| r['username'] }).to eq(['alice'])
        end

        it 'honours ordered_fields and rejects unknown ones' do
          post_export(owner, ordered_fields: %w[handle username].to_json)
          expect(json['file'].lines.first.strip).to eq('handle,username')

          post_export(owner, ordered_fields: ['bogus'].to_json)
          expect(response).to have_http_status(:unprocessable_entity)
        end

        it 'forbids other instructors and students' do
          post_export(other_instructor)
          expect(response).to have_http_status(:forbidden)
          post_export(student)
          expect(response).to have_http_status(:forbidden)
        end

        it 'round-trips: exporting then importing into a fresh scope enrolls everyone once' do
          post_export(owner)
          csv = json['file']
          fresh = if klass_name == 'CourseParticipant'
                    create(:course, instructor: owner,
                                    institution: institution)
                  else
                    Assignment.create!(
                  name: 'A2', instructor_id: owner.id
                  )
                  end

          2.times do
            post import_path, params: { csv_file: csv_upload(csv), scope_param => fresh.id },
                              headers: headers_for(owner)
            expect(response).to have_http_status(:ok)
          end
          expect(model.where(parent_id: fresh.id).count).to eq(1)
          expect(json).to include('created' => 0, 'skipped' => 1)
        end
      end
    end
  end

  describe 'teaching assistants' do
    before { TaMapping.create!(user_id: ta.id, course_id: course.id) }

    it 'can add an existing user to an assignment without creating an account' do
      assignment.update!(course: course)
      post '/import/AssignmentParticipant',
           params: { assignment_id: assignment.id, csv_file: csv_upload("username\nalice\n") },
           headers: headers_for(ta)
      expect(response).to have_http_status(:ok)
      expect(json).to include('created' => 1, 'users_created' => 0)
    end

    it 'may export a course roster but not import into it' do
      post '/export/CourseParticipant', params: { course_id: course.id }, headers: headers_for(ta)
      expect(response).to have_http_status(:ok)

      post '/import/CourseParticipant', params: { course_id: course.id, csv_file: csv_upload("username\nalice\n") },
                                        headers: headers_for(ta)
      expect(response).to have_http_status(:forbidden)
    end
  end

  it 'returns 404 for an unsupported class' do
    get '/import/Bogus', headers: headers_for(owner)
    expect(response).to have_http_status(:not_found)
    expect(json['supported']).to include('AssignmentParticipant', 'CourseParticipant')
  end
end

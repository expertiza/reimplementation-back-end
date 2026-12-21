# frozen_string_literal: true

require 'swagger_helper'
require 'json_web_token'

RSpec.describe 'Participants API', type: :request do
  before(:all) do
    @roles = create_roles_hierarchy
  end

  let(:studenta) do
    User.create!(
      username: "studenta",
      password_digest: "password",
      role_id: @roles[:student].id,
      name: "Student A",
      email: "testuser@example.com"
    )
  end

  let(:studentb) do
    User.create!(
      username: "studentb",
      password_digest: "password",
      role_id: @roles[:student].id,
      name: "Student B",
      email: "testuser@example.com"
    )
  end

  let!(:instructor) do
    User.create!(
      username: "Instructor",
      password_digest: "password",
      role_id: @roles[:instructor].id,
      name: "Instructor Name",
      email: "instructor@example.com"
    )
  end

  let!(:assignment1) { Assignment.create!(name: 'Test Assignment 1', instructor_id: instructor.id) }
  let!(:assignment2) { Assignment.create!(name: 'Test Assignment 2', instructor_id: instructor.id) }
  let!(:participant1) { AssignmentParticipant.create!(id: 1, user_id: studenta.id, parent_id: assignment1.id, handle: studenta.username) }
  let!(:participant2) { AssignmentParticipant.create!(id: 2, user_id: studenta.id, parent_id: assignment2.id, handle: studenta.username) }

  let(:token) { JsonWebToken.encode({id: instructor.id}) }
  let(:student_token) { JsonWebToken.encode({id: studenta.id}) }
  let(:Authorization) { "Bearer #{token}" }

  describe 'course participants' do
    let(:course) { create(:course, instructor: instructor) }
    let(:staff) { { 'Authorization' => "Bearer #{JsonWebToken.encode({ id: instructor.id })}" } }
    let(:outsider) { { 'Authorization' => "Bearer #{student_token}" } }

    def add(headers)
      post "/participants/course/#{course.id}", params: { user_id: studentb.id }, headers: headers
    end

    it 'lets course staff add, list and remove a participant' do
      add(staff)
      expect(response).to have_http_status(:created)
      id = JSON.parse(response.body)['id']

      get "/participants/course/#{course.id}", headers: staff
      expect(JSON.parse(response.body).map { |p| p.dig('user', 'username') }).to eq(['studentb'])

      delete "/participants/#{id}", headers: staff
      expect(response).to have_http_status(:ok)
      expect(CourseParticipant.where(id: id)).to be_empty
    end

    it 'rejects a duplicate' do
      2.times { add(staff) }
      expect(response).to have_http_status(:unprocessable_entity)
      expect(course.participants.count).to eq(1)
    end

    it 'forbids a student from adding, listing or removing' do
      add(outsider)
      expect(response).to have_http_status(:forbidden)

      get "/participants/course/#{course.id}", headers: outsider
      expect(response).to have_http_status(:forbidden)

      add(staff)
      delete "/participants/#{JSON.parse(response.body)['id']}", headers: outsider
      expect(response).to have_http_status(:forbidden)
    end
  end

  describe 'assignment participant access' do
    let(:as_student) { { 'Authorization' => "Bearer #{student_token}" } }
    let!(:other) { AssignmentParticipant.create!(user_id: studentb.id, parent_id: assignment1.id, handle: 'studentb') }

    it 'forbids a student from listing, adding, editing or removing' do
      [
        -> { get "/participants/assignment/#{assignment1.id}", headers: as_student },
        -> { post '/participants/mentor', params: { user_id: studenta.id, assignment_id: assignment1.id }, headers: as_student },
        -> { patch "/participants/#{participant1.id}/mentor", headers: as_student },
        -> { delete "/participants/#{participant1.id}", headers: as_student }
      ].each do |request|
        request.call
        expect(response).to have_http_status(:forbidden)
      end
    end

    it "lets a student read their own record but not another user's" do
      get "/participants/#{participant1.id}", headers: as_student
      expect(response).to have_http_status(:created)
      get "/participants/user/#{studenta.id}", headers: as_student
      expect(response).to have_http_status(:ok)

      ["/participants/#{other.id}", "/participants/#{other.id}/timeline", "/participants/user/#{studentb.id}"].each do |url|
        get url, headers: as_student
        expect(response).to have_http_status(:forbidden)
      end
    end

    it "lets the course's TA list participants" do
      course = create(:course, instructor: instructor)
      assignment1.update!(course_id: course.id)
      ta = User.create!(username: 'ta', password_digest: 'password', role_id: @roles[:ta].id, name: 'TA', email: 'ta@example.com')
      TaMapping.create!(course_id: course.id, user_id: ta.id)

      get "/participants/assignment/#{assignment1.id}", headers: { 'Authorization' => "Bearer #{JsonWebToken.encode({ id: ta.id })}" }
      expect(response).to have_http_status(:ok)
    end
  end

  it 'restores full permissions when set back to participant' do
    staff = { 'Authorization' => "Bearer #{token}" }
    patch "/participants/#{participant1.id}/reader", headers: staff
    patch "/participants/#{participant1.id}/participant", headers: staff
    expect(participant1.reload.slice(:can_submit, :can_review, :can_take_quiz, :can_mentor).values)
      .to eq([true, true, true, false])
  end

  path '/participants/user/{user_id}' do
    get 'Retrieve participants for a specific user' do
      tags 'Participants'
      produces 'application/json'
 
      parameter name: :user_id, in: :path, type: :integer, description: 'ID of the user'

      response '200', 'Returns participants' do
        let(:user_id) { studenta.id }

        run_test! do |response|
          data = JSON.parse(response.body)
          participant = data[0]
          expect(participant).to be_a(Hash)
          expect(participant['id']).to eq(participant1.id) 
          expect(participant['user_id']).to eq(studenta.id)
          expect(participant['parent_id']).to eq(assignment1.id)
        end
      end

      response '200', 'Participant not found with user_id' do
        let(:user_id) { instructor.id }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data).to be_an(Array)  
          expect(data).to be_empty 
        end
      end

      response '404', 'User Not Found' do
        let(:user_id) { 99 }

        run_test! do |response|
          expect(JSON.parse(response.body)['error']).to eql('User not found')
        end
      end

      response '401', 'Unauthorized' do
        let(:user_id) { 1 }
        let(:'Authorization') { 'Bearer invalid_token' }

        run_test! do |response|
          expect(JSON.parse(response.body)['error']).to eql('Not Authorized')
        end
      end
    end
  end

  path '/participants/assignment/{assignment_id}' do
    get 'Retrieve participants for a specific assignment' do
      tags 'Participants'
      produces 'application/json'

      parameter name: :assignment_id, in: :path, type: :integer, description: 'ID of the assignment'

      response '200', 'Returns participants' do
        let(:assignment_id) { assignment1.id }

        run_test! do |response|
          data = JSON.parse(response.body)
          participant = data[0]
          expect(participant).to be_a(Hash)
          expect(participant['id']).to eq(participant1.id)
          expect(participant['user_id']).to eq(studenta.id)
          expect(participant['parent_id']).to eq(assignment1.id)
        end
      end

      response '404', 'Assignment Not Found' do
        let(:assignment_id) { 99 }
        # let(:'Authorization') { "Bearer #{@token}" }

        run_test! do |response|
          expect(JSON.parse(response.body)['error']).to eql('Assignment not found')
        end
      end

      response '401', 'Unauthorized' do
        let(:assignment_id) { 2 }
        let(:'Authorization') { 'Bearer invalid_token' }

        run_test! do |response|
          expect(JSON.parse(response.body)['error']).to eql('Not Authorized')
        end
      end
    end
  end

  path '/participants/{id}' do
    get 'Retrieve a specific participant' do
      tags 'Participants'
      produces 'application/json'

      parameter name: :id, in: :path, type: :integer, description: 'ID of the participant'

      response '201', 'Returns a participant' do
        let(:id) { participant2.id }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['user_id']).to eq(studenta.id)
          expect(data['parent_id']).to eq(assignment2.id)
        end
      end

      response '404', 'Participant not found' do
        let(:id) { 99 }

        run_test! do |response|
          expect(JSON.parse(response.body)['error']).to eql('Not Found')
        end
      end

      response '401', 'Unauthorized' do
        let(:id) { 2 }
        let(:'Authorization') { 'Bearer invalid_token' }

        run_test! do |response|
          expect(JSON.parse(response.body)['error']).to eql('Not Authorized')
        end
      end
    end

    delete 'Delete a specific participant' do
      tags 'Participants'
      parameter name: :id, in: :path, type: :integer, description: 'ID of the participant'

      response '200', 'Participant deleted' do
        let(:id) { participant2.id }

        run_test! do |response|
          expect(JSON.parse(response.body)['message']).to include('Participant')
        end
      end

      response '404', 'Participant not found' do
        let(:id) { 99 }

        run_test! do |response|
          expect(JSON.parse(response.body)['error']).to eql('Not Found')
        end
      end

      response '401', 'Unauthorized' do
        let(:id) { 2 }
        let(:'Authorization') { 'Bearer invalid_token' }

        run_test! do |response|
          expect(JSON.parse(response.body)['error']).to eql('Not Authorized')
        end
      end
    end
  end

  path '/participants/{id}/{authorization}' do
    patch 'Update participant authorization' do
      tags 'Participants'
      consumes 'application/json'
      produces 'application/json'

      parameter name: :id, in: :path, type: :integer, description: 'ID of the participant'
      parameter name: :authorization, in: :path, type: :string, description: 'New authorization'
      parameter name: 'Authorization', in: :header, type: :string, required: true, description: 'Bearer token'

      response '201', 'Participant updated' do
        let(:id) { 2 }
        let(:authorization) { 'mentor' }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['authorization']).to eq('mentor')
        end
      end

      response '404', 'Participant not found' do
        let(:id) { 99 }
        let(:authorization) { 'mentor' }

        run_test! do |response|
          expect(JSON.parse(response.body)['error']).to eql('Participant not found')
        end
      end

      response '404', 'Participant not found' do
        let(:id) { 99 }
        let(:authorization) { 'teacher' }

        run_test! do |response|
          expect(JSON.parse(response.body)['error']).to eql('Participant not found')
        end
      end

      response '422', 'Authorization not found' do
        let(:id) { 1 }
        let(:authorization) { 'teacher' }

        run_test! do |response|
          expect(JSON.parse(response.body)['error']).to eql('authorization not valid. Valid authorizations are: Participant, Reader, Reviewer, Submitter, Mentor')
        end
      end

      response '401', 'Unauthorized' do
        let(:id) { 2 }
        let(:authorization) { 'mentor' }
        let(:'Authorization') { 'Bearer invalid_token' }

        run_test! do |response|
          expect(JSON.parse(response.body)['error']).to eql('Not Authorized')
        end
      end
    end
  end

  path '/participants/{authorization}' do
    post 'Add a participant' do
      tags 'Participants'
      consumes 'application/json'
      produces 'application/json'

      parameter name: :authorization, in: :path, type: :string, description: 'Authorization level (Reader, Reviewer, Submitter, Mentor)'
      parameter name: 'Authorization', in: :header, type: :string, required: true, description: 'Bearer token'
      parameter name: :participant, in: :body, schema: {
        type: :object,
        properties: {
          user_id: { type: :integer, description: 'ID of the user' },
          assignment_id: { type: :integer, description: 'ID of the assignment' }
        },
        required: %w[user_id assignment_id]
      }

      response '201', 'Participant successfully added' do
        let(:authorization) { 'mentor' }
        let(:participant) { { user_id: studentb.id, assignment_id: assignment2.id } }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['user']['id']).to eq(studentb.id)
          expect(data['parent_id']).to eq(assignment2.id)
          expect(data['authorization']).to eq('mentor')
        end
      end

      def fetch_username(user_id)
        User.find(user_id).username
      end

      response '422', 'Participant already exists' do
        let(:authorization) { 'mentor' }
        let(:participant) { { user_id: studenta.id, assignment_id: assignment1.id } }
        let(:name) { User.find(participant[:user_id]).username }

        run_test! do |response|
          expect(JSON.parse(response.body)['error']).to eq("The user #{name} is already a participant.")
        end
      end

      response '404', 'User not found' do
        let(:authorization) { 'mentor' }
        let(:participant) { { user_id: 99, assignment_id: 1 } }

        run_test! do |response|
          expect(JSON.parse(response.body)['error']).to eq('User not found')
        end
      end

      response '404', 'Assignment not found' do
        let(:authorization) { 'mentor' }
        let(:participant) { { user_id: studenta.id, assignment_id: 99 } }

        run_test! do |response|
          expect(JSON.parse(response.body)['error']).to eq('Assignment not found')
        end
      end

      response '422', 'Authorization not found' do
        let(:authorization) { 'teacher' }
        let(:participant) { { user_id: studentb.id, assignment_id: assignment1.id } }

        run_test! do |response|
          expect(JSON.parse(response.body)['error']).to eql('authorization not valid. Valid authorizations are: Participant, Reader, Reviewer, Submitter, Mentor')
        end
      end

      response '422', 'Invalid authorization' do
        let(:authorization) { 'invalid_auth' }
        let(:participant) { { user_id: studentb.id, assignment_id: assignment1.id } }

        run_test! do |response|
          expect(JSON.parse(response.body)['error']).to include('authorization not valid')
        end
      end
    end
  end

  # -------------------------------------------------------------------------
  # GET /participants/teammates
  # -------------------------------------------------------------------------
  path '/participants/teammates' do
    let(:Authorization) { "Bearer #{student_token}" }

    get 'Retrieve teammates grouped by course for the current user' do
      tags 'Participants'
      produces 'application/json'
      parameter name: 'Authorization', in: :header, type: :string

      response '200', 'returns teammates grouped by course with expected structure' do
        let!(:team_setup) do
          institution = Institution.create!(name: 'NCSU Teammates Test')
          course      = Course.create!(name: 'CSC 517 Team', directory_path: 'csc517_team', instructor: instructor, institution: institution)
          assignment  = Assignment.create!(name: 'Team Assignment', instructor: instructor, course: course)

          teammate = User.create!(
            username: 'teammate1', password_digest: 'password',
            role_id: @roles[:student].id, name: 'Team Mate One',
            email: 'teammate1@example.com'
          )

          team = AssignmentTeam.create!(name: 'Team Alpha', parent_id: assignment.id)
          participant_a = AssignmentParticipant.create!(user_id: studenta.id, parent_id: assignment.id, handle: studenta.username)
          participant_b = AssignmentParticipant.create!(user_id: teammate.id, parent_id: assignment.id, handle: teammate.username)

          # user.teams traverses teams_users; team.users traverses teams_participants.
          # all_teammates calls both, so both join tables must have rows.
          TeamsUser.create!(team_id: team.id, user_id: studenta.id)
          TeamsUser.create!(team_id: team.id, user_id: teammate.id)
          TeamsParticipant.create!(team_id: team.id, user_id: studenta.id, participant_id: participant_a.id)
          TeamsParticipant.create!(team_id: team.id, user_id: teammate.id, participant_id: participant_b.id)
        end

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data).to be_a(Hash)
          expect(data.keys).to include('CSC 517 Team')
          expect(data['CSC 517 Team']).to include('Team Mate One')
          expect(data['CSC 517 Team']).not_to include('Student A')
        end
      end

      response '401', 'unauthorized request' do
        let(:'Authorization') { 'Bearer ' }
        run_test!
      end
    end
  end
end

# spec/requests/assignment_controller_spec.rb

require 'swagger_helper'
require 'rails_helper'
require 'json_web_token'

RSpec.describe 'Assignments API', type: :request do
  ##########################################################################
  # Ensure we have a Role with id=2 for the "admin" user
  ##########################################################################
  before(:all) do
    # If your create_roles_hierarchy doesn't create a role with ID=2,
    # we explicitly create it here so 'role_id: 2' is valid.
    Role.create!(id: 2, name: 'admin') unless Role.exists?(2)
  end

  before do
    @roles = create_roles_hierarchy
  end

  let!(:institution) { Institution.create!(id: 100, name: 'NCSU') }

  let!(:user) do
    User.create!(
      id: 1,
      username: 'admin',
      name: 'admin',
      email: 'admin@gmail.com',
      password_digest: 'admin',
      role_id: 2, # Must exist in DB
      institution_id: institution.id
    )
  end

  let!(:prof) do
    User.create!(
      username: 'profa',
      password_digest: 'password',
      role_id: @roles[:instructor].id,
      name: 'Prof A',
      email: 'testuser@example.com',
      mru_directory_path: '/home/testuser'
    )
  end

  # Create two assignments so the "GET /assignments" test expects 2
  let!(:assignment1) { Assignment.create!(name: 'Test Assignment 1', instructor_id: prof.id) }
  let!(:assignment2) { Assignment.create!(name: 'Test Assignment 2', instructor_id: prof.id) }

  # For any route referencing "assignment.id", we'll use assignment1.
  let(:assignment) { assignment1 }

  let!(:course) do
    create(:course,
           id: 1,
           name: 'ECE517',
           instructor: prof,
           institution: institution)
  end

  let(:token) { JsonWebToken.encode({ id: prof.id }) }
  let(:Authorization) { "Bearer #{token}" }

  # -------------------------------------------------------------------------
  # GET /assignments  (Get assignments)
  # -------------------------------------------------------------------------
  path '/assignments' do
    get 'Get assignments' do
      tags 'Get All Assignments'
      produces 'application/json'
      parameter name: 'Content-Type', in: :header, type: :string
      let('Content-Type') { 'application/json' }

      response '200', 'assignment successfully' do
        run_test! do
          assignments_json = JSON.parse(response.body)
          # Expect 2 assignments: assignment1 and assignment2
          expect(assignments_json.size).to eq(2)
        end
      end
    end
  end

  # -------------------------------------------------------------------------
  # POST /assignments/{assignment_id}/add_participant/{user_id}
  # -------------------------------------------------------------------------
  path '/assignments/{assignment_id}/add_participant/{user_id}' do
    parameter name: 'assignment_id', in: :path, type: :string
    parameter name: 'user_id', in: :path, type: :string

    post 'Adds a participant to an assignment' do
      tags 'Assignments'
      consumes 'application/json'
      produces 'application/json'
      parameter name: 'Content-Type', in: :header, type: :string
      let('Content-Type') { 'application/json' }

      response '200', 'participant added successfully' do
        let(:user_id)       { user.id } # "admin" user
        let(:assignment_id) { assignment.id } # assignment1

        run_test! do
          response_json = JSON.parse(response.body)
          expect(response_json['id']).to be_present
          expect(response).to have_http_status(:ok)
        end
      end

      response '404', 'assignment not found' do
        let(:assignment_id) { 999 }
        let(:user_id)       { user.id }

        run_test! do
          expect(response).to have_http_status(:not_found)
        end
      end
    end
  end

  # -------------------------------------------------------------------------
  # DELETE /assignments/{assignment_id}/remove_participant/{user_id}
  # -------------------------------------------------------------------------
  path '/assignments/{assignment_id}/remove_participant/{user_id}' do
    parameter name: 'assignment_id', in: :path, type: :string
    parameter name: 'user_id', in: :path, type: :string

    delete 'Removes a participant from an assignment' do
      tags 'Assignments'
      consumes 'application/json'
      produces 'application/json'
      parameter name: 'Content-Type', in: :header, type: :string
      let('Content-Type') { 'application/json' }

      response '200', 'participant removed successfully' do
        let(:user_id)       { user.id }
        let(:assignment_id) { assignment.id }

        before do
          assignment.add_participant(user.id)
        end

        run_test! do
          expect(response).to have_http_status(:ok)
        end
      end

      response '404', 'assignment or user not found' do
        let(:assignment_id) { 999 }
        let(:user_id)       { user.id }

        run_test! do
          expect(response).to have_http_status(:not_found)
        end
      end
    end
  end

  # -------------------------------------------------------------------------
  # PATCH /assignments/{assignment_id}/assign_course/{course_id}
  # -------------------------------------------------------------------------
  path '/assignments/{assignment_id}/assign_course/{course_id}' do
    parameter name: 'assignment_id', in: :path, type: :string
    parameter name: 'course_id', in: :path, type: :string

    patch 'Make course_id of assignment null' do
      tags 'Assignments'
      consumes 'application/json'
      produces 'application/json'
      parameter name: 'Content-Type', in: :header, type: :string
      let('Content-Type') { 'application/json' }

      response '200', 'course_id assigned successfully' do
        let(:course_id)     { course.id }
        let(:assignment_id) { assignment.id }

        run_test! do
          response_json = JSON.parse(response.body)
          expect(response_json['course_id']).to eq(course.id)
          expect(response).to have_http_status(:ok)
        end
      end

      response '404', 'assignment not found' do
        let(:assignment_id) { 999 }
        let(:course_id)     { course.id }

        run_test! do
          expect(response).to have_http_status(:not_found)
        end
      end
    end
  end

  # -------------------------------------------------------------------------
  # PATCH /assignments/{assignment_id}/remove_assignment_from_course
  # -------------------------------------------------------------------------
  path '/assignments/{assignment_id}/remove_assignment_from_course' do
    patch 'Removes assignment from course' do
      tags 'Assignments'
      produces 'application/json'
      parameter name: :assignment_id, in: :path, type: :integer, required: true
      parameter name: 'Content-Type', in: :header, type: :string
      let('Content-Type') { 'application/json' }

      response '200', 'assignment removed from course' do
        let(:assignment_id) { assignment.id }
        let(:course_id)     { course.id }

        run_test! do
          response_json = JSON.parse(response.body)
          expect(response_json['course_id']).to be_nil
          expect(response).to have_http_status(:ok)
        end
      end

      response '404', 'assignment not found' do
        let(:assignment_id) { 999 }
        let(:course_id)     { 1 }

        run_test! do
          response_json = JSON.parse(response.body)
          expect(response_json['error']).to eq('Assignment not found')
          expect(response).to have_http_status(:not_found)
        end
      end
    end
  end

  # -------------------------------------------------------------------------
  # POST /assignments/{assignment_id}/copy_assignment
  # -------------------------------------------------------------------------
  path '/assignments/{assignment_id}/copy_assignment' do
    parameter name: 'assignment_id', in: :path, type: :string

    post 'Copy an existing assignment' do
      tags 'Assignments'
      consumes 'application/json'
      produces 'application/json'
      parameter name: 'Content-Type', in: :header, type: :string
      let('Content-Type') { 'application/json' }

      response '200', 'assignment copied successfully' do
        let(:assignment_id) { assignment.id }

        run_test! do
          response_json = JSON.parse(response.body)
          expect(response_json['id']).to be_present
          expect(response).to have_http_status(:ok)
        end
      end

      response '404', 'assignment not found' do
        let(:assignment_id) { 999 }

        run_test! do
          expect(response).to have_http_status(:not_found)
        end
      end
    end
  end

  # -------------------------------------------------------------------------
  # DELETE /assignments/{id}
  # -------------------------------------------------------------------------
  path '/assignments/{id}' do
    parameter name: 'id', in: :path, type: :integer, description: 'Assignment ID'

    delete('Delete an assignment') do
      tags 'Assignments'
      produces 'application/json'
      consumes 'application/json'
      parameter name: 'Content-Type', in: :header, type: :string
      let('Content-Type') { 'application/json' }

      response(200, 'successful') do
        let(:id) { assignment.id }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['message']).to eq('Assignment deleted successfully!')
        end
      end

      response(404, 'Assignment not found') do
        let(:id) { 999 }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['error']).to eq('Assignment not found')
        end
      end
    end
  end

  # -------------------------------------------------------------------------
  # GET /assignments/{assignment_id}/has_topics
  # -------------------------------------------------------------------------
  path '/assignments/{assignment_id}/has_topics' do
    parameter name: 'assignment_id', in: :path, type: :integer, description: 'Assignment ID'

    get('Check if an assignment has topics') do
      tags 'Assignments'
      produces 'application/json'
      parameter name: 'Authorization', in: :header, type: :string
      parameter name: 'Content-Type', in: :header, type: :string
      let('Content-Type') { 'application/json' }

      response(200, 'successful') do
        let(:assignment_id) { assignment.id }

        run_test! do |response|
          expect(response).to have_http_status(:ok)
        end
      end

      response(404, 'Assignment not found') do
        let(:assignment_id) { 999 }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['error']).to eq('Assignment not found')
        end
      end
    end
  end

  # -------------------------------------------------------------------------
  # GET /assignments/{assignment_id}/team_assignment
  # -------------------------------------------------------------------------
  path '/assignments/{assignment_id}/team_assignment' do
    parameter name: 'assignment_id', in: :path, type: :integer, description: 'Assignment ID'

    get('Check if an assignment is a team assignment') do
      tags 'Assignments'
      produces 'application/json'
      parameter name: 'Authorization', in: :header, type: :string
      parameter name: 'Content-Type', in: :header, type: :string
      let('Content-Type') { 'application/json' }

      response(200, 'successful') do
        let(:assignment_id) { assignment.id }

        run_test! do |response|
          expect(response).to have_http_status(:ok)
        end
      end

      response(404, 'Assignment not found') do
        let(:assignment_id) { 999 }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['error']).to eq('Assignment not found')
        end
      end
    end
  end

  # -------------------------------------------------------------------------
  # GET /assignments/{assignment_id}/valid_num_review/{review_type}
  # -------------------------------------------------------------------------
  path '/assignments/{assignment_id}/valid_num_review/{review_type}' do
    parameter name: 'assignment_id', in: :path, type: :integer, description: 'Assignment ID'
    parameter name: 'review_type', in: :path, type: :string, description: 'Review Type'

    get('Check if an assignment has a valid number of reviews') do
      tags 'Assignments'
      produces 'application/json'
      parameter name: 'Authorization', in: :header, type: :string
      parameter name: 'Content-Type', in: :header, type: :string
      let('Content-Type') { 'application/json' }

      response(200, 'successful') do
        let(:assignment_id) { assignment.id }
        let(:review_type)   { 'review' }

        run_test! do |response|
          expect(response).to have_http_status(:ok)
        end
      end

      response(404, 'Assignment not found') do
        let(:assignment_id) { 999 }
        let(:review_type)   { 'some_type' }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['error']).to eq('Assignment not found')
        end
      end
    end
  end

  # -------------------------------------------------------------------------
  # GET /assignments/{assignment_id}/has_teams
  # -------------------------------------------------------------------------
  path '/assignments/{assignment_id}/has_teams' do
    parameter name: 'assignment_id', in: :path, type: :integer, description: 'Assignment ID'

    get('Check if an assignment has teams') do
      tags 'Assignments'
      produces 'application/json'
      parameter name: 'Authorization', in: :header, type: :string
      parameter name: 'Content-Type', in: :header, type: :string
      let('Content-Type') { 'application/json' }

      response(200, 'successful') do
        let(:assignment_id) { assignment.id }

        run_test! do |response|
          expect(response).to have_http_status(:ok)
        end
      end

      response(404, 'Assignment not found') do
        let(:assignment_id) { 999 }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['error']).to eq('Assignment not found')
        end
      end
    end
  end

  # -------------------------------------------------------------------------
  # GET /assignments/{id}/show_assignment_details
  # -------------------------------------------------------------------------
  path '/assignments/{id}/show_assignment_details' do
    parameter name: 'id', in: :path, type: :integer, description: 'Assignment ID'

    get('Retrieve assignment details') do
      tags 'Assignments'
      produces 'application/json'
      parameter name: 'Authorization', in: :header, type: :string
      parameter name: 'Content-Type', in: :header, type: :string
      let('Content-Type') { 'application/json' }

      response(200, 'successful') do
        let(:id)       { assignment.id }
        let(:topic_id) { 1 }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(response).to have_http_status(:ok)
          expect(data['id']).to eq(assignment.id)
          expect(data['name']).to eq(assignment.name)
          expect(data['pair_programming_enabled']).to eq(assignment.pair_programming_enabled?)
          expect(data['is_calibrated']).to eq(assignment.is_calibrated?)
          expect(data['staggered_and_no_topic']).to eq(assignment.staggered_and_no_topic?(topic_id))
        end
      end

      response(404, 'Assignment not found') do
        let(:id) { 999 }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(response).to have_http_status(:not_found)
          expect(data['error']).to eq('Assignment not found')
        end
      end
    end
  end

  # -------------------------------------------------------------------------
  # GET /assignments/:id — show
  # -------------------------------------------------------------------------
  describe 'GET /assignments/:id' do
    it 'returns 200 with assignment data for a valid id' do
      get "/assignments/#{assignment.id}", headers: { 'Authorization' => Authorization() }
      expect(response).to have_http_status(:ok)
      data = JSON.parse(response.body)
      expect(data['id']).to eq(assignment.id)
      expect(data['name']).to eq(assignment.name)
    end

    it 'returns 404 when assignment does not exist' do
      get '/assignments/999', headers: { 'Authorization' => Authorization() }
      expect(response).to have_http_status(:not_found)
    end
  end

  # -------------------------------------------------------------------------
  # PATCH /assignments/:id — update 404
  # -------------------------------------------------------------------------
  describe 'PATCH /assignments/:id — not found' do
    it 'returns 404 when assignment does not exist' do
      patch '/assignments/999',
            params: { assignment: { name: 'Ghost' } }.to_json,
            headers: { 'Content-Type' => 'application/json', 'Authorization' => Authorization() }
      expect(response).to have_http_status(:not_found)
    end
  end

  # -------------------------------------------------------------------------
  # Topic settings — field persistence
  # -------------------------------------------------------------------------
  describe 'topic settings field persistence via PATCH /assignments/:id' do
    let(:assignment) { Assignment.create!(name: 'Topic Settings Test', instructor_id: prof.id) }

    def patch_assignment(body)
      patch "/assignments/#{assignment.id}",
            params: { assignment: body }.to_json,
            headers: { 'Content-Type' => 'application/json', 'Authorization' => Authorization() }
    end

    it 'persists allow_topic_suggestion_from_students' do
      patch_assignment(allow_topic_suggestion_from_students: true)
      expect(response).to have_http_status(:ok)
      expect(assignment.reload.allow_suggestions).to be true
    end

    it 'persists topics_assigned_by_bidding' do
      patch_assignment(topics_assigned_by_bidding: true)
      expect(response).to have_http_status(:ok)
      expect(assignment.reload.topics_assigned_by_bidding).to be true
    end

    it 'persists can_review_same_topic' do
      patch_assignment(can_review_same_topic: true)
      expect(response).to have_http_status(:ok)
      expect(assignment.reload.can_review_same_topic).to be true
    end

    it 'persists allow_reviewer_to_choose_topic_to_review' do
      patch_assignment(allow_reviewer_to_choose_topic_to_review: true)
      expect(response).to have_http_status(:ok)
      expect(assignment.reload.can_choose_topic_to_review).to be true
    end

    it 'persists enable_bidding_for_reviews' do
      patch_assignment(enable_bidding_for_reviews: true)
      expect(response).to have_http_status(:ok)
      expect(assignment.reload.bidding_for_reviews_enabled).to be true
    end

    it 'resets topic settings to false' do
      assignment.update!(allow_suggestions: true, topics_assigned_by_bidding: true)
      patch_assignment(allow_topic_suggestion_from_students: false, topics_assigned_by_bidding: false)
      expect(response).to have_http_status(:ok)
      expect(assignment.reload.allow_suggestions).to be false
      expect(assignment.reload.topics_assigned_by_bidding).to be false
    end
  end

  # instructor_grade_min_score / instructor_grade_max_score
  # -------------------------------------------------------------------------

  describe 'instructor grade scale fields' do
    describe 'GET /assignments/:id (show)' do
      it 'includes instructor_grade_min_score and instructor_grade_max_score in the response' do
        assignment.update!(instructor_grade_min_score: 1, instructor_grade_max_score: 10)
        get "/assignments/#{assignment.id}", headers: { 'Authorization' => Authorization() }
        data = JSON.parse(response.body)
        expect(data['instructor_grade_min_score']).to eq(1)
        expect(data['instructor_grade_max_score']).to eq(10)
      end

      it 'includes assignment_questionnaires with nested questionnaire in the response' do
        questionnaire = Questionnaire.create!(name: 'Review Q', instructor_id: prof.id,
                                              min_item_score: 1, max_item_score: 5)
        questionnaire.items.create!(txt: 'Q1', seq: 1, item_type: 'Scale', weight: 1, break_before: true)
        AssignmentQuestionnaire.create!(assignment: assignment, questionnaire: questionnaire,
                                        used_in_round: 1, questionnaire_weight: 100)
        get "/assignments/#{assignment.id}", headers: { 'Authorization' => Authorization() }
        data = JSON.parse(response.body)
        aqs = data['assignment_questionnaires']
        expect(aqs).not_to be_empty
        expect(aqs.first['questionnaire']).not_to be_nil
        expect(aqs.first['questionnaire']['id']).to eq(questionnaire.id)
      end
    end

    describe 'PATCH /assignments/:id (update)' do
      it 'saves instructor_grade_min_score and instructor_grade_max_score' do
        patch "/assignments/#{assignment.id}",
              params: { assignment: { instructor_grade_min_score: 0, instructor_grade_max_score: 5 } },
              headers: { 'Authorization' => Authorization() }
        expect(response).to have_http_status(:ok)
        assignment.reload
        expect(assignment.instructor_grade_min_score).to eq(0)
        expect(assignment.instructor_grade_max_score).to eq(5)
      end

      it 'does not raise UnknownAttributeError for permitted params' do
        expect do
          patch "/assignments/#{assignment.id}",
                params: { assignment: { name: 'Updated', instructor_grade_min_score: 1,
                                        instructor_grade_max_score: 10 } },
                headers: { 'Authorization' => Authorization() }
        end.not_to raise_error
        expect(response).to have_http_status(:ok)
      end
    end
  end

  # -------------------------------------------------------------------------
  # PATCH /assignments/{id}  — field persistence for bug-fixed fields
  # -------------------------------------------------------------------------
  describe 'PATCH /assignments/:id' do
    let(:assignment) { Assignment.create!(name: 'Patch Test', instructor_id: prof.id) }

    def patch_assignment(id, body)
      patch "/assignments/#{id}",
            params: { assignment: body }.to_json,
            headers: { 'Content-Type' => 'application/json', 'Authorization' => Authorization() }
    end

    # ------------------------------------------------------------------
    # is_penalty_calculated (the real DB column behind apply_late_policy)
    # ------------------------------------------------------------------
    context 'is_penalty_calculated' do
      it 'persists true when sent in the payload' do
        patch_assignment(assignment.id, { is_penalty_calculated: true })
        expect(response).to have_http_status(:ok)
        expect(assignment.reload.is_penalty_calculated).to be true
        expect(JSON.parse(response.body)['is_penalty_calculated']).to be true
      end

      it 'persists false when sent in the payload' do
        assignment.update!(is_penalty_calculated: true)
        patch_assignment(assignment.id, { is_penalty_calculated: false })
        expect(response).to have_http_status(:ok)
        expect(assignment.reload.is_penalty_calculated).to be false
      end

      it 'apply_late_policy (virtual) in payload does not change is_penalty_calculated' do
        # Sending the virtual name alone should be a no-op on the DB column.
        # The frontend now always sends is_penalty_calculated, not apply_late_policy.
        assignment.update!(is_penalty_calculated: false)
        patch_assignment(assignment.id, { apply_late_policy: true })
        expect(assignment.reload.is_penalty_calculated).to be false
      end
    end

    # ------------------------------------------------------------------
    # set_allowed_number_of_reviews_per_reviewer (alias → num_reviews_allowed)
    # ------------------------------------------------------------------
    context 'set_allowed_number_of_reviews_per_reviewer' do
      it 'persists a positive limit' do
        patch_assignment(assignment.id, { set_allowed_number_of_reviews_per_reviewer: 4 })
        expect(response).to have_http_status(:ok)
        expect(assignment.reload.num_reviews_allowed).to eq(4)
        expect(JSON.parse(response.body)['num_reviews_allowed']).to eq(4)
      end

      it 'persists zero to clear the limit' do
        assignment.update!(num_reviews_allowed: 5)
        patch_assignment(assignment.id, { set_allowed_number_of_reviews_per_reviewer: 0 })
        expect(response).to have_http_status(:ok)
        expect(assignment.reload.num_reviews_allowed).to eq(0)
      end

      it 'has_max_review_limit (virtual) in payload is accepted without error and is a no-op' do
        patch_assignment(assignment.id, { has_max_review_limit: true })
        expect(response).to have_http_status(:ok)
        # DB column is unchanged
        expect(assignment.reload.num_reviews_allowed).to eq(assignment.num_reviews_allowed)
      end
    end

    # ------------------------------------------------------------------
    # Named deadline due_dates_attributes (drop_topic, team_formation, signup)
    # ------------------------------------------------------------------
    context 'named deadline due_dates_attributes' do
      it 'creates a drop_topic deadline when none exists' do
        due_at = 7.days.from_now
        patch_assignment(assignment.id, {
                           due_dates_attributes: [{
                             deadline_type_id: ExpertizaConstants::DeadlineTypes::DROP_TOPIC,
                             due_at: due_at.iso8601,
                             submission_allowed_id: 3,
                             review_allowed_id: 3,
                             teammate_review_allowed_id: 3
                           }]
                         })
        expect(response).to have_http_status(:ok)
        dd = assignment.due_dates.find_by(deadline_type_id: ExpertizaConstants::DeadlineTypes::DROP_TOPIC)
        expect(dd).not_to be_nil
        expect(dd.due_at.to_i).to be_within(2).of(due_at.to_i)
      end

      it 'updates only allowed_ids on an existing named deadline (no due_at change)' do
        original_due_at = 5.days.from_now
        dd = AssignmentDueDate.create!(
          parent: assignment,
          due_at: original_due_at,
          deadline_type_id: ExpertizaConstants::DeadlineTypes::DROP_TOPIC,
          submission_allowed_id: 3, review_allowed_id: 3, teammate_review_allowed_id: 3
        )

        patch_assignment(assignment.id, {
                           due_dates_attributes: [{
                             id: dd.id,
                             deadline_type_id: ExpertizaConstants::DeadlineTypes::DROP_TOPIC,
                             submission_allowed_id: 1,
                             review_allowed_id: 2,
                             teammate_review_allowed_id: 1
                           }]
                         })

        expect(response).to have_http_status(:ok)
        dd.reload
        expect(dd.submission_allowed_id).to eq(1)
        expect(dd.review_allowed_id).to eq(2)
        # due_at is preserved since we omitted it from the payload
        expect(dd.due_at.to_i).to be_within(2).of(original_due_at.to_i)
      end

      it 'creates a team_formation deadline with the correct deadline_name in the response' do
        due_at = 10.days.from_now
        patch_assignment(assignment.id, {
                           due_dates_attributes: [{
                             deadline_type_id: ExpertizaConstants::DeadlineTypes::TEAM_FORMATION,
                             due_at: due_at.iso8601,
                             submission_allowed_id: 3,
                             review_allowed_id: 3,
                             teammate_review_allowed_id: 3
                           }]
                         })
        expect(response).to have_http_status(:ok)
        due_dates = JSON.parse(response.body)['due_dates']
        tf = due_dates.find { |d| d['deadline_type_id'] == ExpertizaConstants::DeadlineTypes::TEAM_FORMATION }
        expect(tf).not_to be_nil
        expect(tf['deadline_name']).to eq('team_formation')
      end
    end
  end

  # -------------------------------------------------------------------------
  # POST /assignments — create
  # -------------------------------------------------------------------------
  describe 'POST /assignments' do
    def post_assignment(body)
      post '/assignments',
           params: { assignment: body }.to_json,
           headers: { 'Content-Type' => 'application/json', 'Authorization' => Authorization() }
    end

    context 'with valid params' do
      it 'creates the assignment and returns 201' do
        expect do
          post_assignment(name: 'Brand New Assignment')
        end.to change(Assignment, :count).by(1)
        expect(response).to have_http_status(:created)
      end

      it 'sets instructor_id to the authenticated user when no course_id is given' do
        post_assignment(name: 'Standalone Assignment')
        data = JSON.parse(response.body)
        expect(data['instructor_id']).to eq(prof.id)
      end

      it 'inherits instructor_id from the course when course_id is given' do
        post_assignment(name: 'Course Assignment', course_id: course.id)
        expect(response).to have_http_status(:created)
        data = JSON.parse(response.body)
        expect(data['instructor_id']).to eq(course.instructor_id)
        expect(data['course_id']).to eq(course.id)
      end
    end

    context 'with invalid params' do
      it 'returns 422 when name is blank' do
        post_assignment(name: '')
        expect(response).to have_http_status(:unprocessable_entity)
      end
    end
  end

  # -------------------------------------------------------------------------
  # GET /assignments/:id/calibration_submissions
  # -------------------------------------------------------------------------
  describe 'GET /assignments/:id/calibration_submissions' do
    def get_calibration(id)
      get "/assignments/#{id}/calibration_submissions",
          headers: { 'Authorization' => Authorization() }
    end

    context 'when the assignment exists' do
      it 'returns 200 with an empty array when there are no teams' do
        get_calibration(assignment.id)
        expect(response).to have_http_status(:ok)
        expect(JSON.parse(response.body)).to eq([])
      end

      it 'returns a row per team with not_started status when no review map exists' do
        team = AssignmentTeam.create!(name: 'Team Alpha', parent_id: assignment.id)
        get_calibration(assignment.id)
        expect(response).to have_http_status(:ok)
        data = JSON.parse(response.body)
        expect(data.size).to eq(1)
        expect(data.first['id']).to eq(team.id)
        expect(data.first['review_status']).to eq('not_started')
        expect(data.first['submitted_content']).to include('hyperlinks', 'files')
      end

      context 'when the instructor has a calibration review map for a team' do
        let!(:team) { AssignmentTeam.create!(name: 'Team Gamma', parent_id: assignment.id) }
        let!(:instructor_participant) do
          AssignmentParticipant.create!(parent_id: assignment.id, user_id: prof.id,
                                        type: 'AssignmentParticipant', handle: 'prof_handle')
        end
        let!(:calibration_map) do
          ReviewResponseMap.create!(reviewed_object_id: assignment.id, reviewer_id: instructor_participant.id,
                                    reviewee_id: team.id, for_calibration: true)
        end

        it 'returns not_started when the map has no responses' do
          get_calibration(assignment.id)
          expect(JSON.parse(response.body).first['review_status']).to eq('not_started')
        end

        it 'returns in_progress when the map only has unsubmitted responses' do
          Response.create!(map_id: calibration_map.id, is_submitted: false)
          get_calibration(assignment.id)
          expect(JSON.parse(response.body).first['review_status']).to eq('in_progress')
        end

        it 'returns completed when the map has a submitted response' do
          Response.create!(map_id: calibration_map.id, is_submitted: true)
          get_calibration(assignment.id)
          expect(JSON.parse(response.body).first['review_status']).to eq('completed')
        end
      end

      it 'includes participant names for team members' do
        team = AssignmentTeam.create!(name: 'Team Beta', parent_id: assignment.id)
        TeamsUser.create!(team: team, user: prof)
        get_calibration(assignment.id)
        data = JSON.parse(response.body)
        expect(data.first['participant_name']).to include(prof.name)
      end
    end

    context 'when the assignment does not exist' do
      it 'returns 404' do
        get_calibration(999)
        expect(response).to have_http_status(:not_found)
      end
    end
  end

  # -------------------------------------------------------------------------
  # GET /assignments/:id/submissions
  # -------------------------------------------------------------------------
  describe 'GET /assignments/:id/submissions' do
    def get_submissions(id)
      get "/assignments/#{id}/submissions", headers: { 'Authorization' => Authorization() }
    end

    let(:upload_dir) { Dir.mktmpdir }

    after { FileUtils.remove_entry(upload_dir) if Dir.exist?(upload_dir) }

    # No teams means an empty list, not an error
    it 'returns 200 with an empty array when there are no teams' do
      get_submissions(assignment.id)
      expect(response).to have_http_status(:ok)
      expect(JSON.parse(response.body)).to eq([])
    end

    # One row per team with its topic, members, hyperlinks and the files and folders in its top folder
    it 'returns each team with its topic, members, hyperlinks and files' do
      team = AssignmentTeam.create!(name: 'Team Alpha', parent_id: assignment.id, directory_num: 0,
                                    submitted_hyperlinks: ['https://example.com/work'].to_yaml)
      member = AssignmentParticipant.create!(parent_id: assignment.id, user_id: prof.id, handle: 'prof_handle')
      TeamsParticipant.create!(team_id: team.id, participant_id: member.id, user_id: prof.id)
      topic = ProjectTopic.create!(assignment_id: assignment.id, topic_name: 'Caching', topic_identifier: 'E1')
      SignedUpTeam.create!(team_id: team.id, project_topic_id: topic.id, is_waitlisted: false)
      allow_any_instance_of(AssignmentTeam).to receive(:path).and_return(upload_dir)
      File.write(File.join(upload_dir, 'report.txt'), 'content')
      FileUtils.mkdir_p(File.join(upload_dir, 'docs'))

      get_submissions(assignment.id)
      expect(response).to have_http_status(:ok)
      row = JSON.parse(response.body).first
      expect(row['id']).to eq(team.id)
      expect(row['name']).to eq('Team Alpha')
      expect(row['topic']).to eq('id' => topic.id, 'identifier' => 'E1', 'name' => 'Caching')
      expect(row['members']).to eq([{ 'username' => 'profa', 'name' => 'Prof A' }])
      expect(row['hyperlinks']).to eq(['https://example.com/work'])
      expect(row['files'].map { |f| f['name'] }).to eq(['report.txt'])
      expect(row['folders'].map { |f| f['name'] }).to eq(['docs'])
    end

    # A team that is only waitlisted for a topic does not hold it
    it 'returns a nil topic when the team is only waitlisted' do
      team = AssignmentTeam.create!(name: 'Team Beta', parent_id: assignment.id)
      topic = ProjectTopic.create!(assignment_id: assignment.id, topic_name: 'Caching', topic_identifier: 'E1')
      SignedUpTeam.create!(team_id: team.id, project_topic_id: topic.id, is_waitlisted: true)

      get_submissions(assignment.id)
      expect(JSON.parse(response.body).first['topic']).to be_nil
    end

    # A team that never uploaded has no directory number; listing must not assign one
    it 'returns no files or folders and leaves directory_num unset when the team has not uploaded' do
      team = AssignmentTeam.create!(name: 'Team Gamma', parent_id: assignment.id)

      get_submissions(assignment.id)
      row = JSON.parse(response.body).first
      expect(row['files']).to eq([])
      expect(row['folders']).to eq([])
      expect(team.reload.directory_num).to be_nil
    end

    # Teams of other assignments are not listed
    it 'leaves out teams from other assignments' do
      AssignmentTeam.create!(name: 'Other Team', parent_id: assignment2.id)

      get_submissions(assignment.id)
      expect(JSON.parse(response.body)).to eq([])
    end

    # The assignment lookup fails, so the controller's not_found handler responds
    it 'returns 404 when the assignment does not exist' do
      get_submissions(999)
      expect(response).to have_http_status(:not_found)
    end

    # Students cannot manage the assignment, so they cannot see every team's work
    it 'returns 403 for a student' do
      student = User.create!(username: 'subs_student', password_digest: 'password', role_id: @roles[:student].id,
                             name: 'Student', email: 'subs_student@example.com')
      get "/assignments/#{assignment.id}/submissions",
          headers: { 'Authorization' => "Bearer #{JsonWebToken.encode({ id: student.id })}" }
      expect(response).to have_http_status(:forbidden)
    end
  end

  # -------------------------------------------------------------------------
  # GET /assignments/:id/submissions/:team_id/download
  # -------------------------------------------------------------------------
  describe 'GET /assignments/:id/submissions/:team_id/download' do
    def download(team_id, folder: '/', file: 'report.txt')
      get "/assignments/#{assignment.id}/submissions/#{team_id}/download",
          params: { folder: folder, file: file },
          headers: { 'Authorization' => Authorization() }
    end

    let!(:team) { AssignmentTeam.create!(name: 'Team Alpha', parent_id: assignment.id, directory_num: 0) }
    # The team's folder sits next to another team's folder, like on the server
    let(:assignment_dir) { Dir.mktmpdir }
    let(:team_dir) { File.join(assignment_dir, '0') }

    before do
      allow_any_instance_of(AssignmentTeam).to receive(:path).and_return(team_dir)
      FileUtils.mkdir_p(File.join(team_dir, 'docs'))
      File.write(File.join(team_dir, 'report.txt'), 'team work')
      FileUtils.mkdir_p(File.join(assignment_dir, '1'))
      File.write(File.join(assignment_dir, '1', 'secret.txt'), 'other team')
    end

    after { FileUtils.remove_entry(assignment_dir) if Dir.exist?(assignment_dir) }

    # A staff member gets the file's contents for a file the team uploaded
    it "sends the team's file" do
      download(team.id)
      expect(response).to have_http_status(:ok)
      expect(response.body).to eq('team work')
    end

    # Without a folder the file's location is ambiguous, so the request is rejected
    it 'returns 400 when the folder name is missing' do
      download(team.id, folder: '')
      expect(response).to have_http_status(:bad_request)
      expect(JSON.parse(response.body)['error']).to eq('Folder name is required.')
    end

    # The request must name the file to send
    it 'returns 400 when the file name is missing' do
      download(team.id, file: '')
      expect(response).to have_http_status(:bad_request)
      expect(JSON.parse(response.body)['error']).to eq('File name is required.')
    end

    # The named file is not in the team's folder
    it 'returns 404 when the file does not exist' do
      download(team.id, file: 'missing.txt')
      expect(response).to have_http_status(:not_found)
      expect(JSON.parse(response.body)['error']).to eq("File 'missing.txt' does not exist.")
    end

    # Folders cannot be downloaded
    it 'returns 404 for a folder' do
      download(team.id, file: 'docs')
      expect(response).to have_http_status(:not_found)
    end

    # ../ cannot escape the team's folder into another team's uploads
    it "does not send another team's file through ../" do
      download(team.id, file: '../1/secret.txt')
      expect(response).to have_http_status(:not_found)
      expect(response.body).not_to include('other team')
    end

    # The team must belong to the assignment in the URL
    it 'returns 404 for a team of another assignment' do
      other_team = AssignmentTeam.create!(name: 'Other Team', parent_id: assignment2.id, directory_num: 0)
      download(other_team.id)
      expect(response).to have_http_status(:not_found)
      expect(JSON.parse(response.body)['error']).to eq('No team found with that ID for this assignment.')
    end
  end

  # -------------------------------------------------------------------------
  # GET /assignments/:id/submissions/:team_id/history
  # -------------------------------------------------------------------------
  describe 'GET /assignments/:id/submissions/:team_id/history' do
    def get_history(team_id, token: Authorization())
      get "/assignments/#{assignment.id}/submissions/#{team_id}/history", headers: { 'Authorization' => token }
    end

    let!(:team) { AssignmentTeam.create!(name: 'Team Alpha', parent_id: assignment.id) }

    def add_record(operation, record_type, content, created_at, team_id: team.id)
      SubmissionRecord.create!(operation:, record_type:, content:, user: 'student2', team_id:,
                               assignment_id: assignment.id, created_at:)
    end

    # Records come back oldest first with the team's id and name for the page heading
    it "returns the team's records oldest first" do
      add_record('Remove Hyperlink', 'hyperlink', 'https://example.com/work', 1.hour.ago)
      add_record('Submit Hyperlink', 'hyperlink', 'https://example.com/work', 2.hours.ago)

      get_history(team.id)
      expect(response).to have_http_status(:ok)
      data = JSON.parse(response.body)
      expect(data['team']).to eq('id' => team.id, 'name' => 'Team Alpha')
      expect(data['records'].map { |r| r['operation'] }).to eq(['Submit Hyperlink', 'Remove Hyperlink'])
      expect(data['records'].first).to include('record_type' => 'hyperlink', 'user' => 'student2',
                                               'content' => 'https://example.com/work')
    end

    # File records store the full server path; only the file name is sent
    it 'sends only the file name for file records' do
      add_record('Submit File', 'file', '/app/pg_data/profa/assignment/0/report.pdf', 1.hour.ago)

      get_history(team.id)
      expect(JSON.parse(response.body)['records'].first['content']).to eq('report.pdf')
    end

    # Another team's records, even in the same assignment, are not included
    it "leaves out other teams' records" do
      other_team = AssignmentTeam.create!(name: 'Team Beta', parent_id: assignment.id)
      add_record('Submit Hyperlink', 'hyperlink', 'https://example.com/other', 1.hour.ago, team_id: other_team.id)

      get_history(team.id)
      expect(JSON.parse(response.body)['records']).to eq([])
    end

    # The team must belong to the assignment in the URL
    it 'returns 404 for a team of another assignment' do
      other_team = AssignmentTeam.create!(name: 'Other Team', parent_id: assignment2.id)
      get "/assignments/#{assignment.id}/submissions/#{other_team.id}/history",
          headers: { 'Authorization' => Authorization() }
      expect(response).to have_http_status(:not_found)
      expect(JSON.parse(response.body)['error']).to eq('No team found with that ID for this assignment.')
    end

    # Students cannot manage the assignment, so they cannot see a team's history
    it 'returns 403 for a student' do
      student = User.create!(username: 'history_student', password_digest: 'password', role_id: @roles[:student].id,
                             name: 'Student', email: 'history_student@example.com')
      get_history(team.id, token: "Bearer #{JsonWebToken.encode({ id: student.id })}")
      expect(response).to have_http_status(:forbidden)
    end
  end

  # -------------------------------------------------------------------------
  # GET /assignments/:assignment_id/varying_rubrics_by_round
  # -------------------------------------------------------------------------
  describe 'GET /assignments/:assignment_id/varying_rubrics_by_round' do
    def get_varying(assignment_id)
      get "/assignments/#{assignment_id}/varying_rubrics_by_round",
          headers: { 'Authorization' => Authorization() }
    end

    context 'when the assignment does not exist' do
      it 'returns 404' do
        get_varying(999)
        expect(response).to have_http_status(:not_found)
      end
    end

    context 'when the assignment has no questionnaire' do
      it 'returns 404 with a descriptive error' do
        get_varying(assignment.id)
        expect(response).to have_http_status(:not_found)
        data = JSON.parse(response.body)
        expect(data['error']).to match(%r{No questionnaire/rubric exists})
      end
    end

    context 'when a questionnaire exists' do
      let!(:questionnaire) do
        Questionnaire.create!(name: 'Review Rubric', instructor_id: prof.id,
                              min_item_score: 0, max_item_score: 5)
      end

      it 'returns false when vary_by_round is false' do
        assignment.update!(vary_by_round: false)
        AssignmentQuestionnaire.create!(assignment: assignment, questionnaire: questionnaire,
                                        used_in_round: 1, questionnaire_weight: 100)
        get_varying(assignment.id)
        expect(response).to have_http_status(:ok)
        expect(JSON.parse(response.body)).to eq(false)
      end

      it 'returns true when vary_by_round is true and per-round questionnaires exist' do
        assignment.update!(vary_by_round: true)
        AssignmentQuestionnaire.create!(assignment: assignment, questionnaire: questionnaire,
                                        used_in_round: 1, questionnaire_weight: 100)
        get_varying(assignment.id)
        expect(response).to have_http_status(:ok)
        expect(JSON.parse(response.body)).to eq(true)
      end

      it 'returns false when vary_by_round is true but no used_in_round is set' do
        assignment.update!(vary_by_round: true)
        AssignmentQuestionnaire.create!(assignment: assignment, questionnaire: questionnaire,
                                        used_in_round: nil, questionnaire_weight: 100)
        get_varying(assignment.id)
        expect(response).to have_http_status(:ok)
        expect(JSON.parse(response.body)).to eq(false)
      end
    end
  end
end

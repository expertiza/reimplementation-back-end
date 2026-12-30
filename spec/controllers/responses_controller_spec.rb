# frozen_string_literal: true

require 'rails_helper'

RSpec.describe ResponsesController, type: :controller do
  let(:user) { instance_double('User', id: 10) }

  before do
    # Prevent before_action from blocking tests: stub the authorize before_action defined in ApplicationController
    allow(controller).to receive(:authorize).and_return(true)

    # Provide a current_user for controller methods that rely on it
    # Set a fake Authorization header and stub token decoding + User.find so authenticate_request! succeeds without DB
    request.headers['Authorization'] = 'Bearer faketoken'
    allow(JsonWebToken).to receive(:decode).and_return({ id: user.id })
    allow(User).to receive(:find).with(user.id).and_return(user)
    # NOTE: not stubbing authenticate_request! so the controller's JwtToken behavior runs but uses the above stubs

    # Also provide current_user directly to be safe
    allow(controller).to receive(:current_user).and_return(user)

    allow(controller).to receive(:action_allowed?).and_return(true)
  end

  describe '#current_user_owns_response?' do
    it 'matches ownership through reviewer.user_id instead of participant id' do
      reviewer = instance_double('AssignmentParticipant', id: 99, user_id: user.id)
      map = instance_double('ResponseMap', reviewer: reviewer)
      response_double = instance_double('Response', map: map)

      expect(controller.send(:current_user_owns_response?, response_double)).to be true
    end
  end

  describe '#response_owner?' do
    it 'matches create authorization through reviewer.user_id instead of participant id' do
      reviewer = instance_double('AssignmentParticipant', id: 88, user_id: user.id)
      map = instance_double('ResponseMap', reviewer: reviewer)

      expect(controller.send(:response_owner?, map)).to be true
    end
  end

  describe '#reviewee_topic_for' do
    it 'returns the reviewee signup topic for the response map assignment' do
      assignment = instance_double('Assignment', id: 44)
      topic = instance_double('ProjectTopic')
      signup = instance_double('SignedUpTeam', project_topic: topic)
      signups = double('SignedUpTeams')
      reviewee = instance_double('Team', signed_up_teams: signups)
      map = instance_double('ResponseMap', reviewer_assignment: assignment, reviewee: reviewee)

      expect(signups).to receive(:joins).with(:project_topic).and_return(signups)
      expect(signups).to receive(:find_by).with(project_topics: { assignment_id: assignment.id }).and_return(signup)

      expect(controller.send(:reviewee_topic_for, map)).to eq(topic)
    end

    it 'returns nil when the reviewee does not support topic signups' do
      assignment = instance_double('Assignment', id: 44)
      reviewee = instance_double('Participant')
      map = instance_double('ResponseMap', reviewer_assignment: assignment, reviewee: reviewee)

      expect(controller.send(:reviewee_topic_for, map)).to be_nil
    end
  end

  describe 'GET #form' do
    it 'returns 404 when the map does not exist' do
      allow(ResponseMap).to receive(:find_by).with(id: '1').and_return(nil)
      get :form, params: { map_id: 1 }
      expect(response).to have_http_status(:not_found)
    end

    it 'renders the map questionnaire for any map type, with no response yet' do
      assignment = instance_double('Assignment', id: 5, name: 'A1')
      questionnaire = instance_double('Questionnaire', form_json: { id: 9, items: [] })
      map = instance_double('QuizResponseMap', id: 1, reviewer_assignment: assignment, reviewee: nil,
                                               response_map_label: 'Quiz', current_questionnaire: questionnaire,
                                               current_response: nil)
      allow(ResponseMap).to receive(:find_by).with(id: '1').and_return(map)

      get :form, params: { map_id: 1 }

      body = JSON.parse(response.body)
      expect(body).to include('label' => 'Quiz', 'assignment_id' => 5, 'response' => nil)
      expect(body['questionnaire']['id']).to eq(9)
    end
  end

  describe 'GET #show' do
    let(:answer_double) { double('Answer', id: 10, item_id: 2, answer: 3, comments: 'Good effort') }
    let(:response_ts) { Time.zone.parse('2024-01-15T10:00:00Z') }
    let(:response_double) do
      double('Response',
             id: 5,
             is_submitted: false,
             additional_comment: 'Overall good.',
             updated_at: response_ts,
             scores: [],
             rubric_label: 'Response')
    end

    before do
      allow(controller).to receive(:set_response) { controller.instance_variable_set(:@response, response_double) }
    end

    context 'when response not found' do
      before do
        allow(controller).to receive(:set_response) { controller.instance_variable_set(:@response, nil) }
      end

      it 'returns 404 with error message' do
        get :show, params: { id: 99 }
        expect(response).to have_http_status(:not_found)
        body = JSON.parse(response.body)
        expect(body['error']).to eq('Response not found')
      end
    end

    context 'when response exists with no answers' do
      it 'returns 200 with response fields and empty answers array' do
        get :show, params: { id: 5 }
        expect(response).to have_http_status(:ok)
        body = JSON.parse(response.body)
        expect(body['id']).to eq(5)
        expect(body['is_submitted']).to be false
        expect(body['additional_comment']).to eq('Overall good.')
        expect(body['answers']).to eq([])
      end

      it 'includes updated_at in the response' do
        get :show, params: { id: 5 }
        body = JSON.parse(response.body)
        expect(body['updated_at']).not_to be_nil
        expect(Time.zone.parse(body['updated_at']).to_i).to eq(response_ts.to_i)
      end
    end

    context 'when response has answers' do
      before do
        allow(response_double).to receive(:scores).and_return([answer_double])
      end

      it 'returns 200 with serialized answers' do
        get :show, params: { id: 5 }
        expect(response).to have_http_status(:ok)
        body = JSON.parse(response.body)
        expect(body['answers'].size).to eq(1)
        first_answer = body['answers'].first
        expect(first_answer['id']).to eq(10)
        expect(first_answer['item_id']).to eq(2)
        expect(first_answer['answer']).to eq(3)
        expect(first_answer['comments']).to eq('Good effort')
      end
    end

    context 'when response is submitted' do
      let(:response_double) do
        double('Response',
               id: 7,
               is_submitted: true,
               additional_comment: nil,
               updated_at: response_ts,
               scores: [],
               rubric_label: 'Response')
      end

      it 'returns 200 with is_submitted true' do
        get :show, params: { id: 7 }
        expect(response).to have_http_status(:ok)
        body = JSON.parse(response.body)
        expect(body['is_submitted']).to be true
        expect(body['additional_comment']).to be_nil
      end
    end
  end

  describe 'POST #create' do
    let(:response_map) { double('ResponseMap', id: 123, new_response_round: 2) }
    let(:response_double) { double('Response') }

    before do
      allow(ResponseMap).to receive(:find_by).and_return(response_map)
      allow(Response).to receive(:new).and_return(response_double)
      allow(response_double).to receive(:as_json).and_return({ 'id' => 1 })
      allow(response_double).to receive(:rubric_label).and_return('Response')
    end

    context 'when save succeeds' do
      before do
        allow(response_double).to receive(:save).and_return(true)
      end

      it 'creates a draft and returns 201' do
        expect(Response).to receive(:new).with(hash_including(map_id: response_map.id, is_submitted: false))
        post :create, params: { response_map_id: response_map.id }
        expect(response).to have_http_status(:created)
        body = JSON.parse(response.body)
        expect(body['message']).to eq('Response started successfully')
        expect(body['response']).to eq({ 'id' => 1 })
      end
    end

    context 'when save fails' do
      before do
        allow(response_double).to receive(:save).and_return(false)
        allow(response_double).to receive_message_chain(:errors, :full_messages).and_return(['err'])
      end

      it 'returns 422 with error message' do
        post :create, params: { response_map_id: response_map.id }
        expect(response).to have_http_status(:unprocessable_entity)
        body = JSON.parse(response.body)
        expect(body['error']).to include('err')
      end
    end

    context 'when response_map not found' do
      before do
        allow(ResponseMap).to receive(:find_by).and_return(nil)
      end

      it 'returns 404' do
        post :create, params: { response_map_id: 9999 }
        expect(response).to have_http_status(:not_found)
        body = JSON.parse(response.body)
        expect(body['error']).to eq('ResponseMap not found')
      end
    end
  end

  describe 'PATCH #update' do
    let(:response_double) { double('Response') }

    before do
      allow(controller).to receive(:set_response) { controller.instance_variable_set(:@response, response_double) }
      allow(response_double).to receive(:as_json).and_return({ 'id' => 1 })
      allow(response_double).to receive(:update)
      allow(response_double).to receive(:rubric_label).and_return('Response')
    end

    context 'when response not found' do
      before do
        allow(controller).to receive(:set_response) { controller.instance_variable_set(:@response, nil) }
      end

      it 'returns 404' do
        patch :update, params: { id: 1, response: { content: 'x' } }
        expect(response).to have_http_status(:not_found)
        body = JSON.parse(response.body)
        expect(body['error']).to eq('Response not found')
      end
    end

    context 'when response already submitted' do
      before do
        allow(response_double).to receive(:is_submitted?).and_return(true)
      end

      it 'returns forbidden' do
        patch :update, params: { id: 1, response: { content: 'x' } }
        expect(response).to have_http_status(:forbidden)
        body = JSON.parse(response.body)
        expect(body['error']).to eq('forbidden')
      end
    end

    context 'when update succeeds' do
      before do
        allow(response_double).to receive(:is_submitted?).and_return(false)
        allow(response_double).to receive(:update).and_return(true)
      end

      it 'returns ok and success message' do
        patch :update, params: { id: 1, response: { content: 'x' } }
        expect(response).to have_http_status(:ok)
        body = JSON.parse(response.body)
        expect(body['message']).to eq('Response saved successfully')
      end
    end

    context 'when update receives draft fields only' do
      before do
        allow(response_double).to receive(:is_submitted?).and_return(false)
      end

      it 'passes only editable draft attributes to the model' do
        expect(response_double).to receive(:update) do |attrs|
          expect(attrs.to_h).to eq(
            'additional_comment' => 'Draft note',
            'scores_attributes' => [{ 'id' => '7', 'item_id' => '3', 'answer' => 5, 'comments' => 'well supported' }]
          )
        end.and_return(true)

        patch :update, params: {
          id: 1,
          response: {
            additional_comment: 'Draft note',
            map_id: 999,
            is_submitted: true,
            scores_attributes: [{ id: 7, item_id: 3, answer: 5, comments: 'well supported', question_id: 10, comment: 'ignored' }]
          }
        }

        expect(response).to have_http_status(:ok)
      end
    end

    context 'when update fails' do
      before do
        allow(response_double).to receive(:is_submitted?).and_return(false)
        allow(response_double).to receive(:update).and_return(false)
        allow(response_double).to receive_message_chain(:errors, :full_messages).and_return(['bad'])
      end

      it 'returns unprocessable_entity with errors' do
        patch :update, params: { id: 1, response: { content: 'x' } }
        expect(response).to have_http_status(:unprocessable_entity)
        body = JSON.parse(response.body)
        expect(body['error']).to include('bad')
      end
    end
  end

  describe 'PATCH #submit' do
    let(:server_ts)         { Time.zone.parse('2024-01-15T10:00:00Z') }
    let(:response_double)   { double('Response') }
    let(:response_map_double) { double('ResponseMap') }
    let(:assignment_double) { double('Assignment') }

    before do
      allow(controller).to receive(:set_response) { controller.instance_variable_set(:@response, response_double) }
      allow(response_double).to receive(:rubric_label).and_return('Response')
      allow(response_double).to receive(:response_map).and_return(response_map_double)
      allow(response_map_double).to receive(:reviewer_assignment).and_return(assignment_double)
      allow(controller).to receive(:reviewee_topic_for).with(response_map_double).and_return(nil)
      allow(response_double).to receive(:updated_at).and_return(server_ts)
      allow(response_double).to receive(:without_content?).and_return(false)
      allow(response_double).to receive(:reload)
      allow(response_map_double).to receive(:with_lock).and_yield
    end

    it 'submits under the review\'s row lock' do
      allow(response_double).to receive(:is_submitted?).and_return(true)
      expect(response_map_double).to receive(:with_lock).and_yield
      patch :submit, params: { id: 1 }
    end

    context 'when the review is blank' do
      before do
        allow(response_double).to receive(:is_submitted?).and_return(false)
        allow(response_double).to receive(:without_content?).and_return(true)
      end

      it 'returns 422 and does not submit' do
        expect(response_double).not_to receive(:save)
        patch :submit, params: { id: 1 }
        expect(response).to have_http_status(:unprocessable_entity)
        expect(JSON.parse(response.body)['error']).to eq('Cannot submit a blank response. Answer at least one item.')
      end
    end

    context 'when response not found' do
      before do
        allow(controller).to receive(:set_response) { controller.instance_variable_set(:@response, nil) }
      end

      it 'returns 404' do
        patch :submit, params: { id: 1 }
        expect(response).to have_http_status(:not_found)
      end
    end

    context 'when already submitted' do
      before do
        allow(response_double).to receive(:is_submitted?).and_return(true)
      end

      it 'returns 422 with already submitted message' do
        patch :submit, params: { id: 1 }
        expect(response).to have_http_status(:unprocessable_entity)
        body = JSON.parse(response.body)
        expect(body['error']).to eq('Response has already been submitted')
      end
    end

    context 'optimistic concurrency check' do
      before do
        allow(response_double).to receive(:is_submitted?).and_return(false)
      end

      it 'returns 409 when client timestamp is older than server timestamp' do
        stale_ts = (server_ts - 60).iso8601
        patch :submit, params: { id: 1, updated_at: stale_ts }
        expect(response).to have_http_status(:conflict)
        body = JSON.parse(response.body)
        expect(body['error']).to eq('Your review is out of date. Please refresh and try again.')
      end

      it 'returns 409 when another save landed within the same second' do
        patch :submit, params: { id: 1, updated_at: (server_ts - 0.5).iso8601(3) }
        expect(response).to have_http_status(:conflict)
      end

      it 'proceeds when client timestamp matches server timestamp' do
        allow(DueDate).to receive(:assignment_open_for?).and_return(true)
        allow(response_double).to receive(:aggregate_questionnaire_score).and_return(0)
        allow(response_double).to receive(:is_submitted=).with(true)
        allow(response_double).to receive(:save).and_return(true)

        patch :submit, params: { id: 1, updated_at: server_ts.iso8601 }
        expect(response).to have_http_status(:ok)
      end

      it 'proceeds without a concurrency check when no updated_at param is sent' do
        allow(DueDate).to receive(:assignment_open_for?).and_return(true)
        allow(response_double).to receive(:aggregate_questionnaire_score).and_return(0)
        allow(response_double).to receive(:is_submitted=).with(true)
        allow(response_double).to receive(:save).and_return(true)

        patch :submit, params: { id: 1 }
        expect(response).to have_http_status(:ok)
      end
    end

    context 'when rubric incomplete' do
      before do
        allow(response_double).to receive(:is_submitted?).and_return(false)
        allow(DueDate).to receive(:assignment_open_for?).with(action: :submission, assignment: assignment_double, topic: nil).and_return(true)
        allow(response_double).to receive(:scores).and_return([double('Score', answer: nil)])
        allow(response_double).to receive(:aggregate_questionnaire_score).and_return(42)
        allow(response_double).to receive(:is_submitted=).with(true)
        allow(response_double).to receive(:save).and_return(true)
      end

      it 'does not block submission and returns ok' do
        patch :submit, params: { id: 1 }
        expect(response).to have_http_status(:ok)
        body = JSON.parse(response.body)
        expect(body['message']).to eq('Response submitted and scored successfully')
      end
    end

    context 'when deadline has passed' do
      before do
        allow(response_double).to receive(:is_submitted?).and_return(false)
        allow(DueDate).to receive(:assignment_open_for?).with(action: :submission, assignment: assignment_double, topic: nil).and_return(false)
      end

      it 'returns forbidden with deadline message' do
        patch :submit, params: { id: 1 }
        expect(response).to have_http_status(:forbidden)
        body = JSON.parse(response.body)
        expect(body['error']).to eq('Response deadline has passed')
      end
    end

    context 'when submitting twice (duplicate submission)' do
      before do
        # first call: not submitted, second call: already submitted
        allow(DueDate).to receive(:assignment_open_for?).with(action: :submission, assignment: assignment_double, topic: nil).and_return(true)
        allow(response_double).to receive(:is_submitted?).and_return(false, true)
        allow(response_double).to receive(:scores).and_return([])
        allow(response_double).to receive(:aggregate_questionnaire_score).and_return(42)
        allow(response_double).to receive(:save).and_return(true)
        allow(response_double).to receive(:as_json).and_return({ 'id' => 99 })
        allow(response_double).to receive(:is_submitted=).with(true)
      end

      it 'allows the first submission and rejects the second' do
        patch :submit, params: { id: 1 }
        expect(response).to have_http_status(:ok)

        # second attempt should be blocked as already submitted
        patch :submit, params: { id: 1 }
        expect(response).to have_http_status(:unprocessable_entity)
        body = JSON.parse(response.body)
        expect(body['error']).to eq('Response has already been submitted')
      end
    end
  end

  describe 'DELETE #destroy' do
    let(:response_double) { double('Response') }

    before do
      allow(controller).to receive(:set_response) { controller.instance_variable_set(:@response, response_double) }
    end

    context 'when response not found' do
      before do
        allow(controller).to receive(:set_response) { controller.instance_variable_set(:@response, nil) }
      end

      it 'returns 404' do
        delete :destroy, params: { id: 1 }
        expect(response).to have_http_status(:not_found)
      end
    end

    context 'when destroy succeeds' do
      before do
        allow(response_double).to receive(:destroy).and_return(true)
      end

      it 'returns no content' do
        delete :destroy, params: { id: 1 }
        expect(response).to have_http_status(:no_content)
      end
    end

    context 'when destroy raises' do
      before do
        allow(response_double).to receive(:destroy).and_raise(StandardError.new('boom'))
      end

      it 'returns unprocessable_entity with error message' do
        delete :destroy, params: { id: 1 }
        expect(response).to have_http_status(:unprocessable_entity)
        body = JSON.parse(response.body)
        expect(body['error']).to include('boom')
      end
    end
  end

  describe 'PATCH #unsubmit' do
    let(:response_double) { double('Response') }

    before do
      allow(controller).to receive(:set_response) { controller.instance_variable_set(:@response, response_double) }
      allow(response_double).to receive(:rubric_label).and_return('Response')
    end

    context 'when response not found' do
      before do
        allow(controller).to receive(:set_response) { controller.instance_variable_set(:@response, nil) }
      end

      it 'returns 404' do
        patch :unsubmit, params: { id: 1 }
        expect(response).to have_http_status(:not_found)
      end
    end

    context 'when response is submitted' do
      before do
        allow(response_double).to receive(:is_submitted?).and_return(true)
        allow(response_double).to receive(:update).with(is_submitted: false).and_return(true)
        allow(response_double).to receive(:as_json).and_return({ 'id' => 1 })
      end

      it 'reopens the response and returns ok' do
        patch :unsubmit, params: { id: 1 }
        expect(response).to have_http_status(:ok)
        body = JSON.parse(response.body)
        expect(body['message']).to eq('Response reopened for editing. The reviewer can now make changes.')
      end
    end

    context 'when reopening a submitted response fails' do
      before do
        allow(response_double).to receive(:is_submitted?).and_return(true)
        allow(response_double).to receive(:update).with(is_submitted: false).and_return(false)
        allow(response_double).to receive_message_chain(:errors, :full_messages).and_return(['could not reopen'])
      end

      it 'returns unprocessable_entity with errors' do
        patch :unsubmit, params: { id: 1 }
        expect(response).to have_http_status(:unprocessable_entity)
        body = JSON.parse(response.body)
        expect(body['error']).to include('could not reopen')
      end
    end

    context 'when response already unsubmitted' do
      before do
        allow(response_double).to receive(:is_submitted?).and_return(false)
      end

      it 'returns unprocessable_entity' do
        patch :unsubmit, params: { id: 1 }
        expect(response).to have_http_status(:unprocessable_entity)
        body = JSON.parse(response.body)
        expect(body['error']).to eq('This response is not submitted, so it cannot be reopened')
      end
    end
  end
end

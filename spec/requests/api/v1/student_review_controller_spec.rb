# frozen_string_literal: true

require 'swagger_helper'
require 'json_web_token'

RSpec.describe 'StudentReview API', type: :request do
  before(:all) do
    @roles = create_roles_hierarchy
  end

  let!(:instructor) do
    User.create!(
      username: 'sr_instructor',
      password_digest: 'password',
      role_id: @roles[:instructor].id,
      name: 'SR Instructor',
      email: 'sr_instructor@example.com'
    )
  end

  let!(:student) do
    User.create!(
      username: 'sr_student',
      password_digest: 'password',
      role_id: @roles[:student].id,
      name: 'SR Student',
      email: 'sr_student@example.com'
    )
  end

  let!(:assignment) do
    Assignment.create!(
      name: 'SR Assignment',
      instructor: instructor,
      review_assignment_strategy: 'Auto-Selected'
    )
  end

  let!(:participant) do
    AssignmentParticipant.create!(
      user_id: student.id,
      parent_id: assignment.id,
      handle: student.username
    )
  end

  let!(:reviewee_team) do
    AssignmentTeam.create!(name: 'Reviewee Team', parent_id: assignment.id)
  end

  let(:token)         { JsonWebToken.encode({ id: student.id }) }
  let(:Authorization) { "Bearer #{token}" }

  # -------------------------------------------------------------------------
  # GET /assignments/:assignment_id/student_review/list
  # -------------------------------------------------------------------------
  path '/assignments/{assignment_id}/student_review/list' do
    get 'List of reviews assigned to the current student' do
      tags 'StudentReview'
      produces 'application/json'
      parameter name: :assignment_id, in: :path, type: :integer, required: true
      parameter name: 'Authorization', in: :header, type: :string

      response '200', 'returns empty review list when no reviews assigned' do
        let(:assignment_id) { assignment.id }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['assignment_id']).to eq(assignment.id)
          expect(data['num_reviews_total']).to eq(0)
          expect(data['num_reviews_completed']).to eq(0)
          expect(data['num_reviews_in_progress']).to eq(0)
          expect(data['reviews']).to eq([])
        end
      end

      response '200', 'returns review list with status for assigned reviews' do
        let(:assignment_id) { assignment.id }

        let!(:mapping) do
          ReviewResponseMap.create!(
            reviewer_id: participant.id,
            reviewee_id: reviewee_team.id,
            reviewed_object_id: assignment.id
          )
        end

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['num_reviews_total']).to eq(1)
          expect(data['reviews'].size).to eq(1)
          review = data['reviews'].first
          expect(review['mapping_id']).to eq(mapping.id)
          expect(review['reviewee_team_id']).to eq(reviewee_team.id)
          expect(review['status']).to eq('not_started')
        end
      end

      response '200', 'marks review as completed when last response is submitted' do
        let(:assignment_id) { assignment.id }

        let!(:mapping) do
          ReviewResponseMap.create!(
            reviewer_id: participant.id,
            reviewee_id: reviewee_team.id,
            reviewed_object_id: assignment.id
          )
        end

        let!(:submitted_response) do
          Response.create!(
            map_id: mapping.id,
            is_submitted: true,
            round: 1
          )
        end

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['num_reviews_completed']).to eq(1)
          expect(data['num_reviews_in_progress']).to eq(0)
          review = data['reviews'].first
          expect(review['status']).to eq('completed')
        end
      end

      response '200', 'marks review as in_progress when response started but not submitted' do
        let(:assignment_id) { assignment.id }

        let!(:mapping) do
          ReviewResponseMap.create!(
            reviewer_id: participant.id,
            reviewee_id: reviewee_team.id,
            reviewed_object_id: assignment.id
          )
        end

        let!(:draft_response) do
          Response.create!(
            map_id: mapping.id,
            is_submitted: false,
            round: 1
          )
        end

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['num_reviews_in_progress']).to eq(1)
          review = data['reviews'].first
          expect(review['status']).to eq('in_progress')
        end
      end

      response '403', 'non-participant cannot list reviews' do
        let!(:other_student) do
          User.create!(
            username: 'sr_other',
            password_digest: 'password',
            role_id: @roles[:student].id,
            name: 'Other Student',
            email: 'sr_other@example.com'
          )
        end
        let(:token)         { JsonWebToken.encode({ id: other_student.id }) }
        let(:Authorization) { "Bearer #{token}" }
        let(:assignment_id) { assignment.id }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['error']).to eq('You are not a participant in this assignment.')
        end
      end

      response '401', 'missing token returns Not Authorized' do
        let(:Authorization) { 'Bearer ' }
        let(:assignment_id)   { assignment.id }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['error']).to eq('Not Authorized')
        end
      end
    end
  end

  # -------------------------------------------------------------------------
  # GET /assignments/:assignment_id/student_review/:mapping_id/form
  # -------------------------------------------------------------------------
  path '/assignments/{assignment_id}/student_review/{mapping_id}/form' do
    get 'Review form data for a specific mapping' do
      tags 'StudentReview'
      produces 'application/json'
      parameter name: :assignment_id, in: :path,   type: :integer, required: true
      parameter name: :mapping_id,    in: :path,   type: :integer, required: true
      parameter name: 'Authorization', in: :header, type: :string

      let!(:questionnaire) do
        ReviewQuestionnaire.create!(
          name: 'Peer Review Rubric',
          instructor_id: instructor.id,
          private: false,
          min_item_score: 0,
          max_item_score: 5
        )
      end

      let!(:criterion_item) do
        Item.create!(
          questionnaire: questionnaire,
          txt: 'Is the problem statement clear?',
          item_type: 'Criterion',
          seq: 0,
          weight: 1,
          break_before: true
        )
      end

      let!(:assignment_questionnaire) do
        AssignmentQuestionnaire.create!(
          assignment_id: assignment.id,
          questionnaire_id: questionnaire.id,
          questionnaire_weight: 1.0,
          used_in_round: nil,
          dropdown: false
        )
      end

      let!(:mapping) do
        ReviewResponseMap.create!(
          reviewer_id: participant.id,
          reviewee_id: reviewee_team.id,
          reviewed_object_id: assignment.id
        )
      end

      response '200', 'returns questionnaire and mapping info when no response exists yet' do
        let(:assignment_id) { assignment.id }
        let(:mapping_id)    { mapping.id }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['assignment_id']).to eq(assignment.id)
          expect(data['assignment_name']).to eq(assignment.name)
          expect(data['mapping_id']).to eq(mapping.id)
          expect(data['reviewee_team_name']).to eq(reviewee_team.name)
          expect(data['questionnaire']).not_to be_nil
          expect(data['questionnaire']['name']).to eq('Peer Review Rubric')
          expect(data['questionnaire']['items'].size).to eq(1)
          expect(data['response']).to be_nil
        end
      end

      response '200', 'returns existing submitted response with answers' do
        let(:assignment_id) { assignment.id }
        let(:mapping_id)    { mapping.id }

        let!(:existing_response) do
          Response.create!(
            map_id: mapping.id,
            is_submitted: true,
            round: 1,
            additional_comment: 'Solid work overall.'
          )
        end

        let!(:answer) do
          Answer.create!(
            response_id: existing_response.id,
            item_id: criterion_item.id,
            answer: 4,
            comments: 'Well-explained problem statement.'
          )
        end

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['response']).not_to be_nil
          expect(data['response']['is_submitted']).to be true
          expect(data['response']['additional_comment']).to eq('Solid work overall.')
          expect(data['response']['updated_at']).not_to be_nil
          answers = data['response']['answers']
          expect(answers.size).to eq(1)
          expect(answers.first['item_id']).to eq(criterion_item.id)
          expect(answers.first['answer']).to eq(4)
          expect(answers.first['comments']).to eq('Well-explained problem statement.')
        end
      end

      response '404', 'mapping not found for this assignment' do
        let(:assignment_id) { assignment.id }
        let(:mapping_id)    { 99_999 }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['error']).to eq('No review found with that ID for this assignment.')
        end
      end

      response '403', 'student who is not the reviewer cannot access the form' do
        let!(:other_student) do
          User.create!(
            username: 'sr_form_other',
            password_digest: 'password',
            role_id: @roles[:student].id,
            name: 'Other Student',
            email: 'sr_form_other@example.com'
          )
        end
        let!(:other_participant) do
          AssignmentParticipant.create!(
            user_id: other_student.id, parent_id: assignment.id, handle: other_student.username
          )
        end
        let(:token)         { JsonWebToken.encode({ id: other_student.id }) }
        let(:Authorization) { "Bearer #{token}" }
        let(:assignment_id) { assignment.id }
        let(:mapping_id)    { mapping.id }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['error']).to eq('You are not the author of this review.')
        end
      end

      response '403', 'non-participant cannot access the form' do
        let!(:outsider) do
          User.create!(
            username: 'sr_outsider',
            password_digest: 'password',
            role_id: @roles[:student].id,
            name: 'Outsider',
            email: 'sr_outsider@example.com'
          )
        end
        let(:token)         { JsonWebToken.encode({ id: outsider.id }) }
        let(:Authorization) { "Bearer #{token}" }
        let(:assignment_id) { assignment.id }
        let(:mapping_id)    { mapping.id }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['error']).to eq('You are not a participant in this assignment.')
        end
      end

      response '401', 'missing token returns Not Authorized' do
        let(:Authorization) { 'Bearer ' }
        let(:assignment_id)   { assignment.id }
        let(:mapping_id)      { 1 }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['error']).to eq('Not Authorized')
        end
      end
    end
  end

  # -------------------------------------------------------------------------
  # GET /assignments/:assignment_id/student_review/:mapping_id/list_submitted_artifacts
  # -------------------------------------------------------------------------
  path '/assignments/{assignment_id}/student_review/{mapping_id}/list_submitted_artifacts' do
    get "List one folder of the reviewee team's uploads" do
      tags 'StudentReview'
      produces 'application/json'
      parameter name: :assignment_id, in: :path,   type: :integer, required: true
      parameter name: :mapping_id,    in: :path,   type: :integer, required: true
      parameter name: 'folder[name]', in: :query,  type: :string
      parameter name: 'Authorization', in: :header, type: :string

      let!(:mapping) do
        ReviewResponseMap.create!(
          reviewer_id: participant.id,
          reviewee_id: reviewee_team.id,
          reviewed_object_id: assignment.id
        )
      end
      let(:assignment_id) { assignment.id }
      let(:mapping_id)    { mapping.id }
      let(:'folder[name]') { '/' }
      let(:upload_dir)    { Dir.mktmpdir }

      before do
        reviewee_team.update!(directory_num: 0, submitted_hyperlinks: ['https://example.com/work'].to_yaml)
        allow_any_instance_of(AssignmentTeam).to receive(:path).and_return(upload_dir)
        FileUtils.mkdir_p(File.join(upload_dir, 'docs'))
        File.write(File.join(upload_dir, 'report.txt'), 'content')
      end

      after { FileUtils.remove_entry(upload_dir) if Dir.exist?(upload_dir) }

      response '200', "lists the reviewee team's files, folders and hyperlinks" do
        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['current_folder']).to eq('/')
          expect(data['files'].map { |f| f['name'] }).to eq(['report.txt'])
          expect(data['folders'].map { |f| f['name'] }).to eq(['docs'])
          expect(data['hyperlinks']).to eq(['https://example.com/work'])
        end
      end

      response '200', 'lists nothing when the reviewee team has not uploaded anything' do
        before { reviewee_team.update!(directory_num: nil) }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['files']).to eq([])
          expect(data['folders']).to eq([])
          expect(reviewee_team.reload.directory_num).to be_nil
        end
      end

      response '400', 'path is a file, not a folder' do
        let(:'folder[name]') { '/report.txt' }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['error']).to eq('The specified path is not a directory.')
        end
      end

      response '404', 'mapping not found for this assignment' do
        let(:mapping_id) { 99_999 }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['error']).to eq('No review found with that ID for this assignment.')
        end
      end

      response '403', "student who is not the reviewer cannot list the reviewee's files" do
        let!(:other_student) do
          User.create!(
            username: 'sr_files_other',
            password_digest: 'password',
            role_id: @roles[:student].id,
            name: 'Other Student',
            email: 'sr_files_other@example.com'
          )
        end
        let!(:other_participant) do
          AssignmentParticipant.create!(
            user_id: other_student.id, parent_id: assignment.id, handle: other_student.username
          )
        end
        let(:token) { JsonWebToken.encode({ id: other_student.id }) }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['error']).to eq('You are not the author of this review.')
        end
      end
    end
  end

  # -------------------------------------------------------------------------
  # GET /assignments/:assignment_id/student_review/:mapping_id/download
  # -------------------------------------------------------------------------
  path '/assignments/{assignment_id}/student_review/{mapping_id}/download' do
    get "Download one of the reviewee team's uploaded files" do
      tags 'StudentReview'
      produces 'application/octet-stream'
      parameter name: :assignment_id, in: :path, type: :integer, required: true
      parameter name: :mapping_id, in: :path, type: :integer, required: true
      parameter name: 'current_folder[name]', in: :query, type: :string
      parameter name: :download, in: :query, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string

      let!(:mapping) do
        ReviewResponseMap.create!(
          reviewer_id: participant.id,
          reviewee_id: reviewee_team.id,
          reviewed_object_id: assignment.id
        )
      end
      let(:assignment_id) { assignment.id }
      let(:mapping_id)    { mapping.id }
      let(:'current_folder[name]') { '/' }
      let(:download) { 'report.txt' }
      # The reviewee team's folder sits next to another team's folder, like on the server
      let(:assignment_dir) { Dir.mktmpdir }
      let(:team_dir) { File.join(assignment_dir, '0') }

      before do
        reviewee_team.update!(directory_num: 0)
        allow_any_instance_of(AssignmentTeam).to receive(:path).and_return(team_dir)
        FileUtils.mkdir_p(File.join(team_dir, 'docs'))
        File.write(File.join(team_dir, 'report.txt'), 'reviewee work')
        FileUtils.mkdir_p(File.join(assignment_dir, '1'))
        File.write(File.join(assignment_dir, '1', 'secret.txt'), 'other team')
      end

      after { FileUtils.remove_entry(assignment_dir) if Dir.exist?(assignment_dir) }

      response '200', "sends the reviewee team's file" do
        run_test! do |response|
          expect(response.body).to eq('reviewee work')
        end
      end

      response '400', 'folder name missing' do
        let(:'current_folder[name]') { '' }

        run_test! do |response|
          expect(JSON.parse(response.body)['error']).to eq('Folder name is required.')
        end
      end

      response '400', 'file name missing' do
        let(:download) { '' }

        run_test! do |response|
          expect(JSON.parse(response.body)['error']).to eq('File name is required.')
        end
      end

      response '404', 'file does not exist' do
        let(:download) { 'missing.txt' }

        run_test! do |response|
          expect(JSON.parse(response.body)['error']).to eq("File 'missing.txt' does not exist.")
        end
      end

      response '404', 'a folder cannot be downloaded' do
        let(:download) { 'docs' }

        run_test!
      end

      response '404', "cannot reach another team's file with ../" do
        let(:download) { '../1/secret.txt' }

        run_test! do |response|
          expect(response.body).not_to include('other team')
        end
      end

      response '404', 'mapping not found for this assignment' do
        let(:mapping_id) { 99_999 }

        run_test! do |response|
          expect(JSON.parse(response.body)['error']).to eq('No review found with that ID for this assignment.')
        end
      end

      response '403', "student who is not the reviewer cannot download the reviewee's files" do
        let!(:other_student) do
          User.create!(
            username: 'sr_download_other',
            password_digest: 'password',
            role_id: @roles[:student].id,
            name: 'Other Student',
            email: 'sr_download_other@example.com'
          )
        end
        let!(:other_participant) do
          AssignmentParticipant.create!(
            user_id: other_student.id, parent_id: assignment.id, handle: other_student.username
          )
        end
        let(:token) { JsonWebToken.encode({ id: other_student.id }) }

        run_test! do |response|
          expect(JSON.parse(response.body)['error']).to eq('You are not the author of this review.')
        end
      end
    end
  end
end

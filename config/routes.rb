# frozen_string_literal: true

Rails.application.routes.draw do

  mount Rswag::Api::Engine => 'api-docs'
  mount Rswag::Ui::Engine => 'api-docs'
  # Define your application routes per the DSL in https://guides.rubyonrails.org/routing.html

  # Defines the root path route ("/")
  # root "articles#index"
  post '/login', to: 'authentication#login'
      resources :institutions
      resources :roles do
        collection do
          # Get all roles that are subordinate to a role of a logged in user
          get 'subordinate_roles', action: :subordinate_roles
        end
      end
      resources :users do
        collection do
          get 'institution/:id', action: :institution_users
          get ':id/managed', action: :managed_users
          get 'role/:name', action: :role_users
        end
      end
      resources :assignments do
        member do
          get :review_grades_out_of_bounds
        end
        collection do
          post '/:assignment_id/add_participant/:user_id',action: :add_participant
          delete '/:assignment_id/remove_participant/:user_id',action: :remove_participant
          patch '/:assignment_id/remove_assignment_from_course',action: :remove_assignment_from_course
          patch '/:assignment_id/assign_course/:course_id',action: :assign_course
          post '/:assignment_id/copy_assignment', action: :copy_assignment
          get '/:assignment_id/has_topics',action: :has_topics
          get '/:assignment_id/show_assignment_details',action: :show_assignment_details
          get '/:assignment_id/team_assignment', action: :team_assignment
          get '/:assignment_id/has_teams', action: :has_teams
          get '/:assignment_id/valid_num_review/:review_type', action: :valid_num_review
          get '/:assignment_id/varying_rubrics_by_round', action: :varying_rubrics_by_round?
          post '/:assignment_id/create_node',action: :create_node
        end
        member do
          get :calibration_submissions
          get :submissions
          get 'submissions/:team_id/download', action: :download_submission_file, as: :download_submission_file
          get 'submissions/:team_id/history', action: :submission_history, as: :submission_history
        end
      end

      resources :bookmarks, except: [:new, :edit] do
        member do
          get 'bookmarkratings', to: 'bookmarks#get_bookmark_rating_score'
          post 'bookmarkratings', to: 'bookmarks#save_bookmark_rating_score'
        end
      end
      resources :student_tasks do
        collection do
          get :list, action: :list
          get 'show/:id', action: :show
        end
      end

      resources :courses do
        collection do
          get ':id/add_ta/:ta_id', action: :add_ta
          get ':id/tas', action: :view_tas
          get ':id/remove_ta/:ta_id', action: :remove_ta
          get ':id/copy', action: :copy
        end
        member do
          scope :course_report do
            get :grade_summary, controller: 'course_reports', action: :grade_summary
            get :all_reviews,   controller: 'course_reports', action: :all_reviews
          end
        end
      end

      resources :questionnaires do
        collection do
          post 'copy/:id', to: 'questionnaires#copy', as: 'copy'
          get 'toggle_access/:id', to: 'questionnaires#toggle_access', as: 'toggle_access'
        end
      end

      resources :items do
        collection do
          get :types
          get 'show_all/questionnaire/:id', to:'items#show_all#questionnaire', as: 'show_all'
          delete 'delete_all/questionnaire/:id', to:'items#delete_all#questionnaire', as: 'delete_all'
        end
      end

      resources :review_mappings, only: [] do
        collection do
          post :assign_round_robin
          post :assign_random
          post :assign_from_csv
          post :request_review_fewest
          post :request_review_topic_balance
          post :assign_calibration
          post :assign_quiz
          delete :delete_all_for_reviewer
          # Student-facing dynamic review
          get  :eligible_topics
          post :request_review
        end

        member do
          patch :submit_review
          patch :unsubmit_review
          patch :assign_review_grade
          delete :delete_mapping
        end
      end

      # Student review list and the reviewee team's files
      scope '/assignments/:assignment_id' do
        get 'student_review/list', to: 'student_review#list', as: :student_review_list
        get 'student_quizzes/list', to: 'student_quizzes#list', as: :student_quizzes_list
        get 'student_review/:mapping_id/list_submitted_artifacts', to: 'student_review#list_submitted_artifacts',
                                                                   as: :student_review_list_submitted_artifacts
      end

      resources :signed_up_teams do
        collection do
          post '/sign_up', to: 'signed_up_teams#sign_up'
          post '/sign_up_student', to: 'signed_up_teams#sign_up_student'
        end
        member do
          post :create_advertisement
          patch :update_advertisement
          delete :remove_advertisement
        end
      end

      # Every uploaded file is downloaded here; see DownloadsController
      get 'download', to: 'downloads#show'

      resources :submitted_content do
        collection do
          get    :list_submitted_artifacts
          delete :remove_hyperlink
          post   :submit_file
          post   :submit_hyperlink
          post   :folder_action
        end
      end

      resources :join_team_requests do
        member do
          patch 'accept', to: 'join_team_requests#accept'
          patch 'decline', to: 'join_team_requests#decline'
        end
        collection do
          get 'for_team/:team_id', to: 'join_team_requests#for_team'
          get 'by_user/:user_id', to: 'join_team_requests#by_user'
          get 'pending', to: 'join_team_requests#pending'
        end
      end

      resources :project_topics do
        collection do
          get :filter
          delete '/', to: 'project_topics#destroy'
        end
      end

      resources :invitations do
        collection do
          get '/sent_by/team/:team_id', to: 'invitations_sent_by_team'
          get '/sent_by/participant/:participant_id', to: 'invitations_sent_by_participant'
          get '/sent_to/:participant_id', to: 'invitations_sent_to_participant'
        end
      end

      resources :account_requests do
        collection do
          get :pending, action: :pending_requests
          get :processed, action: :processed_requests
        end
      end

      resources :participants do
        collection do
          get '/assignment/:assignment_id', to: 'participants#list_assignment_participants'
          get '/teammates', to: 'participants#teammates'
          get '/course/:course_id', to: 'participants#list_course_participants'
          post '/course/:course_id', to: 'participants#add_to_course'
          post '/assignment/:assignment_id/copy_from_course', to: 'participants#copy_from_course'
          post '/assignment/:assignment_id/copy_to_course', to: 'participants#copy_to_course'
          get '/:id', to: 'participants#show'
          get '/:id/timeline', to: 'participants#timeline'
          post '/:authorization', to: 'participants#add'
          patch '/:id/:authorization', to: 'participants#update_authorization'
          delete '/:id', to: 'participants#destroy'
        end
      end

      resources :student_teams, only: %i[create update] do
        collection do
          get :view
          get :mentor
          get :remove_participant
          put '/leave', to: 'student_teams#leave_team'
        end
      end

      resources :teams do
        member do
          get 'members'
          post 'members', to: 'teams#add_member'
          delete 'members/:user_id', to: 'teams#remove_member'

          get 'join_requests'
          post 'join_requests', to: 'teams#create_join_request'
          put 'join_requests/:join_request_id', to: 'teams#update_join_request'
        end
      end
      resources :teams_participants, only: [] do
        collection do
          put :update_duty
        end
        member do
          get :list_participants
          post :add_participant
          delete :delete_participants
        end
      end
      resources :reports, only: [] do
        collection do
          post :generate_report
        end
      end

      resources :review_reports, only: [:update]

      resources :grades do
        collection do
          get '/:assignment_id/view_all_scores', to: 'grades#view_all_scores'
          patch '/:participant_id/assign_grade', to: 'grades#assign_grade'
          get '/:participant_id/edit', to: 'grades#edit'
          get '/:assignment_id/:participant_id/get_review_tableau_data', to: 'grades#get_review_tableau_data'
          get '/:assignment_id/view_our_scores', to: 'grades#view_our_scores'
          get '/:assignment_id/view_my_scores', to: 'grades#view_my_scores'
          get '/:participant_id/instructor_review', to: 'grades#instructor_review'
        end
      end
      resources :responses do
        collection do
          get :form             # GET /responses/form?map_id=:id
          get :files            # files attached to reviews, all keyed by ?map_id=
          post :files, action: :upload_file
          delete :files, action: :delete_file
        end
        member do
          patch :submit         # PATCH /responses/:id/submit
          patch :unsubmit       # PATCH /responses/:id/unsubmit
        end
      end
      resources :duties do
        collection do
          get :accessible_duties
        end
      end
      resources :assignments do
        resources :duties, controller: 'assignments_duties', only: [:index, :create, :destroy]
      end
end

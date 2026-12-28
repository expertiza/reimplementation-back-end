# frozen_string_literal: true

require 'swagger_helper'
require 'json_web_token'

RSpec.describe 'Participant copying', type: :request do
  before(:all) { @roles = create_roles_hierarchy }

  def make(username, role, **attributes)
    User.create!(username: username, password: 'password123', role_id: @roles[role].id, name: username,
                 email: "#{username}@example.com", **attributes)
  end

  def as(user)
    { 'Authorization' => "Bearer #{JsonWebToken.encode({ id: user.id })}" }
  end

  let!(:instructor) { make('prof', :instructor) }
  let!(:student) { make('stu', :student, handle: 'stu_handle', parent: instructor) }
  let(:institution) { Institution.create!(name: 'NC') }
  let(:course) { Course.create!(name: 'C', instructor: instructor, institution: institution, directory_path: 'c') }
  let(:assignment) { Assignment.create!(name: 'A', instructor: instructor, course: course) }

  def copy(direction, actor = instructor)
    post "/participants/assignment/#{assignment.id}/#{direction}", headers: as(actor)
  end

  it 'copies course participants into the assignment once, keeping their permissions' do
    CourseParticipant.create!(parent_id: course.id, user_id: student.id, handle: 'stu', authorization: 'reader',
                              can_submit: false)

    2.times { copy('copy_from_course') }

    expect(response.parsed_body['message']).to eq('0 participant(s) copied.')
    expect(assignment.participants.where(user_id: student.id).pluck(:authorization, :can_submit))
      .to eq([['reader', false]])
  end

  it 'copies assignment participants to the course' do
    AssignmentParticipant.create!(parent_id: assignment.id, user_id: student.id, handle: 'stu')

    copy('copy_to_course')

    expect(response).to have_http_status(:ok)
    expect(course.participants.pluck(:user_id)).to eq([student.id])
  end

  it 'never sends password or token columns in either roster' do
    CourseParticipant.create!(parent_id: course.id, user_id: student.id, handle: 'h')
    AssignmentParticipant.create!(parent_id: assignment.id, user_id: student.id, handle: 'h')

    ["/participants/course/#{course.id}", "/participants/assignment/#{assignment.id}"].each do |url|
      get url, headers: as(instructor)
      user = response.parsed_body.first['user']
      expect(user).to include('username' => 'stu', 'parent' => { 'id' => instructor.id, 'username' => 'prof' })
      expect(response.body).not_to include('password_digest', 'persistence_token'), url
    end
  end

  it 'uses the username when the preferred handle is only spaces' do
    student.update!(handle: '   ')
    CourseParticipant.create!(parent_id: course.id, user_id: student.id, handle: 'h')

    copy('copy_from_course')

    expect(response).to have_http_status(:ok)
    expect(assignment.participants.find_by(user_id: student.id).handle).to eq('stu')
  end

  it "lists a user's records and timeline only to themselves and the staff concerned" do
    mine = AssignmentParticipant.create!(parent_id: assignment.id, user_id: student.id, handle: 'h')
    outsider = make('outsider', :ta)

    { instructor => [mine.id], student => [mine.id], outsider => [] }.each do |user, ids|
      get "/participants/user/#{student.id}", headers: as(user)
      expect(response.parsed_body.pluck('id')).to eq(ids), user.username
    end

    { instructor => :ok, student => :ok, outsider => :forbidden }.each do |user, status|
      get "/participants/#{mine.id}/timeline", headers: as(user)
      expect(response).to have_http_status(status), user.username
    end
  end

  it 'refuses a student' do
    copy('copy_to_course', student)

    expect(response).to have_http_status(:forbidden)
  end
end

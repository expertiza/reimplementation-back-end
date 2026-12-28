# frozen_string_literal: true

require 'swagger_helper'
require 'json_web_token'

RSpec.describe 'Users access', type: :request do
  before(:all) { @roles = create_roles_hierarchy }

  def make(username, role)
    User.create!(username: username, password: 'password123', role_id: @roles[role].id, name: username,
                 email: "#{username}@example.com")
  end

  def as(user)
    { 'Authorization' => "Bearer #{JsonWebToken.encode({ id: user.id })}" }
  end

  def change(actor, target, attributes)
    patch "/users/#{target.id}", params: { user: attributes }, headers: as(actor), as: :json
  end

  let!(:student) { make('stu', :student) }
  let!(:other) { make('other', :student) }
  let!(:instructor) { make('prof', :instructor) }
  let!(:peer) { make('peer', :instructor) }

  it 'lets students read only themselves' do
    get "/users/#{student.id}", headers: as(student)
    expect(response).to have_http_status(:ok)

    ['/users', "/users/#{other.id}", "/users/#{instructor.id}/managed", '/users/role/instructor'].each do |url|
      get url, headers: as(student)
      expect(response).to have_http_status(:forbidden), url
    end
  end

  it 'stops students creating, changing or deleting users, themselves included' do
    change(student, student, role_id: @roles[:admin].id)
    expect(response).to have_http_status(:forbidden)

    change(student, other, password: 'hijacked123')
    expect(response).to have_http_status(:forbidden)

    delete "/users/#{other.id}", headers: as(student)
    expect(response).to have_http_status(:forbidden)

    post '/users', params: { user: { username: 'root', role_id: @roles[:admin].id } }, headers: as(student), as: :json
    expect(response).to have_http_status(:forbidden)
    expect(student.reload.role_id).to eq(@roles[:student].id)
  end

  it 'lets staff change lower roles and themselves' do
    change(instructor, student, name: 'Renamed', role_id: @roles[:ta].id)
    expect(response).to have_http_status(:ok)

    change(instructor, instructor, name: 'Prof', role_id: @roles[:instructor].id)
    expect(response).to have_http_status(:ok)
  end

  it 'lets a TA create and delete users below their role' do
    ta = make('helper', :ta)

    post '/users', params: { user: { username: 'newbie', password: 'password123', name: 'New', email: 'n@example.com',
                                     role_id: @roles[:student].id } }, headers: as(ta), as: :json
    expect(response).to have_http_status(:created)
    expect(User.find_by(username: 'newbie').role_id).to eq(@roles[:student].id)

    delete "/users/#{other.id}", headers: as(ta)
    expect(response).to have_http_status(:no_content)
    expect(User.exists?(other.id)).to be(false)
  end

  it 'answers 422, not 500, when :user is empty' do
    ['', []].each do |empty|
      patch "/users/#{student.id}", params: { user: empty }, headers: as(instructor), as: :json
      expect(response).to have_http_status(:unprocessable_entity), empty.inspect
    end
  end

  it 'stops staff promoting anyone to their level or touching peers' do
    change(instructor, student, role_id: @roles[:instructor].id)
    expect(response).to have_http_status(:forbidden)

    change(instructor, instructor, role_id: @roles[:admin].id)
    expect(response).to have_http_status(:forbidden)

    change(instructor, peer, password: 'hijacked123')
    expect(response).to have_http_status(:forbidden)
  end
end

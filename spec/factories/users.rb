# spec/factories/users.rb
FactoryBot.define do
  factory :password_reset_user, parent: :user, class: 'User' do
    password { 'password123' }
    password_confirmation { 'password123' }
  end
end
  
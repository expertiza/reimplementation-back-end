# frozen_string_literal: true

class PasswordResetMailDeliveryJob < ActionMailer::MailDeliveryJob
  self.log_arguments = false
end

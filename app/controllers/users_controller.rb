class UsersController < ApplicationController
  rescue_from ActiveRecord::RecordNotFound, with: :user_not_found
  rescue_from ActionController::ParameterMissing, with: :parameter_missing

  # Who may do what with user accounts:
  # - Anyone may view their own account.
  # - TAs and above may view any account.
  # - TAs and above may create, edit or delete accounts whose role is below their own,
  #   and may only assign roles below their own.
  # - They may also edit (not delete) their own account, keeping their current role.
  def action_allowed?
    case params[:action]
    when 'show'
      current_user_has_id?(params[:id]) || current_user_has_ta_privileges?
    when 'create', 'update', 'destroy'
      current_user_has_ta_privileges? && may_change_target? && may_assign_role?
    else
      current_user_has_ta_privileges?
    end
  end

  def index
    users = User.all
    render json: users, status: :ok
  end

  # GET /users/:id
  def show
    user = User.find(params[:id])
    render json: user, status: :ok
  end

  # POST /users
  def create
    # Add default password for a user if the password is not provided
    params[:user][:password] ||= 'password'
    user = User.new(user_params)
    if user.save
      render json: user, status: :created
    else
      render json: user.errors, status: :unprocessable_entity
    end
  end

  # PATCH/PUT /users/:id
  def update
    user = User.find(params[:id])
    if user.update(user_params)
      render json: user, status: :ok
    else
      render json: user.errors, status: :unprocessable_entity
    end
  end

  # DELETE /users/:id
  def destroy
    user = User.find(params[:id])
    user.destroy
    render json: { message: "User #{user.username} with id #{params[:id]} deleted successfully!" }, status: :no_content
  end

  # GET /users/institution/:id
  # Get all users for an institution
  def institution_users
    institution = Institution.find(params[:id])
    users = institution.users
    render json: users, status: :ok
  rescue ActiveRecord::RecordNotFound => e
    render json: { error: e.message }, status: :not_found
  end

  # GET /users/:id/managed
  # Get all users that are managed by a user
  def managed_users
    parent = User.find(params[:id])
    if parent.student?
      render json: { error: 'Students do not manage any users' }, status: :unprocessable_entity
      return
    end
    parent = User.instantiate(parent)
    users = parent.managed_users
    render json: users, status: :ok
  end

  # Get role based users
  # GET /users/role/:name
  def role_users
    name = params[:name].split('_').map(&:capitalize).join(' ')
    role = Role.find_by(name:)
    users = role.users
    render json: users, status: :ok
  rescue ActiveRecord::RecordNotFound => e
    render json: { error: e.message }, status: :not_found
  end

  private

  # Whether the current user may create, edit or delete the user named in the request.
  # You may edit yourself (not delete yourself) and anyone whose role is below yours.
  def may_change_target?
    target = User.find_by(id: params[:id])
    return true if target.nil? # create, or an unknown id that will 404
    return params[:action] == 'update' if target.id == current_user.id

    outranks?(target.role)
  end

  # Whether the role sent in the request is one the current user may hand out: any role below
  # their own, or the role they already have when saving their own record.
  def may_assign_role?
    # A malformed :user ("" or []) is left for user_params to reject with 422
    user = params[:user]
    role = Role.find_by(id: user[:role_id]) if user.is_a?(ActionController::Parameters)
    return true if role.nil? || outranks?(role)

    # Saving your own record sends back the role you already have
    params[:id].to_i == current_user.id && role.id == current_user.role_id
  end

  # True if the current user's role is strictly higher than the given role (nil counts as lower).
  def outranks?(role)
    role.nil? || !role.all_privileges_of?(current_user.role)
  end

  # Only allow a list of trusted parameters through.
  def user_params
    params.require(:user).permit(:id, :username, :role_id, :name, :email, :parent_id, :institution_id,
                                 :email_on_review, :email_on_submission, :email_on_review_of_review,
                                 :handle, :copy_of_emails, :password, :password_confirmation)
  end

  def user_not_found
    render json: { error: "User with id #{params[:id]} not found" }, status: :not_found
  end

  def parameter_missing
    render json: { error: 'Parameter missing' }, status: :unprocessable_entity
  end
end

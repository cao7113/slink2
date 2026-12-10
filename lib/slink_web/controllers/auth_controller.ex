defmodule SlinkWeb.AuthController do
  use SlinkWeb, :controller
  use AshAuthentication.Phoenix.Controller
  require Logger

  def success(conn, _activity, user, _token) do
    return_to = get_session(conn, :return_to) || ~p"/"

    conn
    |> delete_session(:return_to)
    |> store_in_session(user)
    |> assign(:current_user, user)
    |> put_flash(:info, "You are now signed in")
    |> redirect(to: return_to)
  end

  def failure(conn, activity, reason) do
    msg = better_error_msg(reason)

    Logger.warning(
      "Failed to sign in with Authx: activity = #{inspect(activity)}, message = #{msg}, reason = #{inspect(reason)}"
    )

    conn
    |> put_flash(:error, "Woops... [#{msg}]")
    |> redirect(to: ~p"/sign-in")
  end

  def better_error_msg(
        %AshAuthentication.Errors.AuthenticationFailed{
          caused_by: %Ash.Error.Forbidden{errors: [error | _]}
        } = _error
      ) do
    better_error_msg(error)

    # %AshAuthentication.Errors.AuthenticationFailed{caused_by: %Ash.Error.Forbidden{bread_crumbs: ["Error returned from: Slink.Accounts.User.register_with_authx"],  changeset: "#Changeset<>",  errors: [%AshAuthentication.Errors.AuthenticationFailed{caused_by: %{message: "A different authx identity is already linked to this account", module: AshAuthentication.Strategy.OAuth2.UserResolver, action: :register_with_authx, strategy: %AshAuthentication.Strategy.OAu
  end

  def better_error_msg(
        %AshAuthentication.Errors.AuthenticationFailed{
          caused_by: %{message: msg}
        } = _error
      )
      when is_binary(msg) do
    msg
  end

  def better_error_msg(error) do
    Exception.message(error)
  end

  def sign_out(conn, _params) do
    return_to = get_session(conn, :return_to) || ~p"/"

    conn
    |> clear_session(:slink)
    |> put_flash(:info, "You are now signed out")
    |> redirect(to: return_to)
  end

  def sign_in_with_return(conn, %{"return_to" => return_to}) do
    conn
    |> put_session(:return_to, safe_return_to(return_to))
    |> redirect(to: ~p"/sign-in")
  end

  def sign_in_with_return(conn, _params), do: redirect(conn, to: ~p"/sign-in")

  defp safe_return_to(return_to) do
    if String.starts_with?(return_to, "/") and not String.starts_with?(return_to, "//") do
      return_to
    else
      ~p"/"
    end
  end
end

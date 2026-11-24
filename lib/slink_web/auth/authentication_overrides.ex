defmodule SlinkWeb.Auth.AuthenticationOverrides do
  use AshAuthentication.Phoenix.Overrides

  # UI overrides for the AshAuthentication sign-in page.
  # See https://hexdocs.pm/ash_authentication_phoenix/ui-overrides.html

  alias AshAuthentication.Phoenix.{Components, SignInLive}

  override SignInLive do
    set :root_class, "flex min-h-[65vh] items-center justify-center py-12"
  end

  override Components.SignIn do
    set :root_class,
        "w-full max-w-md rounded-3xl border border-slate-200 bg-white p-6 shadow-xl shadow-slate-950/5 sm:p-8"

    set :strategy_class, "w-full"
  end

  override Components.Banner do
    set :image_url, nil
    set :dark_image_url, nil
    set :text, "Keep every link you love."
    set :text_class, "text-center text-2xl font-semibold tracking-tight text-indigo-800"
  end

  override Components.OAuth2 do
    set :root_class, "w-full"

    set :link_class,
        "mt-4 inline-flex w-full items-center justify-center gap-2 rounded-xl bg-indigo-600 px-4 py-3 text-sm font-semibold text-white shadow-lg shadow-indigo-600/20 transition hover:-translate-y-0.5 hover:bg-indigo-500 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-indigo-700"

    # The built-in OIDC icon renders as a clipped glyph; the text-only button
    # is cleaner and on-brand.
    set :icon_class, "hidden"
  end
end

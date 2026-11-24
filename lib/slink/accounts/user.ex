defmodule Slink.Accounts.User do
  use Ash.Resource,
    otp_app: :slink,
    domain: Slink.Accounts,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshAuthentication, AshAdmin.Resource]

  admin do
    table_columns [:email]
    actor? true
  end

  authentication do
    tokens do
      enabled? true
      token_resource Slink.Accounts.Token
      signing_secret Slink.Secrets
      store_all_tokens? true
      require_token_presence_for_authentication? true
    end

    strategies do
      oidc :authx do
        client_id Slink.Secrets
        base_url Slink.Secrets
        redirect_uri Slink.Secrets
        identity_resource Slink.Accounts.UserIdentity

        client_authentication_method "none"
        code_verifier true
        nonce true
        trust_email_verified? true
        authorization_params scope: "email"
      end
    end
  end

  postgres do
    table "users"
    repo Slink.Repo
  end

  actions do
    defaults [:read]

    read :get_by_subject do
      description "Get a user by the subject claim in a JWT"
      argument :subject, :string, allow_nil?: false
      get? true
      prepare AshAuthentication.Preparations.FilterBySubject
    end

    read :get_by_email do
      description "Looks up a user by their email"
      get_by :email
    end

    create :register_with_authx do
      description "Register or link a user from an Authx OIDC login."

      argument :user_info, :map, allow_nil?: false
      argument :oauth_tokens, :map, allow_nil?: false, sensitive?: true

      upsert? true
      upsert_identity :unique_email
      upsert_fields [:email]

      change AshAuthentication.GenerateTokenChange
      change Slink.Accounts.Changes.SetEmailFromUserInfo
      change AshAuthentication.Strategy.OAuth2.IdentityChange
    end
  end

  policies do
    bypass AshAuthentication.Checks.AshAuthenticationInteraction do
      authorize_if always()
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :email, :ci_string do
      allow_nil? false
      public? true
    end
  end

  identities do
    identity :unique_email, [:email]
  end
end

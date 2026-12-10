defmodule Slink.Accounts.User do
  use Ash.Resource,
    otp_app: :slink,
    domain: Slink.Accounts,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshAuthentication, AshAdmin.Resource]

  admin do
    table_columns [:email, :allow_submit_at]
    update_actions [:grant_submit_access, :revoke_submit_access]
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

        client_authentication_method "none"
        authorization_params scope: "email"
        code_verifier true
        nonce true
        trust_email_verified? true
        identity_resource Slink.Accounts.UserIdentity
      end

      api_key :api_key do
        api_key_relationship :valid_api_keys
        api_key_hash_attribute :api_key_hash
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

    # Internal action: intended to be called only from `Slink.Admins` with `authorize?: false`.
    create :_register_by_email do
      description "Internal action to create or reuse a user by email from Slink.Admins."

      accept [:email]
      upsert? true
      upsert_identity :unique_email
      upsert_fields [:email]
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

    update :grant_submit_access do
      description "Grants link submission access as of now. Administrators only."

      require_atomic? false

      change Slink.Accounts.Changes.GrantSubmitAccess
      change Slink.Accounts.Changes.RecordSubmitEligibilityEvent
    end

    update :revoke_submit_access do
      description "Revokes link submission access. Administrators only."

      require_atomic? false

      change set_attribute(:allow_submit_at, nil)
      change Slink.Accounts.Changes.RecordSubmitEligibilityEvent
    end

    read :sign_in_with_api_key do
      argument :api_key, :string, allow_nil?: false, sensitive?: true
      prepare AshAuthentication.Strategy.ApiKey.SignInPreparation
    end
  end

  policies do
    bypass AshAuthentication.Checks.AshAuthenticationInteraction do
      authorize_if always()
    end

    policy action([:grant_submit_access, :revoke_submit_access]) do
      authorize_if Slink.Admins.Checks.AdminCheck
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :email, :ci_string do
      allow_nil? false
      public? true
    end

    attribute :allow_submit_at, :utc_datetime_usec do
      allow_nil? true
      public? true

      description """
      When non-nil, the user may create links. The value records when
      submission access was granted; it is managed by administrators.
      """
    end
  end

  relationships do
    has_many :valid_api_keys, Slink.Accounts.ApiKey do
      filter expr(valid)
    end
  end

  identities do
    identity :unique_email, [:email]
  end
end

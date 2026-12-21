import Config

# config/runtime.exs is executed for all environments, including
# during releases. It is executed after compilation and before the
# system starts, so it is typically used to load production configuration
# and secrets from environment variables or elsewhere. Do not define
# any compile-time configuration in here, as it won't be applied.
# The block below contains prod specific runtime configuration.

# ## Using releases
#
# If you use `mix release`, you need to explicitly enable the server
# by passing the PHX_SERVER=true when you start it:
#
#     PHX_SERVER=true bin/marskal start
#
# Alternatively, you can use `mix phx.gen.release` to generate a `bin/server`
# script that automatically sets the env var above.
if System.get_env("PHX_SERVER") do
  config :marskal, MarskalWeb.Endpoint, server: true
end

# Todoist OAuth. Absent credentials hide a working sign-in; the import page
# explains that. Tests keep the stub from test.exs and read no secrets. The
# token from a sign-in is not stored.
if config_env() != :test do
  todoist = Application.get_env(:marskal, Marskal.Imports.Todoist, [])

  todoist_redirect =
    case System.get_env("TODOIST_REDIRECT_URI") do
      uri when is_binary(uri) and uri != "" ->
        uri

      _ ->
        if config_env() == :prod do
          "https://#{System.get_env("PHX_HOST") || "marskal.example"}/imports/todoist/callback"
        else
          todoist[:redirect_uri]
        end
    end

  config :marskal, Marskal.Imports.Todoist,
    client_id: System.get_env("TODOIST_CLIENT_ID") || todoist[:client_id],
    client_secret: System.get_env("TODOIST_CLIENT_SECRET") || todoist[:client_secret],
    redirect_uri: todoist_redirect,
    req_options: todoist[:req_options] || []
end

# security.txt (RFC 9116) at /.well-known/security.txt. The file is served
# when both SECURITY_TXT_CONTACT and SECURITY_TXT_EXPIRES are set. Contact
# and the link fields are whitespace-separated URIs. The other variables
# add optional fields and may be unset: SECURITY_TXT_ENCRYPTION,
# SECURITY_TXT_ACKNOWLEDGMENTS, SECURITY_TXT_PREFERRED_LANGUAGES (tags
# separated by commas), SECURITY_TXT_CANONICAL, SECURITY_TXT_POLICY,
# SECURITY_TXT_HIRING, SECURITY_TXT_CSAF, and SECURITY_TXT_BUG_BOUNTY
# (`true` or `false`). Tests leave the whole set unset.
if config_env() != :test do
  security_txt =
    for {key, var} <- [
          contact: "SECURITY_TXT_CONTACT",
          expires: "SECURITY_TXT_EXPIRES",
          encryption: "SECURITY_TXT_ENCRYPTION",
          acknowledgments: "SECURITY_TXT_ACKNOWLEDGMENTS",
          preferred_languages: "SECURITY_TXT_PREFERRED_LANGUAGES",
          canonical: "SECURITY_TXT_CANONICAL",
          policy: "SECURITY_TXT_POLICY",
          hiring: "SECURITY_TXT_HIRING",
          csaf: "SECURITY_TXT_CSAF",
          bug_bounty: "SECURITY_TXT_BUG_BOUNTY"
        ],
        value = System.get_env(var),
        is_binary(value) and String.trim(value) != "" do
      {key, value}
    end

  if security_txt != [] do
    config :marskal, MarskalWeb.SecurityTxt, security_txt
  end
end

# Ory Hydra (ADR 0021). Development uses the devenv process; production
# reaches the admin API on localhost and serves the public one on PHX_HOST.
if config_env() != :test do
  config :marskal, Marskal.Hydra,
    admin_url:
      System.get_env("HYDRA_ADMIN_URL") ||
        if(config_env() == :prod, do: "http://127.0.0.1:4445", else: "http://127.0.0.1:8277"),
    public_url:
      System.get_env("HYDRA_PUBLIC_URL") ||
        if(config_env() == :prod,
          do: "https://#{System.get_env("PHX_HOST") || "marskal.example"}",
          else: "http://marskal.localhost:8276"
        )
end

default_port = if config_env() == :dev, do: "8275", else: "4000"

config :marskal, MarskalWeb.Endpoint,
  http: [
    ip: {127, 0, 0, 1},
    port: String.to_integer(System.get_env("PORT", default_port))
  ]

if config_env() == :dev do
  # Reload browser tabs when matching files change.
  config :marskal, MarskalWeb.Endpoint,
    live_reload: [
      web_console_logger: true,
      patterns: [
        # Static assets, except user uploads
        ~r"priv/static/(?!uploads/).*\.(js|css|png|jpeg|jpg|gif|svg)$"E,
        # Gettext translations
        ~r"priv/gettext/.*\.po$"E,
        # Router, Controllers, LiveViews and LiveComponents
        ~r"lib/marskal_web/router\.ex$"E,
        ~r"lib/marskal_web/(controllers|live|components)/.*\.(ex|heex)$"E
      ]
    ]
end

if config_env() == :prod do
  database_url =
    System.get_env("DATABASE_URL") ||
      raise """
      environment variable DATABASE_URL is missing.
      For example: ecto://USER:PASS@HOST/DATABASE
      """

  maybe_ipv6 = if System.get_env("ECTO_IPV6") in ~w(true 1), do: [:inet6], else: []

  config :marskal, Marskal.Repo,
    # ssl: true,
    url: database_url,
    pool_size: String.to_integer(System.get_env("POOL_SIZE") || "10"),
    # For machines with several cores, consider starting multiple pools of `pool_size`
    # pool_count: 4,
    socket_options: maybe_ipv6

  # The secret key base is used to sign/encrypt cookies and other secrets.
  # A default value is used in config/dev.exs and config/test.exs but you
  # want to use a different value for prod and you most likely don't want
  # to check this value into version control, so we use an environment
  # variable instead.
  secret_key_base =
    System.get_env("SECRET_KEY_BASE") ||
      raise """
      environment variable SECRET_KEY_BASE is missing.
      You can generate one by calling: mix phx.gen.secret
      """

  host = System.get_env("PHX_HOST") || "marskal.example"

  config :marskal, :dns_cluster_query, System.get_env("DNS_CLUSTER_QUERY")

  config :marskal, MarskalWeb.Endpoint,
    # Listens on loopback (above); nginx terminates TLS in front of it.
    url: [host: host, port: 443, scheme: "https"],
    secret_key_base: secret_key_base

  # ## SSL Support
  #
  # To get SSL working, you will need to add the `https` key
  # to your endpoint configuration:
  #
  #     config :marskal, MarskalWeb.Endpoint,
  #       https: [
  #         ...,
  #         port: 443,
  #         cipher_suite: :strong,
  #         keyfile: System.get_env("SOME_APP_SSL_KEY_PATH"),
  #         certfile: System.get_env("SOME_APP_SSL_CERT_PATH")
  #       ]
  #
  # The `cipher_suite` is set to `:strong` to support only the
  # latest and more secure SSL ciphers. This means old browsers
  # and clients may not be supported. You can set it to
  # `:compatible` for wider support.
  #
  # `:keyfile` and `:certfile` expect an absolute path to the key
  # and cert in disk or a relative path inside priv, for example
  # "priv/ssl/server.key". For all supported SSL configuration
  # options, see https://plug.hexdocs.pm/Plug.SSL.html#configure/1
  #
  # We also recommend setting `force_ssl` in your config/prod.exs,
  # ensuring no data is ever sent via http, always redirecting to https:
  #
  #     config :marskal, MarskalWeb.Endpoint,
  #       force_ssl: [hsts: true]
  #
  # Check `Plug.SSL` for all available options in `force_ssl`.

  # Mail. MAILER_ADAPTER names a Swoosh adapter by its last segment
  # ("Scaleway" is Swoosh.Adapters.Scaleway), and each other MAILER_<KEY>
  # becomes its option `key`: MAILER_SECRET_KEY is `secret_key`. The values
  # are strings, which suits the HTTP API adapters. MAILER_FROM is the
  # sender address. Without MAILER_ADAPTER no mail is sent.
  if adapter = System.get_env("MAILER_ADAPTER") do
    options =
      for {"MAILER_" <> key, value} <- System.get_env(), key not in ["ADAPTER", "FROM"] do
        {key |> String.downcase() |> String.to_atom(), value}
      end

    config :marskal, Marskal.Mailer, [adapter: Module.concat(Swoosh.Adapters, adapter)] ++ options
  end

  if from = System.get_env("MAILER_FROM") do
    config :marskal, :mail_from, {"Marskal", from}
  end
end

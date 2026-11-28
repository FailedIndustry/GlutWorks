# Run with Rails runner. The operator passes credentials over stdin.
require "json"
discovery = "http://gw-oidc:8080/discovery.json"
if ENV["DISABLE_GW_COGNITO"] == "1"
  if SiteSetting.openid_connect_discovery_document == discovery
    SiteSetting.openid_connect_enabled = false
    SiteSetting.openid_connect_client_secret = ""
    SiteSetting.allowed_internal_hosts = (SiteSetting.allowed_internal_hosts.split("|") - ["gw-oidc"]).join("|")
  end
else
  credentials = JSON.parse(STDIN.read)
  if SiteSetting.openid_connect_enabled? && SiteSetting.openid_connect_discovery_document != discovery
    raise "Another OIDC provider already owns this forum's sign-in button"
  end
  SiteSetting.allowed_internal_hosts = (SiteSetting.allowed_internal_hosts.split("|") | ["gw-oidc"]).join("|")
  SiteSetting.openid_connect_discovery_document = discovery
  SiteSetting.openid_connect_client_id = credentials.fetch("ClientId")
  SiteSetting.openid_connect_client_secret = credentials.fetch("ClientSecret")
  SiteSetting.openid_connect_authorize_scope = "openid email profile"
  SiteSetting.openid_connect_use_pkce = true
  SiteSetting.openid_connect_match_by_email = false
  SiteSetting.openid_connect_email_verified_claim_fallback = false
  raise "Discourse cannot discover Cognito" unless OpenIDConnectAuthenticator.new.discovery_document
  SiteSetting.openid_connect_enabled = true
end

# Committed bootstrap config — auto-loaded by terraform. Non-secret Bitbucket
# identifiers consumed by module.ci_oidc (the per-app deploy roles). These are
# fixed academytools-workspace / procal-repo constants, kept here (not as
# variable defaults) so the account-specific config lives in one visible place.
bitbucket_workspace_uuid = "6d288f12-5a2f-4c25-8dbb-f612c90ee6e1"
bitbucket_oidc_issuer    = "https://api.bitbucket.org/2.0/workspaces/academytools/pipelines-config/identity/oidc"
bitbucket_oidc_audience  = "ari:cloud:bitbucket::workspace/6d288f12-5a2f-4c25-8dbb-f612c90ee6e1"

# Per-app deploy roles: app name -> its Bitbucket repo UUID (pins each role's sub to {repo}:*).
app_repos = {
  maps  = "{ebe3427a-fe3b-4610-b080-10559f0de93a}"
  dora  = "{d0086a05-2a9d-4662-aadf-c9f3d5822746}"
  boots = "{54ce1614-15cc-47fa-8bde-c6246744d68a}"
}

name_prefix = "group5-procal"
atlantis_secrets = {
  atlantis = { description = "Atlantis Bitbucket access token + webhook secret." }
}
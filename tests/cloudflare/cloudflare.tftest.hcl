mock_provider "cloudflare" {}

run "saml_sign_in" {
  command = apply
  variables {
    config_file = "fixtures/saml.yaml"
  }

  assert {
    condition     = length(module.cloudflare.access_group_ids) == 3
    error_message = "Every Cloudflare role gets an Access group that checks the SAML groups attribute."
  }
  assert {
    condition     = module.cloudflare.access_portal_aud != null
    error_message = "The portal app is created with its SAML policy."
  }
  assert {
    condition     = module.cloudflare.saml_app.acs_url == "https://testco.cloudflareaccess.com/cdn-cgi/access/callback"
    error_message = "The stack outputs what the Google SAML app needs."
  }
}

run "oauth_sign_in" {
  command = apply
  variables {
    config_file = "fixtures/oauth.yaml"
  }

  assert {
    condition     = length(module.cloudflare.access_group_ids) == 3 && module.cloudflare.access_portal_aud != null
    error_message = "OAuth sign-in still builds the Access groups and the portal."
  }
}

# A host's DNS record must not depend on an unknown zone ID for its count.
run "site_with_host" {
  command = apply
  variables {
    config_file = "fixtures/site.yaml"
  }

  assert {
    condition     = module.pages.projects["web"] == "test-web" && module.pages.urls["web"] == "https://web.test.example"
    error_message = "The site's Pages project and custom host are created."
  }
  assert {
    condition     = length(module.cloudflare.access_group_ids) == 0
    error_message = "Without a Google sign-in, Zero Trust stays off."
  }
}

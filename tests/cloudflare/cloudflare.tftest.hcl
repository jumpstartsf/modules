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

run "site_with_host_keeps_previews_public_without_sign_in" {
  command = plan
  variables {
    config_file = "fixtures/site.yaml"
  }

  assert {
    condition     = module.config.apps.sites["web"].access == null && length(module.pages.access_apps) == 0
    error_message = "Without a Google sign-in there is no Access, so previews stay public."
  }
}

run "protected_sites" {
  command = apply
  variables {
    config_file = "fixtures/protected-sites.yaml"
  }

  assert {
    condition     = module.pages.access_apps["web"] == ["*.test-web.pages.dev"]
    error_message = "By default only preview URLs are behind Access; production stays public."
  }
  assert {
    condition     = toset(module.pages.access_apps["docs"]) == toset(["*.test-docs.pages.dev", "test-docs.pages.dev", "docs.test.example"])
    error_message = "protect: all covers previews, the pages.dev address and the custom host."
  }
  assert {
    condition     = !contains(keys(module.pages.access_apps), "blog")
    error_message = "protect: none gets no Access app."
  }
  assert {
    condition     = module.pages.access_app_names["web"] == "cf-shared-site-web-app"
    error_message = "Access apps follow cf-<env>-<name>-app."
  }
  assert {
    condition     = length(module.config.apps.sites["web"].access.allow) == 3 && module.config.apps.sites["docs"].access.allow == ["cf-shared-apps"]
    error_message = "allow defaults to every Cloudflare role; a site's list narrows it."
  }
}

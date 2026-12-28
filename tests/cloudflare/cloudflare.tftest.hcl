mock_provider "cloudflare" {
  # Rulesets check that zone_id looks like a real one.
  mock_resource "cloudflare_zone" {
    defaults = { id = "0123456789abcdef0123456789abcdef" }
  }
}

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

# Internal and external apps on one tunnel, plus the Orchard controller, on a
# Free zone with SAML sign-in.
run "tunnel_apps" {
  command = apply
  variables {
    config_file = "fixtures/tunnels.yaml"
  }

  assert {
    condition     = length(module.tunnels.tunnel_ids) == 1 && module.tunnels.urls["grafana"] == "https://grafana.test.example"
    error_message = "One tunnel, and every app gets its address."
  }
  assert {
    condition     = join(",", sort(keys(module.tunnels.access_auds))) == "grafana,orchard"
    error_message = "Internal apps, Orchard included, get an Access app; external ones don't."
  }
  assert {
    condition     = contains(keys(module.cloudflare.access_group_ids), "team-ops") && contains(keys(module.cloudflare.access_group_ids), "team-admin")
    error_message = "Teams a tunnel app allows get an Access group."
  }
  assert {
    condition     = length(module.tunnels.routes["office"]) == 5
    error_message = "Four apps on the tunnel, then the 404 catch-all."
  }
  assert {
    condition     = module.tunnels.routes["office"][4].service == "http_status:404"
    error_message = "Anything not routed gets a 404."
  }
  assert {
    condition     = join(",", [for r in module.tunnels.routes["office"] : r.hostname if r.access]) == "grafana.test.example,orchard.test.example"
    error_message = "cloudflared checks the Access token of every internal app."
  }
  assert {
    condition     = !module.tunnels.secret_in_state
    error_message = "The tunnel secret stays with Cloudflare, out of state."
  }
  assert {
    condition     = module.cloudflare.rate_limit_rules == 1 && !module.cloudflare.managed_waf
    error_message = "A Free zone gets the zone-wide rate limit and no paid managed ruleset."
  }
  assert {
    condition     = module.tunnels.health_alert
    error_message = "A connected tunnel pages ops and admin on health changes."
  }
}

run "tunnel_apps_pro" {
  command = apply
  variables {
    config_file = "fixtures/tunnels-pro.yaml"
  }

  assert {
    condition     = module.cloudflare.rate_limit_rules == 2 && module.cloudflare.managed_waf
    error_message = "Pro gets two rate limit rules and the managed ruleset."
  }
  assert {
    condition     = length(module.tunnels.access_auds) == 0 && !module.tunnels.health_alert
    error_message = "External apps need no Access, and an unconnected tunnel doesn't page."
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
  assert {
    condition     = module.config.apps.sites["board"].access.allow == ["team-admin"] && contains(keys(module.cloudflare.access_group_ids), "team-admin")
    error_message = "A site that names only teams lets in those teams and no Cloudflare role, and each team gets an Access group."
  }
}

run "site_functions_and_public_paths" {
  command = apply
  variables {
    config_file  = "fixtures/protected-sites.yaml"
    functions    = { docs = { d1 = { DB = "d1-id" }, kv = { CACHE = "kv-id" }, r2 = { FILES = "bucket" }, vars = { MODE = "live" } } }
    bypass_paths = { docs = ["/api/public"], blog = ["/x"] }
  }

  assert {
    condition     = module.pages.access_apps["docs"] != null && length(module.pages.access_auds) == 3
    error_message = "Each protected site reports its Access AUD for its functions to check."
  }
  assert {
    condition     = module.pages.public_apps["docs"] == ["docs.test.example/api/public", "test-docs.pages.dev/api/public"] && module.pages.public_apps["blog"] == ["test-blog.pages.dev/x"]
    error_message = "Bypass paths cover the custom host and pages.dev; a site without a host gets pages.dev only."
  }
}

# With existing_setup, only the settings the config names change.
run "existing_zone_keeps_its_settings" {
  command = plan
  variables {
    config_file = "fixtures/existing.yaml"
  }

  assert {
    condition     = jsonencode(module.cloudflare.existing.settings) == jsonencode(["ssl"]) && module.cloudflare.existing.dnssec && !module.cloudflare.existing.bot_management
    error_message = "The stack imports the settings the config sets, and leaves the rest alone."
  }
}
